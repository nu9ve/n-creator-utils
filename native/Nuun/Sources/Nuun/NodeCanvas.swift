import AppKit
import SwiftUI
import NuunCore

// A canvas of nodes: move, scroll, pinch, pick, keyboard and VoiceOver. It knows nothing of flows nor of nüün's model,
// so it can go up to the core when another app uses it (docs/features/flow-editor.md §6).

struct NodeCanvasEdge: Hashable {
    let link: NodeLink
    /// What does not run: drawn dashed and quieter.
    var quiet = false
}

/// A node that fits somewhere.
struct NodeOffer: Identifiable {
    let id: String
    let title: String
    let symbol: String
}

/// How the graph can change. Who uses the canvas says what fits; the canvas only offers it.
struct NodeWiring {
    let targets: [String: Set<String>]
    /// Without ends, anywhere; with both, in the middle of a connection; with the first alone, after that node.
    let offers: (_ from: String?, _ to: String?) -> [NodeOffer]
    let connect: (NodeLink) -> Void
    let cut: (NodeLink) -> Void
    /// The point is in the canvas; nil when the person did not choose one.
    let add: (_ node: String, _ from: String?, _ to: String?, _ at: CGPoint?) -> Void
}

struct NodeCanvas<Node: View>: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.skinMotion) private var motion
    /// In reading order: Tab and VoiceOver go through them this way.
    let order: [String]
    let edges: [NodeCanvasEdge]
    let size: CGSize
    let places: [String: CGPoint]
    @Binding var selection: String?
    /// The picked connection; never at the same time as a node.
    @Binding var picked: NodeLink?
    /// Nil for a graph that can only be moved around.
    var wiring: NodeWiring?
    /// A way through the graph to point out: the rest goes quiet.
    var lit: (nodes: Set<String>, links: Set<NodeLink>)?
    /// Another graph: the view fits to it again.
    let graph: String
    let label: Text
    /// A node was left somewhere else: every place, once per move.
    let moved: ([String: CGPoint]) -> Void
    let arrange: () -> Void
    /// Suprimir on the picked node.
    let remove: (String) -> Void
    @ViewBuilder let node: (String, Bool) -> Node

    @State private var viewport = NodeViewport()
    @State private var held: (id: String, point: CGPoint)?
    @State private var guides: [NodeGuide] = []
    /// A connection being pulled from a node, up to the pointer.
    @State private var pulled: (from: String, to: CGPoint)?
    /// Where a node is being added: the ends, and the point of the canvas for its list.
    @State private var asking: (from: String?, to: String?, at: CGPoint, dropped: Bool)?
    @State private var hovered: NodeLink?
    @State private var panFrom: NodeViewport?
    @State private var pinchFrom: NodeViewport?
    @State private var room = CGSize.zero
    /// Until the person moves the view, it keeps fitting to the window.
    @State private var untouched = true
    @FocusState private var focused: Bool

    private func place(_ id: String) -> CGPoint { held?.id == id ? held!.point : places[id] ?? .zero }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                backdrop
                lines.allowsHitTesting(false).accessibilityHidden(true)
                ForEach(order, id: \.self) { id in
                    node(id, selection == id)
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { pick(id) }
                        .gesture(drag(id))
                        .scaleEffect(viewport.scale)
                        .opacity(isQuiet(id) ? 0.35 : 1)
                        .overlay { if takes(id) { landing(id) } }
                        .position(viewport.inView(place(id)))
                        .zIndex(held?.id == id ? 2 : selection == id ? 1 : 0)
                        .accessibilityAddTraits(selection == id ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { pick(id) }
                }
                if let wiring, held == nil {
                    ForEach(order.filter { opens($0, wiring) }, id: \.self) { port($0).zIndex(3) }
                    if let link = picked ?? hovered, pulled == nil, asking == nil, !wiring.offers(link.from, link.to).isEmpty { insert(link).zIndex(3) }
                    if let asking { offers(asking, wiring).zIndex(4) }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .background(EventCatcher([.scrollWheel, .keyDown], perform: event))
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    let from = pinchFrom ?? viewport
                    pinchFrom = from; untouched = false
                    viewport = from.zoomed(to: from.scale * value.magnification, at: value.startLocation)
                }
                .onEnded { _ in pinchFrom = nil })
            .overlay(alignment: .bottomTrailing) { controls.padding(8) }
            .overlay(alignment: .bottomLeading) {
                if let wiring, !wiring.offers(nil, nil).isEmpty {
                    SquareIconButton("Agregar un paso", systemImage: "plus") {
                        asking = asking == nil ? (nil, nil, viewport.inCanvas(CGPoint(x: 100, y: room.height - 48)), false) : nil
                    }
                    .padding(8)
                }
            }
            .onAppear { room = geometry.size; fit() }
            .onChange(of: geometry.size) { _, next in room = next; if untouched { fit() } }
        }
        .coordinateSpace(.named("nodes"))
        .onChange(of: graph) { _, _ in untouched = true; asking = nil; pulled = nil; hovered = nil; fit() }
        .onChange(of: edges) { _, _ in asking = nil; hovered = nil }
        .onChange(of: places) { _, _ in if untouched { fit(animated: true) } }
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat], action: key)
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }

    // MARK: Drawing

    /// The points of the grid; dragging it moves the view, a click lets go of the node.
    private var backdrop: some View {
        Canvas { context, canvas in
            var step: CGFloat = 24 * viewport.scale
            if step < 14 { step *= 2 }
            let start = CGPoint(x: viewport.offset.x.truncatingRemainder(dividingBy: step), y: viewport.offset.y.truncatingRemainder(dividingBy: step))
            var dots = Path()
            for x in stride(from: start.x - step, through: canvas.width + step, by: step) {
                for y in stride(from: start.y - step, through: canvas.height + step, by: step) {
                    dots.addRect(CGRect(x: x, y: y, width: 1.2, height: 1.2))
                }
            }
            context.fill(dots, with: .color(palette.ink.opacity(0.16)))
        }
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .named("nodes")) { point in
            focused = true; selection = nil
            // The first click outside the list only closes it.
            if asking != nil { asking = nil } else { picked = link(near: point) }
        }
        .onContinuousHover(coordinateSpace: .named("nodes")) { phase in
            guard wiring != nil else { return }
            // It stays while the pointer goes to the «+» in its middle.
            if case .active(let point) = phase { hovered = link(near: point, within: 14) }
        }
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("nodes"))
            .onChanged { value in
                let from = panFrom ?? viewport
                panFrom = from; untouched = false
                viewport = from.panned(value.translation)
            }
            .onEnded { _ in panFrom = nil })
        .accessibilityHidden(true)
    }

    private var lines: some View {
        Canvas { context, canvas in
            for guide in guides {
                var line = Path()
                let at = viewport.inView(CGPoint(x: guide.at, y: guide.at))
                line.move(to: guide.vertical ? CGPoint(x: at.x, y: 0) : CGPoint(x: 0, y: at.y))
                line.addLine(to: guide.vertical ? CGPoint(x: at.x, y: canvas.height) : CGPoint(x: canvas.width, y: at.y))
                context.stroke(line, with: .color(palette.accentText.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            for edge in edges {
                let near = picked == edge.link || selection == edge.link.from || selection == edge.link.to || lit?.links.contains(edge.link) == true
                let quiet = edge.quiet || lit.map { !$0.links.contains(edge.link) } == true
                let color = near ? palette.accentText : palette.ink.opacity(quiet ? 0.25 : hovered == edge.link ? 0.7 : 0.45)
                draw(curve(edge.link), color: color, width: picked == edge.link ? 3 : near ? 2 : 1.4, dashed: edge.quiet, in: &context)
            }
            if let pulled {
                let target = node(at: pulled.to).flatMap { takes($0) ? $0 : nil }
                let end = target.map { viewport.inView(CGPoint(x: place($0).x - size.width / 2, y: place($0).y)) } ?? pulled.to
                draw(NodeCurve(from: viewport.inView(CGPoint(x: place(pulled.from).x + size.width / 2, y: place(pulled.from).y)), to: end, scale: viewport.scale),
                     color: palette.accentText, width: 2, dashed: target == nil, in: &context)
            }
        }
    }
    private func draw(_ curve: NodeCurve, color: Color, width: CGFloat, dashed: Bool, in context: inout GraphicsContext) {
        var line = Path()
        line.move(to: curve.start)
        line.addCurve(to: curve.end, control1: CGPoint(x: curve.start.x + curve.reach, y: curve.start.y), control2: CGPoint(x: curve.end.x - curve.reach, y: curve.end.y))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dashed ? [3, 4] : []))
        let tip = 5 * max(0.7, viewport.scale), end = curve.end
        var arrow = Path()
        arrow.move(to: CGPoint(x: end.x - tip, y: end.y - tip * 0.8))
        arrow.addLine(to: end)
        arrow.addLine(to: CGPoint(x: end.x - tip, y: end.y + tip * 0.8))
        context.stroke(arrow, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    // MARK: Connecting

    private func curve(_ link: NodeLink) -> NodeCurve {
        let from = place(link.from), to = place(link.to)
        return NodeCurve(from: viewport.inView(CGPoint(x: from.x + size.width / 2, y: from.y)),
                         to: viewport.inView(CGPoint(x: to.x - size.width / 2, y: to.y)), scale: viewport.scale)
    }
    private func link(near point: CGPoint, within reach: CGFloat = 8) -> NodeLink? {
        edges.map { ($0.link, curve($0.link).distance(to: point)) }.filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0
    }
    private func node(at point: CGPoint) -> String? {
        let at = viewport.inCanvas(point)
        return order.last { abs(place($0).x - at.x) <= size.width / 2 && abs(place($0).y - at.y) <= size.height / 2 }
    }
    private func opens(_ id: String, _ wiring: NodeWiring) -> Bool {
        wiring.targets[id]?.isEmpty == false || !wiring.offers(id, nil).isEmpty
    }
    /// Lights up only where the connection being pulled can be left.
    private func takes(_ id: String) -> Bool { pulled.map { wiring?.targets[$0.from]?.contains(id) == true } ?? false }
    private func isQuiet(_ id: String) -> Bool {
        if let pulled { return pulled.from != id && !takes(id) }
        return lit.map { !$0.nodes.contains(id) } ?? false
    }
    private func landing(_ id: String) -> some View {
        palette.panel.stroke(palette.accentText, lineWidth: pulled.flatMap { node(at: $0.to) } == id ? 3 : 1.5)
            .frame(width: size.width * viewport.scale + 8, height: size.height * viewport.scale + 8)
            .allowsHitTesting(false)
    }

    /// At the right of a node: pull from it to connect, click it for what can go next.
    private func port(_ id: String) -> some View {
        let center = place(id), side = max(9, 11 * viewport.scale)
        return Circle().fill(pulled?.from == id ? palette.accentText : palette.surface)
            .overlay { Circle().stroke(palette.accentText, lineWidth: 1.5) }
            .frame(width: side, height: side).frame(width: 24, height: 24).contentShape(Rectangle())
            .onTapGesture { ask(from: id, to: nil, at: CGPoint(x: center.x + size.width / 2 + 16, y: center.y)) }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("nodes"))
                .onChanged { value in asking = nil; pulled = (id, value.location) }
                .onEnded { value in
                    pulled = nil; focused = true
                    if let target = node(at: value.location) {
                        if wiring?.targets[id]?.contains(target) == true { wiring?.connect(NodeLink(id, target)) }
                    } else { ask(from: id, to: nil, at: viewport.inCanvas(value.location), dropped: true) }
                })
            .position(viewport.inView(CGPoint(x: center.x + size.width / 2, y: center.y)))
            .help("Jala para conectar con otro paso").accessibilityHidden(true)
    }
    /// In the middle of a connection, to put a node there. It picks the connection too: between two close nodes the
    /// button covers the line, and Suprimir or the panel take it away.
    private func insert(_ link: NodeLink) -> some View {
        let middle = curve(link).point(at: 0.5)
        return SquareIconButton("Agregar un paso aquí", systemImage: "plus") {
            selection = nil; picked = link
            ask(from: link.from, to: link.to, at: viewport.inCanvas(middle))
        }
            .scaleEffect(0.8).position(middle)
    }
    private func ask(from: String?, to: String?, at point: CGPoint, dropped: Bool = false) {
        focused = true
        guard wiring?.offers(from, to).isEmpty == false else { return }
        asking = (from, to, point, dropped)
    }
    private func offers(_ ask: (from: String?, to: String?, at: CGPoint, dropped: Bool), _ wiring: NodeWiring) -> some View {
        let all = wiring.offers(ask.from, ask.to), box = CGSize(width: 190, height: CGFloat(all.count) * 28 + 34)
        let at = viewport.inView(ask.at)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Agregar").font(.caption.weight(.semibold)).foregroundStyle(palette.muted).padding(.horizontal, 10).frame(height: 24)
            ForEach(all) { offer in
                Button {
                    asking = nil
                    wiring.add(offer.id, ask.from, ask.to, ask.dropped ? ask.at : nil)
                } label: {
                    Label(offer.title, systemImage: offer.symbol).font(.callout).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 5).frame(width: box.width)
        .background(palette.surface, in: palette.panel).background(palette.raised, in: palette.panel)
        .overlay { palette.panel.stroke(palette.ink.opacity(0.3), lineWidth: 1) }
        .position(x: min(max(at.x + box.width / 2, box.width / 2 + 6), max(box.width / 2 + 6, room.width - box.width / 2 - 6)),
                  y: min(max(at.y, box.height / 2 + 6), max(box.height / 2 + 6, room.height - box.height / 2 - 6)))
    }

    private var controls: some View {
        HStack(spacing: 2) {
            SquareIconButton("Alejar", systemImage: "minus") { zoom(by: 1 / 1.2) }
            Button { zoom(to: 1) } label: {
                Text(verbatim: "\(Int((viewport.scale * 100).rounded())) %").font(.caption.monospacedDigit()).frame(width: 46, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Tamaño real").accessibilityLabel(Text("Tamaño real"))
            SquareIconButton("Acercar", systemImage: "plus") { zoom(by: 1.2) }
            SquareIconButton("Ver todo", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { untouched = true; fit(animated: true) }
            SquareIconButton("Ordenar los nodos", systemImage: "rectangle.3.group") { untouched = true; arrange(); fit(animated: true) }
        }
        .padding(3)
        .background(palette.surface, in: palette.control)
        .overlay { palette.control.stroke(palette.ink.opacity(0.15), lineWidth: 1) }
    }

    // MARK: Moving

    private func fit(animated: Bool = false) {
        let next = NodeViewport.fitting(NodeLayout.bounds(order.compactMap { places[$0] }, node: size), in: room)
        withAnimation(animated ? motion : nil) { viewport = next }
    }
    private func zoom(by factor: CGFloat) { zoom(to: viewport.scale * factor) }
    private func zoom(to scale: CGFloat) {
        untouched = false
        withAnimation(motion) { viewport = viewport.zoomed(to: scale, at: CGPoint(x: room.width / 2, y: room.height / 2)) }
    }
    private func pick(_ id: String) { focused = true; asking = nil; picked = nil; selection = id }

    private func drag(_ id: String) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("nodes"))
            .onChanged { value in
                guard let from = places[id] else { return }
                if held == nil { pick(id); untouched = false }
                let wanted = CGPoint(x: from.x + value.translation.width / viewport.scale, y: from.y + value.translation.height / viewport.scale)
                let snap = NodeLayout.snapped(wanted, to: places.filter { $0.key != id }.values, within: 6 / viewport.scale)
                held = (id, snap.point); guides = snap.guides
            }
            .onEnded { _ in
                if let held { leave(held.id, at: held.point) }
                held = nil; guides = []
            }
    }
    private func leave(_ id: String, at point: CGPoint) {
        var next = places
        next[id] = CGPoint(x: point.x.rounded(), y: point.y.rounded())
        moved(next)
    }

    /// Two fingers or the wheel over the canvas (with ⌘, zoom), and ⌘ with +, − and 0.
    private func event(_ event: NSEvent, _ view: NSView) -> Bool {
        let command = event.modifierFlags.intersection([.command, .option, .control]) == .command
        if event.type == .keyDown {
            guard command else { return false }
            switch event.charactersIgnoringModifiers {
            case "+", "=": zoom(by: 1.2)
            case "-": zoom(by: 1 / 1.2)
            case "0": untouched = true; fit(animated: true)
            default: return false
            }
            return true
        }
        let point = view.convert(event.locationInWindow, from: nil)
        guard view.bounds.contains(point) else { return false }
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
        let delta = CGSize(width: event.scrollingDeltaX * step, height: event.scrollingDeltaY * step)
        untouched = false
        viewport = command ? viewport.zoomed(to: viewport.scale * exp(delta.height * 0.01), at: point) : viewport.panned(delta)
        return true
    }

    private func key(_ press: KeyPress) -> KeyPress.Result {
        let ways: [KeyEquivalent: (NodeDirection, CGFloat, CGFloat)] =
            [.leftArrow: (.left, -8, 0), .rightArrow: (.right, 8, 0), .upArrow: (.up, 0, -8), .downArrow: (.down, 0, 8)]
        if let (way, dx, dy) = ways[press.key] {
            picked = nil
            guard let id = selection, let from = places[id] else { selection = order.first; return .handled }
            if press.modifiers.contains(.shift) { untouched = false; leave(id, at: CGPoint(x: from.x + dx, y: from.y + dy)) }
            else if let next = NodeLayout.neighbor(of: id, way, in: places) { selection = next; reveal(next) }
            return .handled
        }
        switch press.key {
        case .tab:
            let at = selection.flatMap { order.firstIndex(of: $0) }
            let next = press.modifiers.contains(.shift) ? (at ?? order.count) - 1 : (at ?? -1) + 1
            // Past the last one, Tab goes on to the next control as anywhere.
            guard order.indices.contains(next) else { return .ignored }
            picked = nil; selection = order[next]; reveal(order[next])
            return .handled
        case .escape:
            if asking != nil { asking = nil; return .handled }
            guard selection != nil || picked != nil else { return .ignored }
            selection = nil; picked = nil
            return .handled
        // The key sends DEL (7F); `.delete` is only the backspace character (08).
        case .delete, .deleteForward, "\u{7F}":
            if let link = picked, let wiring { picked = nil; wiring.cut(link); return .handled }
            guard let id = selection else { return .ignored }
            remove(id)
            return .handled
        default: return .ignored
        }
    }
    /// A node picked with the keyboard is never left out of view.
    private func reveal(_ id: String) {
        guard let center = places[id] else { return }
        let at = viewport.inView(center), half = CGSize(width: size.width / 2 * viewport.scale + 12, height: size.height / 2 * viewport.scale + 12)
        let dx = at.x < half.width ? half.width - at.x : at.x > room.width - half.width ? room.width - half.width - at.x : 0
        let dy = at.y < half.height ? half.height - at.y : at.y > room.height - half.height ? room.height - half.height - at.y : 0
        guard dx != 0 || dy != 0 else { return }
        untouched = false
        withAnimation(motion) { viewport = viewport.panned(CGSize(width: dx, height: dy)) }
    }
}

/// Events of this window that SwiftUI has no gesture for, or mixes up, while the view is on screen. `perform` says
/// whether it took the event. Never with a sheet in front.
struct EventCatcher: NSViewRepresentable {
    let mask: NSEvent.EventTypeMask
    let perform: (NSEvent, NSView) -> Bool
    init(_ mask: NSEvent.EventTypeMask, perform: @escaping (NSEvent, NSView) -> Bool) { self.mask = mask; self.perform = perform }
    func makeNSView(context: Context) -> Catcher { Catcher(mask) }
    func updateNSView(_ view: Catcher, context: Context) { view.perform = perform }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }

    final class Catcher: NSView {
        var perform: ((NSEvent, NSView) -> Bool)?
        private let mask: NSEvent.EventTypeMask
        private var monitor: Any?
        init(_ mask: NSEvent.EventTypeMask) { self.mask = mask; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil else { return event }
                return self.perform?(event, self) == true ? nil : event
            }
        }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }
}
