import SwiftUI
import NuMacShell
import NuunCore

// Ajustes fixed to its window (26 dic 2026, asked by the user): a page is its name, the parts it has as tabs, and the
// chosen part. What used to be stacked under everything else is one tab away, and only a part that does not fit
// scrolls, by itself. The long explanations are behind `SettingsInfo`, next to what they explain.

struct SettingsPage<Content: View>: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.skinMotion) private var motion
    let title: LocalizedStringKey
    let symbol: String
    var info: LocalizedStringKey?
    let parts: [SkinTab<String>]
    /// False for a part that lays itself out in the whole height (a list with its detail).
    let scrolls: (String) -> Bool
    let content: (String) -> Content
    @AppStorage private var saved: String

    /// `id`: the section's key; the chosen part is remembered under it (`SettingsPart`).
    init(_ title: LocalizedStringKey, symbol: String, id: String, info: LocalizedStringKey? = nil, parts: [SkinTab<String>] = [],
         scrolls: @escaping (String) -> Bool = { _ in true }, @ViewBuilder content: @escaping (String) -> Content) {
        self.title = title; self.symbol = symbol; self.info = info; self.parts = parts; self.scrolls = scrolls; self.content = content
        _saved = AppStorage(wrappedValue: "", SettingsPart.key(id))
    }
    private var part: String { parts.contains { $0.value == saved } ? saved : parts.first?.value ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label(title, systemImage: symbol).font(palette.heading(.title3)).lineLimit(1).fixedSize()
                if let info { SettingsInfo(info) }
                Spacer(minLength: 8)
                if parts.count > 1 {
                    SkinTabs(title, selection: Binding(get: { part }, set: { saved = $0 }), tabs: parts).layoutPriority(1)
                }
            }
            Group {
                if scrolls(part) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) { content(part) }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 16)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                } else {
                    content(part).padding(.bottom, 16)
                }
            }
            .id(part)
            .arrives()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .animation(motion, value: part)
        .padding(.horizontal, 20).padding(.top, 16)
    }
}

enum SettingsPart {
    static func key(_ section: String) -> String { "settingsPart." + section }
    /// `appearance.sounds` opens that part of the section; without a point, the section where it was left.
    static func open(_ place: String) {
        let pieces = place.split(separator: ".", maxSplits: 1).map(String.init)
        guard let section = pieces.first else { return }
        UserDefaults.standard.set(section, forKey: "settingsSection")
        if pieces.count == 2 { UserDefaults.standard.set(pieces[1], forKey: key(section)) }
    }
}

/// What something means or does, when it takes more than a line.
struct SettingsInfo: View {
    @Environment(\.creatorPalette) private var palette
    let text: Text
    @State private var open = false
    init(_ text: LocalizedStringKey) { self.text = Text(text) }
    init(text: Text) { self.text = text }
    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(palette.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(text).accessibilityLabel(Text("Más información")).accessibilityHint(text)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            text.font(.callout).fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading).padding(14)
                .foregroundStyle(palette.ink).background(palette.surface)
        }
    }
}

/// A row of a form: its name in a column, its control, and its explanation.
struct SettingsRow<Control: View>: View {
    let title: LocalizedStringKey
    var info: LocalizedStringKey?
    let control: Control
    init(_ title: LocalizedStringKey, info: LocalizedStringKey? = nil, @ViewBuilder control: () -> Control) {
        self.title = title; self.info = info; self.control = control()
    }
    var body: some View {
        GridRow {
            Text(title).foregroundStyle(.secondary).lineLimit(1).fixedSize().gridColumnAlignment(.trailing)
            HStack(spacing: 6) {
                control
                if let info { SettingsInfo(info) }
            }
        }
    }
}
