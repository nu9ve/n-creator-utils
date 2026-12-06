import Foundation

/// What a run of «Poner al día» may do now, and what each step ended as (decided by the user, 2026-12-06).
///
/// A step that was checked is meant to run: the run never applies part of what was checked and leaves the rest in
/// silence. What only copies and verifies is prepared on its own and applies without a stop. A step without a plan,
/// or whose plan releases space, retires an edit or sends something to the Trash, is visited one by one, in the
/// run's order («Paso 3 de 7»), with the main action (button, Return or green). Aplicar comes only when every checked
/// step is ready. A blocked step (finals without a published folder) cannot be planned from here and does not hold
/// the others; Resultado says it was not applied and why.
public enum FlowRunGate {
    /// A step of the run, as the gate sees it.
    public enum StepState: Equatable, Sendable {
        /// Its plan is in the batch and reviewed, or it is a quick step that can run now.
        case ready
        /// Its plan is being read or prepared (a music batch, finals planned on their own, the batch review).
        case loading
        /// Checked, without a plan: it has to be prepared before Aplicar.
        case needsPreparing
        /// Its plan is ready and releases, retires or trashes: the person goes on from its page before Aplicar.
        case toConfirm
        /// It cannot be planned from here; it is shown with how to fix it and does not hold the run.
        case blocked
        /// It is looked at on its own screen (a job in Activity) and never applies in the run.
        case outside
    }

    /// The main action of Revisar.
    public enum Primary: Equatable, Sendable {
        /// Open this step's page; `remaining` checked steps still need a visit (to prepare or to confirm).
        case visit(id: String, remaining: Int)
        /// Something is being read; nothing to press yet.
        case wait
        /// Every checked step is ready: apply these many.
        case apply(Int)
        /// Nothing in the run can apply.
        case nothing
    }

    /// The steps that still need a visit, in the run's order.
    public static func pending(_ steps: [(id: String, state: StepState)]) -> [String] {
        steps.filter { $0.state == .needsPreparing || $0.state == .toConfirm }.map(\.id)
    }

    public static func primary(_ steps: [(id: String, state: StepState)]) -> Primary {
        let pending = pending(steps)
        if let first = pending.first { return .visit(id: first, remaining: pending.count) }
        if steps.contains(where: { $0.state == .loading }) { return .wait }
        let ready = steps.filter { $0.state == .ready }.count
        return ready > 0 ? .apply(ready) : .nothing
    }

    /// The step to visit after `current`: the next one in the run's order that needs a visit, then from the start
    /// for one left behind (prepared elsewhere and still without a plan). Nil when none needs a visit.
    public static func next(after current: String?, _ steps: [(id: String, state: StepState)]) -> String? {
        let pending = Set(pending(steps))
        guard !pending.isEmpty else { return nil }
        let ids = steps.map(\.id)
        let start = current.flatMap { ids.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        return (ids[start...] + ids[..<start]).first { pending.contains($0) && $0 != current } ?? (pending.contains(current ?? "") ? current : nil)
    }

    /// «Paso 3 de 7»: the step's place among all the run's steps.
    public static func position(of id: String, _ steps: [(id: String, state: StepState)]) -> (index: Int, count: Int)? {
        steps.firstIndex { $0.id == id }.map { (index: $0 + 1, count: steps.count) }
    }

    /// How a step ended, for Resultado: every row says something.
    public enum Outcome: Equatable, Sendable {
        /// A quick step that ran well.
        case done
        /// A plan of the batch that ran, with the engine's job state (`completed`, `source_retained`…).
        case applied(state: String)
        case failed(String)
        case notApplied(Reason)
    }

    public enum Reason: Equatable, Sendable {
        /// It had no plan when Aplicar ran (only reachable from an older run; the gate does not allow it now).
        case notPrepared
        case blocked
        /// It was ready but did not run: the batch stopped before it, or «Detener».
        case stopped
        /// It is looked at on its own screen.
        case outside
    }

    /// - Parameters:
    ///   - quick: it is a quick step; `quickOutcome` is "" when it ran well, a message when it failed, nil if it did not run.
    ///   - inBatch: its plan went in the batch; `batchState`/`batchError` are its row of the batch result, if it has one.
    public static func outcome(state: StepState, quick: Bool, quickOutcome: String?,
                               inBatch: Bool, batchState: String?, batchError: String?) -> Outcome {
        if quick {
            guard let quickOutcome else { return .notApplied(state == .blocked ? .blocked : .stopped) }
            return quickOutcome.isEmpty ? .done : .failed(quickOutcome)
        }
        if inBatch {
            if let batchError { return .failed(batchError) }
            if let batchState, !batchState.isEmpty { return .applied(state: batchState) }
            return .notApplied(.stopped)
        }
        switch state {
        case .blocked: return .notApplied(.blocked)
        case .outside: return .notApplied(.outside)
        case .ready, .loading, .toConfirm: return .notApplied(.stopped)
        case .needsPreparing: return .notApplied(.notPrepared)
        }
    }
}
