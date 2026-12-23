import Foundation
import Nu9veAccount
import Observation

/// Reads the account for Inicio › Equipos until it has it. At launch nüün may replace the installed agent (§3.1) while
/// the panel reads: that read fails, and nothing asked again, so the panel stayed empty (22 dic). Here a failed read is
/// repeated by itself, soon at first and then less and less; what was read before stays, and no error is shown.
/// Once read it asks nothing more until someone calls `start()`.
@MainActor @Observable
public final class SuiteDevicesReader {
    /// Reading, or about to read again within the first tries: the panel says it is looking.
    public private(set) var searching = false

    @ObservationIgnored private let store: SuiteAccountStore
    @ObservationIgnored private let delays: [Duration]
    /// The tries after which a missing agent is said instead of waited for.
    @ObservationIgnored private let firstTries: Int
    /// There is no agent to wait for (not installed, or a QA run without an account).
    @ObservationIgnored private let agentMissing: @MainActor () -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private var asked = false

    /// About a minute of quick tries, then one every five minutes.
    nonisolated public static let defaultDelays: [Duration] = [1, 1, 2, 3, 5, 10, 20, 30, 60, 120, 300].map { .seconds($0) }

    public init(store: SuiteAccountStore, delays: [Duration] = SuiteDevicesReader.defaultDelays, firstTries: Int = 8,
                agentMissing: @escaping @MainActor () -> Bool) {
        self.store = store; self.delays = delays; self.firstTries = firstTries; self.agentMissing = agentMissing
    }

    /// The last read brought everything there is: the devices and the space, or that there is no session.
    public var settled: Bool {
        guard store.isAvailable, let state = store.state else { return false }
        guard state.loggedIn else { return true }
        return store.notice == nil && !store.devices.isEmpty && (store.space != nil || !store.spaceSupported)
    }

    /// Reads now. While a read is running, once more after it; while waiting for the next try, at once.
    public func start() {
        asked = true
        pause?.cancel()
        guard task == nil else { return }
        searching = true
        task = Task { await run() }
    }

    /// For tests: until it has read, or there is no agent to wait for.
    public func finished() async { await task?.value }

    private func run() async {
        defer { searching = false; task = nil }
        var tries = 0
        while true {
            if asked { asked = false; tries = 0; searching = true }
            store.checkAvailability()
            // Without the agent `refresh()` would forget the devices already read.
            if store.isAvailable { await store.refresh() }
            if asked { continue }
            if settled || (!store.isAvailable && agentMissing()) { return }
            tries += 1
            if tries >= firstTries { searching = false }
            let delay = delays[min(tries, delays.count) - 1]
            let wait = Task { _ = try? await Task.sleep(for: delay) }
            pause = wait
            await wait.value
            pause = nil
        }
    }
}
