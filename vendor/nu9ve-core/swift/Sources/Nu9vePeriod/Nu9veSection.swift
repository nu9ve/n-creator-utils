import Nu9veTheme
import SwiftUI

extension EnvironmentValues {
    /// The `heading` role of nu9ve-theme-v1 §6 for a section title: the app puts its skin's font once at the root.
    @Entry public var skinHeadingFont: Font = .headline
}

/// A section's title with its count, a loading mark and actions on the right (nu9ve-theme-v1 §8, «Secciones»), with
/// an optional line under it and an optional ⓘ for what needs more words.
///
/// The title is a header for VoiceOver, read with its count («Discos, 3»). The count is in `muted` with monospaced
/// digits: in Terminal between brackets, in Macintosh and Windows 9x in a 1 pt box, elsewhere in a pill of `raised`.
/// The subtitle is in `muted`, in as many lines as it needs, and VoiceOver reads it after the header.
public struct Nu9veSectionHeader<Actions: View>: View {
    var title: Text
    var count: Int?
    var loading: Bool
    var subtitle: Text?
    var info: Text?
    var actions: Actions
    @Environment(\.skinControls) private var colors
    @Environment(\.skinHeadingFont) private var font

    public init(_ title: LocalizedStringKey, count: Int? = nil, loading: Bool = false,
                subtitle: LocalizedStringKey? = nil, info: LocalizedStringKey? = nil,
                @ViewBuilder actions: () -> Actions) {
        self.title = Text(title)
        self.count = count
        self.loading = loading
        self.subtitle = subtitle.map { Text($0) }
        self.info = info.map { Text($0) }
        self.actions = actions()
    }

    /// A title that comes from data, shown as is; so are the subtitle and the ⓘ.
    public init(verbatim title: String, count: Int? = nil, loading: Bool = false,
                subtitle: String? = nil, info: String? = nil,
                @ViewBuilder actions: () -> Actions) {
        self.title = Text(verbatim: title)
        self.count = count
        self.loading = loading
        self.subtitle = subtitle.map { Text(verbatim: $0) }
        self.info = info.map { Text(verbatim: $0) }
        self.actions = actions()
    }

    public var body: some View {
        let c = colors
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    title.font(font).foregroundStyle(c.ink).lineLimit(1)
                    if let count { badge(count, c) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(count.map { Text("\(title), \($0)") } ?? title)
                .accessibilityAddTraits(.isHeader)
                if let info { Nu9veInfoButton(info) }
                if loading {
                    ProgressView().controlSize(.small).accessibilityLabel(Text("Cargando"))
                }
                Spacer(minLength: 8)
                actions.controlSize(.small)
            }
            if let subtitle {
                subtitle.font(.caption).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            }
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
    public init(_ title: LocalizedStringKey, count: Int? = nil, loading: Bool = false,
                subtitle: LocalizedStringKey? = nil, info: LocalizedStringKey? = nil) {
        self.init(title, count: count, loading: loading, subtitle: subtitle, info: info) { EmptyView() }
    }

    public init(verbatim title: String, count: Int? = nil, loading: Bool = false,
                subtitle: String? = nil, info: String? = nil) {
        self.init(verbatim: title, count: count, loading: loading, subtitle: subtitle, info: info) { EmptyView() }
    }
}

/// The ⓘ that opens an explanation in a popover (nu9ve-theme-v1 §8, «Secciones»): for what the person needs once, not
/// each time. What they need to decide goes in sight, as a subtitle.
public struct Nu9veInfoButton: View {
    var text: Text
    @State private var shown = false
    @Environment(\.skinControls) private var colors

    public init(_ text: LocalizedStringKey) { self.init(Text(text)) }

    /// Text that comes from data, shown as is.
    public init(verbatim text: String) { self.init(Text(verbatim: text)) }

    init(_ text: Text) { self.text = text }

    public var body: some View {
        let c = colors
        return Button { shown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(c.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text("Más información"))
        .accessibilityLabel(Text("Más información"))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            text.font(.callout).foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(14)
                .presentationBackground(c.raised)
        }
    }
}

/// What an empty list or panel says: an icon, one line and an optional action, or a title with its message
/// (nu9ve-theme-v1 §8, «Secciones»).
///
/// Full, it is centered in the space it has, the icon at 28 pt. `compact` is one line at the leading edge, for a
/// panel that folds into its header when it has nothing. The icon is decoration; VoiceOver reads the title and the
/// line together. In Terminal the text is monospaced and starts with `>`.
public struct Nu9veEmptyState: View {
    var title: Text?
    var message: Text
    var systemImage: String
    var action: Nu9veInlineAction?
    var compact: Bool
    @Environment(\.skinControls) private var colors
    @Environment(\.skinHeadingFont) private var font

    public init(_ message: LocalizedStringKey, systemImage: String, action: Nu9veInlineAction? = nil,
                compact: Bool = false) {
        self.init(title: nil, message: Text(message), systemImage: systemImage, action: action, compact: compact)
    }

    public init(verbatim message: String, systemImage: String, action: Nu9veInlineAction? = nil,
                compact: Bool = false) {
        self.init(title: nil, message: Text(verbatim: message), systemImage: systemImage, action: action, compact: compact)
    }

    /// `title` says what there is not; `message`, what will be here and how it comes.
    public init(title: LocalizedStringKey, message: LocalizedStringKey, systemImage: String,
                action: Nu9veInlineAction? = nil, compact: Bool = false) {
        self.init(title: Text(title), message: Text(message), systemImage: systemImage, action: action, compact: compact)
    }

    /// A title and a message that come from data, shown as they are.
    public init(verbatimTitle title: String, message: String, systemImage: String,
                action: Nu9veInlineAction? = nil, compact: Bool = false) {
        self.init(title: Text(verbatim: title), message: Text(verbatim: message), systemImage: systemImage, action: action,
                  compact: compact)
    }

    private init(title: Text?, message: Text, systemImage: String, action: Nu9veInlineAction?, compact: Bool) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.action = action
        self.compact = compact
    }

    public var body: some View {
        let c = colors
        let terminal = c.skin == .terminal
        // Terminal's prompt goes once, before what is read first.
        let line = (terminal && title == nil ? Text(verbatim: "> ") + message : message)
            .font(terminal ? .callout.monospaced() : .callout).foregroundStyle(c.muted)
        let heading = title.map { t in
            (terminal ? Text(verbatim: "> ") + t : t)
                .font(compact ? .callout.weight(.semibold) : font).monospaced(terminal).foregroundStyle(c.ink)
        }
        let icon = Image(systemName: systemImage).foregroundStyle(c.muted).accessibilityHidden(true)
        let button = action.map { a in
            Button(a.title) { a.perform() }.buttonStyle(Nu9veButtonStyle()).controlSize(.small)
        }
        if compact {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !terminal { icon.font(.callout) }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    heading.lineLimit(1).layoutPriority(1)
                    line.lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                button
            }
            .padding(.vertical, 4)
        } else {
            VStack(spacing: 10) {
                if !terminal { icon.font(.system(size: 28)) }
                VStack(spacing: 4) {
                    heading.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    line.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                button
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
