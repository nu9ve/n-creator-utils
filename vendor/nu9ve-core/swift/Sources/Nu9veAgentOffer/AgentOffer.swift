#if os(macOS)
import Foundation
import Observation

/// Offers the suite's agent (nu9ve-agent-v1 §3.2): runs `--auto` at launch, shows the sheet once, installs when the
/// person says so, and offers it again wherever something needs it. One per app, kept outside the views.
///
/// It never installs by itself, and decides nothing the contract leaves to the binary.
@MainActor @Observable
public final class AgentOffer {
    public enum Phase: Equatable, Sendable {
        /// Not asked yet.
        case unknown
        /// No agent: it can be activated.
        case offered
        /// No agent, and this copy of the app may not install it: §3.1's reason.
        case unavailable(String)
        case installing
        /// Just activated from here.
        case activated
        case failed(AgentCommandError)
        /// There is an agent. Whether it runs is `nu9ve agent state` (§5).
        case present
    }

    /// The person's answer, kept in the app's preferences.
    public enum Answer: String, Sendable { case declined, accepted }

    public static let answerKey = "nu9ve.agentOffer.answer"

    public private(set) var phase: Phase = .unknown
    /// The sheet. `agentOfferSheet(_:)` presents it.
    public var isPresented = false
    /// Set when `--auto` updated the agent in this launch: Settings says it once (§3.1) and sets it to nil.
    public var updatedVersion: String?
    /// The agent the app carries has the account module (`cloud`).
    public private(set) var carriesAccount = false
    public let text: AgentOfferText

    @ObservationIgnored private let app: String
    @ObservationIgnored private let runner: AgentRunner
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ownCheck: @Sendable () async -> String?
    @ObservationIgnored private var started = false
    /// `--auto` said this copy may offer it.
    @ObservationIgnored private var mayInstall = false

    /// `app` is the app's name in the suite (`^[a-z][a-z0-9-]{0,31}$`); `binary`, the `nu9ve` inside its bundle.
    public convenience init(app: String, binary: URL, text: AgentOfferText, defaults: UserDefaults = .standard) {
        self.init(app: app, runner: .process(binary), text: text, defaults: defaults) {
            await Task.detached { AgentEligibility.problem(binary: binary) }.value
        }
    }

    /// With a runner and a check of its own, for tests. `ownCheck` gives the first of conditions 4 to 7 that fails.
    public init(app: String, runner: AgentRunner, text: AgentOfferText, defaults: UserDefaults,
                ownCheck: @escaping @Sendable () async -> String?) {
        self.app = app
        self.runner = runner
        self.text = text
        self.defaults = defaults
        self.ownCheck = ownCheck
    }

    public var answer: Answer? { defaults.string(forKey: Self.answerKey).flatMap(Answer.init) }

    /// Once per launch, without waiting for it: updates an older agent and, with none, shows the sheet if the person
    /// has not answered. Later calls do nothing. A failure is silent: nobody asked for anything yet.
    public func start() async {
        guard !started else { return }
        started = true
        guard let verdict = try? await check() else { return }
        if verdict.showsAtLaunch(answered: answer != nil), phase == .offered { isPresented = true }
    }

    /// Whether there is an agent, asked again: for a view that needs it. `phase` says what to show.
    public func refresh() async {
        guard phase != .installing else { return }
        do { _ = try await check() } catch { settle(.failed(Self.reason(error))) }
    }

    /// For an action that needs the agent: true when there is one. If not, it shows the sheet, also after
    /// «Ahora no», so the button never does nothing.
    public func requireAgent() async -> Bool {
        await refresh()
        if phase == .present || phase == .activated { return true }
        isPresented = true
        return false
    }

    /// «Activar»: installs the agent the app carries.
    public func activate() async {
        guard phase != .installing, phase != .activated else { return }
        if !mayInstall {
            await refresh()
            guard phase == .offered else { return }
        }
        phase = .installing
        do {
            let reply = try AgentReply(await runner.run(["agent", "install", "--by", app]))
            // `keep`: another app installed it in the meantime.
            guard ["install", "update", "keep"].contains(reply.action) else { throw AgentCommandError.badReply }
            defaults.set(Answer.accepted.rawValue, forKey: Self.answerKey)
            mayInstall = false
            phase = .activated
        } catch {
            phase = .failed(Self.reason(error))
        }
    }

    /// «Ahora no»: the sheet does not show at launch again in this app.
    public func decline() {
        guard phase != .installing else { return }
        defaults.set(Answer.declined.rawValue, forKey: Self.answerKey)
        isPresented = false
    }

    /// Closes the sheet once there is nothing to answer.
    public func close() { isPresented = false }

    private func check() async throws -> AgentVerdict {
        let reply = try AgentReply(await runner.run(["agent", "install", "--by", app, "--auto"]))
        let verdict = await AgentVerdict(reply, ownCheck: ownCheck)
        carriesAccount = reply.bundledBuild == "cloud"
        switch verdict {
        case .mayOffer, .qa: settle(.offered)
        case .notFromHere(let reason): settle(.unavailable(reason))
        case .present: settle(.present)
        case .updated(let version):
            updatedVersion = version
            settle(.present)
        }
        return verdict
    }

    /// An answer that arrives while installing is old.
    private func settle(_ new: Phase) {
        guard phase != .installing else { return }
        mayInstall = new == .offered
        phase = new
    }

    private static func reason(_ error: any Error) -> AgentCommandError {
        error as? AgentCommandError ?? .refused(error.localizedDescription)
    }
}
#endif
