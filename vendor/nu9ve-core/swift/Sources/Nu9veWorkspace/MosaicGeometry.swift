import CoreGraphics
import Foundation

// nu9ve-workspace-v1 §6: where each panel lands in a rectangle, and which panel the keyboard goes to from the
// focused one. The views draw with the same `lengths`, so what the keyboard thinks is to the right is what the
// person sees to the right.

/// Moving the focus between panels.
public enum MosaicDirection: String, CaseIterable, Sendable {
    case left, right, up, down
}

extension MosaicNode {
    /// Each panel's rectangle when the tree fills `bounds`, with `gap` between siblings and every pane at least its
    /// least (`minimum`, or `minimumPane` on both axes) while they fit: the same rule as the views,
    /// `lengths(_:minimums:available:)`. Panels in `hiding` get no rectangle; the shown ones share their split's room
    /// by their own shares.
    public func frames(
        in bounds: CGRect, gap: Double = 0, minimumPane: Double = 0, hiding: Set<String> = [],
        minimum: ((String) -> CGSize)? = nil
    ) -> [String: CGRect] {
        var out: [String: CGRect] = [:]
        let least = minimum ?? { _ in CGSize(width: minimumPane, height: minimumPane) }
        guard isShown(hiding: hiding) else { return out }
        layOut(in: bounds, gap: gap, hiding: hiding, minimum: least, into: &out)
        return out
    }

    private func layOut(
        in bounds: CGRect, gap: Double, hiding: Set<String>, minimum: (String) -> CGSize,
        into out: inout [String: CGRect]
    ) {
        switch self {
        case .panel(let id):
            out[id] = bounds
        case .split(let horizontal, let fractions, let children):
            let shares = Self.fitted(fractions, count: children.count)
            let shown = zip(children, shares).filter { $0.0.isShown(hiding: hiding) }
            let total = Double(horizontal ? bounds.width : bounds.height)
            let available = max(0, total - gap * Double(max(shown.count - 1, 0)))
            let minimums = shown.map {
                $0.0.minimumLength(horizontal: horizontal, gap: gap, hiding: hiding, minimum: minimum)
            }
            let lengths = Self.lengths(shown.map(\.1), minimums: minimums, available: available)
            var offset = Double(horizontal ? bounds.minX : bounds.minY)
            for ((child, _), length) in zip(shown, lengths) {
                let rect = horizontal
                    ? CGRect(x: offset, y: Double(bounds.minY), width: length, height: Double(bounds.height))
                    : CGRect(x: Double(bounds.minX), y: offset, width: Double(bounds.width), height: length)
                child.layOut(in: rect, gap: gap, hiding: hiding, minimum: minimum, into: &out)
                offset += length + gap
            }
        }
    }

    /// The panel after (or before) `id` in reading order, wrapping around and skipping those in `hiding`. Nil with
    /// fewer than two panels shown.
    public func panel(after id: String?, backwards: Bool = false, hiding: Set<String> = []) -> String? {
        let order = panelIds.filter { !hiding.contains($0) || $0 == id }
        guard order.contains(where: { !hiding.contains($0) }) else { return nil }
        if let id, hiding.contains(id), let index = order.firstIndex(of: id) {
            // From a hidden panel: the next shown one, as if the hidden one were still there.
            let rest = backwards ? Array(order[..<index].reversed() + order[(index + 1)...].reversed())
                : Array(order[(index + 1)...] + order[..<index])
            return rest.first
        }
        guard order.count > 1 else { return order.first == id ? nil : order.first }
        guard let id, let index = order.firstIndex(of: id) else { return backwards ? order.last : order.first }
        let next = backwards ? (index - 1 + order.count) % order.count : (index + 1) % order.count
        return order[next]
    }

    /// The panel the keyboard goes to from `id` in `direction`: among the panels wholly on that side, the nearest one
    /// that shares the most of `id`'s span across the direction, then the one whose middle is closest. Nil at the
    /// mosaic's edge. Computed on the unit square, so it does not depend on the window's size. Panels in `hiding` are
    /// left out, as if they were not there.
    public func neighbor(of id: String, _ direction: MosaicDirection, hiding: Set<String> = []) -> String? {
        let rects = frames(in: CGRect(x: 0, y: 0, width: 1, height: 1), hiding: hiding.subtracting([id]))
        guard let from = rects[id] else { return nil }
        let epsilon = 1e-9
        var best: (id: String, distance: Double, overlap: Double, offset: Double)?
        for (other, rect) in rects where other != id {
            let distance: Double
            let overlap: Double
            let offset: Double
            switch direction {
            case .left, .right:
                guard direction == .left ? rect.maxX <= from.minX + epsilon : rect.minX >= from.maxX - epsilon else {
                    continue
                }
                distance = direction == .left ? Double(from.minX - rect.maxX) : Double(rect.minX - from.maxX)
                overlap = Double(min(from.maxY, rect.maxY) - max(from.minY, rect.minY))
                offset = abs(Double(rect.midY - from.midY))
            case .up, .down:
                guard direction == .up ? rect.maxY <= from.minY + epsilon : rect.minY >= from.maxY - epsilon else {
                    continue
                }
                distance = direction == .up ? Double(from.minY - rect.maxY) : Double(rect.minY - from.maxY)
                overlap = Double(min(from.maxX, rect.maxX) - max(from.minX, rect.minX))
                offset = abs(Double(rect.midX - from.midX))
            }
            guard overlap > epsilon else { continue }
            let candidate = (id: other, distance: distance, overlap: overlap, offset: offset)
            if let current = best {
                if distance < current.distance - epsilon
                    || (abs(distance - current.distance) <= epsilon
                        && (overlap > current.overlap + epsilon
                            || (abs(overlap - current.overlap) <= epsilon
                                && (offset < current.offset - epsilon
                                    || (abs(offset - current.offset) <= epsilon && other < current.id)))))
                {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best?.id
    }
}
