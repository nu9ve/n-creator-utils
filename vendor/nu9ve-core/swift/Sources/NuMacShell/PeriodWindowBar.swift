#if os(macOS)
import AppKit
import Nu9veTheme
import SwiftUI

// nu9ve-theme-v1 §5 and §8: the bar of the three commons (Macintosh, Windows 9x and Terminal),
// the same in every app. Only the palette changes; the app passes it as `PeriodBarColors`.
// The square window itself is `ShellWindow`, the drag `TitleBarDragArea`.

/// One of the three commons, the skins that draw a period window.
public enum PeriodEra: String, CaseIterable, Sendable {
    case classicMac, win9x, terminal

    /// Nil for a skin that is not a common: the app draws that one itself.
    public init?(_ skin: ThemeSkin) {
        switch skin {
        case .classicMac: self = .classicMac
        case .win9x: self = .win9x
        case .terminal: self = .terminal
        default: return nil
        }
    }

    public var skin: ThemeSkin {
        switch self {
        case .classicMac: return .classicMac
        case .win9x: return .win9x
        case .terminal: return .terminal
        }
    }

    /// The caption with the title and the controls; 0 for Terminal, whose row carries them.
    public var captionHeight: CGFloat { CGFloat(skin.captionHeight) }
    /// The row with the app's own controls.
    public var rowHeight: CGFloat { CGFloat(skin.barHeight) }
    /// Everything the bar takes above the content.
    public var height: CGFloat { captionHeight + rowHeight }
    /// The bar with `singleRow`: one row a little taller than the app's, with the controls and the app's row
    /// on the era's caption. Terminal's bar is a single row already.
    public var singleRowHeight: CGFloat { captionHeight > 0 ? rowHeight + 4 : rowHeight }
    /// The margin of the controls from the window's edge.
    public static let inset: CGFloat = 8
}

/// The colors the bar takes from the app's palette. The rest belongs to the era.
public struct PeriodBarColors: Equatable, Sendable {
    /// Terminal's row and the row under a caption.
    public var canvas: Color
    /// Terminal's row background.
    public var surface: Color
    /// Text and the era's rules.
    public var ink: Color
    /// Terminal's close sign and prompt rule.
    public var accent: Color
    /// The two ends of the Windows 9x caption.
    public var caption: [Color]
    /// The silver face of Windows 9x in the original era (`Win9xBevel.face`).
    public static let silver = Color(.sRGB, red: 192 / 255, green: 192 / 255, blue: 192 / 255)
    /// The face of Windows 9x's buttons and panels, and their glyphs: silver and black in the original era,
    /// the user's tint with «Con tu color».
    public var face: Color
    public var faceInk: Color
    /// Macintosh's pinstripes, rules and the borders of × − +: the ink in the original era, the user's color with
    /// «Con tu color» (the roles' `line`). Nil: the ink, for colors built by hand.
    public var line: Color?
    /// The highlight and light shadow of Windows 9x's bevels: white and gray 128 in the original era, the roles'
    /// `raised` and `line` with «Con tu color». Its face is `face`.
    public var bevelHighlight: Color
    public var bevelShadow: Color

    /// Windows 9x's bevel with these colors.
    public var bevel: Win9xBevel.Palette {
        Win9xBevel.Palette(face: face, highlight: bevelHighlight, lightShadow: bevelShadow)
    }

    public init(canvas: Color, surface: Color, ink: Color, accent: Color, caption: [Color],
                face: Color = PeriodBarColors.silver, faceInk: Color = .black, line: Color? = nil,
                bevelHighlight: Color = Win9xBevel.Palette.original.highlight,
                bevelShadow: Color = Win9xBevel.Palette.original.lightShadow) {
        self.canvas = canvas
        self.surface = surface
        self.ink = ink
        self.accent = accent
        self.caption = caption
        self.face = face
        self.faceInk = faceInk
        self.line = line
        self.bevelHighlight = bevelHighlight
        self.bevelShadow = bevelShadow
    }

    /// The color of Macintosh's lines.
    public var rule: Color { line ?? ink }

    /// From the common roles: canvas, surface, ink, `accentText` and the caption from the seed. The Windows 9x
    /// face is the canvas and its glyphs the ink: the original silver and black, or the tinted era's.
    public init(_ roles: ThemeRoles) {
        self.init(
            canvas: Self.color(roles.canvas),
            surface: Self.color(roles.surface),
            ink: Self.color(roles.ink),
            accent: Self.color(roles.accentText),
            caption: Self.win9xCaption(seed: roles.seed),
            face: Self.color(roles.canvas),
            faceInk: Self.color(roles.ink),
            line: Self.color(roles.line),
            bevelHighlight: Self.color(roles.raised),
            bevelShadow: Self.color(roles.line)
        )
    }

    /// Like Windows 98's appearance settings, the caption takes the user's color, dark enough
    /// for white text.
    public static func win9xCaption(seed: ThemeColor) -> [Color] {
        let white = ThemeColor.white
        return [
            color(seed.mixed(with: .black, amount: 0.55).readable(on: [white], minimum: 4.5)),
            color(seed.mixed(with: .black, amount: 0.15).readable(on: [white], minimum: 4.5))
        ]
    }

    static func color(_ c: ThemeColor) -> Color {
        Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1)
    }
}

/// Close, minimize and zoom, in the order and place of macOS (nu9ve-theme-v1 §8).
public enum PeriodWindowControl: CaseIterable, Sendable {
    case close, minimize, zoom

    /// What VoiceOver reads. Also the key in the app's own strings, for its translations.
    public var label: String {
        switch self {
        case .close: return "Cerrar ventana"
        case .minimize: return "Minimizar ventana"
        case .zoom: return "Ampliar ventana"
        }
    }

    public var help: String {
        switch self {
        case .close: return "Cerrar ventana · ⌘W"
        case .minimize: return "Minimizar ventana · ⌘M"
        case .zoom: return "Ampliar ventana · con Opción: pantalla completa"
        }
    }

    /// The same signs as the system's buttons, always visible.
    public var sign: String {
        switch self {
        case .close: return "×"
        case .minimize: return "−"
        case .zoom: return "+"
        }
    }

    var symbol: String {
        switch self {
        case .close: return "xmark"
        case .minimize: return "minus"
        case .zoom: return "plus"
        }
    }

    /// A zoom box zooms; with Option, or already in fullscreen, it toggles fullscreen.
    @MainActor public func perform(on window: NSWindow, option: Bool) {
        switch self {
        case .close: window.performClose(nil)
        case .minimize: window.performMiniaturize(nil)
        case .zoom:
            if option || window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { window.performZoom(nil) }
        }
    }
}

/// Lets a SwiftUI view reach its window without holding it.
@MainActor public final class WindowHandle {
    public weak var window: NSWindow?
    public init() {}
}

/// Put it in a view's background: it keeps `handle.window` pointing at that view's window.
public struct WindowHandleReader: NSViewRepresentable {
    let handle: WindowHandle

    public init(handle: WindowHandle) {
        self.handle = handle
    }

    public final class Probe: NSView {
        var handle: WindowHandle?
        override public func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            handle?.window = window
        }
    }

    public func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.handle = handle
        return view
    }

    public func updateNSView(_ view: Probe, context: Context) {
        view.handle = handle
        handle.window = view.window
    }
}

/// × − + drawn by the era. Without `window`, the controls act on the window they are in.
public struct PeriodWindowControls: View {
    let era: PeriodEra
    let colors: PeriodBarColors
    let zoomEnabled: Bool
    let window: (@MainActor () -> NSWindow?)?
    @State private var handle = WindowHandle()

    /// A window people cannot resize passes `zoomEnabled` false: + stays visible and dimmed, as the
    /// system dims its button. `window` is read on each click, so the controls never hold it.
    public init(
        era: PeriodEra,
        colors: PeriodBarColors,
        zoomEnabled: Bool = true,
        window: (@MainActor () -> NSWindow?)? = nil
    ) {
        self.era = era
        self.colors = colors
        self.zoomEnabled = zoomEnabled
        self.window = window
    }

    public var body: some View {
        HStack(spacing: era == .win9x ? 2 : 5) {
            ForEach(PeriodWindowControl.allCases, id: \.self) { control in
                let enabled = control != .zoom || zoomEnabled
                Button {
                    guard let target = window?() ?? handle.window else { return }
                    control.perform(on: target, option: NSEvent.modifierFlags.contains(.option))
                } label: {
                    glyph(control).contentShape(Rectangle()).opacity(enabled ? 1 : 0.4)
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                // Keys in the app's own strings: an app with translations keeps them.
                .accessibilityLabel(Text(LocalizedStringKey(control.label)))
                .help(Text(LocalizedStringKey(control.help)))
            }
        }
        .background(WindowHandleReader(handle: handle))
    }

    @ViewBuilder private func glyph(_ control: PeriodWindowControl) -> some View {
        let image = Image(systemName: control.symbol).font(.system(size: 8, weight: .black))
        switch era {
        case .terminal:
            // The same three signs, in brackets as a prompt would print them.
            Text(verbatim: "[\(control.sign)]")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(control == .close ? colors.accent : colors.ink)
        case .win9x:
            image.foregroundStyle(colors.faceInk)
                .frame(width: 17, height: 15)
                .background(colors.face)
                .overlay(Win9xBevel(palette: colors.bevel))
        case .classicMac:
            // Paper and ink from the palette: white and black in the original era (nu9ve-theme-v1 §4 «Época»).
            image.foregroundStyle(colors.ink)
                .frame(width: 13, height: 13)
                .background(colors.surface)
                .overlay(Rectangle().strokeBorder(colors.rule, lineWidth: 1))
                .padding(.horizontal, 2)
                .background(colors.surface)
        }
    }
}

/// The caption's background, or Terminal's row: pinstripes, the caption gradient, or the surface
/// with the prompt rule. Also a skin card's preview strip in Ajustes.
public struct PeriodBarBackground: View {
    let era: PeriodEra
    let colors: PeriodBarColors

    public init(era: PeriodEra, colors: PeriodBarColors) {
        self.era = era
        self.colors = colors
    }

    public var body: some View {
        Group {
            switch era {
            case .classicMac:
                ZStack { colors.surface; ClassicPinstripes(color: colors.rule) }
                    .overlay(alignment: .bottom) { Rectangle().fill(colors.rule).frame(height: 1) }
            case .win9x:
                LinearGradient(colors: colors.caption, startPoint: .leading, endPoint: .trailing)
            case .terminal:
                colors.surface.overlay(alignment: .bottom) { Rectangle().fill(colors.accent).frame(height: 2) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The app's row under a caption: the window's canvas with the era's rule below. Terminal has no
/// caption, so its row is `PeriodBarBackground`.
public struct PeriodRowBackground: View {
    let era: PeriodEra
    let colors: PeriodBarColors

    public init(era: PeriodEra, colors: PeriodBarColors) {
        self.era = era
        self.colors = colors
    }

    public var body: some View {
        Group {
            switch era {
            case .terminal:
                PeriodBarBackground(era: era, colors: colors)
            case .win9x:
                colors.canvas.overlay(alignment: .bottom) { Win9xBevel(isRaised: false, palette: colors.bevel).frame(height: 2) }
            case .classicMac:
                colors.canvas.overlay(alignment: .bottom) { Rectangle().fill(colors.rule).frame(height: 1) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The period caption: its background, × − + at the left and the title where the era puts it.
/// Terminal has none; `PeriodWindowBar` puts its controls in the row.
public struct PeriodCaption: View {
    let title: String
    let era: PeriodEra
    let colors: PeriodBarColors
    let controls: PeriodWindowControls

    public init(title: String, era: PeriodEra, colors: PeriodBarColors, controls: PeriodWindowControls) {
        self.title = title
        self.era = era
        self.colors = colors
        self.controls = controls
    }

    public var body: some View {
        ZStack {
            PeriodBarBackground(era: era, colors: colors)
            HStack(spacing: 6) {
                controls
                if era == .win9x {
                    HStack(spacing: 4) {
                        PeriodMark(tint: .white)
                        Text(verbatim: title).font(.custom("Tahoma Bold", size: 12)).foregroundStyle(.white).lineLimit(1)
                    }.padding(.leading, 4).allowsHitTesting(false)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PeriodEra.inset)
            if era == .classicMac {
                HStack(spacing: 4) {
                    PeriodMark(tint: colors.accent)
                    Text(verbatim: title).font(.custom("Silom", size: 12)).foregroundStyle(colors.ink).lineLimit(1)
                }
                    .padding(.horizontal, 8).background(colors.surface)
                    .frame(maxWidth: 420)
                    .allowsHitTesting(false)
            }
        }
        .background(TitleBarDragArea())
        .accessibilityElement(children: .contain)
    }
}

/// A window's whole bar with a common: the caption (title and × − +), then the app's `row` in a
/// row of its own. Terminal has no caption, so × − + open the row. Drawn also in fullscreen, so the
/// controls stay. Keep its height (`era.height`, or `era.captionHeight` without a row) above the content.
///
/// The row gets no margins: the app pads its own content. Under a caption it starts at the window's
/// edge; in Terminal it follows the controls.
///
/// `actions` is the app's slot at the bar's right edge (profile, project, Settings…): the bar puts it on the
/// caption, as a plate (`periodPlate()`), with the era's inset, so no app pads it by hand. In Terminal it closes
/// the row. Without it, nothing changes.
public struct PeriodWindowBar<Row: View, Actions: View>: View {
    let title: String
    let era: PeriodEra
    let colors: PeriodBarColors
    let zoomEnabled: Bool
    let showsRow: Bool
    let drawsRowBackground: Bool
    let rowSpacing: CGFloat
    let singleRow: Bool
    let window: (@MainActor () -> NSWindow?)?
    let row: Row
    let actions: Actions

    /// `showsRow` false leaves only the caption, for windows without global actions (About, Help).
    /// In Terminal the row stays, with the controls and `title`. `drawsRowBackground` false leaves the
    /// row's background to `row`.
    ///
    /// `singleRow` puts the app's row on the caption, so a main window with navigation does not say its name
    /// twice (nu9ve-theme-v1 §8): in Macintosh over the pinstripes, each group of the row on a margin of paper
    /// (`periodClearing()`); in Windows 9x on the caption's gradient after the title in white, each group on a
    /// raised panel (`periodPlate()`). The bar writes `title` once, after × − +; the row does not repeat it.
    /// Its height is `era.singleRowHeight`. Windows without navigation (Settings, About, Help) keep two rows.
    public init(
        title: String,
        era: PeriodEra,
        colors: PeriodBarColors,
        zoomEnabled: Bool = true,
        showsRow: Bool = true,
        drawsRowBackground: Bool = true,
        rowSpacing: CGFloat = 6,
        singleRow: Bool = false,
        window: (@MainActor () -> NSWindow?)? = nil,
        @ViewBuilder row: () -> Row,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.era = era
        self.colors = colors
        self.zoomEnabled = zoomEnabled
        self.showsRow = showsRow
        self.drawsRowBackground = drawsRowBackground
        self.rowSpacing = rowSpacing
        self.singleRow = singleRow
        self.window = window
        self.row = row()
        self.actions = actions()
    }

    private var hasActions: Bool { Actions.self != EmptyView.self }

    /// The app's actions at the right edge, on the caption.
    @ViewBuilder private var trailingActions: some View {
        if hasActions {
            actions
                .periodPlate()
                .padding(.trailing, PeriodEra.inset)
                .environment(\.periodBarPlacement, PeriodBarPlacement(era: era, colors: colors, onCaption: true))
        }
    }

    public var body: some View {
        let controls = PeriodWindowControls(era: era, colors: colors, zoomEnabled: zoomEnabled, window: window)
        if singleRow && showsRow && era.captionHeight > 0 {
            single(controls)
        } else {
            stacked(controls)
        }
    }

    /// One row on the caption: the era's background, × − + on it, the title in white in Windows 9x, then the row.
    private func single(_ controls: PeriodWindowControls) -> some View {
        ZStack {
            PeriodBarBackground(era: era, colors: colors)
            HStack(spacing: rowSpacing) {
                controls.padding(.leading, PeriodEra.inset)
                // The title, once: on its margin of paper in Macintosh, in white on the gradient in Windows 9x.
                if era == .win9x {
                    HStack(spacing: 4) {
                        PeriodMark(tint: .white)
                        Text(verbatim: title).font(.custom("Tahoma Bold", size: 12)).foregroundStyle(.white).lineLimit(1)
                    }.padding(.leading, 2).allowsHitTesting(false)
                } else {
                    HStack(spacing: 4) {
                        PeriodMark(tint: colors.accent)
                        Text(verbatim: title).font(.custom("Silom", size: 12)).foregroundStyle(colors.ink).lineLimit(1)
                    }
                        .padding(.horizontal, 7).frame(maxHeight: .infinity).background(colors.surface)
                        .padding(.top, 2).padding(.bottom, 1).allowsHitTesting(false)
                }
                row.environment(\.periodBarPlacement, PeriodBarPlacement(era: era, colors: colors, onCaption: true))
                if hasActions {
                    Spacer(minLength: 8)
                    trailingActions
                }
            }
        }
        .frame(height: era.singleRowHeight)
        .background(TitleBarDragArea())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: title))
    }

    private func stacked(_ controls: PeriodWindowControls) -> some View {
        VStack(spacing: 0) {
            if era.captionHeight > 0 {
                PeriodCaption(title: title, era: era, colors: colors, controls: controls)
                    .overlay(alignment: .trailing) { trailingActions }
                    .frame(height: era.captionHeight)
                if showsRow { rowView { row } }
            } else {
                rowView {
                    controls.padding(.leading, PeriodEra.inset)
                    if showsRow {
                        row
                        if hasActions {
                            Spacer(minLength: 8)
                            trailingActions
                        }
                    } else {
                        PeriodMark(tint: colors.accent)
                        Text(verbatim: title).font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(colors.ink).lineLimit(1).allowsHitTesting(false)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func rowView<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: rowSpacing) { content() }
            .environment(\.periodBarPlacement, PeriodBarPlacement(era: era, colors: colors, onCaption: era.captionHeight == 0))
            .frame(height: era.rowHeight)
            .background {
                if drawsRowBackground { PeriodRowBackground(era: era, colors: colors) }
            }
            .background(TitleBarDragArea())
    }
}

extension PeriodWindowBar where Actions == EmptyView {
    /// A bar without the app's actions slot; the same parameters as the full initializer.
    public init(
        title: String,
        era: PeriodEra,
        colors: PeriodBarColors,
        zoomEnabled: Bool = true,
        showsRow: Bool = true,
        drawsRowBackground: Bool = true,
        rowSpacing: CGFloat = 6,
        singleRow: Bool = false,
        window: (@MainActor () -> NSWindow?)? = nil,
        @ViewBuilder row: () -> Row
    ) {
        self.init(title: title, era: era, colors: colors, zoomEnabled: zoomEnabled, showsRow: showsRow,
                  drawsRowBackground: drawsRowBackground, rowSpacing: rowSpacing, singleRow: singleRow,
                  window: window, row: row, actions: { EmptyView() })
    }
}

/// Where the app's row is drawn, for `periodClearing()` and `periodPlate()`. Set by `PeriodWindowBar`.
public struct PeriodBarPlacement: Equatable, Sendable {
    public var era: PeriodEra
    public var colors: PeriodBarColors
    /// True when the row sits on the era's caption (`singleRow`) instead of in a row of its own.
    public var onCaption: Bool

    public init(era: PeriodEra, colors: PeriodBarColors, onCaption: Bool) {
        self.era = era
        self.colors = colors
        self.onCaption = onCaption
    }
}

extension EnvironmentValues {
    /// Nil outside a `PeriodWindowBar`'s row.
    @Entry public var periodBarPlacement: PeriodBarPlacement?
    /// The colors of every `Win9xBevel()` below, unless it is given its own. The original silver by default.
    @Entry public var win9xBevel: Win9xBevel.Palette = .original
}

/// Macintosh: a margin of paper around what sits on the pinstripes, as the title box had in System 7, so the
/// rules stop short of it and never touch it. The bar's bottom rule stays visible.
struct PeriodClearing: ViewModifier {
    @Environment(\.periodBarPlacement) private var placement

    func body(content: Content) -> some View {
        if let placement, placement.era == .classicMac, placement.onCaption {
            content.padding(.horizontal, 7).frame(maxHeight: .infinity)
                .background(placement.colors.surface).padding(.top, 2).padding(.bottom, 1)
        } else {
            content
        }
    }
}

/// A group of the app's row on the caption: in Macintosh on a margin of paper, in Windows 9x on a raised panel
/// of the era's face, like a toolbar band of Windows 98. Elsewhere it changes nothing.
struct PeriodPlate: ViewModifier {
    @Environment(\.periodBarPlacement) private var placement

    func body(content: Content) -> some View {
        if let placement, placement.onCaption, placement.era == .win9x {
            content.padding(.horizontal, 6).frame(height: 22)
                .background(placement.colors.face).overlay(Win9xBevel(palette: placement.colors.bevel))
        } else {
            content.modifier(PeriodClearing())
        }
    }
}

extension View {
    /// Macintosh, on the caption: a margin of paper so the pinstripes never touch this. No-op elsewhere.
    public func periodClearing() -> some View { modifier(PeriodClearing()) }
    /// On the caption: a margin of paper in Macintosh, a raised panel in Windows 9x. No-op elsewhere.
    public func periodPlate() -> some View { modifier(PeriodPlate()) }
}

/// Windows 9x: a raised or sunken two-pixel bevel. Only a drawing.
///
/// Its colors come from `palette`, or else from the environment's `win9xBevel`, set once at the root with
/// `.environment(\.win9xBevel, Win9xBevel.Palette(roles))`; without either it draws the original silver bevel.
public struct Win9xBevel: View {
    var isRaised: Bool
    private let palette: Palette?
    @Environment(\.win9xBevel) private var environmentPalette

    /// The silver of a button's face in the original era. With «Con tu color» the face is the roles' `canvas`
    /// (`Palette.face`, `PeriodBarColors.face`).
    public static let face = Color(.sRGB, red: 192 / 255, green: 192 / 255, blue: 192 / 255)
    public static let highlight = Color.white
    public static let lightShadow = Color(.sRGB, red: 128 / 255, green: 128 / 255, blue: 128 / 255)
    public static let darkShadow = Color(.sRGB, red: 10 / 255, green: 10 / 255, blue: 10 / 255)

    /// The face and the three edges of a bevel (nu9ve-theme-v1 §5 «Época»): the face is `canvas`, the highlight
    /// `raised` and the light shadow `line`. In the original era these are silver, white and gray 128; with
    /// «Con tu color» they carry the user's color and mode. The dark shadow stays the era's near-black.
    public struct Palette: Equatable, Sendable {
        public var face: Color
        public var highlight: Color
        public var lightShadow: Color
        public var darkShadow: Color

        public init(face: Color = PeriodBarColors.silver, highlight: Color = .white,
                    lightShadow: Color = Color(.sRGB, red: 128 / 255, green: 128 / 255, blue: 128 / 255),
                    darkShadow: Color = Color(.sRGB, red: 10 / 255, green: 10 / 255, blue: 10 / 255)) {
            self.face = face
            self.highlight = highlight
            self.lightShadow = lightShadow
            self.darkShadow = darkShadow
        }

        /// From the common roles of Windows 9x, in either era.
        public init(_ roles: ThemeRoles) {
            self.init(face: PeriodBarColors.color(roles.canvas), highlight: PeriodBarColors.color(roles.raised),
                      lightShadow: PeriodBarColors.color(roles.line))
        }

        /// The classic silver bevel: the same colors as `Win9xBevel.face`, `highlight`, `lightShadow` and `darkShadow`.
        public static let original = Palette()
    }

    public init(isRaised: Bool = true) {
        self.isRaised = isRaised
        palette = nil
    }

    /// A bevel with these colors, whatever the environment says.
    public init(isRaised: Bool = true, palette: Palette) {
        self.isRaised = isRaised
        self.palette = palette
    }

    public var body: some View {
        let colors = palette ?? environmentPalette
        GeometryReader { geometry in
            let size = geometry.size
            Path { path in
                path.addRect(CGRect(x: 0, y: 0, width: size.width, height: 1))
                path.addRect(CGRect(x: 0, y: 0, width: 1, height: size.height))
            }.fill(isRaised ? colors.highlight : colors.darkShadow)
            Path { path in
                path.addRect(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1))
                path.addRect(CGRect(x: size.width - 1, y: 0, width: 1, height: size.height))
            }.fill(isRaised ? colors.darkShadow : colors.highlight)
            Path { path in
                path.addRect(CGRect(x: 1, y: size.height - 2, width: max(0, size.width - 2), height: 1))
                path.addRect(CGRect(x: size.width - 2, y: 1, width: 1, height: max(0, size.height - 2)))
            }.fill(colors.lightShadow)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The horizontal rules of a classic Macintosh title bar.
public struct ClassicPinstripes: View {
    var color: Color

    public init(color: Color = .black) {
        self.color = color
    }

    public var body: some View {
        Canvas { context, size in
            var y: CGFloat = 3
            while y < size.height - 2 {
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(color))
                y += 2
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Where to grab a resizable window, as its era drew it, for its bottom right corner. Only a
/// drawing: the window's edges take the clicks. Terminal draws none.
public struct PeriodGrowBox: View {
    let era: PeriodEra
    let colors: PeriodBarColors?

    /// Without `colors`, the original era's white and black. With them, the paper, the lines and the face's ink, so
    /// the box follows «Con tu color».
    public init(era: PeriodEra, colors: PeriodBarColors? = nil) {
        self.era = era
        self.colors = colors
    }

    public var body: some View {
        let paper = colors?.surface ?? .white
        let rule = colors?.rule ?? .black
        let grip = colors?.faceInk ?? .black
        Group {
            switch era {
            case .classicMac:
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(paper)
                    Rectangle().strokeBorder(rule, lineWidth: 1).frame(width: 9, height: 9).padding(2)
                    Rectangle().strokeBorder(rule, lineWidth: 1).frame(width: 6, height: 6).padding(.leading, 7).padding(.top, 7)
                }
                .frame(width: 15, height: 15)
                .overlay(Rectangle().strokeBorder(rule, lineWidth: 1))
            case .win9x:
                Canvas { canvas, size in
                    for offset in stride(from: CGFloat(3), to: size.width, by: 4) {
                        var line = Path()
                        line.move(to: CGPoint(x: size.width, y: offset))
                        line.addLine(to: CGPoint(x: offset, y: size.height))
                        canvas.stroke(line, with: .color(grip.opacity(0.65)), lineWidth: 1)
                    }
                }
                .frame(width: 15, height: 15)
            case .terminal:
                EmptyView()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
