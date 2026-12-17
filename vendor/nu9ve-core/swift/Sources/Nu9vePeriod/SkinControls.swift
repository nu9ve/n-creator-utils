import Nu9veTheme
import SwiftUI

// nu9ve-theme-v1 §8 «Botones»: one filled primary per view, light secondaries with a faint `line`, `danger` for the
// destructive, radii from the skin. Each catalog skin draws its era's button with the same roles.

/// The skin and the colors of buttons and text fields. Set once at the root with
/// `.environment(\.skinControls, SkinControlColors(skin: skin, roles: roles))`; `Nu9veButtonStyle` and
/// `Nu9veTextFieldStyle` read it. An app's own skin (outside the catalog) builds one with the memberwise initializer,
/// the catalog skin closest to its look and its own radius.
public struct SkinControlColors: Equatable, Sendable {
    /// Which era's button is drawn: one of the catalog's five.
    public var skin: ThemeSkin
    public var canvas: Color
    public var surface: Color
    public var raised: Color
    /// `line` with the skin's opacity for its mode (`ThemeSkin.lineOpacity`).
    public var line: Color
    public var ink: Color
    public var accent: Color
    public var onAccent: Color
    public var accentText: Color
    public var danger: Color
    /// Secondary text: a count, a hint (`muted`).
    public var muted: Color
    /// The states of a banner as text or icon, and their backgrounds (nu9ve-theme-v1 §2).
    public var warning: Color
    public var info: Color
    public var success: Color
    public var dangerSoft: Color
    public var warningSoft: Color
    public var infoSoft: Color
    public var successSoft: Color
    /// The radius of buttons and fields (`ThemeSkin.controlRadius`).
    public var controlRadius: Double
    /// Windows 9x's bevel: the roles' `canvas`, `raised` and `line`.
    public var bevel: Win9xBevel.Palette

    public init(skin: ThemeSkin, canvas: Color, surface: Color, raised: Color, line: Color, ink: Color, accent: Color,
                onAccent: Color, accentText: Color, danger: Color, controlRadius: Double,
                bevel: Win9xBevel.Palette = .original, muted: Color? = nil, warning: Color? = nil, info: Color? = nil,
                dangerSoft: Color? = nil, warningSoft: Color? = nil, infoSoft: Color? = nil,
                success: Color? = nil, successSoft: Color? = nil) {
        self.skin = skin
        self.canvas = canvas
        self.surface = surface
        self.raised = raised
        self.line = line
        self.ink = ink
        self.accent = accent
        self.onAccent = onAccent
        self.accentText = accentText
        self.danger = danger
        // A skin of its own that leaves them out still reads: ink faded, danger and the accent (success too), on
        // its surface.
        self.muted = muted ?? ink.opacity(0.7)
        self.warning = warning ?? danger
        self.info = info ?? accentText
        self.dangerSoft = dangerSoft ?? surface
        self.warningSoft = warningSoft ?? surface
        self.infoSoft = infoSoft ?? surface
        self.success = success ?? accentText
        self.successSoft = successSoft ?? surface
        self.controlRadius = controlRadius
        self.bevel = bevel
    }

    /// From a catalog skin and its roles.
    public init(skin: ThemeSkin, roles: ThemeRoles) {
        func color(_ c: ThemeColor) -> Color { Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: 1) }
        let opacity = roles.dark ? skin.lineOpacity.dark : skin.lineOpacity.light
        self.init(skin: skin, canvas: color(roles.canvas), surface: color(roles.surface), raised: color(roles.raised),
                  line: color(roles.line).opacity(opacity), ink: color(roles.ink), accent: color(roles.accent),
                  onAccent: color(roles.onAccent), accentText: color(roles.accentText), danger: color(roles.danger),
                  controlRadius: skin.controlRadius, bevel: Win9xBevel.Palette(roles), muted: color(roles.muted),
                  warning: color(roles.warning), info: color(roles.info), dangerSoft: color(roles.dangerSoft),
                  warningSoft: color(roles.warningSoft), infoSoft: color(roles.infoSoft), success: color(roles.success),
                  successSoft: color(roles.successSoft))
    }

    /// Glass with a neutral blue, for previews and for an app that has not set its own.
    public static let fallback = SkinControlColors(
        skin: .glass, roles: ThemeRoles(skin: .glass, dark: false, base: ThemeColor(hex: "#2F78D6") ?? .white))

    /// Buttons and fields: a rounded rectangle of `controlRadius`.
    public var control: RoundedRectangle { RoundedRectangle(cornerRadius: controlRadius, style: .continuous) }

    /// A button's padding: 8 × 3 pt at the small and mini sizes, 11 × 5 pt otherwise.
    nonisolated public static func buttonPadding(small: Bool) -> EdgeInsets {
        small ? EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8) : EdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
    }
}

extension EnvironmentValues {
    /// The colors of `Nu9veButtonStyle` and `Nu9veTextFieldStyle` below.
    @Entry public var skinControls: SkinControlColors = .fallback
}

/// A button drawn by its skin (nu9ve-theme-v1 §8): `prominent` is the view's one filled primary; a `.destructive` role
/// takes `danger`. Disabled, it fades to 40 %.
///
/// - Cristal: `surface` at 75 % with a faint `line`; the primary filled with `accent`.
/// - Macintosh: `surface` with a 1 pt `ink` border, inverted while pressed; the primary in `accentText` with the
///   period's heavy outer ring.
/// - Windows 9x: the face with a raised bevel, sunken and moved 1 pt while pressed; the primary with a black frame.
/// - Terminal: inverse video, the primary and a pressed button lit with `accent`.
/// - Gótico: `surface` with a `line` and an inner rule 2 pt inside; the primary filled with `accent`.
public struct Nu9veButtonStyle: ButtonStyle {
    var prominent: Bool
    @Environment(\.skinControls) private var colors
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlSize) private var size

    public init(prominent: Bool = false) {
        self.prominent = prominent
    }

    public func makeBody(configuration: Configuration) -> some View {
        let c = colors
        let pressed = configuration.isPressed
        let destructive = configuration.role == .destructive
        let shape = c.control
        let label = configuration.label
            .fontWeight(prominent ? .semibold : .regular)
            .padding(SkinControlColors.buttonPadding(small: size == .small || size == .mini))
            .contentShape(shape)
        return Group {
            switch c.skin {
            case .classicMac:
                label
                    .foregroundStyle(pressed ? c.surface : destructive ? c.danger : (prominent ? c.accentText : c.ink))
                    .background(pressed ? c.ink : c.surface, in: shape)
                    .overlay(shape.stroke(c.ink, lineWidth: 1))
                    .padding(prominent ? 3 : 0)
                    .overlay { if prominent { RoundedRectangle(cornerRadius: c.controlRadius + 3).stroke(c.ink, lineWidth: 2) } }
            case .win9x:
                label
                    .foregroundStyle(destructive ? c.danger : c.ink)
                    .offset(x: pressed ? 1 : 0, y: pressed ? 1 : 0)
                    .background(c.canvas)
                    .overlay(Win9xBevel(isRaised: !pressed, palette: c.bevel))
                    .overlay { if prominent { Rectangle().stroke(Color.black, lineWidth: 1).padding(-1) } }
            case .terminal:
                let lit = prominent || pressed
                label
                    .foregroundStyle(destructive ? c.danger : (lit ? c.onAccent : c.ink))
                    .background(lit ? c.accent : c.canvas, in: shape)
                    .overlay(shape.stroke(prominent ? c.accent : c.line, lineWidth: 1))
            case .gothic:
                label
                    .foregroundStyle(destructive ? c.danger : (prominent ? c.onAccent : c.ink))
                    .background(prominent ? c.accent : (pressed ? c.raised : c.surface), in: shape)
                    .overlay(shape.stroke(prominent ? c.ink.opacity(0.35) : c.line, lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: c.controlRadius).inset(by: 2)
                        .stroke(c.line.opacity(prominent ? 0 : 0.35), lineWidth: 0.5))
                    .opacity(pressed ? 0.8 : 1)
            case .glass:
                label
                    .foregroundStyle(destructive ? c.danger : (prominent ? c.onAccent : c.ink))
                    .background(prominent ? c.accent : (pressed ? c.raised : c.surface.opacity(0.75)), in: shape)
                    .overlay(shape.stroke(c.line.opacity(prominent ? 0.9 : 0.5), lineWidth: 1))
                    .opacity(pressed ? 0.8 : 1)
            }
        }
        .opacity(enabled ? 1 : 0.4)
    }
}

/// A text field drawn by its skin: in Windows 9x on `surface` (white in the original era) with a sunken bevel;
/// elsewhere on `raised` (`surface` in Cristal) with a 1 pt `line`, in the skin's radius.
public struct Nu9veTextFieldStyle: @MainActor TextFieldStyle {
    @Environment(\.skinControls) private var colors

    public init() {}

    // TextFieldStyle is not isolated to the main actor, unlike ButtonStyle; the conformance is, so its views can be built.
    @MainActor public func _body(configuration: TextField<Self._Label>) -> some View {
        let c = colors
        let field = configuration.textFieldStyle(.plain).padding(.horizontal, 8).padding(.vertical, 5)
        return Group {
            if c.skin == .win9x {
                field.background(c.surface).overlay(Win9xBevel(isRaised: false, palette: c.bevel))
            } else {
                field.background(c.skin == .glass ? c.surface : c.raised, in: c.control)
                    .overlay(c.control.stroke(c.line, lineWidth: 1))
            }
        }
    }
}
