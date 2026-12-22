import NuMacShell
import SwiftUI
import NuunCore

/// What `project_picks` answered for one field: the projects in order, and whether the typed name already is one.
struct ProjectPicks: Equatable {
    var projects: [JSONValue] = []
    var exact = false
}

extension Model {
    /// Names this window is working with: sessions of this ingest, saved drafts and Stalker captures waiting. The
    /// engine offers them right after the pinned projects (`prefer`).
    var contextProjectNames: [String] {
        let pending = pendingCaptures.map { $0["tag"]["name"].string.isEmpty ? $0["project_hint"]["name"].string : $0["tag"]["name"].string }
        let drafts = ingestDrafts.values.flatMap { [$0.project] + $0.units.map(\.project) }.sorted()
        var seen = Set<String>()
        return (sessionProjects + drafts + pending).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The same ranking in every field (engine `project_picks`, kept by the persistent reader). Without an engine
    /// that answers it (an older one, QA), a plain local filter over the project index keeps the field usable.
    func projectPicks(query: String, prefer: [String], limit: Int) async -> ProjectPicks {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let reader, reader.configuration.usable {
            let params: [String: JSONValue] = ["query": .string(typed), "prefer": .array(prefer.map { .string($0) }), "limit": .integer(Int64(limit))]
            if let data = try? await reader.call("project_picks", params) {
                return ProjectPicks(projects: data["projects"].array, exact: data["exact"].bool)
            }
        }
        return localProjectPicks(query: typed, prefer: prefer, limit: limit)
    }

    /// The fallback: pinned, then `prefer`, then the index order (newest first); finished ones never.
    func localProjectPicks(query: String, prefer: [String], limit: Int) -> ProjectPicks {
        let wanted = ProjectPicks.fold(query)
        let open = recentProjects.filter { $0["state"].string != "finished" }
        let named = prefer.map { name in open.first { $0["project"].string == name } ?? .object(["key": .string("draft:" + name), "project": .string(name), "draft": .bool(true)]) }
        var seen = Set<String>()
        let ordered = open.filter { $0["pinned"].bool } + named + open
        let found = ordered.filter { item in
            let names = [item["project"].string] + item["aliases"].array.map(\.string)
            return !item["project"].string.isEmpty && seen.insert(item["project"].string).inserted
                && (wanted.isEmpty || names.contains { ProjectPicks.fold($0).contains(wanted) })
        }
        let exact = !wanted.isEmpty && found.contains { item in
            ([item["project"].string] + item["aliases"].array.map(\.string)).contains { ProjectPicks.fold($0) == wanted }
        }
        return ProjectPicks(projects: Array(found.prefix(limit)), exact: exact)
    }

    /// Pinned projects stay first in every project field, however long ago they were touched. Nothing else changes.
    func setProjectPinned(_ key: String, _ pinned: Bool) {
        guard !key.isEmpty else { return }
        Task {
            do {
                _ = try await oneShot("pin_project", ["key": .string(key), "pinned": .bool(pinned)])
                projectIndex = projectIndex.map { item in
                    guard item["key"].string == key else { return item }
                    var updated = item.object; updated["pinned"] = .bool(pinned)
                    return .object(updated)
                }
                projectPicksRevision &+= 1
                message = pinned ? String(localized: "Fijado: aparecerá primero al escribir un proyecto") : String(localized: "Ya no está fijado")
            } catch { self.error = error.localizedDescription }
        }
    }
}

extension ProjectPicks {
    /// As the engine folds names: lowercase, without accents, separators as one `-`.
    static func fold(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return plain.replacing(/[\s_.\/-]+/, with: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}

/// A project field with its own focus. See `ProjectPickerField`.
struct ProjectPicker: View {
    @Bindable var model: Model
    @Binding var text: String
    var placeholder: LocalizedStringKey = "Nombre del proyecto"
    var prefer: [String] = []
    var chips = 6
    var large = false
    var onPick: (String) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    var body: some View {
        ProjectPickerField(model: model, text: $text, focused: $focused, placeholder: placeholder, prefer: prefer,
                           chips: chips, large: large, onPick: onPick, onSubmit: onSubmit)
    }
}

/// Wherever a project is typed (Ingreso, the selection, the Stalker tray, Discos): the field, the projects to click
/// while it is empty (pinned first), and while typing the matches by name or alias, finished ones last.
/// ↑/↓ move, Return takes the highlighted one (or submits what was typed), Esc hides the list.
struct ProjectPickerField: View {
    @Bindable var model: Model
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    var placeholder: LocalizedStringKey = "Nombre del proyecto"
    var prefer: [String] = []
    /// Chips under the field while it is empty; 0 puts a menu next to the field instead.
    var chips = 6
    var large = false
    var onPick: (String) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    @State private var shelf = ProjectPicks()
    @State private var matches = ProjectPicks()
    @State private var matchedFor = ""
    @State private var highlighted: Int?
    /// The list hides once a name is taken (or Esc), until the text changes again.
    @State private var settled = ""
    /// Follows the focus, but closes a moment late: a click on a match takes the focus from the field before the
    /// button sees it, and the list must still be there to receive it.
    @State private var listOpen = false
    @Environment(\.creatorPalette) private var palette
    private static let shelfLimit = 30
    private static let matchLimit = 8

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var showsMatches: Bool {
        listOpen && !typed.isEmpty && typed != settled && matchedFor == typed && !matches.projects.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                field
                if chips == 0 { shelfMenu }
            }
            if showsMatches { matchList }
            if chips > 0 && !shelf.projects.isEmpty && !showsMatches { chipRow }
        }
        .onChange(of: focused.wrappedValue) { _, now in
            if now { listOpen = true; return }
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                if !focused.wrappedValue { listOpen = false }
            }
        }
        .onAppear { listOpen = focused.wrappedValue }
        .task(id: ShelfKey(revision: model.projectPicksRevision, prefer: prefer)) {
            shelf = await model.projectPicks(query: "", prefer: prefer, limit: Self.shelfLimit)
        }
        .task(id: MatchKey(text: typed, revision: model.projectPicksRevision, prefer: prefer)) {
            guard !typed.isEmpty else { matches = ProjectPicks(); matchedFor = ""; return }
            // Typing fast asks once, for what is in the field when the keys stop.
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let query = typed
            let found = await model.projectPicks(query: query, prefer: prefer, limit: Self.matchLimit)
            guard !Task.isCancelled, query == typed else { return }
            matches = found; matchedFor = query
            highlighted = nil
        }
    }

    private var field: some View {
        TextField(placeholder, text: $text)
            .font(large ? .title3 : .body)
            .textFieldStyle(Nu9veTextFieldStyle())
            .focused(focused)
            .onSubmit {
                if showsMatches, let index = highlighted, matches.projects.indices.contains(index) {
                    take(matches.projects[index]["project"].string)
                } else {
                    settled = typed
                    onSubmit()
                }
            }
            .onKeyPress(.downArrow) { move(1) }
            .onKeyPress(.upArrow) { move(-1) }
            .onKeyPress(.escape) {
                guard showsMatches else { return .ignored }
                settled = typed; highlighted = nil
                return .handled
            }
            .accessibilityHint(Text("Escribe para buscar proyectos; flechas para elegir"))
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard showsMatches else { return .ignored }
        let count = matches.projects.count
        highlighted = highlighted.map { ($0 + step + count) % count } ?? (step > 0 ? 0 : count - 1)
        return .handled
    }

    private func take(_ title: String) {
        guard !title.isEmpty else { return }
        text = title; settled = title; highlighted = nil
        onPick(title)
    }

    private var matchList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(matches.projects.enumerated()), id: \.element["key"].string) { index, item in
                ProjectPickRow(model: model, item: item, typed: typed, highlighted: highlighted == index) {
                    take(item["project"].string)
                }
                .onHover { inside in if inside { highlighted = index } }
            }
            if !matches.exact {
                Text("Nuevo proyecto: «\(typed)» · Return para usarlo así")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
        .padding(4)
        .background(palette.surface, in: palette.control)
        .overlay(palette.control.stroke(palette.line, lineWidth: 1))
    }

    /// As many whole chips as fit, up to `chips`; the rest are in «Más».
    private var chipRow: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: min(chips, shelf.projects.count), through: 1, by: -1)), id: \.self) { count in
                chipRow(count).fixedSize()
            }
            chipRow(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chipRow(_ count: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(shelf.projects.prefix(count)), id: \.["key"].string) { chip($0) }
            if shelf.projects.count > count {
                Menu("Más") { menuItems(Array(shelf.projects.dropFirst(count))) }
                    .fixedSize().controlSize(.small).padding(.leading, 2)
            }
        }
    }

    private func chip(_ item: JSONValue) -> some View {
        let title = item["project"].string
        return Button { take(title) } label: {
            HStack(spacing: 3) {
                if item["pinned"].bool { Image(systemName: "pin.fill").font(.caption2).accessibilityLabel("Fijado") }
                Text(title).lineLimit(1)
            }
        }
        .buttonStyle(Nu9veButtonStyle(prominent: text == title))
        .controlSize(.small).help(title)
        .contextMenu { pinButton(item) }
    }

    private var shelfMenu: some View {
        Menu { menuItems(shelf.projects) } label: { Label("Proyectos", systemImage: "clock") }
            .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Proyectos fijados y recientes")
            .disabled(shelf.projects.isEmpty)
    }

    @ViewBuilder private func menuItems(_ items: [JSONValue]) -> some View {
        let pinned = items.filter { $0["pinned"].bool }
        if !pinned.isEmpty {
            Section("Fijados") { ForEach(pinned, id: \.["key"].string) { menuButton($0) } }
        }
        Section(pinned.isEmpty ? "Recientes" : "Recientes y de esta ventana") {
            ForEach(items.filter { !$0["pinned"].bool }, id: \.["key"].string) { menuButton($0) }
        }
    }

    private func menuButton(_ item: JSONValue) -> some View {
        let title = item["project"].string
        return Button { take(title) } label: {
            if item["pinned"].bool { Label(title, systemImage: "pin.fill") } else { Text(title) }
        }
    }

    @ViewBuilder private func pinButton(_ item: JSONValue) -> some View {
        if item["pinned"].bool {
            Button("Quitar de fijados", systemImage: "pin.slash") { model.setProjectPinned(item["key"].string, false) }
        } else if item["state"].string != "finished" {
            Button("Fijar arriba", systemImage: "pin") { model.setProjectPinned(item["key"].string, true) }
        }
    }

    private struct ShelfKey: Equatable { let revision: Int; let prefer: [String] }
    private struct MatchKey: Equatable { let text: String; let revision: Int; let prefer: [String] }
}

/// One match while typing: the name, why it is there, and its pin.
struct ProjectPickRow: View {
    @Bindable var model: Model
    let item: JSONValue
    let typed: String
    let highlighted: Bool
    let action: () -> Void
    @Environment(\.creatorPalette) private var palette
    private var alias: String? {
        guard item["matched_alias"].bool else { return nil }
        let wanted = ProjectPicks.fold(typed)
        return item["aliases"].array.map(\.string).first { ProjectPicks.fold($0).contains(wanted) } ?? item["aliases"].array.first?.string
    }
    private var note: LocalizedStringKey? {
        switch item["state"].string {
        case "finished": return "terminado"
        case "paused": return "en pausa"
        default: return item["draft"].bool ? "sin respaldo aún" : nil
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: item["pinned"].bool ? "pin.fill" : "folder")
                        .font(.caption).foregroundStyle(item["pinned"].bool ? palette.accentText : .secondary).frame(width: 14)
                    Text(item["project"].string).lineLimit(1)
                        .foregroundStyle(item["state"].string == "finished" ? .secondary : .primary)
                    if let alias { Text("antes «\(alias)»").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 6)
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if item["state"].string != "finished" {
                let pinned = item["pinned"].bool, suggested = item["suggest_pin"].bool
                Button { model.setProjectPinned(item["key"].string, !pinned) } label: {
                    Image(systemName: pinned ? "pin.slash" : "pin").font(.caption)
                        .foregroundStyle(suggested ? palette.accentText : .secondary)
                }
                .buttonStyle(.plain)
                .help(pinned ? Text("Quitar de fijados") : suggested ? Text("Lo usas desde hace semanas: fíjalo para tenerlo siempre arriba") : Text("Fijar arriba"))
                .accessibilityLabel(pinned ? Text("Quitar de fijados") : Text("Fijar arriba"))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(highlighted ? palette.accentText.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 5))
    }
}
