import SwiftUI

/// Terminal: the CRT's horizontal scanlines over the whole window (nu9ve-theme-v1 §5). Only a drawing: static,
/// drawn once, with no animation, so it never moves while the app records and «Reducir movimiento» has nothing
/// to stop. It takes no clicks and VoiceOver does not reach it.
///
/// The app lays it over the window's content when the skin is Terminal:
/// `.overlay { if skin == .terminal { Scanlines().ignoresSafeArea() } }`. It also goes over a Terminal preview,
/// such as `SkinCard`.
public struct Scanlines: View {
    var spacing: CGFloat
    var thickness: CGFloat
    var color: Color

    /// A line `thickness` points tall every `spacing` points, from the top. By default 1 pt every 3 pt, black at 22 %.
    public init(spacing: CGFloat = 3, thickness: CGFloat = 1, color: Color = .black.opacity(0.22)) {
        self.spacing = spacing
        self.thickness = thickness
        self.color = color
    }

    /// The lines for a size: one rectangle as wide as `size`, every `spacing` points from 0 while it starts above the
    /// bottom; the last one is cut at the bottom. None if `spacing` or `thickness` is not positive.
    nonisolated public static func lines(in size: CGSize, spacing: CGFloat = 3, thickness: CGFloat = 1) -> [CGRect] {
        guard spacing > 0, thickness > 0, size.width > 0 else { return [] }
        var rects: [CGRect] = []
        var y: CGFloat = 0
        while y < size.height {
            rects.append(CGRect(x: 0, y: y, width: size.width, height: min(thickness, size.height - y)))
            y += spacing
        }
        return rects
    }

    public var body: some View {
        Canvas { context, size in
            var path = Path()
            path.addRects(Self.lines(in: size, spacing: spacing, thickness: thickness))
            context.fill(path, with: .color(color))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
