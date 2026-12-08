import Foundation
import Synchronization

/// Shows a plan on this system. It decides nothing (§8).
public protocol NotificationAdapter: Sendable {
    func permission() async -> NotificationPermission
    /// Asks the system once; may show its dialog and wait for the person.
    func request() async -> NotificationPermission
    /// Shows the plan; nil when it went out.
    func deliver(_ plan: NotificationPlan) async -> NotificationFault?
}

/// The adapter where the app has none (another system, no app bundle).
public struct UnavailableNotificationAdapter: NotificationAdapter {
    public init() {}
    public func permission() async -> NotificationPermission { .unavailable }
    public func request() async -> NotificationPermission { .unavailable }
    public func deliver(_ plan: NotificationPlan) async -> NotificationFault? { .permanent("unavailable") }
}

/// The queue, its adapter and the loop that sends: what is offered goes out when it is due, one copy at a time,
/// with the permission checked first and the adapter bounded by `deadline` (§5).
public actor Notifier {
    /// §5: an adapter that does not answer in this time counts as a retryable failure.
    public static let deadline: Duration = .seconds(15)

    /// A snapshot of the queue, for Settings.
    public private(set) var queue: NotificationQueue
    private let adapter: any NotificationAdapter
    private let deadline: Duration
    private let clock: @Sendable () -> Date
    private var pump: Task<Void, Never>?
    private var pumpID = 0
    private var sleeping = false

    public init(
        adapter: any NotificationAdapter,
        limits: NotificationLimits = NotificationLimits(),
        deadline: Duration = Notifier.deadline,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.adapter = adapter
        self.queue = NotificationQueue(limits: limits)
        self.deadline = deadline
        self.clock = clock
    }

    /// Something happened: see `NotificationQueue.offer`. A queued copy is sent as soon as it is due.
    @discardableResult
    public func offer(_ plan: NotificationPlan, kind: String? = nil, gate: NotificationGate) -> Offered {
        let offered = queue.offer(plan, kind: kind, gate: gate, now: clock())
        wake()
        return offered
    }

    /// A copy without the gate, such as «Enviar aviso de prueba»: see `NotificationQueue.enqueue`.
    @discardableResult
    public func enqueue(_ plan: NotificationPlan, kind: String? = nil) -> Offered {
        let offered = queue.enqueue(plan, kind: kind, now: clock())
        wake()
        return offered
    }

    /// The channel was turned off or a library restored: what waits is withheld (§3).
    public func withholdWaiting(reason: String) {
        queue.withholdWaiting(reason: reason)
    }

    public func permission() async -> NotificationPermission { await adapter.permission() }

    /// Asks the system for the permission if it was never asked (§3: when the channel is turned on).
    public func request() async -> NotificationPermission {
        let permission = await adapter.permission()
        return permission == .notDetermined ? await adapter.request() : permission
    }

    /// One send: takes the first copy due, asks for the permission if it was never asked, withholds with the
    /// reason when it is not granted, checks the plan and delivers within the deadline. Returns the identifier
    /// it handled, or nil when nothing was due. The loop calls it; tests may too.
    @discardableResult
    public func sendNext() async -> String? {
        guard let plan = queue.due(now: clock()) else { return nil }
        if let reason = await request().withholdReason {
            queue.withhold(plan.id, reason: reason)
            return plan.id
        }
        let fault: NotificationFault? = if let invalid = plan.check() {
            invalid
        } else {
            await Self.deliver(plan, with: adapter, within: deadline)
        }
        queue.finish(plan.id, fault: fault, now: clock())
        return plan.id
    }

    /// The adapter on its own task: past `deadline` the send counts as `adapter_timeout` (retryable), and a late
    /// answer is ignored. A stalled adapter never blocks the queue (§5).
    public static func deliver(
        _ plan: NotificationPlan,
        with adapter: any NotificationAdapter,
        within deadline: Duration
    ) async -> NotificationFault? {
        let answer = Answer()
        var racing: [Task<Void, Never>] = []
        let fault = await withCheckedContinuation { continuation in
            answer.wait(continuation)
            racing = [
                Task { answer.give(await adapter.deliver(plan)) },
                Task {
                    try? await Task.sleep(for: deadline)
                    answer.give(.retryable("adapter_timeout"))
                }
            ]
        }
        racing.forEach { $0.cancel() }
        return fault
    }

    /// Starts the loop, or restarts it when it sleeps until a later copy: a new one may be due now.
    private func wake() {
        if pump != nil, !sleeping { return }
        pump?.cancel()
        pumpID += 1
        let id = pumpID
        sleeping = false
        pump = Task { await self.run(id) }
    }

    private func run(_ id: Int) async {
        while !Task.isCancelled {
            while await sendNext() != nil {}
            guard let next = queue.nextDue() else { break }
            sleeping = true
            let wait = max(0, next.timeIntervalSince(clock()))
            try? await Task.sleep(for: .milliseconds(Int((wait * 1000).rounded(.up))))
            if pumpID == id { sleeping = false }
        }
        if pumpID == id { pump = nil; sleeping = false }
    }
}

/// The first answer wins: the adapter's or the deadline's.
private final class Answer: Sendable {
    private let state = Mutex<(continuation: CheckedContinuation<NotificationFault?, Never>?, answered: Bool)>((nil, false))

    func wait(_ continuation: CheckedContinuation<NotificationFault?, Never>) {
        state.withLock { $0.continuation = continuation }
    }

    /// Resumes the waiting send with `fault` unless it was answered already; true when this answer won.
    @discardableResult
    func give(_ fault: NotificationFault?) -> Bool {
        let continuation: CheckedContinuation<NotificationFault?, Never>? = state.withLock { state in
            guard !state.answered else { return nil }
            state.answered = true
            return state.continuation
        }
        continuation?.resume(returning: fault)
        return continuation != nil
    }
}
