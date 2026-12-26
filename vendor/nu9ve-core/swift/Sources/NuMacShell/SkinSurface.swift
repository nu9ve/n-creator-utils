#if os(macOS)
import Nu9veTheme
import SwiftUI

/// The colors and measures a skin gives the floating controls of a bar: the navigation capsule, its active
/// item and the app's mark (nu9ve-theme-v1 §8, «Superficie de la navegación»).
///
/// Set once at the root with `.environment(\.skinSurface, SkinSurface(skin:roles:))`; `navigationSurface()` and
/// `navigationItem(selected:)` read it. An app's own skin (an original outside the catalog) builds one with
/// `init(style:…)` and the style closest to its look.
public struct SkinSurface: Equatable, Sendable {
    /// How the capsule is drawn: the catalog's five, by their skin.
    public enum Style: String, Sendable, CaseIterable {
        /// Liquid Glass on macOS 26; before it, `surface` at 95 % with a 1 pt `line` at half.
        case glass
        /// A 1-bit window: `surface`, a 1 pt `ink` rule and a hard drop shadow of `ink`, 2 pt down and right.
        case classicMac
        /// The era's face with a raised 2 px bevel (`Win9xBevel`).
        case win9x
        /// `surface` with a 1 pt `line`.
        case terminal
        /// `surface`, a 1 pt `line` and an inner 0.5 pt rule of `accent` at 35 %, 2 pt inside.
        case gothic
    }

    public var style: Style
    public var canvas: Color
    public var surface: Color
    public var ink: Color
    /// `line` with the skin's opacity for its mode (`ThemeSkin.lineOpacity`).
    public var line: Color
    /// The accent as text (`accentText`): the mark and an accent rule.
    public var accent: Color
    /// The active item's fill.
    public var accentSoft: Color
    /// The radius of the capsule and of the active item (`ThemeSkin.pillRadius`; 999 is a capsule).
    public var pillRadius: Double

    public init(style: Style, canvas: Color, surface: Color, ink: Color, line: Color, accent: Color,
                accentSoft: Color, pillRadius: Double) {
        self.style = style
        self.canvas = canvas
        self.surface = surface
        self.ink = ink
        self.line = line
        self.accent = accent
        self.accentSoft = accentSoft
        self.pillRadius = pillRadius
    }

    /// From a catalog skin and its roles.
    public init(skin: ThemeSkin, roles: ThemeRoles) {
        let opacity = roles.dark ? skin.lineOpacity.dark : skin.lineOpacity.light
        self.init(
            style: Style(rawValue: skin.rawValue) ?? .glass,
            canvas: PeriodBarColors.color(roles.canvas),
            surface: PeriodBarColors.color(roles.surface),
            ink: PeriodBarColors.color(roles.ink),
            line: PeriodBarColors.color(roles.line).opacity(opacity),
            accent: PeriodBarColors.color(roles.accentText),
            accentSoft: PeriodBarColors.color(roles.accentSoft),
            pillRadius: skin.pillRadius
        )
    }

    /// The capsule's shape: a capsule from 999, else a rounded rectangle.
    public var shape: AnyShape {
        pillRadius >= 999 ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: pillRadius, style: .continuous))
    }
}

extension EnvironmentValues {
    /// The surface of the bar's floating controls. Nil: `navigationSurface()` and `navigationItem` draw nothing.
    @Entry public var skinSurface: SkinSurface?
    /// The app's mark (nu9ve-icon-v1 §6), drawn by `PeriodWindowBar` and `PeriodCaption` before the name. Nil: none.
    @Entry public var windowMark: AnyView?
}

extension View {
    /// The app's mark for every period bar below (nu9ve-theme-v1 §8, nu9ve-icon-v1 §6). Set once at the root of
    /// each window. The bar sizes it as tall as the title and tints it through `foregroundStyle`: a mark that
    /// draws with `.foreground` takes the bar's color (white on Windows 9x's caption, `accentText` elsewhere).
    public func windowMark<Mark: View>(@ViewBuilder _ mark: () -> Mark) -> some View {
        environment(\.windowMark, AnyView(mark()))
    }

    /// The navigation's capsule, drawn as the skin says (nu9ve-theme-v1 §8). `glass` false draws the fallback
    /// instead of Liquid Glass, for offscreen captures, which the window server never composites.
    public func navigationSurface(glass: Bool = true) -> some View {
        modifier(NavigationSurfaceModifier(glass: glass))
    }

    /// An item of the navigation: the active one semibold on `accentSoft`, in the capsule's radius.
    public func navigationItem(selected: Bool) -> some View {
        modifier(NavigationItemModifier(selected: selected))
    }
}

struct NavigationSurfaceModifier: ViewModifier {
    let glass: Bool
    @Environment(\.skinSurface) private var surface
    @Environment(\.insidePeriodPlate) private var insidePlate

    func body(content: Content) -> some View {
        if let surface {
            let shape = surface.shape
            switch surface.style {
            case .glass:
                if #available(macOS 26.0, *), glass {
                    content.glassEffect(.regular.tint(surface.canvas.opacity(0.35)), in: shape)
                } else {
                    content.background(surface.surface.opacity(0.95), in: shape).overlay(shape.stroke(surface.line.opacity(0.5)))
                }
            case .classicMac:
                content.background(surface.surface, in: shape).overlay(shape.stroke(surface.ink, lineWidth: 1))
                    .background(shape.fill(surface.ink).offset(x: 2, y: 2))
            case .win9x:
                // On a plate the panel and its bevel are the plate's: one container, one edge.
                if insidePlate { content } else { content.background(surface.canvas).overlay(Win9xBevel()) }
            case .terminal:
                content.background(surface.surface, in: shape).overlay(shape.stroke(surface.line, lineWidth: 1))
            case .gothic:
                content.background(surface.surface, in: shape).overlay(shape.stroke(surface.line, lineWidth: 1))
                    .overlay(shape.stroke(surface.accent.opacity(0.35), lineWidth: 0.5).padding(2))
            }
        } else {
            content
        }
    }
}

struct NavigationItemModifier: ViewModifier {
    let selected: Bool
    @Environment(\.skinSurface) private var surface

    func body(content: Content) -> some View {
        content.fontWeight(selected ? .semibold : .regular)
            .background {
                if selected, let surface { surface.shape.fill(surface.accentSoft) }
            }
    }
}

/// The mark from `windowMark`, as tall as a 12 pt title, before it in a period bar.
struct PeriodMark: View {
    let tint: Color
    @Environment(\.windowMark) private var mark

    var body: some View {
        if let mark {
            mark.frame(width: 14, height: 14).foregroundStyle(tint).accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}
#endif
