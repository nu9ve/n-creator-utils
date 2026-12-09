import Nu9veTheme
import SwiftUI

extension EnvironmentValues {
    /// The `heading` role of nu9ve-theme-v1 §6 for a section title: the app puts its skin's font once at the root.
    @Entry public var skinHeadingFont: Font = .headline
}

/// A section's title with its count, a loading mark and actions on the right (nu9ve-theme-v1 §8, «Secciones»).
///
/// The title is a header for VoiceOver, read with its count («Discos, 3»). The count is in `muted` with monospaced
/// digits: in Terminal between brackets, in Macintosh and Windows 9x in a 1 pt box, elsewhere in a pill of `raised`.
public struct Nu9veSectionHeader<Actions: View>: View {
    var title: Text
    var count: Int?
    var loading: Bool
    var actions: Actions
    @Environment(\.skinControls) private var colors
    @Environment(\.skinHeadingFont) private var font

    public init(_ title: LocalizedStringKey, count: Int? = nil, loading: Bool = false,
                @ViewBuilder actions: () -> Actions) {
        self.title = Text(title)
        self.count = count
        self.loading = loading
        self.actions = actions()
    }

    /// A title that comes from data, shown as is.
    public init(verbatim title: String, count: Int? = nil, loading: Bool = false,
                @ViewBuilder actions: () -> Actions) {
        self.title = Text(verbatim: title)
        self.count = count
        self.loading = loading
        self.actions = actions()
    }

    public var body: some View {
        let c = colors
        return HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                title.font(font).foregroundStyle(c.ink).lineLimit(1)
                if let count { badge(count, c) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(count.map { Text("\(title), \($0)") } ?? title)
            .accessibilityAddTraits(.isHeader)
            if loading {
                ProgressView().controlSize(.small).accessibilityLabel(Text("Cargando"))
            }
            Spacer(minLength: 8)
            actions.controlSize(.small)
        }
    }

    @ViewBuilder private func badge(_ n: Int, _ c: SkinControlColors) -> some View {
        let text = Text(verbatim: "\(n)").font(.caption.monospacedDigit()).foregroundStyle(c.muted)
        switch c.skin {
        case .terminal:
            Text(verbatim: "[\(n)]").font(.caption.monospaced()).foregroundStyle(c.muted)
        case .classicMac, .win9x:
            text.padding(.horizontal, 5).padding(.vertical, 1).overlay(Rectangle().strokeBorder(c.line, lineWidth: 1))
        case .gothic:
            text.padding(.horizontal, 6).padding(.vertical, 1)
                .background(c.raised, in: RoundedRectangle(cornerRadius: c.controlRadius))
                .overlay(RoundedRectangle(cornerRadius: c.controlRadius).strokeBorder(c.line, lineWidth: 1))
        case .glass:
            text.padding(.horizontal, 6).padding(.vertical, 1).background(c.raised, in: Capsule())
        }
    }
}

extension Nu9veSectionHeader where Actions == EmptyView {
    public init(_ title: LocalizedStringKey, count: Int? = nil, loading: Bool = false) {
        self.init(title, count: count, loading: loading) { EmptyView() }
    }

    public init(verbatim title: String, count: Int? = nil, loading: Bool = false) {
        self.init(verbatim: title, count: count, loading: loading) { EmptyView() }
    }
}

/// What an empty list or panel says: an icon, one line and an optional action (nu9ve-theme-v1 §8, «Secciones»).
///
/// Full, it is centered in the space it has, the icon at 28 pt. `compact` is one line at the leading edge, for a
/// panel that folds into its header when it has nothing. The icon is decoration; VoiceOver reads the line.
/// In Terminal the line is monospaced and starts with `>`.
public struct Nu9veEmptyState: View {
    var message: Text
    var systemImage: String
    var action: Nu9veInlineAction?
    var compact: Bool
    @Environment(\.skinControls) private var colors

    public init(_ message: LocalizedStringKey, systemImage: String, action: Nu9veInlineAction? = nil,
                compact: Bool = false) {
        self.message = Text(message)
        self.systemImage = systemImage
        self.action = action
        self.compact = compact
    }

    public init(verbatim message: String, systemImage: String, action: Nu9veInlineAction? = nil,
                compact: Bool = false) {
        self.message = Text(verbatim: message)
        self.systemImage = systemImage
        self.action = action
        self.compact = compact
    }

    public var body: some View {
        let c = colors
        let terminal = c.skin == .terminal
        let line = (terminal ? Text(verbatim: "> ") + message : message)
            .font(terminal ? .callout.monospaced() : .callout).foregroundStyle(c.muted)
        let icon = Image(systemName: systemImage).foregroundStyle(c.muted).accessibilityHidden(true)
        let button = action.map { a in
            Button(a.title) { a.perform() }.buttonStyle(Nu9veButtonStyle()).controlSize(.small)
        }
        if compact {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !terminal { icon.font(.callout) }
                line.lineLimit(1)
                Spacer(minLength: 8)
                button
            }
            .padding(.vertical, 4)
        } else {
            VStack(spacing: 10) {
                if !terminal { icon.font(.system(size: 28)) }
                line.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                button
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
