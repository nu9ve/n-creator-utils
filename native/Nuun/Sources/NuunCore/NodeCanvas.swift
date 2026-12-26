import CoreGraphics

// The geometry of a canvas of nodes, with nothing of nüün in it: it is born here and goes up to the core when another
// app uses it (docs/features/flow-editor.md §6). Places are the center of each node, in the canvas's own points.

/// What part of the canvas shows, and how large.
public struct NodeViewport: Equatable, Sendable {
    public static let range: ClosedRange<CGFloat> = 0.35...2
    public var scale: CGFloat
    /// Where the canvas's origin falls in the view.
    public var offset: CGPoint
    public init(scale: CGFloat = 1, offset: CGPoint = .zero) { self.scale = scale; self.offset = offset }

    public func inView(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * scale + offset.x, y: point.y * scale + offset.y) }
    public func inCanvas(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - offset.x) / scale, y: (point.y - offset.y) / scale) }
    public func panned(_ delta: CGSize) -> NodeViewport {
        NodeViewport(scale: scale, offset: CGPoint(x: offset.x + delta.width, y: offset.y + delta.height))
    }
    /// The point of the view under the fingers stays where it is.
    public func zoomed(to wanted: CGFloat, at anchor: CGPoint) -> NodeViewport {
        let next = min(max(wanted, Self.range.lowerBound), Self.range.upperBound)
        let fixed = inCanvas(anchor)
        return NodeViewport(scale: next, offset: CGPoint(x: anchor.x - fixed.x * next, y: anchor.y - fixed.y * next))
    }
    /// Everything in view, never larger than its own size.
    public static func fitting(_ bounds: CGRect, in size: CGSize, margin: CGFloat = 24) -> NodeViewport {
        guard bounds.width > 0, bounds.height > 0, size.width > 0, size.height > 0 else { return NodeViewport() }
        let room = CGSize(width: max(1, size.width - margin * 2), height: max(1, size.height - margin * 2))
        let scale = min(max(min(room.width / bounds.width, room.height / bounds.height), range.lowerBound), 1)
        return NodeViewport(scale: scale, offset: CGPoint(x: size.width / 2 - bounds.midX * scale, y: size.height / 2 - bounds.midY * scale))
    }
}

public struct NodeGuide: Equatable, Sendable {
    public let vertical: Bool
    public let at: CGFloat
    public init(vertical: Bool, at: CGFloat) { self.vertical = vertical; self.at = at }
}

/// A connection, by the ids of its two nodes.
public struct NodeLink: Hashable, Sendable {
    public let from: String, to: String
    public init(_ from: String, _ to: String) { self.from = from; self.to = to }
}

/// The curve a connection is drawn with, from the right of a node to the left of another.
public struct NodeCurve: Equatable, Sendable {
    public let start: CGPoint, end: CGPoint
    public let reach: CGFloat
    public init(from start: CGPoint, to end: CGPoint, scale: CGFloat = 1) {
        self.start = start; self.end = end
        reach = max(18 * scale, abs(end.x - start.x) * 0.5)
    }
    public func point(at t: CGFloat) -> CGPoint {
        let a = CGPoint(x: start.x + reach, y: start.y), b = CGPoint(x: end.x - reach, y: end.y), u = 1 - t
        func mix(_ p: CGFloat, _ q: CGFloat, _ r: CGFloat, _ s: CGFloat) -> CGFloat {
            u * u * u * p + 3 * u * u * t * q + 3 * u * t * t * r + t * t * t * s
        }
        return CGPoint(x: mix(start.x, a.x, b.x, end.x), y: mix(start.y, a.y, b.y, end.y))
    }
    public func distance(to point: CGPoint) -> CGFloat {
        (0...24).map { step in
            let on = self.point(at: CGFloat(step) / 24)
            return hypot(on.x - point.x, on.y - point.y)
        }.min() ?? .infinity
    }
}

public enum NodeDirection: Sendable { case left, right, up, down }

public enum NodeLayout {
    /// Which column each node goes in: after the last of those it comes from. What goes around ends together at the end.
    public static func stages(_ nodes: [String], _ links: [NodeLink]) -> [[String]] {
        var left = nodes, columns: [[String]] = []
        while !left.isEmpty {
            let waiting = Set(left)
            let now = left.filter { node in !links.contains { $0.to == node && waiting.contains($0.from) } }
            guard !now.isEmpty else { columns.append(left); break }
            columns.append(now)
            left.removeAll { now.contains($0) }
        }
        return columns
    }
    /// A new node at a point. If it falls on another, what is there and to its right moves aside, so nothing is covered.
    public static func inserting(_ id: String, at point: CGPoint, in places: [String: CGPoint], node: CGSize, gap: CGSize) -> [String: CGPoint] {
        var next = places
        let covered = places.values.contains { abs($0.x - point.x) < node.width + gap.width / 2 && abs($0.y - point.y) < node.height + gap.height / 2 }
        if covered {
            let step = node.width + gap.width
            let first = places.values.map(\.x).filter { $0 > point.x - node.width / 2 }.min() ?? point.x
            // As far as it takes for the nearest one to clear the new node.
            let push = max(0, point.x + step - first)
            for (other, place) in places where place.x > point.x - node.width / 2 { next[other] = CGPoint(x: place.x + push, y: place.y) }
        }
        next[id] = point
        return next
    }
    /// Columns from left to right, each one centered: what «Ordenar» does.
    public static func columns(_ stages: [[String]], node: CGSize, gap: CGSize) -> [String: CGPoint] {
        var places: [String: CGPoint] = [:]
        for (column, stage) in stages.enumerated() {
            for (row, id) in stage.enumerated() {
                places[id] = CGPoint(x: CGFloat(column) * (node.width + gap.width),
                                     y: (CGFloat(row) - CGFloat(stage.count - 1) / 2) * (node.height + gap.height))
            }
        }
        return places
    }
    public static func bounds(_ places: some Sequence<CGPoint>, node: CGSize) -> CGRect {
        places.reduce(CGRect.null) { box, center in
            box.union(CGRect(x: center.x - node.width / 2, y: center.y - node.height / 2, width: node.width, height: node.height))
        }
    }
    /// A node being moved sticks to the line of another one when it passes near, and says which lines to draw.
    public static func snapped(_ point: CGPoint, to others: some Collection<CGPoint>, within reach: CGFloat) -> (point: CGPoint, guides: [NodeGuide]) {
        var result = point, guides: [NodeGuide] = []
        if let x = others.map(\.x).min(by: { abs($0 - point.x) < abs($1 - point.x) }), abs(x - point.x) <= reach {
            result.x = x; guides.append(NodeGuide(vertical: true, at: x))
        }
        if let y = others.map(\.y).min(by: { abs($0 - point.y) < abs($1 - point.y) }), abs(y - point.y) <= reach {
            result.y = y; guides.append(NodeGuide(vertical: false, at: y))
        }
        return (result, guides)
    }
    /// The node an arrow key goes to: the nearest that way, and what is off to the side counts double.
    public static func neighbor(of id: String, _ direction: NodeDirection, in places: [String: CGPoint]) -> String? {
        guard let from = places[id] else { return nil }
        func cost(_ to: CGPoint) -> CGFloat? {
            let dx = to.x - from.x, dy = to.y - from.y
            let (ahead, aside): (CGFloat, CGFloat) = switch direction {
            case .left: (-dx, dy)
            case .right: (dx, dy)
            case .up: (-dy, dx)
            case .down: (dy, dx)
            }
            return ahead > 1 ? ahead + abs(aside) * 2 : nil
        }
        return places.filter { $0.key != id }.compactMap { key, place in cost(place).map { (key, $0) } }
            .min { ($0.1, $0.0) < ($1.1, $1.0) }?.0
    }
}
