import SwiftUI

/// A rectangle with two opposite corners cut at 45°: the top left and the bottom right. The surfaces and controls of
/// a neon skin use it instead of rounded corners (nu9ve-theme-v1 §5). Only a shape: it fills, strokes, clips and
/// insets like `RoundedRectangle`.
public struct ChamferedRectangle: InsettableShape {
    /// How far each cut runs along both edges, in points.
    public var cut: CGFloat
    var inset: CGFloat = 0

    public init(cut: CGFloat = 10) {
        self.cut = cut
    }

    /// The six corners of the outline in `rect`, clockwise from the end of the top left cut. A cut longer than half
    /// the shorter side is clamped there, so the outline never crosses itself; a negative one draws a rectangle.
    nonisolated public static func points(in rect: CGRect, cut: CGFloat) -> [CGPoint] {
        let c = min(max(0, cut), min(rect.width, rect.height) / 2)
        return [
            CGPoint(x: rect.minX + c, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY - c),
            CGPoint(x: rect.maxX - c, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.minY + c)
        ]
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 0, r.height > 0 else { return Path() }
        var path = Path()
        path.addLines(Self.points(in: r, cut: cut))
        path.closeSubpath()
        return path
    }

    public func inset(by amount: CGFloat) -> ChamferedRectangle {
        var copy = self
        copy.inset += amount
        return copy
    }
}
