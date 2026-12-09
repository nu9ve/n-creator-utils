import Testing
@testable import NuunCore

/// JobResume (2026-12-07): «Reanudar» on 03_subidos repeated the stale plan and failed again.
struct JobResumeTests {
    @Test func aFailureBecauseTheOriginChangedIsNotResumed() {
        for code in ["source_changed", "source_replaced", "plan_changed"] {
            #expect(JobResume.repeats(state: "failed", error: code))
        }
    }

    @Test func interruptionsKeepResume() {
        #expect(!JobResume.repeats(state: "failed", error: "volume_offline"))
        #expect(!JobResume.repeats(state: "failed", error: "cancelled"))
        #expect(!JobResume.repeats(state: "paused", error: "source_changed"))
    }

    /// R2 (2026-12-08): a job the engine reads `interrupted` (its process died) offers «Reanudar» like `paused`.
    @Test func anInterruptedJobResumesLikeAPausedOne() {
        for state in ["paused", "interrupted"] {
            #expect(JobResume.resumableStates.contains(state))
            #expect(JobResume.attentionStates.contains(state))
            #expect(!JobResume.repeats(state: state, error: "source_changed"))
        }
        #expect(!JobResume.resumableStates.contains("completed"))
    }
}
