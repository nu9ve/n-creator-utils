import Nu9veTheme
import SwiftUI

/// The keys of a command as a keycap drawn by its skin (nu9ve-interaction-v1 §3): over a control as its badge, or in
/// a row of the shortcuts panel. Only the drawing: when it shows, and with which keys, is the app's.
///
/// `dimmed` is a control with nothing in the held layer: the ink and the edge fade and the face stays opaque, so the
/// badge still reads over what it covers and does not change size.
///
/// - Cristal and Gótico: `raised` with a 1 pt `line` in the skin's radius.
/// - Macintosh: a 1-bit box, `ink` on `surface`.
/// - Windows 9x: the face with a raised bevel.
/// - Terminal: `[K]` in `accentText` on `canvas`.
///
/// As a badge it is help and not the only source: hide it from VoiceOver there, and give the keys by `help`.
public struct Nu9veKeycap: View {
    public enum Size: Sendable, Equatable {
        /// Over a control.
        case badge
        /// In a list or a help line.
        case row
    }

    var keys: String
    var dimmed: Bool
    var size: Size
    @Environment(\.skinControls) private var colors

    /// `keys` as they are read, already in the system's glyphs (`⇧⌘E`, `Espacio`).
    public init(_ keys: String, dimmed: Bool = false, size: Size = .badge) {
        self.keys = keys
        self.dimmed = dimmed
        self.size = size
    }

    public var body: some View {
        let c = colors, badge = size == .badge
        let fade = dimmed ? 0.45 : 1
        let shape = RoundedRectangle(cornerRadius: min(c.controlRadius, badge ? 3 : 4), style: .continuous)
        Group {
            if c.skin == .terminal {
                text("[\(keys)]", design: .monospaced).foregroundStyle(c.accentText.opacity(fade))
                    .padding(.horizontal, badge ? 1 : 2)
                    .background(c.canvas)
            } else {
                let cap = text(keys, design: .rounded).foregroundStyle(c.ink.opacity(fade))
                    .padding(.horizontal, badge ? 3 : 5)
                    .frame(minWidth: badge ? 14 : 20, minHeight: badge ? 13 : 18)
                switch c.skin {
                case .classicMac:
                    cap.background(c.surface).overlay(Rectangle().strokeBorder(c.ink.opacity(fade), lineWidth: 1))
                case .win9x:
                    cap.padding(1).background(c.bevel.face)
                        .overlay(Win9xBevel(isRaised: true, palette: c.bevel).opacity(fade))
                default:
                    cap.background(c.raised, in: shape).overlay(shape.strokeBorder(c.line.opacity(fade), lineWidth: 1))
                }
            }
        }
        .fixedSize()
    }

    private func text(_ value: String, design: Font.Design) -> some View {
        Text(verbatim: value).font(.system(size: size == .badge ? 9 : 11, weight: .medium, design: design)).lineLimit(1)
    }
}
