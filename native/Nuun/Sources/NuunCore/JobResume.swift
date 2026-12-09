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

    /// States «Reanudar» offers, before the checks above. `interrupted` (R2, 2026-12-08) is a job the engine reads
    /// as left active by a process that died: nobody holds the writer lock, so it resumes like `paused`.
    public static let resumableStates: Set<String> = ["failed", "paused", "interrupted", "copying", "cleaning_source", "backup_verified"]
    /// States that ask for the person: the job stopped and waits for «Reanudar» or the camera.
    public static let attentionStates: Set<String> = ["failed", "paused", "interrupted", "camera_action_required"]
}
