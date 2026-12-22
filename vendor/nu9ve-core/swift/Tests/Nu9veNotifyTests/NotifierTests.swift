import Foundation
import Synchronization
import Testing
@testable import Nu9veNotify

/// A system that shows what it gets, after `stall`.
private final class FakeAdapter: NotificationAdapter {
    let state: Mutex<(permission: NotificationPermission, shown: [NotificationPlan])>
    let stall: Duration
    /// Identifiers the system answers with a retryable fault.
    let failing: Set<String>

    init(_ permission: NotificationPermission, stall: Duration = .zero, failing: Set<String> = []) {
        state = Mutex((permission, []))
        self.stall = stall
        self.failing = failing
    }
    var shown: [NotificationPlan] { state.withLock { $0.shown } }
    func permission() async -> NotificationPermission { state.withLock { $0.permission } }
    func request() async -> NotificationPermission {
        state.withLock { $0.permission = .granted; return .granted }
    }
    func deliver(_ plan: NotificationPlan) async -> NotificationFault? {
        // Not cancellable on purpose: a stuck system call does not stop when asked.
        let stall = stall
        if stall > .zero { await Task { try? await Task.sleep(for: stall) }.value }
        if failing.contains(plan.id) { return .retryable("busy") }
        state.withLock { $0.shown.append(plan) }
        return nil
    }
}

private let open = NotificationGate(enabled: true, wanted: true, frontmost: false)
private func plan(_ id: String) -> NotificationPlan { NotificationPlan(id: id, title: "t", body: "b", sound: true) }

/// Polls until `done` or about two seconds pass.
private func eventually(_ done: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
        if await done() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@Test func anOfferedCopyGoesOutOnItsOwn() async {
    let fake = FakeAdapter(.granted)
    let notifier = Notifier(adapter: fake)
    #expect(await notifier.offer(plan("app.a"), kind: "job_done", gate: open) == .queued)
    #expect(await eventually { await notifier.queue.deliveries.first?.status == .sent })
    #expect(fake.shown.map(\.id) == ["app.a"])
    #expect(await notifier.queue.deliveries.first?.kind == "job_done")
}

@Test func whatThePersonSeesIsNotQueued() async {
    let fake = FakeAdapter(.granted)
    let notifier = Notifier(adapter: fake)
    #expect(await notifier.offer(plan("app.a"), gate: NotificationGate(enabled: true, wanted: true, frontmost: true)) == .frontmost)
    #expect(await notifier.queue.deliveries.isEmpty)
    #expect(fake.shown.isEmpty)
}

@Test func aRefusedPermissionWithholdsAndSaysWhy() async {
    let fake = FakeAdapter(.denied)
    let notifier = Notifier(adapter: fake)
    await notifier.enqueue(plan("app.a"))
    #expect(await eventually { await notifier.queue.deliveries.first?.status == .withheld })
    #expect(await notifier.queue.deliveries.first?.reason == "notifications_disabled")
    #expect(fake.shown.isEmpty)
}

@Test func anUnaskedPermissionIsAskedOnce() async {
    let fake = FakeAdapter(.notDetermined)
    let notifier = Notifier(adapter: fake)
    #expect(await notifier.request() == .granted)
    #expect(await notifier.request() == .granted)
}

@Test func anInvalidPlanFailsForGood() async {
    let notifier = Notifier(adapter: FakeAdapter(.granted))
    await notifier.enqueue(plan("bad\u{7}id"))
    #expect(await eventually { await notifier.queue.deliveries.first?.status == .failed })
    #expect(await notifier.queue.deliveries.first?.reason == "invalid_plan")
}

@Test func aStalledAdapterDoesNotBlockTheQueue() async {
    let fake = FakeAdapter(.granted, stall: .seconds(1))
    let fault = await Notifier.deliver(plan("app.a"), with: fake, within: .milliseconds(50))
    #expect(fault == .retryable("adapter_timeout"))
    #expect(fake.shown.isEmpty, "the deadline answered before the adapter")
    #expect(await eventually { fake.shown.count == 1 }, "the late answer arrives and is ignored")
}

@Test func aTimedOutSendWaitsForItsRetry() async {
    let fake = FakeAdapter(.granted, stall: .seconds(2))
    let notifier = Notifier(adapter: fake, deadline: .milliseconds(20))
    await notifier.enqueue(plan("app.a"))
    #expect(await eventually { await notifier.queue.deliveries.first?.reason == "adapter_timeout" })
    #expect(await notifier.queue.deliveries.first?.status == .queued)
    #expect(await notifier.queue.deliveries.first?.attempts == 1)
}

@Test func aSleepingLoopWakesForANewCopy() async {
    let fake = FakeAdapter(.granted, failing: ["app.a"])
    let notifier = Notifier(adapter: fake, limits: NotificationLimits(retries: [3600]))
    // A copy that waits an hour for its retry leaves the loop asleep.
    await notifier.enqueue(plan("app.a"))
    #expect(await eventually { await notifier.queue.deliveries.first?.reason == "busy" })
    await notifier.enqueue(plan("app.b"))
    // The adapter shows a copy just before the queue writes it down as sent.
    #expect(await eventually { await notifier.queue.deliveries.map(\.status) == [.queued, .sent] })
    #expect(fake.shown.map(\.id) == ["app.b"])
}

@Test func turningTheChannelOffWithholdsWhatWaits() async {
    let notifier = Notifier(adapter: FakeAdapter(.granted, failing: ["app.a"]))
    await notifier.enqueue(plan("app.a"))
    #expect(await eventually { await notifier.queue.deliveries.first?.reason == "busy" })
    await notifier.withholdWaiting(reason: "channel_off")
    #expect(await notifier.queue.deliveries.first?.status == .withheld)
    #expect(await notifier.queue.deliveries.first?.reason == "channel_off")
}

#if canImport(UserNotifications)
@Test func withoutABundleTheAdapterIsUnavailable() async {
    #expect(!UserNotificationAdapter.bundled)
    let adapter = UserNotificationAdapter.install { _ in }
    #expect(await adapter.permission() == .unavailable)
    #expect(await adapter.deliver(plan("app.a")) == .permanent("unavailable"))
}
#endif
