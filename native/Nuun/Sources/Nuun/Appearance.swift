import AppKit
import SwiftUI
import Nu9veActionProgress
import NuMacShell
import NuunCore
import Nu9veSoundUI
import Nu9veTheme

extension AppSounds {
    /// nüün's interface sounds (nu9ve-sound-v1), by the core: the settings are the `sound` object of the Appearance
    /// record (§7), and whether the first-sound line was shown stays per installation. Silent until the app attaches,
    /// after QA.
    static let nuun = AppSounds(source: .appearance(load: { NuunAppearance.load() }, save: { NuunAppearance.save($0) }))
}

/// nu9ve-theme-v1 §2: the common roles, resolved by `ThemeRoles` (pure, tested in Nu9veTheme), plus the
/// skin's shapes and display type (§5–6). Backgrounds and window chrome derive from the same seed.
struct CreatorPalette: Sendable {
    static let defaultHue = NuunTheme.defaultHue
    static let defaultSaturation = NuunTheme.defaultSaturation
    let roles: ThemeRoles
    let skin: ThemeSkin
    /// `era` matters only for Macintosh and Windows 9x (nu9ve-theme-v1 §4 «Época»): `tinted` takes the user's
    /// color for paper, lines and ink, and the user's mode.
    init(skin: ThemeSkin = .glass, dark: Bool, hue: Double, saturation: Double, brightness: Double, era: ThemeEra = .original) {
        self.init(skin: skin, dark: dark, base: .hsv(hue, saturation, brightness), era: era)
    }
    init(skin: ThemeSkin, dark: Bool, base: ThemeColor, era: ThemeEra) {
        self.skin = skin
        roles = ThemeRoles(skin: skin, dark: dark, base: base, era: era)
    }
    /// The palette a saved Apariencia draws (nu9ve-theme-v1 §4), with `systemDark` for the system's mode.
    init(_ record: AppearanceRecord, systemDark: Bool) {
        self.init(skin: record.catalogSkin ?? .glass, dark: record.isDark(systemDark: systemDark), base: record.base, era: record.era)
    }
    static func ns(_ color: ThemeColor) -> NSColor { NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1) }
    static func color(_ color: ThemeColor) -> Color { Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: 1) }
    var dark: Bool { roles.dark }
    var canvasNS: NSColor { Self.ns(roles.canvas) }
    var canvas: Color { Self.color(roles.canvas) }
    var surface: Color { Self.color(roles.surface) }
    var raised: Color { Self.color(roles.raised) }
    var line: Color { Self.color(roles.line).opacity(dark ? skin.lineOpacity.dark : skin.lineOpacity.light) }
    var ink: Color { Self.color(roles.ink) }
    var muted: Color { Self.color(roles.muted) }
    var accent: Color { Self.color(roles.accent) }
    var onAccent: Color { Self.color(roles.onAccent) }
    /// Text, icons, strokes and native links/checkboxes in the accent.
    var accentText: Color { Self.color(roles.accentText) }
    /// Selected row, tab or pill.
    var accentSoft: Color { Self.color(roles.accentSoft) }
    // States (§2): text and icons; never the accent.
    var danger: Color { Self.color(roles.danger) }
    var warning: Color { Self.color(roles.warning) }
    var success: Color { Self.color(roles.success) }
    var info: Color { Self.color(roles.info) }
    /// A warning banner's background.
    var warningSoft: Color { Self.color(roles.warningSoft) }

    // MARK: Shapes (§5)
    /// Buttons, fields and small selections.
    var control: AnyShape { AnyShape(RoundedRectangle(cornerRadius: skin.controlRadius, style: .continuous)) }
    /// Cards and floating panels.
    var panel: AnyShape { AnyShape(RoundedRectangle(cornerRadius: skin.panelRadius, style: .continuous)) }
    /// Navigation, steps and badges: a capsule on Cristal.
    var pill: AnyShape { skin.pillRadius >= 100 ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: skin.pillRadius, style: .continuous)) }

    // MARK: Type (§6): the skin picks the family, the view picks the role.
    private var displayFamily: String? {
        switch skin {
        case .glass: return nil
        case .classicMac: return "Silom"
        case .terminal: return "Menlo-Bold"
        case .win9x: return "Tahoma Bold"
        case .gothic: return "Luminari"
        }
    }
    /// Wordmark and large titles. Cristal keeps the serif nüün always had.
    func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        guard let family = displayFamily else { return .system(size: size, weight: weight, design: .serif) }
        return .custom(family, size: size)
    }
    /// Section headings at a text style, so Dynamic Type still scales them.
    func heading(_ style: Font.TextStyle, weight: Font.Weight = .semibold) -> Font {
        guard let family = displayFamily else { return .system(style, design: .serif).weight(weight) }
        let size: CGFloat = switch style { case .title: 22; case .title2: 17; case .title3: 15; default: 13 }
        return .custom(family, size: size, relativeTo: style)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = CreatorPalette(dark: false, hue: CreatorPalette.defaultHue, saturation: CreatorPalette.defaultSaturation, brightness: 1)
}
extension EnvironmentValues {
    var creatorPalette: CreatorPalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

@MainActor private final class ThemeWindowProbe: NSView {
    var palette = PaletteKey.defaultValue
    var followsSystem = false
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
    func apply() {
        guard let window else { return }
        window.appearance = followsSystem ? nil : NSAppearance(named: palette.dark ? .darkAqua : .aqua)
        window.backgroundColor = palette.canvasNS
        window.titlebarAppearsTransparent = true
        window.isOpaque = true
        window.hasShadow = true
    }
}
private struct WindowTheme: NSViewRepresentable {
    let palette: CreatorPalette
    let followsSystem: Bool
    func makeNSView(context: Context) -> ThemeWindowProbe { let view = ThemeWindowProbe(); view.palette = palette; view.followsSystem = followsSystem; return view }
    func updateNSView(_ view: ThemeWindowProbe, context: Context) { view.palette = palette; view.followsSystem = followsSystem; view.apply() }
}

// Buttons and text fields are the core's `Nu9veButtonStyle` and `Nu9veTextFieldStyle` (nu9ve-theme-v1 §8, Nu9vePeriod),
// fed by `\.skinControls` at the root (`CreatorAppearance`). Until 2026-12-08 nüün drew its own copies here.

/// Floating controls: Liquid Glass on Cristal (macOS 26), and each period skin's own surface.
struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    /// Glass is composited by the window server; offscreen QA renders draw the fallback instead.
    static var offscreenQA: Bool {
        #if DEBUG
        ["--qa-finals", "--qa-closeout", "--qa-simple"].contains { CommandLine.arguments.contains($0) }
        #else
        false
        #endif
    }
    @Environment(\.creatorPalette) private var palette
    func body(content: Content) -> some View {
        switch palette.skin {
        case .glass:
            if #available(macOS 26.0, *), !GlassSurface<Rectangle>.offscreenQA {
                content.glassEffect(.regular.tint(palette.canvas.opacity(0.35)), in: shape)
            } else {
                content.background(palette.surface.opacity(0.95), in: shape).overlay(shape.stroke(palette.line.opacity(0.5)))
            }
        case .terminal:
            content.background(palette.surface, in: shape).overlay(shape.stroke(palette.line, lineWidth: 1))
        case .classicMac:
            // A 1-bit window: white, black rule and a hard drop shadow.
            content.background(palette.surface, in: shape).overlay(shape.stroke(palette.ink, lineWidth: 1))
                .background(shape.fill(palette.ink).offset(x: 2, y: 2))
        case .win9x:
            content.background(palette.canvas).overlay(Win9xBevel())
        case .gothic:
            content.background(palette.surface, in: shape).overlay(shape.stroke(palette.line, lineWidth: 1))
                .overlay(shape.stroke(palette.accent.opacity(0.35), lineWidth: 0.5).padding(2))
        }
    }
}

/// Lists sit directly on the canvas; only fields and floating bars are raised.
struct CreatorListSurface: ViewModifier {
    func body(content: Content) -> some View { content.scrollContentBackground(.hidden).alternatingRowBackgrounds(.disabled) }
}

struct CreatorAppearance: ViewModifier {
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // nu9ve-theme-v1 §4: the whole Apariencia in one record (`NuunAppearance`, 2026-12-08).
    @AppStorage(NuunAppearance.key) private var saved = Data()
    func body(content: Content) -> some View {
        let record = NuunAppearance.record(saved)
        let skin = record.catalogSkin ?? .glass
        // A skin that fixes its mode wins; in Sistema a period skin starts in its own (a tinted Macintosh in light
        // paper). Light or dark chosen by hand still wins where the skin allows it (`AppearanceRecord.isDark`).
        let palette = CreatorPalette(record, systemDark: systemScheme == .dark)
        let followsSystem = record.followsSystem && skin.forcedDark(era: record.era) == nil
        content
            .buttonStyle(Nu9veButtonStyle())
            .textFieldStyle(Nu9veTextFieldStyle())
            .tint(palette.accentText)
            .foregroundStyle(palette.ink)
            // Terminal sets every system text style in the monospaced design, not only headings.
            .fontDesign(skin == .terminal ? .monospaced : nil)
            .overlay { if skin == .terminal { Scanlines().ignoresSafeArea() } }
            .background(SkinAtmosphere().ignoresSafeArea())
            .background(palette.canvas.ignoresSafeArea())
            .background(WindowTheme(palette: palette, followsSystem: followsSystem))
            .toolbarBackground(palette.canvas, for: .windowToolbar)
            .environment(\.creatorPalette, palette)
            .environment(\.skinMotion, reduceMotion || PeriodEra(skin) != nil ? nil : .easeInOut(duration: 0.18))
            // nu9ve-theme-v1 §8: the core's buttons, fields and skin cards read these two.
            .environment(\.skinControls, SkinControlColors(skin: skin, roles: palette.roles))
            .environment(\.skinSurface, SkinSurface(skin: skin, roles: palette.roles))
            .environment(\.skinHeadingFont, palette.heading(.headline))
            .environment(\.actionProgressStyle, ActionProgressStyle(palette))
            .preferredColorScheme(followsSystem ? nil : palette.dark ? .dark : .light)
    }
}

struct AppearanceSettings: View {
    @Environment(\.creatorPalette) private var palette
    @AppStorage(NuunAppearance.key) private var saved = Data()
    private var record: AppearanceRecord { NuunAppearance.record(saved) }
    private func change(_ edit: (inout AppearanceRecord) -> Void) { var next = record; edit(&next); saved = next.data }
    private func field<T>(_ path: WritableKeyPath<AppearanceRecord, T>) -> Binding<T> {
        Binding(get: { record[keyPath: path] }, set: { value in change { $0[keyPath: path] = value } })
    }
    private var era: ThemeEra { record.era }
    // The record keeps the color as #RRGGBB; the sliders keep their own exact position while they move.
    @State private var hue = CreatorPalette.defaultHue
    @State private var saturation = CreatorPalette.defaultSaturation
    @State private var brightness = 1.0
    private enum Channel { case hue, saturation, brightness }
    private func slider(_ channel: Channel) -> Binding<Double> {
        Binding(get: {
            switch channel { case .hue: hue; case .saturation: saturation; case .brightness: brightness }
        }, set: { new in
            var (h, s, v) = (hue, saturation, brightness)
            switch channel { case .hue: h = new; hue = new; case .saturation: s = new; saturation = new; case .brightness: v = new; brightness = new }
            change { $0.base = .hsv(h, s, v) }
        })
    }
    private func readColor() {
        let hsv = record.base.hsv
        hue = hsv.hue; saturation = hsv.saturation; brightness = max(0.15, hsv.value)
    }
    var body: some View {
        SettingsPage("Apariencia", symbol: "paintpalette", id: "appearance",
                     parts: [SkinTab("skin", "Skin"), SkinTab("color", "Color"), SkinTab("icon", "Ícono"), SkinTab("sounds", "Sonidos")]) { part in
            switch part {
            case "color": colorPart
            case "icon": iconPicker
            // nu9ve-sound-v1 §7, by the core. nüün has no haptic responses, so «Háptica» is not offered.
            case "sounds": SoundSettingsRows(sounds: .nuun, appName: "nüün")
            default: skinPart
            }
        }
        .onAppear(perform: readColor)
    }

    @ViewBuilder private var skinPart: some View {
        SkinPicker(skinID: field(\.skin), base: record.base, dark: palette.dark, era: era)
        if palette.skin.hasEra {
            // nu9ve-theme-v1 §4 «Época»: only Macintosh and Windows 9x; the skin's measures never change.
            HStack(spacing: 8) {
                Text("Época").foregroundStyle(.secondary)
                SkinTabs("Época", selection: field(\.era), tabs: [SkinTab(ThemeEra.original, "Original"), SkinTab(ThemeEra.tinted, "Con tu color")]).fixedSize()
            }
            Text(era == .tinted ? "El papel, las reglas y la tinta salen de tu color, y sigue tu tema claro u oscuro."
                                : "La paleta de la época, siempre clara; tu color queda en el acento.")
                .font(.caption).foregroundStyle(palette.muted)
        }
    }

    @ViewBuilder private var colorPart: some View {
        HStack(spacing: 8) {
            Text("Tema").foregroundStyle(.secondary)
            SkinTabs("Tema", selection: field(\.mode), tabs: [SkinTab(AppearanceMode.light, "Claro", symbol: "sun.max"),
                                                              SkinTab(AppearanceMode.dark, "Oscuro", symbol: "moon"),
                                                              SkinTab(AppearanceMode.system, "Sistema", symbol: "circle.lefthalf.filled")])
                .fixedSize().disabled(palette.skin.forcedDark(era: era) != nil)
        }
        if let forced = palette.skin.forcedDark(era: era) {
            Text(forced ? "\(palette.skin.name) siempre es oscuro; tu tema vuelve al elegir otro skin." : "\(palette.skin.name) siempre es claro; tu tema vuelve al elegir otro skin.")
                .font(.caption).foregroundStyle(palette.muted)
        }
        Divider()
        HStack(spacing: 6) {
            Text("Color base").font(palette.heading(.headline))
            SettingsInfo("El color base coordina fondo, superficies, controles y barra de título.")
            Spacer()
            palette.control.fill(palette.accent).frame(width: 32, height: 22).accessibilityHidden(true)
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(NuunTheme.presets) { preset in
                let selected = palette.roles.seed.hex == preset.hex
                Button { apply(preset) } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4).fill(Color(.sRGB, red: preset.color.red, green: preset.color.green, blue: preset.color.blue))
                            .frame(width: 16, height: 16)
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.line, lineWidth: 1))
                        Text(verbatim: preset.name).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(selected ? palette.accentSoft : .clear, in: palette.control)
                    .contentShape(palette.control)
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: preset.hex))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            SettingsRow("Matiz (H)") { Slider(value: slider(.hue), in: 0...1) }
            SettingsRow("Saturación (S)") { Slider(value: slider(.saturation), in: 0...1) }
            SettingsRow("Brillo (V)") { Slider(value: slider(.brightness), in: 0.15...1) }
        }
        Button("Restaurar claro · #FFBB5C") {
            change { $0.mode = .light; $0.skin = ThemeSkin.glass.rawValue; $0.base = NuunAppearance.defaults.base }
            readColor()
        }
    }
    /// Ícono: the two icons side by side, applied at once (§5). A build from source has neither image and
    /// shows the names only.
    private var iconPicker: some View {
        let chosen = record.icon
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ForEach(AppIconStyle.allCases, id: \.self) { style in
                    let image = style == .original ? AppIcons.original : AppIcons.bender
                    Button { change { $0.icon = style }; AppIcons.apply() } label: {
                        VStack(spacing: 4) {
                            if let image {
                                Image(nsImage: image).resizable().interpolation(.high).frame(width: 56, height: 56)
                            }
                            Text(verbatim: style == .bender ? "MediaBender" : "nüün").font(.caption)
                        }
                        .padding(6)
                        .background(chosen == style ? palette.accentSoft : .clear, in: palette.control)
                        .overlay(palette.control.stroke(chosen == style ? palette.accent : palette.line, lineWidth: chosen == style ? 2 : 1))
                        .contentShape(palette.control)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: style.title))
                    .accessibilityAddTraits(chosen == style ? .isSelected : [])
                }
            }
            Text("Se ve en el Dock y al cambiar de app mientras nüün está abierta; Finder muestra siempre MediaBender.")
                .font(.caption).foregroundStyle(palette.muted)
        }
    }

    /// A preset only moves the color; light/dark stays the user's choice.
    private func apply(_ preset: ThemePreset) {
        let hsv = preset.color.hsv
        hue = hsv.hue; saturation = hsv.saturation; brightness = max(0.15, hsv.value)
        change { $0.base = preset.color }
    }
}

/// Optional skins for people who like to set up their space. Each card is drawn with its own skin.
private struct SkinPicker: View {
    @Environment(\.creatorPalette) private var palette
    @Binding var skinID: String
    let base: ThemeColor, dark: Bool
    var era: ThemeEra = .original
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cristal es el de todos los días. Los demás cambian la ventana completa: barra, controles, botones y letra de títulos.")
                .font(.caption).foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(ThemeSkin.allCases) { skin in
                    // The core's card (NuMacShell, 2026-12-08): the skin's own palette inside, the window's frame
                    // around it from `\.skinSurface`.
                    let roles = CreatorPalette(skin: skin, dark: dark, base: base, era: era).roles
                    SkinCard(LocalizedStringKey(skin.name), skin: skin, roles: roles, selected: skin.rawValue == skinID,
                             summary: LocalizedStringKey(skin.summary)) { skinID = skin.rawValue }
                }
            }
        }
    }
}

/// A choice among a few named options, drawn by the skin. The system's pop-up button is an AppKit control: it keeps
/// the system font and its own colors, and on the period skins its title could not be read (reported by the user,
/// 2026-12-01). This one is a skin button that opens a list in a popover.
struct SkinSelect: View {
    @Environment(\.creatorPalette) private var palette
    let title: LocalizedStringKey
    @Binding var selection: String
    let options: [(id: String, label: String)]
    var minWidth: CGFloat = 150
    @State private var open = false
    private var current: String { options.first { $0.id == selection }?.label ?? selection }
    var body: some View {
        HStack(spacing: 8) {
            if title != "" { Text(title) }
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Text(verbatim: current).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .frame(minWidth: minWidth, alignment: .leading)
            }
            .fixedSize()
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(verbatim: current))
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(options, id: \.id) { option in
                        Button {
                            selection = option.id
                            open = false
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark").font(.caption.weight(.bold)).opacity(option.id == selection ? 1 : 0)
                                Text(verbatim: option.label).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(option.id == selection ? palette.accentSoft : .clear, in: palette.control)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(option.id == selection ? .isSelected : [])
                    }
                }
                .padding(6).frame(minWidth: minWidth + 40)
                .foregroundStyle(palette.ink)
                .background(palette.surface)
            }
        }
    }
}
