import Nu9veTheme
import SwiftUI

/// What a banner says: an error, a warning, information, an action that went well or something still loading
/// (nu9ve-theme-v1 §8, «Avisos»).
public enum Nu9veBannerRole: String, CaseIterable, Sendable {
    case danger, warning, info, success
    /// What the view waits for, in the place where it will be. Neutral: loading is not a state of the content.
    case loading

    /// The icon: a different shape per role, so the role never depends on color alone. `loading` draws the system's
    /// spinner instead; its symbol is for a place that cannot move.
    public var symbol: String {
        switch self {
        case .danger: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .loading: "hourglass"
        }
    }

    /// What VoiceOver says before the message.
    public var spokenName: LocalizedStringResource {
        switch self {
        case .danger: "Error"
        case .warning: "Aviso"
        case .info: "Información"
        case .success: "Hecho"
        case .loading: "Cargando"
        }
    }

    /// The role as text or icon, and the banner's background, in these colors.
    public func colors(in c: SkinControlColors) -> (text: Color, fill: Color) {
        switch self {
        case .danger: (c.danger, c.dangerSoft)
        case .warning: (c.warning, c.warningSoft)
        case .info: (c.info, c.infoSoft)
        case .success: (c.success, c.successSoft)
        case .loading: (c.muted, c.raised)
        }
    }
}

/// The one action of a banner or an empty state, drawn as a skin button.
public struct Nu9veInlineAction {
    public var title: LocalizedStringKey
    public var perform: @MainActor () -> Void

    public init(_ title: LocalizedStringKey, perform: @escaping @MainActor () -> Void) {
        self.title = title
        self.perform = perform
    }
}

/// An error, warning, information, success or loading banner drawn by its skin, with an optional action and close.
///
/// The message is selectable and wraps; the icon changes shape by role; VoiceOver reads «Error: <message>» and
/// then the action and the close as buttons. `loading` has a spinner for an icon and its message in `muted`.
///
/// - Cristal: the role's soft background in the skin's radius with a 1 pt line of the role at 35 %.
/// - Macintosh: `surface` with a 1 pt `ink` border and the period's hard 2 pt shadow.
/// - Windows 9x: the face with a raised bevel.
/// - Terminal: `canvas` framed with 1 pt of the role.
/// - Gótico: the soft background with `line` and an inner rule of the role 2 pt inside.
public struct Nu9veBanner: View {
    var role: Nu9veBannerRole
    var message: String
    var action: Nu9veInlineAction?
    var onClose: (@MainActor () -> Void)?
    @Environment(\.skinControls) private var colors

    public init(_ role: Nu9veBannerRole, message: String, action: Nu9veInlineAction? = nil,
                onClose: (@MainActor () -> Void)? = nil) {
        self.role = role
        self.message = message
        self.action = action
        self.onClose = onClose
    }

    public var body: some View {
        let c = colors
        let tone = role.colors(in: c)
        let radius = c.controlRadius + (c.controlRadius > 0 ? 2 : 0)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if role == .loading {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                } else {
                    Image(systemName: role.symbol).foregroundStyle(tone.text).accessibilityHidden(true)
                }
                Text(verbatim: message).font(.callout).foregroundStyle(role == .loading ? c.muted : c.ink)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(Text(role.spokenName)): \(message)"))
            Spacer(minLength: 0)
            if let action {
                Button(action.title) { action.perform() }.buttonStyle(Nu9veButtonStyle()).controlSize(.small)
            }
            if let onClose {
                Button { onClose() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(c.ink.opacity(0.75))
                        .padding(4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text("Descartar"))
                .accessibilityLabel(Text("Descartar"))
            }
        }
        .padding(10)
        .background {
            switch c.skin {
            case .classicMac:
                shape.fill(c.ink).offset(x: 2, y: 2)
                shape.fill(c.surface).overlay(shape.stroke(c.ink, lineWidth: 1))
            case .win9x:
                Rectangle().fill(c.canvas).overlay(Win9xBevel(isRaised: true, palette: c.bevel))
            case .terminal:
                shape.fill(c.canvas).overlay(shape.strokeBorder(tone.text, lineWidth: 1))
            case .gothic:
                shape.fill(tone.fill).overlay(shape.stroke(c.line, lineWidth: 1))
                    .overlay(shape.inset(by: 2).stroke(tone.text.opacity(0.35), lineWidth: 0.5))
            case .glass:
                shape.fill(tone.fill).overlay(shape.strokeBorder(tone.text.opacity(0.35), lineWidth: 1))
            }
        }
        .padding(.trailing, c.skin == .classicMac ? 2 : 0)
        .padding(.bottom, c.skin == .classicMac ? 2 : 0)
        .accessibilityElement(children: .contain)
    }
}
