#if os(macOS)
import Nu9vePeriod
import Nu9veTheme
import SwiftUI

// nu9ve-theme-v1 §4 «Conviene»: each skin card in Ajustes → Apariencia is painted with its own palette. The card
// is the skin's preview; the frame around it, plain or selected, is the window's.

/// What a skin card takes from the skin it shows: its colors, its shapes and the face of its name.
///
/// `init(skin:roles:)` gives the look of a catalog skin. An app's own skin, outside the catalog, builds one with
/// `init(canvas:…)` from its palette.
public struct SkinCardLook {
    /// The card's body.
    public var canvas: Color
    /// The name and the middle sample.
    public var ink: Color
    /// The third sample.
    public var muted: Color
    /// The first sample's fill and its text.
    public var accent: Color
    public var onAccent: Color
    /// The middle sample's fill.
    public var accentSoft: Color
    /// The card's outline: the skin's panel.
    public var panel: AnyShape
    /// The samples' shape: the skin's control.
    public var swatch: AnyShape
    /// The skin's name, in the skin's display face.
    public var titleFont: Font
    /// Terminal's `Scanlines` over the body.
    public var scanlines: Bool

    public init(canvas: Color, ink: Color, muted: Color, accent: Color, onAccent: Color, accentSoft: Color,
                panel: AnyShape, swatch: AnyShape, titleFont: Font = .system(size: 15, weight: .semibold),
                scanlines: Bool = false) {
        self.canvas = canvas
        self.ink = ink
        self.muted = muted
        self.accent = accent
        self.onAccent = onAccent
        self.accentSoft = accentSoft
        self.panel = panel
        self.swatch = swatch
        self.titleFont = titleFont
        self.scanlines = scanlines
    }

    /// A catalog skin with its roles: the panel and control radii of §5, the period's face for the commons and
    /// Gótico, and the scanlines on Terminal. `titleFont` replaces the face: an app's original keeps its own.
    public init(skin: ThemeSkin, roles: ThemeRoles, titleFont: Font? = nil) {
        func shape(_ radius: Double) -> AnyShape { AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)) }
        self.init(
            canvas: PeriodBarColors.color(roles.canvas),
            ink: PeriodBarColors.color(roles.ink),
            muted: PeriodBarColors.color(roles.muted),
            accent: PeriodBarColors.color(roles.accent),
            onAccent: PeriodBarColors.color(roles.onAccent),
            accentSoft: PeriodBarColors.color(roles.accentSoft),
            panel: shape(skin.panelRadius),
            swatch: shape(skin.controlRadius),
            titleFont: titleFont ?? Self.titleFont(for: skin),
            scanlines: skin == .terminal
        )
    }

    /// The display face of a catalog skin: Silom, Tahoma Bold, Menlo Bold and Luminari, the ones of the period bar;
    /// the system's semibold for Cristal.
    public static func titleFont(for skin: ThemeSkin, size: CGFloat = 15) -> Font {
        switch skin {
        case .glass: .system(size: size, weight: .semibold)
        case .classicMac: .custom("Silom", size: size)
        case .win9x: .custom("Tahoma Bold", size: size)
        case .terminal: .custom("Menlo-Bold", size: size)
        case .gothic: .custom("Luminari", size: size)
        }
    }
}

/// The strip at the top of a catalog skin's card: the period bar's background for the three commons
/// (`PeriodBarBackground`), Gótico's lintel (a gradient from `surface` to `canvas` over a `line` and an accent rule)
/// and the canvas for Cristal.
public struct SkinCardStrip: View {
    let skin: ThemeSkin
    let roles: ThemeRoles

    public init(skin: ThemeSkin, roles: ThemeRoles) {
        self.skin = skin
        self.roles = roles
    }

    public var body: some View {
        Group {
            if let era = PeriodEra(skin) {
                PeriodBarBackground(era: era, colors: PeriodBarColors(roles))
            } else if skin == .gothic {
                let line = PeriodBarColors.color(roles.line).opacity(roles.dark ? skin.lineOpacity.dark : skin.lineOpacity.light)
                LinearGradient(colors: [PeriodBarColors.color(roles.surface), PeriodBarColors.color(roles.canvas)],
                               startPoint: .top, endPoint: .bottom)
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 2) {
                            Rectangle().fill(line).frame(height: 1)
                            Rectangle().fill(PeriodBarColors.color(roles.accent).opacity(0.5)).frame(height: 1)
                        }
                    }
            } else {
                PeriodBarColors.color(roles.canvas)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A skin's card in Ajustes → Apariencia: a 14 pt strip of its bar, its name in its display face and three samples
/// (the accent, the soft accent and muted text), all in the skin's own palette. A click calls `action`.
///
/// The frame is the window's, not the card's: `accent` (2.5 pt) when selected and `line` (1 pt) otherwise, from the
/// environment's `skinSurface`; without one, the tint and the system's separator. `title` and `summary` are keys the
/// app translates; the summary is the tooltip and the VoiceOver hint, and the card says it is selected.
///
/// ```swift
/// LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], alignment: .leading, spacing: 10) {
///     ForEach(ThemeSkin.allCases) { skin in
///         SkinCard("Terminal", skin: skin, roles: preview(skin), selected: skin == current, summary: "Fósforo…") {
///             choose(skin)
///         }
///     }
/// }
/// ```
public struct SkinCard<Strip: View, Accessory: View>: View {
    let title: LocalizedStringKey
    let summary: LocalizedStringKey?
    let look: SkinCardLook
    let selected: Bool
    let action: () -> Void
    let strip: Strip
    let accessory: Accessory
    @Environment(\.skinSurface) private var window

    /// The strip's height.
    public static var stripHeight: CGFloat { 14 }

    /// Any skin: its look, its strip and, after the samples, a small view of the app's (for example a swatch of
    /// what every skin keeps the same).
    public init(_ title: LocalizedStringKey, look: SkinCardLook, selected: Bool, summary: LocalizedStringKey? = nil,
                action: @escaping () -> Void, @ViewBuilder strip: () -> Strip, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.summary = summary
        self.look = look
        self.selected = selected
        self.action = action
        self.strip = strip()
        self.accessory = accessory()
    }

    public var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                strip.frame(height: Self.stripHeight)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(look.titleFont).foregroundStyle(look.ink).lineLimit(1)
                    HStack(spacing: 5) {
                        sample(Text(verbatim: "Aa").font(.caption2.weight(.semibold)), ink: look.onAccent, fill: look.accent)
                        sample(Text(verbatim: "Aa").font(.caption2), ink: look.ink, fill: look.accentSoft)
                        Text(verbatim: "Aa").font(.caption2).foregroundStyle(look.muted)
                        Spacer(minLength: 0)
                        accessory
                    }
                    .accessibilityHidden(true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(look.canvas)
                .overlay { if look.scanlines { Scanlines() } }
            }
            .clipShape(look.panel)
            .overlay(frame)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(summary.map { Text($0) } ?? Text(verbatim: ""))
        .accessibilityLabel(Text(title))
        .accessibilityHint(summary.map { Text($0) } ?? Text(verbatim: ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sample(_ text: Text, ink: Color, fill: Color) -> some View {
        text.foregroundStyle(ink).padding(.horizontal, 6).padding(.vertical, 2).background(fill, in: look.swatch)
    }

    @ViewBuilder private var frame: some View {
        let width: CGFloat = selected ? 2.5 : 1
        if let window {
            look.panel.stroke(selected ? window.accent : window.line, lineWidth: width)
        } else if selected {
            look.panel.stroke(.tint, lineWidth: width)
        } else {
            look.panel.stroke(.separator, lineWidth: width)
        }
    }
}

extension SkinCard where Accessory == EmptyView {
    /// Any skin, with its look and its strip.
    public init(_ title: LocalizedStringKey, look: SkinCardLook, selected: Bool, summary: LocalizedStringKey? = nil,
                action: @escaping () -> Void, @ViewBuilder strip: () -> Strip) {
        self.init(title, look: look, selected: selected, summary: summary, action: action, strip: strip) { EmptyView() }
    }
}

extension SkinCard where Strip == SkinCardStrip {
    /// A catalog skin with the roles it would have now: `SkinCardLook(skin:roles:titleFont:)` and `SkinCardStrip`,
    /// with a view of the app's after the samples.
    public init(_ title: LocalizedStringKey, skin: ThemeSkin, roles: ThemeRoles, selected: Bool,
                summary: LocalizedStringKey? = nil, titleFont: Font? = nil, action: @escaping () -> Void,
                @ViewBuilder accessory: () -> Accessory) {
        self.init(title, look: SkinCardLook(skin: skin, roles: roles, titleFont: titleFont), selected: selected,
                  summary: summary, action: action, strip: { SkinCardStrip(skin: skin, roles: roles) }, accessory: accessory)
    }
}

extension SkinCard where Strip == SkinCardStrip, Accessory == EmptyView {
    /// A catalog skin with the roles it would have now.
    public init(_ title: LocalizedStringKey, skin: ThemeSkin, roles: ThemeRoles, selected: Bool,
                summary: LocalizedStringKey? = nil, titleFont: Font? = nil, action: @escaping () -> Void) {
        self.init(title, skin: skin, roles: roles, selected: selected, summary: summary, titleFont: titleFont,
                  action: action) { EmptyView() }
    }
}
#endif
