/// Whether «Reanudar» can work for a failed job (2026-12-07). Resuming repeats the job's own reviewed plan and digest
/// (`transfer::resume`), so a failure because the origin no longer matches that plan fails the same way every time:
/// those jobs are only dismissed, and the next plan is prepared from what is there now. Interruptions (a disk that
/// left, a pause, the app closed) keep «Reanudar».
public enum JobResume {
    /// Engine error codes of a plan that no longer matches its origin (transfer.rs, planner.rs).
    public static let repeating: Set<String> = ["source_changed", "source_replaced", "plan_changed"]

    public static func repeats(state: String, error: String) -> Bool {
        state == "failed" && repeating.contains(error)
    }
}
