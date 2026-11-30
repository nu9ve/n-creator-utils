/// nu9ve-icon-v1 §5: which of its two icons the app shows. Saved as `icon` in the theme record
/// (nu9ve-theme-v1 §4) and offered in Ajustes → Apariencia → Ícono.
///
/// `bender` is the default and the icon of the bundle; `original` is the app's throwback. A missing or
/// unknown value is `bender`, never an error.
public enum AppIconStyle: String, CaseIterable, Sendable {
    case bender, original

    public static let `default`: AppIconStyle = .bender

    /// The saved id, or the default when it is missing or unknown.
    public init(id: String?) {
        self = id.flatMap(AppIconStyle.init(rawValue:)) ?? .default
    }

    /// The saved id.
    public var id: String { rawValue }

    /// The option's name in Apariencia.
    public var title: String {
        switch self {
        case .bender: "Bender"
        case .original: "Original"
        }
    }
}
