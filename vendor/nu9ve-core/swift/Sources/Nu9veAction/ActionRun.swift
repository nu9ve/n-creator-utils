/// A run of several steps, each its own action (nu9ve-action-v1 §4.1): «Paso 2 de 6» and how far the whole run is.
///
/// The steps behind count whole and the one in hand by its own fraction; a position past the count makes the count
/// grow. A run of one step is not shown: its total is the step's.
public struct ActionRun: Sendable, Equatable {
    /// The step in hand, from 1.
    public var position: Int
    /// The steps the run declared; never less than `position` once read through `steps`.
    public var count: Int

    public init(position: Int, count: Int) {
        self.position = position
        self.count = count
    }

    /// The count shown: never less than the step in hand, nor than 1.
    public var steps: Int { max(count, position, 1) }

    /// Whether the run has a total of its own to show.
    public var isShown: Bool { steps > 1 }

    /// The whole run's fraction while the step in hand goes at `step` (nil without a total counts 0).
    public func fraction(step: Double?) -> Double {
        let done = Double(max(position - 1, 0)) + min(max(step ?? 0, 0), 1)
        return min(done / Double(steps), 1)
    }

    /// The percent on screen: truncated, as the bar (§4).
    public func percent(step: Double?) -> Int {
        Int(fraction(step: step) * 100)
    }
}
