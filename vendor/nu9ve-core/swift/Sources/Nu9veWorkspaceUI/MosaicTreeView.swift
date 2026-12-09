#if os(macOS)
import Nu9veWorkspace
import SwiftUI

// nu9ve-workspace-v1 §3 and §6: the tree drawn. Splits with draggable dividers; each panel is what the app's
// closure gives for its id. A divider being dragged keeps its fractions in its own state and hands them over when it
// is released, so a drag redraws that split alone, not the tree. Each panel keeps its id as its identity, so moving
// or resizing never rebuilds its content. Hidden and folded panels (§3) are not drawn and their splits lay out the
// rest, but they stay in the tree with their shares, so the dividers keep their paths and the panels come back where
// they were.

/// A whole tree: splits, dividers, and the app's view for each panel.
public struct MosaicTreeView<Panel: View>: View {
    let root: MosaicNode
    let metrics: MosaicMetrics
    let hidden: Set<String>
    let minimum: ((String) -> CGSize)?
    let foldOrder: [String]
    let onFold: (@MainActor (Set<String>) -> Void)?
    let setFractions: @MainActor ([Double], [Int]) -> Void
    let panel: (String) -> Panel

    /// - Parameters:
    ///   - hidden: panels not drawn (§3 «Ocultos»); the last one shown is drawn anyway.
    ///   - minimum: each panel's least size (§3); nil, `metrics.minimumPane` on both axes.
    ///   - foldOrder: the panels that fold when the mosaic does not fit, the first one first (§3 «Plegar»); empty,
    ///     none folds.
    ///   - onFold: the panels folded now, each time that changes.
    ///   - setFractions: a split's new fractions and its path, when a divider is released, double-clicked (equal
    ///     shares) or adjusted from the keyboard.
    ///   - panel: the view of a panel by its id, its header included.
    public init(_ root: MosaicNode, metrics: MosaicMetrics = MosaicMetrics(), hidden: Set<String> = [],
                minimum: ((String) -> CGSize)? = nil, foldOrder: [String] = [],
                onFold: (@MainActor (Set<String>) -> Void)? = nil,
                setFractions: @escaping @MainActor ([Double], [Int]) -> Void,
                @ViewBuilder panel: @escaping (String) -> Panel) {
        self.root = root
        self.metrics = metrics
        self.hidden = root.isShown(hiding: hidden) ? hidden : []
        self.minimum = minimum
        self.foldOrder = foldOrder
        self.onFold = onFold
        self.setFractions = setFractions
        self.panel = panel
    }

    public var body: some View {
        if foldOrder.isEmpty {
            MosaicNodeView(node: root, path: [], hiding: hidden, tree: self)
        } else {
            GeometryReader { geo in
                let folded = root.folding(
                    order: foldOrder, size: geo.size, gap: Double(metrics.gap), hiding: hidden, minimum: least)
                MosaicNodeView(node: root, path: [], hiding: hidden.union(folded), tree: self)
                    .onChange(of: folded, initial: true) { _, now in onFold?(now) }
            }
        }
    }

    /// A panel's least size.
    func least(_ id: String) -> CGSize {
        minimum?(id) ?? CGSize(width: metrics.minimumPane, height: metrics.minimumPane)
    }
}

/// The measures of a mosaic.
public struct MosaicMetrics: Equatable, Sendable {
    /// The room between two panes, the divider's grip.
    public var gap: CGFloat
    /// No pane under this many points (dragging, or a window made small) while they fit (§3).
    public var minimumPane: CGFloat

    public init(gap: CGFloat = 6, minimumPane: CGFloat = 120) {
        self.gap = gap
        self.minimumPane = minimumPane
    }
}

struct MosaicNodeView<Panel: View>: View {
    let node: MosaicNode
    let path: [Int]
    let hiding: Set<String>
    let tree: MosaicTreeView<Panel>

    var body: some View {
        switch node {
        case .panel(let id):
            tree.panel(id)
        case .split(let horizontal, let fractions, let children):
            MosaicSplitView(
                horizontal: horizontal, fractions: fractions, children: children, path: path, hiding: hiding,
                tree: tree)
        }
    }
}

/// Children side by side (or stacked) with a divider between each two shown. Each shown child gets its share of
/// the shown ones but never less than it needs, and each is clipped to its rectangle; a hidden child is not drawn and
/// keeps its share.
struct MosaicSplitView<Panel: View>: View {
    let horizontal: Bool
    let fractions: [Double]
    let children: [MosaicNode]
    let path: [Int]
    let hiding: Set<String>
    let tree: MosaicTreeView<Panel>
    /// Fractions while a divider is dragged; nil otherwise.
    @State private var live: [Double]?
    @State private var start: [Double]?

    var body: some View {
        let gap = tree.metrics.gap
        let shown = children.indices.filter { children[$0].isShown(hiding: hiding) }
        GeometryReader { geo in
            let total = horizontal ? geo.size.width : geo.size.height
            let available = max(1, total - gap * CGFloat(max(shown.count - 1, 0)))
            let shares = MosaicNode.fitted(live ?? fractions, count: children.count)
            let minimums = shown.map {
                children[$0].minimumLength(horizontal: horizontal, gap: Double(gap), hiding: hiding, minimum: tree.least)
            }
            let lengths = MosaicNode.lengths(shown.map { shares[$0] }, minimums: minimums, available: Double(available))
            let room = Room(
                available: Double(available), shownShare: shown.map { shares[$0] }.reduce(0, +), shown: shown,
                lengths: lengths, minimums: minimums)
            let stack = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            stack {
                let items = shown.enumerated().map { (place: $0.offset, index: $0.element, key: children[$0.element].key) }
                ForEach(items, id: \.key) { item in
                    let place = item.place
                    let index = item.index
                    let length = CGFloat(lengths.indices.contains(place) ? lengths[place] : 0)
                    MosaicNodeView(node: children[index], path: path + [index], hiding: hiding, tree: tree)
                        .frame(width: horizontal ? length : geo.size.width, height: horizontal ? geo.size.height : length)
                        .clipped()
                        .contentShape(Rectangle())
                    if place < shown.count - 1 {
                        MosaicDivider(horizontal: horizontal)
                            .frame(width: horizontal ? gap : geo.size.width, height: horizontal ? geo.size.height : gap)
                            .gesture(drag(place, room: room))
                            .simultaneousGesture(TapGesture(count: 2).onEnded {
                                // Double click: equal shares for the shown children; the hidden keep theirs.
                                var next = MosaicNode.fitted(fractions, count: children.count)
                                let each = room.shownShare / Double(shown.count)
                                for index in shown { next[index] = each }
                                tree.setFractions(next, path)
                            })
                            .accessibilityAdjustableAction { direction in
                                // §6: VoiceOver and Full Keyboard Access move a divider by 5 % of its split.
                                let step = direction == .increment ? 0.05 : (direction == .decrement ? -0.05 : 0)
                                tree.setFractions(room.resized(room.onScreen(fractions), place, by: step), path)
                            }
                    }
                }
            }
        }
    }

    /// What a divider needs to move: the room of the split, the share the shown children take of it, and the shown
    /// children's indexes, lengths and leasts.
    struct Room {
        let available: Double
        let shownShare: Double
        let shown: [Int]
        let lengths: [Double]
        let minimums: [Double]

        /// The fractions with the shown children's shares as they are on screen (after the leasts); the hidden ones
        /// keep theirs.
        func onScreen(_ fractions: [Double]) -> [Double] {
            var out = MosaicNode.fitted(fractions, count: fractions.count)
            guard available > 0 else { return out }
            for (place, index) in shown.enumerated() where out.indices.contains(index) {
                out[index] = lengths[place] / available * shownShare
            }
            return out
        }

        /// The divider after the shown child at `place` moved by `delta`, a part of the shown room.
        func resized(_ base: [Double], _ place: Int, by delta: Double) -> [Double] {
            guard available > 0, shown.indices.contains(place + 1) else { return base }
            var least = Array(repeating: 0.0, count: base.count)
            for (at, index) in shown.enumerated() where least.indices.contains(index) {
                least[index] = minimums[at] / available * shownShare
            }
            return MosaicNode.resized(
                base, first: shown[place], second: shown[place + 1], delta: delta * shownShare, minimums: least)
        }
    }

    /// Dragging a divider: from what is on screen, each pane kept at its least; the result goes out when it is
    /// released.
    private func drag(_ place: Int, room: Room) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let base = start ?? room.onScreen(fractions)
                if start == nil { start = base }
                let moved = horizontal ? value.translation.width : value.translation.height
                live = room.resized(base, place, by: Double(moved) / room.available)
            }
            .onEnded { _ in
                if let live { tree.setFractions(live, path) }
                live = nil
                start = nil
            }
    }
}

/// The grip between two panes: a hairline that thickens on hover, with the resize cursor.
public struct MosaicDivider: View {
    let horizontal: Bool
    @State private var hovering = false
    private var resolved = ResolvedMosaicStyle()

    public init(horizontal: Bool) {
        self.horizontal = horizontal
    }

    public var body: some View {
        let style = resolved.wrappedValue
        ZStack {
            Color.clear.contentShape(Rectangle())
            Rectangle()
                .fill(hovering ? style.hover : style.line)
                .frame(width: horizontal ? (hovering ? 2 : 1) : nil, height: horizontal ? nil : (hovering ? 2 : 1))
        }
        .onHover { hovering = $0 }
        .pointerStyle(horizontal ? .columnResize : .rowResize)
        .help(Text("Arrastra para cambiar el tamaño · doble clic iguala"))
        .accessibilityElement()
        .accessibilityLabel(Text("Divisor"))
        .accessibilityHint(Text("Ajusta para cambiar el tamaño de los paneles"))
    }
}
#endif
