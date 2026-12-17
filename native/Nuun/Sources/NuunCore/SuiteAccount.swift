import Foundation
import Nu9veAccount
import Observation

/// What Ajustes › Cuenta shows of the suite account and what it asks the agent (nu9ve-agent-v1 §5.2, `cloud_v1`).
///
/// nüün never holds a token or a key: every call goes through `AccountClient` to the agent, which runs its account
/// module. Without an agent that announces `cloud_v1` (before 0.10.0, or without the module beside it, as with the
/// agent nüün carries in its bundle) `isAvailable` is false and Ajustes has no «Cuenta».
@MainActor @Observable
public final class SuiteAccountStore {
    public enum Phase: Equatable {
        /// Not read yet.
        case unknown
        case signedOut
        /// A login waits for the person in the browser: its URL, in case the browser did not open.
        case waiting(AccountLoginWaiting)
        case signedIn
    }

    /// The one line over the section.
    public enum Notice: Equatable {
        /// The account removed this machine (`revoked`, or `device_revoked`): log in again.
        case revoked
        /// The last login failed, with its message.
        case loginFailed(String)
        /// `isTransient`: no network, or the cloud or the agent did not answer. Retrying may work.
        case offline
        /// Any other error. A `cloud_error` message is the cloud's text: shown as is, nothing more.
        case message(String)
    }

    /// The agent is alive and announces `cloud_v1`. Read at init and on each `refresh()`.
    public private(set) var isAvailable: Bool
    public private(set) var phase: Phase = .unknown
    public private(set) var state: AccountState?
    public private(set) var devices: [AccountDevice] = []
    public private(set) var notice: Notice?
    public private(set) var busy = false
    @ObservationIgnored let client: AccountClient?
    @ObservationIgnored let poll: Duration
    /// The wait for the person to come back from the browser (`waitForLogin()`).
    @ObservationIgnored var waiting: Task<Void, Never>?

    public init(client: AccountClient? = SuiteAccountStore.defaultClient(), poll: Duration = .seconds(1)) {
        self.client = client
        self.poll = poll
        isAvailable = client?.isAvailable ?? false
    }

    /// The agent of the engine environment, as with the lights. A QA run (`--qa-…`) without its own
    /// `NU9VE_ENGINES_DIR` shows no account: its captures never show the person's account.
    nonisolated public static func defaultClient(arguments: [String] = ProcessInfo.processInfo.arguments,
                                                 environment: [String: String] = EngineEnvironment.values) -> AccountClient? {
        if arguments.contains(where: { $0.hasPrefix("--qa-") }) && environment["NU9VE_ENGINES_DIR"] == nil { return nil }
        guard let over = environment["NU9VE_ENGINES_DIR"] else { return AccountClient.standard() }
        return over.hasPrefix("/") ? AccountClient(engines: URL(fileURLWithPath: over, isDirectory: true)) : nil
    }

    /// This machine, as the account has it.
    public var thisMachine: AccountDevice? { state?.device ?? devices.first(where: \.current) }

    /// Reads again whether the agent serves the account (a file read, no call), for showing the section at all.
    public func checkAvailability() { isAvailable = client?.isAvailable ?? false }

    /// The Bandeja opens: asks the agent for a pass over the other devices' notes now (`cloud_sync_now`, agent
    /// §5.3), without waiting for it; its notice brings what changed. Quiet: with no agent, no session or the sync
    /// off there is nothing to do, and the Bandeja reads what is on disk anyway.
    public func syncNowQuietly() async {
        guard isAvailable, let client else { return }
        _ = try? await client.syncNow()
    }

    // MARK: reading

    /// The state and, with a session, the devices. Picks up a login still waiting (Ajustes was closed meanwhile).
    public func refresh() async {
        guard let client, client.isAvailable else {
            isAvailable = false
            stopWaiting()
            phase = .unknown; state = nil; devices = []; notice = nil
            return
        }
        isAvailable = true
        do {
            let now = try await client.state()
            apply(now)
            if now.loggedIn { devices = try await client.devices() }
        } catch { show(error) }
    }

    func apply(_ now: AccountState) {
        state = now
        if case .waiting(let w) = now.login {
            phase = .waiting(w)
            if waiting == nil { startWaiting() }
        } else {
            phase = now.loggedIn ? .signedIn : .signedOut
        }
        if !now.loggedIn { devices = [] }
        if now.revoked { notice = .revoked }
        else if case .failed(_, let message) = now.login, !now.loggedIn { notice = .loginFailed(message) }
        else { notice = nil }
    }

    func show(_ error: any Error) {
        guard let e = error as? AccountError else {
            notice = .message(String(describing: error))
            return
        }
        if e.needsLogin {
            stopWaiting()
            phase = .signedOut; devices = []
            notice = e.code == "device_revoked" ? .revoked : nil
        } else if e.isTransient {
            notice = .offline
        } else {
            notice = .message(e.message.isEmpty ? e.code : e.message)
        }
    }

    // MARK: logging in

    /// Opens the login in the system browser and waits for the person to come back.
    public func login() async {
        guard let client else { return }
        busy = true
        defer { busy = false }
        notice = nil
        do {
            let w = try await client.login()
            phase = .waiting(w)
            startWaiting()
        } catch { show(error) }
    }

    func startWaiting() {
        guard let client else { return }
        waiting?.cancel()
        let poll = poll
        waiting = Task { [weak self] in
            do {
                let now = try await client.waitForLogin(every: poll)
                let devices = now.loggedIn ? try await client.devices() : []
                guard !Task.isCancelled, let self else { return }
                self.waiting = nil
                self.apply(now)
                self.devices = devices
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.waiting = nil
                self.show(error)
            }
        }
    }

    func stopWaiting() {
        waiting?.cancel()
        waiting = nil
    }

    /// Stops the login in progress, here and in the agent.
    public func cancelLogin() async {
        stopWaiting()
        await act { _ = try await $0.cancelLogin() }
    }

    /// Closes this machine's session; the machine stays in the account.
    public func logout() async {
        stopWaiting()
        await act { try await $0.logout() }
    }

    // MARK: devices

    public func rename(_ device: AccountDevice, to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != device.name else { return }
        await act { _ = try await $0.rename(name, thumbprint: device.keyThumbprint) }
    }

    /// Revokes a device. Revoking this machine takes it out of the account: its key and session go away here.
    public func revoke(_ device: AccountDevice) async {
        await act { _ = try await $0.revoke(device.keyThumbprint) }
    }

    private func act(_ body: (AccountClient) async throws -> Void) async {
        guard let client else { return }
        busy = true
        defer { busy = false }
        do {
            try await body(client)
            await refresh()
        } catch { show(error) }
    }
}
