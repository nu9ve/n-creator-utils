import Foundation
import Nu9veAgentLink
import Observation

/// What an app's «Cuenta» page shows of the suite account and what it asks the agent (nu9ve-agent-v1 §5.2, `cloud_v1`).
///
/// The app never holds a token or a key: every call goes through `AccountClient` to the agent, which runs its account
/// module. Without an agent that announces `cloud_v1`, `isAvailable` is false and the app shows no «Cuenta».
///
/// By default it reads the session and the devices only. With `includesSpace` it also reads the space's key and the
/// notes of other devices (§5.3, agent 0.12) each time.
@MainActor @Observable
public final class SuiteAccountStore {
    public enum Phase: Equatable, Sendable {
        /// Not read yet.
        case unknown
        case signedOut
        /// A login waits for the person in the browser: its URL, in case the browser did not open.
        case waiting(AccountLoginWaiting)
        case signedIn
    }

    /// The one line over the page.
    public enum Notice: Equatable, Sendable {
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
    /// The space's key on this machine and the devices waiting for it (`cloud_space_state`); nil before reading it,
    /// without a session, or with an agent before 0.12.
    public private(set) var space: SpaceState?
    /// The notes of other devices this machine brings (`cloud_sync_state`).
    public private(set) var sync: SyncState?
    /// False when the agent answered `unknown_method` to the space (before 0.12): the page says so and asks nothing.
    public private(set) var spaceSupported = true
    /// The 24 words of a key being made, shown once until the person confirms or cancels.
    public private(set) var creation: SpaceCreation?

    /// Whether `refresh()` and a login also read the space (§5.3).
    @ObservationIgnored public let includesSpace: Bool
    @ObservationIgnored let client: AccountClient?
    @ObservationIgnored let poll: Duration
    /// The wait for the person to come back from the browser (`waitForLogin()`).
    @ObservationIgnored var waiting: Task<Void, Never>?

    /// `client` nil: no account (`defaultClient` says when).
    public init(client: AccountClient?, includesSpace: Bool = false, poll: Duration = .seconds(1)) {
        self.client = client
        self.includesSpace = includesSpace
        self.poll = poll
        isAvailable = client?.isAvailable ?? false
    }

    /// The agent of `NU9VE_ENGINES_DIR` or of this home. A QA run without its own `NU9VE_ENGINES_DIR` gets none: its
    /// captures never show the person's account.
    nonisolated public static func defaultClient(
        isQA: Bool, environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AccountClient? {
        if isQA, environment["NU9VE_ENGINES_DIR"] == nil { return nil }
        return AgentLink.enginesFolder(environment: environment, home: home).map { AccountClient(engines: $0) }
    }

    /// This machine, as the account has it.
    public var thisMachine: AccountDevice? { state?.device ?? devices.first(where: \.current) }

    /// Reads again whether the agent serves the account (a file read, no call), for showing the page at all.
    public func checkAvailability() { isAvailable = client?.isAvailable ?? false }

    /// Asks the agent for a pass over the other devices' notes now (`cloud_sync_now`, §5.3), for a page that shows
    /// them as it opens. Quiet: with no agent, no session or the sync off there is nothing to do.
    public func syncNowQuietly() async {
        guard isAvailable, let client else { return }
        _ = try? await client.syncNow()
    }

    // MARK: reading

    /// The state and, with a session, the devices (and the space, with `includesSpace`). Picks up a login still
    /// waiting: the page was closed meanwhile.
    public func refresh() async {
        guard let client, client.isAvailable else {
            isAvailable = false
            stopWaiting()
            phase = .unknown; state = nil; notice = nil
            forgetSession()
            return
        }
        isAvailable = true
        do {
            let now = try await client.state()
            apply(now)
            if now.loggedIn { try await readSession(client) }
        } catch { show(error) }
    }

    /// The space and the notes of other devices. An agent before 0.12 does not know them: nothing to show, no notice.
    public func refreshSpace() async {
        guard let client else { return }
        do {
            let space = try await client.spaceState()
            try Task.checkCancellation()
            self.space = space
            spaceSupported = true
            let sync = try await client.syncState()
            try Task.checkCancellation()
            self.sync = sync
        } catch let e as AccountError where e.code == "unknown_method" {
            spaceSupported = false
            space = nil; sync = nil
        } catch { show(error) }
    }

    private func readSession(_ client: AccountClient) async throws {
        let now = try await client.devices()
        try Task.checkCancellation()
        devices = now
        if includesSpace { await refreshSpace() }
    }

    /// What only a session has. The words of a key being made leave memory with it.
    private func forgetSession() {
        devices = []; space = nil; sync = nil; creation = nil
    }

    func apply(_ now: AccountState) {
        state = now
        if case .waiting(let w) = now.login {
            phase = .waiting(w)
            if waiting == nil { startWaiting() }
        } else {
            phase = now.loggedIn ? .signedIn : .signedOut
        }
        if !now.loggedIn { forgetSession() }
        if now.revoked { notice = .revoked }
        else if case .failed(_, let message) = now.login, !now.loggedIn { notice = .loginFailed(message) }
        else { notice = nil }
    }

    func show(_ error: any Error) {
        if error is CancellationError { return }
        guard let e = error as? AccountError else {
            notice = .message(String(describing: error))
            return
        }
        if e.needsLogin {
            stopWaiting()
            phase = .signedOut
            forgetSession()
            notice = e.code == "device_revoked" ? .revoked : nil
        } else if e.isTransient {
            notice = .offline
        } else {
            notice = .message(e.message.isEmpty ? e.code : e.message)
        }
    }

    // MARK: logging in

    /// Opens the login in the system browser and waits for the person to come back. `deviceName` names this machine
    /// when it registers (without one, the computer's name); `openBrowser` false is for tests. After a revocation it
    /// starts anew instead of answering a login already in progress, and so it does with `claim`, which also asks for
    /// what `AccountClient.claimLicense` needs.
    public func login(deviceName: String? = nil, openBrowser: Bool = true, claim: Bool = false) async {
        guard let client else { return }
        busy = true
        defer { busy = false }
        notice = nil
        do {
            let w = try await client.login(deviceName: deviceName, openBrowser: openBrowser,
                                           restart: claim || state?.revoked == true, claim: claim)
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
                guard !Task.isCancelled, let self else { return }
                // The session first: the devices may fail (no network) with the login already done. `waiting` stays
                // until they are read, so leaving the account meanwhile cancels that too.
                self.apply(now)
                if now.loggedIn { try await self.readSession(client) }
                guard !Task.isCancelled else { return }
                self.waiting = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.waiting = nil
                self.show(error)
            }
        }
    }

    /// Waits until the login in progress ends and its session is read; at once without one. For tests: the page
    /// follows `phase`.
    public func loginFinished() async { await waiting?.value }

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

    // MARK: the space's key (§5.3, agent 0.12)

    /// Makes the key and keeps its 24 words to show; nothing is uploaded until ``confirmCreation()``.
    public func createSpace() async {
        guard let client else { return }
        busy = true
        defer { busy = false }
        notice = nil
        do { creation = try await client.createSpace() } catch { show(error) }
    }

    /// The person said they kept the 24 words: the agent uploads the key, and the words leave memory here. If the
    /// upload fails they stay, to try again.
    public func confirmCreation() async {
        guard let token = creation?.token else { return }
        await act {
            _ = try await $0.confirmSpace(token: token)
            self.creation = nil
        }
    }

    /// Drops the words without uploading; the agent forgets the key after 10 minutes.
    public func cancelCreation() { creation = nil }

    /// This machine takes the key from the 24 words the person typed (spaces, commas or new lines between them).
    /// Returns whether the agent took them; when they are not 24, false without asking it.
    @discardableResult
    public func recover(words: String) async -> Bool {
        let list = Self.words(in: words)
        guard list.count == 24 else {
            notice = .message(String(localized: "Son 24 palabras; escribiste \(list.count)."))
            return false
        }
        return await act { _ = try await $0.recoverSpace(words: list.joined(separator: " ")) }
    }

    /// The words of a recovery as typed: lowercase, split by spaces, commas, periods, new lines or numbers.
    nonisolated public static func words(in text: String) -> [String] {
        text.lowercased().split { $0.isWhitespace || $0 == "," || $0 == "." || $0.isNumber }.map(String.init)
    }

    /// Approves a waiting device with the six words the page showed for it.
    public func approve(_ device: PendingDevice) async {
        await act { _ = try await $0.approve(device.keyThumbprint, words: device.words) }
    }

    /// Rejects a waiting device in the space: it gets no key. Revoking it from the account is a separate step.
    public func reject(_ device: PendingDevice) async {
        await act { _ = try await $0.reject(device.keyThumbprint) }
    }

    // MARK: notes of other devices (§5.3)

    /// «Buscar ahora»: a pass now, then reads the state again.
    public func syncNow() async {
        await act { _ = try await $0.syncNow() }
    }

    public func setSync(enabled: Bool) async {
        await act { _ = try await $0.setSync(enabled: enabled) }
    }

    /// Removes a source's replica and its cursor from this machine (a revoked device, or after `conflict`).
    public func forget(_ feed: SyncFeed) async {
        await act { _ = try await $0.forget(deviceID: feed.device.deviceId, app: feed.app) }
    }

    /// Runs one action and reads everything again. True if the action itself went well, whatever the reading says.
    @discardableResult
    private func act(_ body: (AccountClient) async throws -> Void) async -> Bool {
        guard let client else { return false }
        busy = true
        defer { busy = false }
        do { try await body(client) } catch {
            show(error)
            return false
        }
        await refresh()
        return true
    }
}
