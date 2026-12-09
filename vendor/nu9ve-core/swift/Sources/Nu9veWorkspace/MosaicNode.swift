import CoreGraphics
import Foundation

// nu9ve-workspace-v1 §2–§3: the mosaic as a tree and its operations, all pure. Split, close, move, resize and
// normalize are values in, values out, so every rule is tested without a window. The views (Nu9veWorkspaceUI) and
// whoever saves the layout (an engine, UserDefaults) apply the same limits.

/// The mosaic: one panel, or a split of two or more children side by side (`horizontal`) or stacked, each with its
/// share of the split. On the wire (§2): `{"panel": "<id>"}` or `{"split": "h"|"v", "fractions": [...], "children": [...]}`.
public indirect enum MosaicNode: Codable, Hashable, Sendable {
    case panel(String)
    case split(horizontal: Bool, fractions: [Double], children: [MosaicNode])

    /// §3: at most 12 panels in a layout.
    public static let maxPanels = 12
    /// §3: splits nested at most 4 deep (a panel is not a level).
    public static let maxDepth = 4
    /// §3: no pane gets thinner than this share of its split when dragging or normalizing.
    public static let minFraction = 0.08

    // MARK: Codable

    private enum CodingKeys: String, CodingKey { case panel, split, fractions, children }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let id = try container.decodeIfPresent(String.self, forKey: .panel) {
            self = .panel(id)
        } else {
            let axis = try container.decode(String.self, forKey: .split)
            self = .split(
                horizontal: axis == "h", fractions: try container.decode([Double].self, forKey: .fractions),
                children: try container.decode([MosaicNode].self, forKey: .children))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .panel(let id): try container.encode(id, forKey: .panel)
        case .split(let horizontal, let fractions, let children):
            try container.encode(horizontal ? "h" : "v", forKey: .split)
            try container.encode(fractions, forKey: .fractions)
            try container.encode(children, forKey: .children)
        }
    }

    // MARK: Reading

    /// Every panel id under this node, left to right and top to bottom.
    public var panelIds: [String] {
        switch self {
        case .panel(let id): return [id]
        case .split(_, _, let children): return children.flatMap(\.panelIds)
        }
    }

    /// A stable identity for SwiftUI: the panel's id, or the axis and the first panel under a split.
    public var key: String {
        switch self {
        case .panel(let id): return id
        case .split(let horizontal, _, let children): return (horizontal ? "h:" : "v:") + (children.first?.key ?? "")
        }
    }

    /// Splits nested under this node (a panel is 0).
    public var depth: Int {
        switch self {
        case .panel: return 0
        case .split(_, _, let children): return 1 + (children.map(\.depth).max() ?? 0)
        }
    }

    public func contains(_ id: String) -> Bool { panelIds.contains(id) }

    /// The node at a path of child indexes ([] is this one).
    public func node(at path: [Int]) -> MosaicNode? {
        guard let first = path.first else { return self }
        guard case .split(_, _, let children) = self, children.indices.contains(first) else { return nil }
        return children[first].node(at: Array(path.dropFirst()))
    }

    /// The path of child indexes to a panel, or nil when it is not here.
    public func path(to id: String) -> [Int]? {
        switch self {
        case .panel(let own): return own == id ? [] : nil
        case .split(_, _, let children):
            for (index, child) in children.enumerated() {
                if let rest = child.path(to: id) { return [index] + rest }
            }
            return nil
        }
    }

    // MARK: Fractions

    /// Fractions that always fit their children: as many, finite, at least `minFraction` and adding up to 1.
    /// Wrong or missing ones become equal shares.
    public static func fitted(_ fractions: [Double], count: Int) -> [Double] {
        guard count > 0 else { return [] }
        let equal = Array(repeating: 1 / Double(count), count: count)
        guard fractions.count == count, fractions.allSatisfy({ $0.isFinite && $0 > 0 }) else { return equal }
        let minimum = min(minFraction, 1 / Double(count))
        let shares = fractions.map { max($0, minimum) }
        let total = shares.reduce(0, +)
        return shares.map { $0 / total }
    }

    // MARK: Changing the tree

    /// The tree in its canonical shape: no empty or single-child splits, nested splits of the same direction
    /// merged into their parent (their shares multiplied), and fitted fractions. Nil for nothing left.
    public func normalized() -> MosaicNode? {
        switch self {
        case .panel: return self
        case .split(let horizontal, let fractions, let children):
            let shares = Self.fitted(fractions, count: children.count)
            var kept: [(MosaicNode, Double)] = []
            for (child, share) in zip(children, shares) {
                guard let child = child.normalized() else { continue }
                if case .split(let inner, let innerFractions, let innerChildren) = child, inner == horizontal {
                    let innerShares = Self.fitted(innerFractions, count: innerChildren.count)
                    for (grandchild, innerShare) in zip(innerChildren, innerShares) {
                        kept.append((grandchild, share * innerShare))
                    }
                } else {
                    kept.append((child, share))
                }
            }
            if kept.isEmpty { return nil }
            if kept.count == 1 { return kept[0].0 }
            return .split(
                horizontal: horizontal, fractions: Self.fitted(kept.map(\.1), count: kept.count),
                children: kept.map(\.0))
        }
    }

    /// Without a panel; its share goes to its siblings. Nil when it was the last one.
    public func removing(_ id: String) -> MosaicNode? {
        switch self {
        case .panel(let own): return own == id ? nil : self
        case .split(let horizontal, let fractions, let children):
            let shares = Self.fitted(fractions, count: children.count)
            var kept: [(MosaicNode, Double)] = []
            for (child, share) in zip(children, shares) {
                if let child = child.removing(id) { kept.append((child, share)) }
            }
            if kept.isEmpty { return nil }
            return MosaicNode.split(horizontal: horizontal, fractions: kept.map(\.1), children: kept.map(\.0))
                .normalized()
        }
    }

    /// A new panel beside `target`, splitting the target's place in two. With `.center`, a target that is not here
    /// or a panel already in the tree, the tree stays as it is.
    public func inserting(_ new: String, beside target: String, edge: MosaicEdge) -> MosaicNode {
        guard edge != .center, contains(target), !contains(new) else { return self }
        let replaced = replacing(target) { leaf in
            .split(
                horizontal: edge.horizontal, fractions: [0.5, 0.5],
                children: edge.before ? [.panel(new), leaf] : [leaf, .panel(new)])
        }
        return replaced.normalized() ?? replaced
    }

    /// Whether a panel can still be split: room for one more panel, and the result within `maxDepth`.
    public func canSplit(_ target: String, edge: MosaicEdge) -> Bool {
        guard panelIds.count < Self.maxPanels else { return false }
        let probe = "\u{0}probe"
        return inserting(probe, beside: target, edge: edge).depth <= Self.maxDepth
    }

    /// Two panels trade places.
    public func swapping(_ a: String, _ b: String) -> MosaicNode {
        switch self {
        case .panel(let id):
            if id == a { return .panel(b) }
            if id == b { return .panel(a) }
            return self
        case .split(let horizontal, let fractions, let children):
            return .split(horizontal: horizontal, fractions: fractions, children: children.map { $0.swapping(a, b) })
        }
    }

    /// A panel taken from its place and put beside another (or in its place, with `.center`). A move that would go
    /// past `maxDepth` leaves the tree as it is.
    public func moving(_ id: String, to target: String, edge: MosaicEdge) -> MosaicNode {
        guard id != target, contains(id), contains(target) else { return self }
        if edge == .center { return swapping(id, target) }
        guard let without = removing(id) else { return self }
        let moved = without.inserting(id, beside: target, edge: edge)
        return moved.depth <= Self.maxDepth ? moved : self
    }

    /// New fractions for the split at `path` (fitted to its children).
    public func withFractions(_ fractions: [Double], at path: [Int]) -> MosaicNode {
        switch self {
        case .panel: return self
        case .split(let horizontal, let current, let children):
            guard let first = path.first else {
                return .split(
                    horizontal: horizontal, fractions: Self.fitted(fractions, count: children.count),
                    children: children)
            }
            guard children.indices.contains(first) else { return self }
            var next = children
            next[first] = children[first].withFractions(fractions, at: Array(path.dropFirst()))
            return .split(horizontal: horizontal, fractions: current, children: next)
        }
    }

    // MARK: Resizing

    /// A divider dragged: the pane before it grows by `delta` (a share of the split) and the one after it shrinks,
    /// neither below `minimum`. The others do not move.
    public static func resized(_ fractions: [Double], index: Int, delta: Double, minimum: Double) -> [Double] {
        guard fractions.indices.contains(index), fractions.indices.contains(index + 1), delta.isFinite else {
            return fractions
        }
        let pair = fractions[index] + fractions[index + 1]
        let least = min(minimum, pair / 2)
        let first = min(max(fractions[index] + delta, least), pair - least)
        var out = fractions
        out[index] = first
        out[index + 1] = pair - first
        return out
    }

    /// A divider dragged with each pane's own least share (`minimums`, shares of the split): the pane before it grows
    /// by `delta`, the one after shrinks, and neither goes under its least. When the two leasts do not fit in their
    /// pair, the pair keeps its shares.
    public static func resized(_ fractions: [Double], index: Int, delta: Double, minimums: [Double]) -> [Double] {
        guard fractions.indices.contains(index), fractions.indices.contains(index + 1),
              minimums.count == fractions.count, delta.isFinite
        else { return fractions }
        let pair = fractions[index] + fractions[index + 1]
        let low = max(0, minimums[index])
        let high = pair - max(0, minimums[index + 1])
        guard low <= high else { return fractions }
        let first = min(max(fractions[index] + delta, low), high)
        var out = fractions
        out[index] = first
        out[index + 1] = pair - first
        return out
    }

    /// The least length this node needs along one axis: a panel needs `pane`; a split along that axis the sum of its
    /// children and the gaps between them; a split across it, its largest child.
    public func minimumLength(horizontal axis: Bool, pane: Double, gap: Double) -> Double {
        switch self {
        case .panel: return pane
        case .split(let horizontal, _, let children):
            let lengths = children.map { $0.minimumLength(horizontal: axis, pane: pane, gap: gap) }
            guard horizontal == axis else { return lengths.max() ?? pane }
            return lengths.reduce(0, +) + gap * Double(max(children.count - 1, 0))
        }
    }

    /// Each child's length out of `available`: its share, but never under its least while the leasts fit; the room
    /// the small ones take comes from the others, by their shares. When not even the leasts fit, each gets a part of
    /// `available` in proportion to its least. Always adds up to `available` (or 0 for nothing).
    public static func lengths(_ shares: [Double], minimums: [Double], available: Double) -> [Double] {
        let count = shares.count
        guard count > 0, minimums.count == count, available > 0, available.isFinite else {
            return Array(repeating: 0, count: count)
        }
        let fitted = Self.fitted(shares, count: count)
        let least = minimums.map { $0.isFinite ? max(0, $0) : 0 }
        let needed = least.reduce(0, +)
        if needed >= available {
            guard needed > 0 else { return fitted.map { $0 * available } }
            return least.map { $0 / needed * available }
        }
        var fixed = Array(repeating: false, count: count)
        var out = fitted.map { $0 * available }
        // Lift the panes under their least and take the room from the rest by share, until stable. Since the leasts
        // fit, some pane always stays free, so `count + 1` rounds are enough.
        for _ in 0...count {
            let fixedRoom = zip(fixed, least).reduce(0.0) { $0 + ($1.0 ? $1.1 : 0) }
            let freeShare = zip(fixed, fitted).reduce(0.0) { $0 + ($1.0 ? 0 : $1.1) }
            for index in 0..<count {
                out[index] = fixed[index]
                    ? least[index]
                    : (freeShare > 0 ? fitted[index] / freeShare * (available - fixedRoom) : 0)
            }
            var changed = false
            for index in 0..<count where !fixed[index] && out[index] < least[index] - 1e-9 {
                fixed[index] = true
                changed = true
            }
            if !changed { break }
        }
        return out
    }

    private func replacing(_ id: String, with make: (MosaicNode) -> MosaicNode) -> MosaicNode {
        switch self {
        case .panel(let own): return own == id ? make(self) : self
        case .split(let horizontal, let fractions, let children):
            return .split(horizontal: horizontal, fractions: fractions, children: children.map { $0.replacing(id, with: make) })
        }
    }
}

/// Where a panel goes next to another: one of its four sides, or its place (swap).
public enum MosaicEdge: String, CaseIterable, Sendable {
    case leading, trailing, top, bottom, center

    /// Side by side (a horizontal split) or one over the other.
    public var horizontal: Bool { self == .leading || self == .trailing }
    /// The new panel goes first (left or above).
    public var before: Bool { self == .leading || self == .top }

    /// The side of a panel of `size` that a point falls on: the middle third is the panel itself (swap), the rest is
    /// the nearest side.
    public static func at(_ point: CGPoint, in size: CGSize) -> MosaicEdge {
        guard size.width > 0, size.height > 0 else { return .center }
        let x = Double(point.x / size.width)
        let y = Double(point.y / size.height)
        if (1.0 / 3.0...2.0 / 3.0).contains(x) && (1.0 / 3.0...2.0 / 3.0).contains(y) { return .center }
        let distances: [(MosaicEdge, Double)] = [(.leading, x), (.trailing, 1 - x), (.top, y), (.bottom, 1 - y)]
        return distances.min { $0.1 < $1.1 }?.0 ?? .center
    }

    /// The part of a panel of `size` a drop on this edge would take: a half, or the whole panel for `.center`.
    public func hintRect(in size: CGSize) -> CGRect {
        switch self {
        case .leading: return CGRect(x: 0, y: 0, width: size.width / 2, height: size.height)
        case .trailing: return CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height)
        case .top: return CGRect(x: 0, y: 0, width: size.width, height: size.height / 2)
        case .bottom: return CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)
        case .center: return CGRect(origin: .zero, size: size)
        }
    }
}
