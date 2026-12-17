import AppKit
import NuMacShell
import SwiftUI
import NuunCore

// Biblioteca → Proyectos → Código (C1, docs/features/code-projects.md). Read only and without network: the state is
// what git knew at the last fetch. Fetch, pull and push come with C2, groups with C3; until then every repo is in
// «Sin grupo».

extension Model {
    var codeRepos: [JSONValue] { codeInventory["repos"].array }

    func loadCodeProjects() async {
        codeLoading = true
        defer { codeLoading = false }
        do { codeInventory = try await oneShot("code_projects", [:]) }
        catch { self.error = error.localizedDescription }
    }

    /// Saves the roots (nil: the usual code folders) or the loose repos, then reads again.
    func setCodeFolders(roots: [String]?? = nil, repos: [String]? = nil) {
        var params: [String: JSONValue] = [:]
        if let roots { params["roots"] = roots.map { .array($0.map(JSONValue.string)) } ?? .null }
        if let repos { params["repos"] = .array(repos.map(JSONValue.string)) }
        Task {
            do { _ = try await oneShot("code_projects_settings", params) }
            catch { self.error = error.localizedDescription; return }
            await loadCodeProjects()
        }
    }
}

struct CodeProjectsList: View {
    @Bindable var model: Model
    let layout: String
    @AppStorage("codeProjectFilter") private var filterKey = CodeProjects.Filter.all.rawValue
    private var filter: CodeProjects.Filter { CodeProjects.Filter(rawValue: filterKey) ?? .all }
    private var rows: [JSONValue] {
        CodeProjects.sorted(model.codeRepos.filter { repo in
            CodeProjects.matches(repo, filter) && (model.projectsQuery.isEmpty
                || [repo["name"].string, repo["key"].string, repo["branch"].string].contains { $0.localizedCaseInsensitiveContains(model.projectsQuery) })
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Estado", selection: $filterKey) {
                    ForEach(CodeProjects.offered(model.codeRepos, chosen: filter), id: \.0) { item, count in
                        Text(Self.title(item)) + Text(" \(count)").foregroundStyle(.secondary)
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if model.codeLoading { ProgressView().controlSize(.small) }
                Button { Task { await model.loadCodeProjects() } } label: { Label("Leer de nuevo", systemImage: "arrow.clockwise") }
                    .disabled(model.codeLoading)
                CodeFoldersMenu(model: model)
            }
            Text("El estado frente al remoto es el del último fetch. Traer, bajar y subir llegan pronto; nada se toca desde aquí.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Nu9veSectionHeader("Sin grupo")
                    if layout == "grid" {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 12)], alignment: .leading, spacing: 12) {
                            ForEach(rows, id: \.["path"].string) { CodeRepoCard(repo: $0) }
                        }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows, id: \.["path"].string) { CodeRepoRow(repo: $0); Divider() }
                        }
                    }
                }
                .padding(.bottom, 12)
            }
            .overlay {
                if model.codeRepos.isEmpty && !model.codeLoading && model.codeInventory != .null {
                    Nu9veEmptyState("No hay repos de git en estas carpetas. Elige dónde tienes tu código.", systemImage: "chevron.left.forwardslash.chevron.right",
                                    action: Nu9veInlineAction("Elegir carpetas…") { CodeFoldersMenu.chooseRoots(model) })
                } else if rows.isEmpty && !model.codeRepos.isEmpty {
                    Nu9veEmptyState("Ningún repo coincide con la búsqueda.", systemImage: "magnifyingglass")
                }
            }
        }
        .task { if model.codeInventory == .null { await model.loadCodeProjects() } }
    }

    static func title(_ filter: CodeProjects.Filter) -> LocalizedStringKey {
        switch filter {
        case .all: "Todos"
        case .push: "Por subir"
        case .pull: "Por bajar"
        case .changes: "Con cambios"
        case .attention: "Por revisar"
        case .clean: "Al día"
        }
    }
}

/// Which folders are read: the chosen roots (or the usual ones) and the loose repos.
struct CodeFoldersMenu: View {
    @Bindable var model: Model
    var body: some View {
        let inventory = model.codeInventory
        Menu {
            Section(inventory["chosen_roots"].bool ? "Carpetas elegidas" : "Carpetas de siempre") {
                ForEach(inventory["roots"].array.map(\.string), id: \.self) { Text(verbatim: $0) }
            }
            Button("Elegir carpetas…") { Self.chooseRoots(model) }
            if inventory["chosen_roots"].bool { Button("Volver a las de siempre") { model.setCodeFolders(roots: .some(nil)) } }
            Divider()
            let loose = inventory["loose"].array.map(\.string)
            if !loose.isEmpty {
                Section("Repos sueltos") {
                    ForEach(loose, id: \.self) { path in
                        Button { model.setCodeFolders(repos: loose.filter { $0 != path }) } label: { Label(path, systemImage: "minus.circle") }
                    }
                }
            }
            Button("Agregar un repo suelto…") {
                pickURL(message: String(localized: "Elige la carpeta de un repo de git")) { url in model.setCodeFolders(repos: loose + [url.path]) }
            }
        } label: { Label("Carpetas", systemImage: "folder") }
        .menuStyle(.borderlessButton).fixedSize()
    }

    /// The roots are replaced by what the person picks (several at once).
    @MainActor static func chooseRoots(_ model: Model) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
        panel.message = String(localized: "Elige las carpetas donde tienes repos de git; se buscan todos los que haya debajo")
        if panel.runModal() == .OK { model.setCodeFolders(roots: .some(panel.urls.map(\.path))) }
    }
}

/// The state of a repo in a few words, with its color.
struct CodeRepoBadges: View {
    let repo: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        HStack(spacing: 8) {
            switch repo["state"].string {
            case "conflict": badge("Conflicto", "exclamationmark.triangle.fill", .orange)
            case "error": badge("Git no respondió", "exclamationmark.triangle", .orange).help(Text(verbatim: repo["error"].string))
            case "no_upstream": badge("Sin rama en el remoto", "arrow.up.circle", .orange)
            case "no_remote": badge("Sin remoto", "icloud.slash", .secondary)
            case "clean": badge("Al día", "checkmark.circle", .green)
            default: EmptyView()
            }
            if CodeProjects.toPull(repo) > 0 { badge("↓\(CodeProjects.toPull(repo))", nil, palette.warning).help("Commits por bajar") }
            if CodeProjects.toPush(repo) > 0 { badge("↑\(CodeProjects.toPush(repo))", nil, palette.accentText).help("Commits por subir") }
            if CodeProjects.changes(repo) > 0 {
                badge("\(CodeProjects.changes(repo))", "pencil", .secondary).help("Cambios sin commit (preparados, sin preparar y sin rastrear)")
            }
        }
        .font(.caption)
    }

    private func badge(_ title: LocalizedStringKey, _ symbol: String?, _ color: Color) -> some View {
        Group {
            if let symbol { Label(title, systemImage: symbol) } else { Text(title).monospacedDigit() }
        }
        .foregroundStyle(color)
    }
}

enum CodeRepoText {
    static func service(_ repo: JSONValue) -> String {
        switch repo["service"].string {
        case "github": "GitHub"
        case "gitlab": "GitLab"
        case "none": String(localized: "Sin remoto")
        case "local": String(localized: "Remoto local")
        default: repo["host"].string
        }
    }

    static func ago(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: Date(timeIntervalSince1970: seconds), relativeTo: Date())
    }

    static func fetched(_ repo: JSONValue) -> String {
        repo["last_fetch"].double > 0 ? String(localized: "Fetch \(ago(repo["last_fetch"].double))") : String(localized: "Sin fetch")
    }

    static func reveal(_ repo: JSONValue) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: repo["path"].string)]) }
}

struct CodeRepoRow: View {
    let repo: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.left.forwardslash.chevron.right").font(.title3).foregroundStyle(palette.accentText).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(repo["name"].string).fontWeight(.medium).lineLimit(1)
                    if !repo["branch"].string.isEmpty { Text(verbatim: repo["branch"].string).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    CodeRepoBadges(repo: repo)
                }
                Text(verbatim: [CodeRepoText.service(repo), repo["last_commit"]["subject"].string].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(CodeRepoText.fetched(repo)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Button { CodeRepoText.reveal(repo) } label: { Image(systemName: "folder") }
                .buttonStyle(.borderless).help("Mostrar en Finder").accessibilityLabel("Mostrar en Finder")
        }
        .padding(.vertical, 8)
        .help(Text(verbatim: repo["path"].string))
    }
}

struct CodeRepoCard: View {
    let repo: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundStyle(palette.accentText)
                Text(repo["name"].string).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 4)
                Button { CodeRepoText.reveal(repo) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("Mostrar en Finder").accessibilityLabel("Mostrar en Finder")
            }
            HStack(spacing: 6) {
                Text(verbatim: CodeRepoText.service(repo))
                if !repo["branch"].string.isEmpty { Text(verbatim: repo["branch"].string).monospaced() }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            CodeRepoBadges(repo: repo)
            Text(verbatim: repo["last_commit"]["subject"].string).font(.caption).lineLimit(2)
            HStack {
                Text(verbatim: CodeRepoText.ago(repo["last_commit"]["time"].double))
                Spacer(minLength: 4)
                Text(CodeRepoText.fetched(repo))
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .modifier(Panel(padding: 10))
        .help(Text(verbatim: repo["path"].string))
    }
}
