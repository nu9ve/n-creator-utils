import Nu9veTheme
import SwiftUI

// nu9ve-theme-v1 §5: the drawings of the period skins that a window on any platform uses, so a Mac app and an
// iOS app share them. NuMacShell re-exports this module: its API does not change.

extension EnvironmentValues {
    /// The colors of every `Win9xBevel()` below, unless it is given its own. The original silver by default.
    @Entry public var win9xBevel: Win9xBevel.Palette = .original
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
    /// (`Palette.face`).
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

        public init(face: Color = Color(.sRGB, red: 192 / 255, green: 192 / 255, blue: 192 / 255), highlight: Color = .white,
                    lightShadow: Color = Color(.sRGB, red: 128 / 255, green: 128 / 255, blue: 128 / 255),
                    darkShadow: Color = Color(.sRGB, red: 10 / 255, green: 10 / 255, blue: 10 / 255)) {
            self.face = face
            self.highlight = highlight
            self.lightShadow = lightShadow
            self.darkShadow = darkShadow
        }

        /// From the common roles of Windows 9x, in either era.
        public init(_ roles: ThemeRoles) {
            func color(_ c: ThemeColor) -> Color { Color(.sRGB, red: c.red, green: c.green, blue: c.blue) }
            self.init(face: color(roles.canvas), highlight: color(roles.raised), lightShadow: color(roles.line))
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
