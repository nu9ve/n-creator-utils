import SwiftUI
import NuMacShell
import NuunCore

// The one tab bar of nüün (26 dic 2026, reported by the user): the title bar's navigation followed the skin and every
// bar inside a view was the system's segmented control, which keeps macOS's look on any skin. All of them, the title
// bar's included, are now `SkinTabs`.

private struct SkinMotionKey: EnvironmentKey { static let defaultValue: Animation? = nil }
extension EnvironmentValues {
    /// The short animation of a panel that folds, a tab that changes or a view that arrives. Nil with «Reducir
    /// movimiento» and on Macintosh, Windows 9x and Terminal, whose windows changed at once.
    var skinMotion: Animation? {
        get { self[SkinMotionKey.self] }
        set { self[SkinMotionKey.self] = newValue }
    }
}

struct SkinTab<Value: Hashable>: Identifiable {
    let value: Value
    let title: Text
    var symbol: String?
    /// How many things the tab holds, in a quiet color.
    var count: Int?
    /// What asks for attention, in the accent.
    var badge: Int = 0
    var id: Value { value }
    init(_ value: Value, _ title: LocalizedStringKey, symbol: String? = nil, count: Int? = nil, badge: Int = 0) {
        self.init(value, text: Text(title), symbol: symbol, count: count, badge: badge)
    }
    init(_ value: Value, text: Text, symbol: String? = nil, count: Int? = nil, badge: Int = 0) {
        self.value = value; title = text; self.symbol = symbol; self.count = count; self.badge = badge
    }
}

/// Tabs or a filter among a few options. Where they do not fit, a tab with a symbol keeps only the symbol; the ones
/// without it become one button that opens the list. A title is never cut nor broken in lines.
struct SkinTabs<Value: Hashable>: View {
    let label: LocalizedStringKey
    @Binding var selection: Value
    let tabs: [SkinTab<Value>]
    /// Symbols only, whatever the room.
    var iconsOnly = false
    private var haveSymbols: Bool { tabs.allSatisfy { $0.symbol != nil } }
    init(_ label: LocalizedStringKey, selection: Binding<Value>, iconsOnly: Bool = false, tabs: [SkinTab<Value>]) {
        self.label = label; _selection = selection; self.iconsOnly = iconsOnly; self.tabs = tabs
    }
    var body: some View {
        Group {
            if iconsOnly {
                SkinTabStrip(selection: $selection, tabs: tabs, compact: true)
            } else {
                ViewThatFits(in: .horizontal) {
                    SkinTabStrip(selection: $selection, tabs: tabs, compact: false)
                    if haveSymbols { SkinTabStrip(selection: $selection, tabs: tabs, compact: true) }
                    SkinTabList(label: label, selection: $selection, tabs: tabs)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }
}

private struct SkinTabStrip<Value: Hashable>: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.skinMotion) private var motion
    @Environment(\.isEnabled) private var enabled
    @Binding var selection: Value
    let tabs: [SkinTab<Value>]
    let compact: Bool
    @Namespace private var space
    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                let selected = tab.value == selection
                Button { withAnimation(motion) { selection = tab.value } } label: {
                    HStack(spacing: 5) {
                        if let symbol = tab.symbol { Image(systemName: symbol) }
                        if !compact { tab.title }
                        if let count = tab.count, !compact { Text(verbatim: "\(count)").foregroundStyle(.secondary).monospacedDigit() }
                        if tab.badge > 0 {
                            Text(verbatim: "\(tab.badge)").font(.caption2.monospacedDigit()).padding(.horizontal, 5)
                                .background(palette.accent, in: palette.pill).foregroundStyle(palette.onAccent)
                        }
                    }
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .padding(.horizontal, compact ? 8 : 10).padding(.vertical, 4)
                    .background {
                        if selected { palette.pill.fill(palette.accentSoft).matchedGeometryEffect(id: "selected", in: space) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityValue(tab.count.map { Text(verbatim: "\($0)") } ?? Text(verbatim: ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize()
        .padding(2)
        .modifier(GlassSurface(shape: palette.pill))
        .opacity(enabled ? 1 : 0.45)
    }
}

/// The narrow form: the chosen option, and the rest in a list.
private struct SkinTabList<Value: Hashable>: View {
    @Environment(\.creatorPalette) private var palette
    let label: LocalizedStringKey
    @Binding var selection: Value
    let tabs: [SkinTab<Value>]
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                if let chosen = tabs.first(where: { $0.value == selection }) {
                    if let symbol = chosen.symbol { Image(systemName: symbol) }
                    chosen.title
                    if let count = chosen.count { Text(verbatim: "\(count)").foregroundStyle(.secondary).monospacedDigit() }
                } else {
                    Text(label)
                }
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .lineLimit(1)
        }
        .fixedSize()
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(tabs) { tab in
                    let selected = tab.value == selection
                    Button { selection = tab.value; open = false } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark").font(.caption.weight(.bold)).opacity(selected ? 1 : 0)
                            if let symbol = tab.symbol { Image(systemName: symbol).frame(width: 18) }
                            tab.title
                            Spacer(minLength: 12)
                            if let count = tab.count { Text(verbatim: "\(count)").foregroundStyle(.secondary).monospacedDigit() }
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(selected ? palette.accentSoft : .clear, in: palette.control)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(6).frame(minWidth: 180)
            .foregroundStyle(palette.ink)
            .background(palette.surface)
        }
    }
}
