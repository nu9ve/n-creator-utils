import Foundation
import Nu9veAccount
import Observation

/// «Publicar mis proyectos» (Proyectos en Navi P1b): this Mac's repos, as `code_projects_snapshot` gives them
/// (`nu9ve-projects-snapshot/1`), handed to the suite agent, the only writer of the space. The agent seals and
/// publishes it as a base-only document; Navi reads it.
///
/// - **Off by default, per machine** (pregunta 140): nothing reaches the agent until the person turns it on here. The
///   switch lives in this Mac's defaults, and turning it on or off tells the agent too (`cloud_doc_set`).
/// - **When the repos change,** at most once a minute: an offer inside the minute waits for its end, and only the
///   last state is taken then. A snapshot equal to the last one (but for `taken_at`) is not sent again. The agent
///   keeps its own turn too (nu9ve-agent-v1 §5.4): one that comes early `waiting`, and goes out by itself.
/// - **On the daily pass (C3),** always handed over, even if nothing changed: the agent's turn lives in its memory.
/// - Nothing here reads git or builds the snapshot: the engine does, read only, and validates it with the core's
///   validator before answering.
public protocol ProjectsDelivery: Sendable {
    /// Tells the agent whether this machine publishes its projects; off takes them out of the cloud.
    func setPublishing(_ enabled: Bool) async throws
    /// Hands the snapshot to the agent, which seals and publishes it now, later in its turn, or not if unchanged.
    func publish(_ snapshot: JSONValue) async throws -> ProjectsOutcome
    /// The document as the agent has it, without the network; nil when it is not turned on there.
    func state() async throws -> ProjectsDocState?
}

/// What `cloud_doc_publish` did with a snapshot.
public enum ProjectsOutcome: Equatable, Sendable {
    case published
    /// The same as the last one: nothing went out.
    case unchanged
    /// Its turn has not come: the agent publishes it by itself at `due` (UTC).
    case waiting(due: String?)
}

/// `cloud_publish_state` for the projects document.
public struct ProjectsDocState: Equatable, Sendable {
    public var publishedAt: String?
    public var waiting: Bool
    public var dueAt: String?
    public init(publishedAt: String?, waiting: Bool, dueAt: String?) {
        self.publishedAt = publishedAt; self.waiting = waiting; self.dueAt = dueAt
    }
}

@MainActor @Observable
public final class ProjectsPublisher {
    /// The name of the document in the agent (nu9ve-agent-v1 §5.4).
    nonisolated public static let document = AccountClient.projectsSnapshot
    public static let enabledKey = "nuun.projects.publish"

    /// The person turned it on for this Mac.
    public private(set) var enabled: Bool
    /// The agent of this Mac does not publish documents (before 0.14.0, `cloud_v1` 0.13): the switch stays off.
    public private(set) var unsupported = false
    /// The last time the agent published it, as the agent says (UTC, ISO 8601), or nüün's last delivery.
    public private(set) var publishedAt: String?
    /// The snapshot waits for its turn in the agent and goes out at this time (UTC) by itself.
    public private(set) var dueAt: String?
    /// What failed the last time, as the agent or the engine said it; nil after a delivery that went through.
    public private(set) var problem: String?
    public private(set) var busy = false
    /// An agent to deliver to: without one Ajustes has no switch.
    public var isAvailable: Bool { delivery != nil }

    @ObservationIgnored let delivery: (any ProjectsDelivery)?
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored let gap: TimeInterval
    /// The last snapshot handed over, without `taken_at`, and when.
    @ObservationIgnored var lastSent: JSONValue?
    @ObservationIgnored var lastDelivery: Date?
    /// An offer that came inside the minute; it runs at the minute's end.
    @ObservationIgnored var waiting: Task<Void, Never>?

    public init(delivery: (any ProjectsDelivery)?, defaults: UserDefaults = .standard,
                clock: @escaping () -> Date = Date.init, gap: TimeInterval = 60) {
        self.delivery = delivery
        self.defaults = defaults
        self.clock = clock
        self.gap = gap
        enabled = delivery != nil && defaults.bool(forKey: Self.enabledKey)
    }

    /// The switch in Ajustes › Cuenta. On: the agent is told, then the snapshot goes at once. Off: the agent is told
    /// (it takes the snapshot out of the cloud and drops the one waiting) and nothing more is sent.
    public func setEnabled(_ on: Bool, snapshot: @escaping @MainActor () async throws -> JSONValue) async {
        guard let delivery, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await delivery.setPublishing(on)
            unsupported = false
            enabled = on
            defaults.set(on, forKey: Self.enabledKey)
            waiting?.cancel(); waiting = nil
            lastSent = nil; lastDelivery = nil
            problem = nil; dueAt = nil
            if !on { publishedAt = nil }
        } catch {
            note(error)
            return
        }
        if on { await deliver(snapshot) }
    }

    /// Ajustes opens: what the agent has of the document. On here but off in the agent (another install, a reset):
    /// the agent is told again, since the person's choice on this Mac is what counts.
    public func refresh() async {
        guard enabled, let delivery else { return }
        do {
            if let state = try await delivery.state() {
                publishedAt = state.publishedAt ?? publishedAt
                dueAt = state.waiting ? state.dueAt : nil
            } else {
                try await delivery.setPublishing(true)
                lastSent = nil
            }
        } catch { note(error) }
    }

    /// The repos changed (`daily`: the daily pass). With the switch off nothing happens, not even the snapshot.
    public func offer(daily: Bool = false, snapshot: @escaping @MainActor () async throws -> JSONValue) async {
        guard enabled else { return }
        if daily { lastSent = nil }
        if let last = lastDelivery, clock().timeIntervalSince(last) < gap {
            guard waiting == nil else { return }
            let wait = gap - clock().timeIntervalSince(last)
            waiting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                self.waiting = nil
                await self.offer(snapshot: snapshot)
            }
            return
        }
        await deliver(snapshot)
    }

    func deliver(_ snapshot: @MainActor () async throws -> JSONValue, again: Bool = true) async {
        guard enabled, let delivery else { return }
        do {
            let taken = try await snapshot()
            let compared = Self.withoutTime(taken)
            guard compared != lastSent else { return }
            let outcome = try await delivery.publish(taken)
            lastSent = compared
            lastDelivery = clock()
            problem = nil
            switch outcome {
            case .published:
                dueAt = nil
                publishedAt = ISO8601DateFormatter().string(from: clock())
            case .unchanged:
                dueAt = nil
            case .waiting(let due):
                // Not an error: the agent sends it at the end of its minute, by itself.
                dueAt = due
            }
        } catch let e as AccountError where e.code == "not_enabled" && again {
            // On here, off in the agent: say it again once, then hand it over.
            do { try await delivery.setPublishing(true) } catch { note(error); return }
            await deliver(snapshot, again: false)
        } catch {
            note(error)
        }
    }

    func note(_ error: any Error) {
        if let e = error as? AccountError, ["unknown_method", "not_supported"].contains(e.code) {
            unsupported = true
            enabled = false
            defaults.set(false, forKey: Self.enabledKey)
            problem = nil
        } else if let e = error as? AccountError {
            problem = e.message.isEmpty ? e.code : e.message
        } else {
            problem = error.localizedDescription
        }
    }

    static func withoutTime(_ snapshot: JSONValue) -> JSONValue {
        guard case .object(var fields) = snapshot else { return snapshot }
        fields["taken_at"] = nil
        return .object(fields)
    }
}

/// The delivery through the suite agent: `Nu9veAccount`'s `setDocPublishing`, `publishDoc` and `publishState`
/// (`cloud_v1` 0.13, agent 0.14.0, nu9ve-agent-v1 §5.4). An earlier agent answers `unknown_method`. The agent
/// rejects a snapshot that its validator refuses or that names another machine (`invalid_params`).
public struct AgentProjectsDelivery: ProjectsDelivery {
    public let client: AccountClient

    public init(client: AccountClient) { self.client = client }

    public func setPublishing(_ enabled: Bool) async throws {
        try await client.setDocPublishing(ProjectsPublisher.document, enabled: enabled)
    }

    public func publish(_ snapshot: JSONValue) async throws -> ProjectsOutcome {
        let done = try await client.publishDoc(ProjectsPublisher.document, json: JSONEncoder().encode(snapshot))
        if done.waiting { return .waiting(due: done.dueAt) }
        return done.published ? .published : .unchanged
    }

    public func state() async throws -> ProjectsDocState? {
        try await client.publishState().docs.first { $0.doc == ProjectsPublisher.document }
            .map { ProjectsDocState(publishedAt: $0.publishedAt, waiting: $0.waiting, dueAt: $0.dueAt) }
    }
}
