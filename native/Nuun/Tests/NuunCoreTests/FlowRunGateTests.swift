import Testing
@testable import NuunCore

/// FlowRunGate (2026-12-06): what was checked runs whole, or Aplicar waits.
struct FlowRunGateTests {
    typealias S = FlowRunGate.StepState

    @Test func aStepWithoutPlanHoldsAplicarAndIsPreparedFirst() {
        let steps: [(id: String, state: S)] = [("conversations", .ready), ("card:/Volumes/NO NAME", .ready),
                                               ("closure:a", .needsPreparing), ("closure:b", .needsPreparing)]
        #expect(FlowRunGate.primary(steps) == .visit(id: "closure:a", remaining: 2))
        #expect(FlowRunGate.pending(steps) == ["closure:a", "closure:b"])
    }

    @Test func everythingReadyApplies() {
        let steps: [(id: String, state: S)] = [("a", .ready), ("b", .ready), ("job:1", .outside)]
        #expect(FlowRunGate.primary(steps) == .apply(2))
    }

    @Test func aBlockedStepDoesNotHoldTheOthers() {
        let steps: [(id: String, state: S)] = [("finals:x", .blocked), ("a", .ready)]
        #expect(FlowRunGate.primary(steps) == .apply(1))
    }

    @Test func readingWaitsBeforeApplying() {
        let steps: [(id: String, state: S)] = [("finals:y", .loading), ("a", .ready)]
        #expect(FlowRunGate.primary(steps) == .wait)
        // A step to prepare goes before waiting: the person can work while the rest is read.
        let mixed: [(id: String, state: S)] = [("finals:y", .loading), ("closure:a", .needsPreparing)]
        #expect(FlowRunGate.primary(mixed) == .visit(id: "closure:a", remaining: 1))
    }

    @Test func nothingToApply() {
        #expect(FlowRunGate.primary([]) == .nothing)
        #expect(FlowRunGate.primary([("finals:x", .blocked)]) == .nothing)
    }

    @Test func aPlanThatReleasesStopsForThePerson() {
        let steps: [(id: String, state: S)] = [("conversations", .ready), ("finals:e64", .toConfirm), ("closure:a", .ready)]
        #expect(FlowRunGate.primary(steps) == .visit(id: "finals:e64", remaining: 1))
        #expect(FlowRunGate.primary([("finals:e64", .ready), ("closure:a", .ready)]) == .apply(2))
    }

    @Test func theVisitGoesInTheRunsOrderAndComesBackForWhatIsLeft() {
        let steps: [(id: String, state: S)] = [("a", .needsPreparing), ("b", .ready), ("c", .toConfirm), ("d", .needsPreparing)]
        #expect(FlowRunGate.next(after: nil, steps) == "a")
        #expect(FlowRunGate.next(after: "a", steps) == "c")
        #expect(FlowRunGate.next(after: "c", steps) == "d")
        // From the last one, back to the first still waiting.
        #expect(FlowRunGate.next(after: "d", steps) == "a")
        // Only the current one left: it stays.
        #expect(FlowRunGate.next(after: "a", [("a", .needsPreparing), ("b", .ready)]) == "a")
        #expect(FlowRunGate.next(after: "a", [("a", .ready), ("b", .ready)]) == nil)
        #expect(FlowRunGate.position(of: "c", steps)! == (index: 3, count: 4))
    }

    @Test func everyRowHasAnOutcome() {
        // The Handycam of 2026-12-06: in the batch, applied, source kept.
        #expect(FlowRunGate.outcome(state: .ready, quick: false, quickOutcome: nil, inBatch: true,
                                    batchState: "source_retained", batchError: nil) == .applied(state: "source_retained"))
        #expect(FlowRunGate.outcome(state: .ready, quick: false, quickOutcome: nil, inBatch: true,
                                    batchState: nil, batchError: "no cabe") == .failed("no cabe"))
        // In the batch but the batch stopped before it.
        #expect(FlowRunGate.outcome(state: .ready, quick: false, quickOutcome: nil, inBatch: true,
                                    batchState: nil, batchError: nil) == .notApplied(.stopped))
        // Conversations: a quick step.
        #expect(FlowRunGate.outcome(state: .ready, quick: true, quickOutcome: "", inBatch: false,
                                    batchState: nil, batchError: nil) == .done)
        #expect(FlowRunGate.outcome(state: .ready, quick: true, quickOutcome: "sin disco", inBatch: false,
                                    batchState: nil, batchError: nil) == .failed("sin disco"))
        #expect(FlowRunGate.outcome(state: .ready, quick: true, quickOutcome: nil, inBatch: false,
                                    batchState: nil, batchError: nil) == .notApplied(.stopped))
        // Rows that never ran say why.
        #expect(FlowRunGate.outcome(state: .needsPreparing, quick: false, quickOutcome: nil, inBatch: false,
                                    batchState: nil, batchError: nil) == .notApplied(.notPrepared))
        #expect(FlowRunGate.outcome(state: .blocked, quick: false, quickOutcome: nil, inBatch: false,
                                    batchState: nil, batchError: nil) == .notApplied(.blocked))
        #expect(FlowRunGate.outcome(state: .outside, quick: false, quickOutcome: nil, inBatch: false,
                                    batchState: nil, batchError: nil) == .notApplied(.outside))
    }
}
