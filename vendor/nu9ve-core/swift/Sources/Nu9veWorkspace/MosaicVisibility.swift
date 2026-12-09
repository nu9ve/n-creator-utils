import CoreGraphics
import Foundation

// nu9ve-workspace-v1 §3: panels that are not drawn, the least size of each panel, and folding when the window is too
// small. A hidden or folded panel stays in the tree with its share: it is skipped when drawing, so the paths of the
// dividers do not change and the panel comes back where it was, with its size.

extension MosaicNode {
    /// Whether anything under this node is drawn.
    public func isShown(hiding: Set<String>) -> Bool {
        panelIds.contains { !hiding.contains($0) }
    }

    /// The panels drawn, in reading order.
    public func shownPanelIds(hiding: Set<String>) -> [String] {
        panelIds.filter { !hiding.contains($0) }
    }

    /// The least length this node needs along one axis: a panel its own (`minimum`, width for a horizontal axis and
    /// height for a vertical one); a split along that axis the sum of its shown children and the gaps between them; a
    /// split across it, its largest shown child. Nothing shown needs 0.
    public func minimumLength(
        horizontal axis: Bool, gap: Double, hiding: Set<String> = [], minimum: (String) -> CGSize
    ) -> Double {
        switch self {
        case .panel(let id):
            guard !hiding.contains(id) else { return 0 }
            let size = minimum(id)
            return Double(axis ? size.width : size.height)
        case .split(let horizontal, _, let children):
            let shown = children.filter { $0.isShown(hiding: hiding) }
            let lengths = shown.map { $0.minimumLength(horizontal: axis, gap: gap, hiding: hiding, minimum: minimum) }
            guard horizontal == axis else { return lengths.max() ?? 0 }
            return lengths.reduce(0, +) + gap * Double(max(shown.count - 1, 0))
        }
    }

    /// The least size of the whole node, both axes.
    public func minimumSize(gap: Double, hiding: Set<String> = [], minimum: (String) -> CGSize) -> CGSize {
        CGSize(
            width: minimumLength(horizontal: true, gap: gap, hiding: hiding, minimum: minimum),
            height: minimumLength(horizontal: false, gap: gap, hiding: hiding, minimum: minimum))
    }

    /// A divider between two shown children that need not be neighbours in `fractions` (hidden ones may lie between):
    /// `first` grows by `delta` and `second` shrinks, neither under its least (`minimums`, shares of the split). The
    /// hidden ones in between keep their shares, so they come back with them.
    public static func resized(_ fractions: [Double], first: Int, second: Int, delta: Double, minimums: [Double])
        -> [Double]
    {
        guard fractions.indices.contains(first), fractions.indices.contains(second), first != second,
              minimums.count == fractions.count, delta.isFinite
        else { return fractions }
        let pair = fractions[first] + fractions[second]
        let low = max(0, minimums[first])
        let high = pair - max(0, minimums[second])
        guard low <= high else { return fractions }
        let grown = min(max(fractions[first] + delta, low), high)
        var out = fractions
        out[first] = grown
        out[second] = pair - grown
        return out
    }

    /// §3 «Plegar»: the panels to fold so the rest fits in `size`. Panels fold in `order` (the first one first), only
    /// while the tree does not fit, and the last panel shown never folds. Folding is not saved: the caller computes it
    /// again for each size. Returns the folded ids, without those already in `hiding`.
    public func folding(
        order: [String], size: CGSize, gap: Double, hiding: Set<String> = [], minimum: (String) -> CGSize
    ) -> Set<String> {
        var hidden = hiding
        var folded = Set<String>()
        func fits() -> Bool {
            let least = minimumSize(gap: gap, hiding: hidden, minimum: minimum)
            return least.width <= size.width + 1e-9 && least.height <= size.height + 1e-9
        }
        for id in order where contains(id) && !hidden.contains(id) {
            if fits() { break }
            guard shownPanelIds(hiding: hidden).count > 1 else { break }
            hidden.insert(id)
            folded.insert(id)
        }
        return folded
    }
}
