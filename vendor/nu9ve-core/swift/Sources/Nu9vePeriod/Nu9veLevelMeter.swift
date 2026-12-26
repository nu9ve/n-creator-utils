import Nu9veTheme
import SwiftUI

/// The scale of a level meter, in dBFS: its ends, and where the level becomes a warning and a danger.
public struct LevelScale: Equatable, Sendable {
    public var floor: Double
    public var ceiling: Double
    /// Above it, `warning`.
    public var warm: Double
    /// Above it, `danger`.
    public var hot: Double

    /// A ceiling at or under the floor becomes 1 dB above it.
    public init(floor: Double = -60, ceiling: Double = 0, warm: Double = -6, hot: Double = -1) {
        self.floor = floor
        self.ceiling = max(ceiling, floor + 1)
        self.warm = warm
        self.hot = hot
    }

    public enum Zone: Sendable, Equatable { case normal, warm, hot }

    public func zone(_ level: Double) -> Zone { level > hot ? .hot : (level > warm ? .warm : .normal) }

    /// Where a level falls along the meter, 0 to 1. What is not a number is silence.
    public func position(_ level: Double) -> Double {
        guard !level.isNaN else { return 0 }
        return (min(ceiling, max(floor, level)) - floor) / (ceiling - floor)
    }

    /// The dBFS of a linear peak (1 is 0 dBFS); minus infinity for silence.
    public static func decibels(_ linear: Double) -> Double {
        linear > 0 ? 20 * log10(linear) : -.infinity
    }
}

/// The highest level of the last moments: it rises at once and lasts `hold` seconds.
struct LevelHold: Equatable {
    static let hold: TimeInterval = 1.5
    private(set) var peak = -Double.infinity
    private(set) var since = Date.distantPast

    mutating func feed(_ level: Double, at now: Date) {
        guard !level.isNaN, level >= peak || now.timeIntervalSince(since) >= Self.hold else { return }
        peak = level
        since = now
    }

    mutating func clear() { self = LevelHold() }
}

/// A level meter in dBFS drawn by its skin (nu9ve-controls-v1 §2 and §4): the level in `accent`, `warning` over
/// `scale.warm` and `danger` over `scale.hot`, on a `line` track, with an optional held peak. A skin that cuts the bar
/// in blocks also cuts the last one at the level, so none rounds it; no dither and no animation, since the person
/// judges it.
///
/// Presentation only: the app passes levels it already has. Put it in a small view that observes them alone, so a
/// level redraws the meter and not the window. It takes the length it is given; `.frame` limits it.
///
/// - Cristal: a rounded bar.
/// - Macintosh: 4 pt blocks in a 1 pt `ink` box.
/// - Windows 9x: blocks in a sunken edge, like the era's progress bar.
/// - Terminal: cells on `canvas`.
/// - Gótico: a bar framed by a `line`.
public struct Nu9veLevelMeter: View {
    /// What the peak mark shows.
    public enum Peak: Equatable, Sendable {
        case none
        /// The highest of the last 1.5 s, kept by the meter.
        case held
        /// The app's own, in dBFS.
        case at(Double)
    }

    var level: Double?
    var peak: Peak
    var scale: LevelScale
    var axis: Axis
    var thickness: CGFloat
    var label: Text
    @State private var hold = LevelHold()
    @Environment(\.skinControls) private var colors

    /// `level` in dBFS; nil draws the empty track of a channel that is off.
    public init(_ label: LocalizedStringKey = "Nivel", level: Double?, peak: Peak = .none, scale: LevelScale = LevelScale(),
                axis: Axis = .horizontal, thickness: CGFloat = 6) {
        self.init(label: Text(label), level: level, peak: peak, scale: scale, axis: axis, thickness: thickness)
    }

    /// A label that comes from data, such as a track's name.
    public init(verbatim label: String, level: Double?, peak: Peak = .none, scale: LevelScale = LevelScale(),
                axis: Axis = .horizontal, thickness: CGFloat = 6) {
        self.init(label: Text(verbatim: label), level: level, peak: peak, scale: scale, axis: axis, thickness: thickness)
    }

    private init(label: Text, level: Double?, peak: Peak, scale: LevelScale, axis: Axis, thickness: CGFloat) {
        self.label = label
        self.level = level
        self.peak = peak
        self.scale = scale
        self.axis = axis
        self.thickness = thickness
    }

    public var body: some View {
        let c = colors, look = MeterLook(c, thickness: thickness)
        Canvas { context, size in draw(&context, size, c, look) }
            .frame(width: axis == .vertical ? thickness : nil, height: axis == .horizontal ? thickness : nil)
            .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            .onChange(of: level, initial: true) { _, new in
                if peak == .held, let new { hold.feed(new, at: .now) }
            }
            .task(id: hold.since) {
                // Without another level the mark goes away at once, without a fall; the next level takes its place.
                guard peak == .held, hold.since != .distantPast else { return }
                try? await Task.sleep(for: .seconds(LevelHold.hold))
                if !Task.isCancelled { hold.clear() }
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(Self.spoken(level, scale: scale))
    }

    /// The level as VoiceOver reads it.
    nonisolated static func spoken(_ level: Double?, scale: LevelScale) -> Text {
        guard let level else { return Text("Inactivo") }
        guard level > scale.floor else { return Text("En silencio") }
        return Text(verbatim: "\(Int(level.rounded())) dBFS")
    }

    private var mark: Double? {
        switch peak {
        case .none: nil
        case .held: hold.peak
        case .at(let value): value
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, _ c: SkinControlColors, _ look: MeterLook) {
        let bounds = CGRect(origin: .zero, size: size)
        context.fill(Path(bounds), with: .color(look.back))
        let inside = bounds.insetBy(dx: look.inset, dy: look.inset)
        let length = axis == .horizontal ? inside.width : inside.height
        guard length > 0, inside.width > 0, inside.height > 0 else { return }

        func rect(_ from: CGFloat, _ to: CGFloat) -> CGRect {
            axis == .horizontal
                ? CGRect(x: inside.minX + from, y: inside.minY, width: to - from, height: inside.height)
                : CGRect(x: inside.minX, y: inside.maxY - to, width: inside.width, height: to - from)
        }
        func place(_ db: Double) -> CGFloat { CGFloat(scale.position(db)) * length }

        // The blocks of the skin; a single one where the bar is continuous.
        var blocks = Path()
        if let block = look.block {
            var from: CGFloat = 0
            while from < length {
                blocks.addRect(rect(from, min(length, from + block)))
                from += block + look.gap
            }
        } else {
            blocks.addRect(rect(0, length))
        }
        context.fill(blocks, with: .color(look.track))

        if let level {
            var lit = context
            lit.clip(to: blocks)
            let end = place(level), warm = place(scale.warm), hot = max(warm, place(scale.hot))
            for (from, to, color) in [(0, min(end, warm), c.accent), (warm, min(end, hot), c.warning), (hot, end, c.danger)] where to > from {
                lit.fill(Path(rect(from, to)), with: .color(color))
            }
        }
        if scale.floor < 0, scale.ceiling > 0 {
            let zero = place(0)
            context.fill(Path(rect(max(0, zero - 0.5), zero)), with: .color(c.ink.opacity(0.5)))
        }
        if let mark, mark > scale.floor {
            let at = max(1.5, place(mark))
            let color = switch scale.zone(mark) {
            case .normal: c.ink
            case .warm: c.warning
            case .hot: c.danger
            }
            context.fill(Path(rect(at - 1.5, at)), with: .color(color))
        }

        switch look.edge {
        case .none: break
        case .line(let color):
            context.stroke(Path(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: look.radius), with: .color(color), lineWidth: 1)
        case .sunken:
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 1)), with: .color(c.bevel.lightShadow))
            context.fill(Path(CGRect(x: 0, y: 0, width: 1, height: size.height)), with: .color(c.bevel.lightShadow))
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(c.bevel.highlight))
            context.fill(Path(CGRect(x: size.width - 1, y: 0, width: 1, height: size.height)), with: .color(c.bevel.highlight))
        }
    }
}

/// What each skin changes of a meter: its blocks, its edge and its track.
private struct MeterLook {
    enum Edge { case none, line(Color), sunken }
    var block: CGFloat?
    var gap: CGFloat = 1
    var inset: CGFloat = 0
    var radius: CGFloat = 0
    var edge = Edge.none
    var back: Color
    var track: Color

    init(_ c: SkinControlColors, thickness: CGFloat) {
        // `line` arrives with its opacity, so it goes over the surface and never over what is behind the meter.
        back = c.surface
        track = c.line
        switch c.skin {
        case .glass:
            radius = thickness / 2
        case .classicMac:
            // One bit: gray blocks would read as lit.
            block = 4
            inset = 1
            edge = .line(c.ink)
            track = .clear
        case .win9x:
            block = 6
            gap = 2
            inset = 1
            edge = .sunken
            track = .clear
        case .terminal:
            block = 4
            gap = 2
            back = c.canvas
        case .gothic:
            inset = 1
            radius = min(c.controlRadius, thickness / 2)
            edge = .line(c.line)
        }
    }
}
