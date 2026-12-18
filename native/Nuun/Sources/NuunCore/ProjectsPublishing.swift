import Foundation
import Nu9veAccount
import Nu9veAgentLink
import Observation

/// «Publicar mis proyectos» (Proyectos en Navi P1b): this Mac's repos, as `code_projects_snapshot` gives them
/// (`nu9ve-projects-snapshot/1`), handed to the suite agent, the only writer of the space. The agent seals and
/// publishes it as a base-only document; Navi reads it.
///
/// - **Off by default, per machine** (pregunta 140): nothing reaches the agent until the person turns it on here. The
///   switch lives in this Mac's defaults, and turning it on or off tells the agent too (`cloud_doc_set`).
/// - **When the repos change,** at most once a minute: an offer inside the minute waits for its end, and only the
///   last state is taken then. A snapshot equal to the last one (but for `taken_at`) is not sent again.
/// - **On the daily pass (C3),** even if nothing changed, so its age says something.
/// - Nothing here reads git or builds the snapshot: the engine does, read only, and validates it with the core's
///   validator before answering.
public protocol ProjectsDelivery: Sendable {
    /// Tells the agent whether this machine publishes its projects; off removes them from the cloud.
    func setPublishing(_ enabled: Bool) async throws
    /// Hands the snapshot to the agent, which seals and publishes it.
    func publish(_ snapshot: JSONValue) async throws
}

@MainActor @Observable
public final class ProjectsPublisher {
    /// The name of the document in the agent (`<name>/<n>`).
    public static let document = "nu9ve-projects-snapshot/1"
    public static let enabledKey = "nuun.projects.publish"

    /// The person turned it on for this Mac.
    public private(set) var enabled: Bool
    /// The agent of this Mac does not publish documents yet (before `cloud_v1` 0.13): the switch stays off.
    public private(set) var unsupported = false
    public private(set) var lastPublished: Date?
    /// What failed the last time, as the agent or the engine said it; nil after a delivery that went through.
    public private(set) var problem: String?
    public private(set) var busy = false
    /// An agent to deliver to: without one Ajustes has no switch.
    public var isAvailable: Bool { delivery != nil }

    @ObservationIgnored let delivery: (any ProjectsDelivery)?
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let clock: () -> Date
    @ObservationIgnored let gap: TimeInterval
    /// The last snapshot delivered, without `taken_at`.
    @ObservationIgnored var lastSent: JSONValue?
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
    /// (it takes the snapshot out of the cloud) and nothing more is sent.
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
            lastSent = nil
            problem = nil
        } catch {
            note(error)
            return
        }
        if on { await deliver(snapshot) }
    }

    /// The repos changed (`daily`: the daily pass). With the switch off nothing happens, not even the snapshot.
    public func offer(daily: Bool = false, snapshot: @escaping @MainActor () async throws -> JSONValue) async {
        guard enabled else { return }
        if daily { lastSent = nil }
        if let last = lastPublished, clock().timeIntervalSince(last) < gap {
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

    func deliver(_ snapshot: @MainActor () async throws -> JSONValue) async {
        guard enabled, let delivery else { return }
        do {
            let taken = try await snapshot()
            let compared = Self.withoutTime(taken)
            guard compared != lastSent else { return }
            try await delivery.publish(taken)
            lastSent = compared
            lastPublished = clock()
            problem = nil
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

/// The delivery through the suite agent (`cloud_v1`), with the methods the core session proposed for agent 0.14:
/// `cloud_doc_set {doc, enabled}` and `cloud_doc_publish {doc, document}`. Until `Nu9veAccount` has them, they go
/// by the agent link the account already uses; an agent without them answers `unknown_method`, and the switch
/// says the agent does not publish yet.
public struct AgentProjectsDelivery: ProjectsDelivery {
    public let client: AccountClient

    public init(client: AccountClient) { self.client = client }

    public func setPublishing(_ enabled: Bool) async throws {
        _ = try await call("cloud_doc_set", ["doc": ProjectsPublisher.document, "enabled": enabled])
    }

    public func publish(_ snapshot: JSONValue) async throws {
        let document = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot))
        _ = try await call("cloud_doc_publish", ["doc": ProjectsPublisher.document, "document": document])
    }

    func call(_ method: String, _ params: [String: Any]) async throws -> Data {
        do {
            return try await client.link.call(method, params: params, capability: AccountClient.capability, timeout: client.timeout)
        } catch let e as AgentLinkError {
            throw AccountError(code: e.code, message: e.message)
        }
    }
}
