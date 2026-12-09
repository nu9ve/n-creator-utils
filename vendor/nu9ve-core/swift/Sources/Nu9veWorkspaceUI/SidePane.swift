#if os(macOS)
import SwiftUI

// macos-app-v1 §2 and nu9ve-workspace-v1 §5: a side column that the person resizes and that remembers its width.
// The width is a preference of the app (`pane.width.<key>` in its defaults), never part of a document.

/// A side column with a grip that resizes it; the width is remembered under `key`.
public struct SidePane<Content: View>: View {
    let edge: HorizontalEdge
    let range: ClosedRange<Double>
    @AppStorage private var width: Double
    @State private var live: Double?
    @State private var start: Double?
    private var resolved = ResolvedMosaicStyle()
    private let content: Content

    /// - Parameters:
    ///   - edge: the window's side the column is on; the grip goes on its inner side.
    ///   - key: the app's name for this column, saved as `pane.width.<key>`.
    ///   - width: the width before the person changes it, kept within `range`.
    ///   - store: the defaults to keep it in (a QA suite, macos-app-v1 §10); nil is the app's standard ones.
    public init(edge: HorizontalEdge, key: String, width: Double, range: ClosedRange<Double>,
                store: UserDefaults? = nil, @ViewBuilder content: () -> Content) {
        self.edge = edge
        self.range = range
        _width = AppStorage(wrappedValue: width, "pane.width.\(key)", store: store)
        self.content = content()
    }

    public var body: some View {
        let shown = min(max(live ?? width, range.lowerBound), range.upperBound)
        HStack(spacing: 0) {
            if edge == .trailing { grip }
            content.frame(width: shown).frame(maxHeight: .infinity)
            if edge == .leading { grip }
        }
    }

    private var grip: some View {
        let style = resolved.wrappedValue
        return ZStack {
            Color.clear.frame(width: 5).contentShape(Rectangle())
            Rectangle().fill(style.line).frame(width: style.lineWidth)
        }
        .pointerStyle(.columnResize)
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let base = start ?? width
                    if start == nil { start = base }
                    let delta = Double(value.translation.width)
                    live = min(max(edge == .leading ? base + delta : base - delta, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in
                    if let live { width = live }
                    live = nil
                    start = nil
                }
        )
        .help(Text("Arrastra para cambiar el ancho"))
        .accessibilityElement()
        .accessibilityLabel(Text("Ancho de la columna"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 20.0 : (direction == .decrement ? -20.0 : 0)
            width = min(max(width + step, range.lowerBound), range.upperBound)
        }
    }
}
#endif
