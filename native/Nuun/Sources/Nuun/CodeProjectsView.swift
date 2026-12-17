import AppKit
import NuMacShell
import SwiftUI
import NuunCore

// Biblioteca → Proyectos → Código (C1 and C2, docs/features/code-projects.md). The state is what git knew at the last
// fetch; the view fetches what is older than 15 minutes while it is open. Pull is fast-forward only and push never
// forces, each from a click. What nüün cannot settle (diverged, a conflict, a password) opens the terminal or the
// editor. Groups come with C3; until then every repo is in «Sin grupo».

extension Model {
    var codeRepos: [JSONValue] { codeInventory["repos"].array }

    func loadCodeProjects() async {
        codeLoading = true
        defer { codeLoading = false }
        do { codeInventory = try await oneShot("code_projects", [:]) }
        catch { self.error = error.localizedDescription }
    }

    private func replaceCodeRepo(_ repo: JSONValue) {
        guard case .object(var inventory) = codeInventory else { return }
        let path = repo["path"].string
        inventory["repos"] = .array(codeRepos.map { $0["path"].string == path ? repo : $0 })
        codeInventory = .object(inventory)
    }

    /// `code_project_fetch`, `_pull` or `_push` for one repo; the reply's repo replaces the card, and a failure is kept
    /// on the card with git's words.
    func runCodeAction(_ method: String, _ repo: JSONValue, publish: Bool = false) async {
        let path = repo["path"].string
        guard !codeBusy.contains(path) else { return }
        codeBusy.insert(path)
        defer { codeBusy.remove(path) }
        var params: [String: JSONValue] = ["path": .string(path)]
        if publish { params["publish"] = .bool(true) }
        do {
            let reply = try await oneShot(method, params)
            if reply["repo"] != .null { replaceCodeRepo(reply["repo"]) }
            codeNotes[path] = reply["ok"].bool ? nil : reply
        } catch {
            codeNotes[path] = .object(["reason": .string("failed"), "message": .string(error.localizedDescription)])
        }
    }

    /// Fetches the repos with a remote, four at a time, with progress. `staleOnly`: only those not fetched in 15 min.
    func fetchCode(staleOnly: Bool) async {
        guard codeFetchProgress == nil else { return }
        let now = Date().timeIntervalSince1970
        let repos = codeRepos.filter { $0["remote"] != .null && (!staleOnly || now - $0["last_fetch"].double > 15 * 60) }
        guard !repos.isEmpty else { return }
        codeFetchProgress = (0, repos.count)
        defer { codeFetchProgress = nil }
        var next = repos.makeIterator()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                guard let repo = next.next() else { break }
                group.addTask { await self.runCodeAction("code_project_fetch", repo) }
            }
            while await group.next() != nil {
                codeFetchProgress?.done += 1
                if let repo = next.next() { group.addTask { await self.runCodeAction("code_project_fetch", repo) } }
            }
        }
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
                if let progress = model.codeFetchProgress {
                    ProgressView().controlSize(.small)
                    Text("Trayendo \(progress.done) de \(progress.total)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                } else if model.codeLoading { ProgressView().controlSize(.small) }
                Button { Task { await model.fetchCode(staleOnly: false) } } label: { Label("Actualizar todo", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(model.codeLoading || model.codeFetchProgress != nil)
                    .help("Pregunta a cada remoto qué hay de nuevo (fetch). No baja ni sube nada.")
                CodeFoldersMenu(model: model)
            }
            Text("Con la vista abierta, cada 15 minutos se pregunta a los remotos. Bajar es sólo fast-forward y subir nunca fuerza; lo que no se resuelve aquí se abre en la terminal o el editor.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Nu9veSectionHeader("Sin grupo")
                    if layout == "grid" {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 12)], alignment: .leading, spacing: 12) {
                            ForEach(rows, id: \.["path"].string) { CodeRepoCard(model: model, repo: $0) }
                        }
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows, id: \.["path"].string) { CodeRepoRow(model: model, repo: $0); Divider() }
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
        // While the view is open: what was not fetched in 15 minutes, now and every 15 minutes (decided 17 dic).
        .task {
            if model.codeInventory == .null { await model.loadCodeProjects() }
            while !Task.isCancelled {
                await model.fetchCode(staleOnly: true)
                try? await Task.sleep(for: .seconds(15 * 60))
            }
        }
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
            Divider()
            Button(String(localized: "Editor: \(CodeTools.name(CodeTools.editor) ?? String(localized: "sin elegir"))…")) { CodeTools.chooseEditor() }
            Button(String(localized: "Terminal: \(CodeTools.name(CodeTools.terminal) ?? "Terminal")…")) { CodeTools.chooseTerminal() }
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
    @Bindable var model: Model
    let repo: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
            CodeRepoActions(model: model, repo: repo)
        }
        .padding(.vertical, 8)
        .help(Text(verbatim: repo["path"].string))
        CodeRepoNote(model: model, repo: repo).padding(.leading, 38).padding(.bottom, 6)
        }
    }
}

struct CodeRepoCard: View {
    @Bindable var model: Model
    let repo: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundStyle(palette.accentText)
                Text(repo["name"].string).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 4)
                CodeRepoActions(model: model, repo: repo)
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
            CodeRepoNote(model: model, repo: repo)
        }
        .modifier(Panel(padding: 10))
        .help(Text(verbatim: repo["path"].string))
    }
}

/// The card's actions: ↓ pull only when it is a fast-forward, ↑ push only when nothing is to pull, publish a branch
/// with no upstream, ⟳ fetch, and Finder. Diverged or in conflict, the terminal and the editor instead.
struct CodeRepoActions: View {
    @Bindable var model: Model
    let repo: JSONValue
    private var busy: Bool { model.codeBusy.contains(repo["path"].string) }
    private var state: String { repo["state"].string }
    private var reason: String { model.codeNotes[repo["path"].string]?["reason"].string ?? "" }
    var body: some View {
        HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small) }
            if CodeProjects.toPull(repo) > 0 && CodeProjects.toPush(repo) == 0 && state != "conflict" {
                action("arrow.down", "Bajar (sólo fast-forward)") { await model.runCodeAction("code_project_pull", repo) }
            }
            if CodeProjects.toPush(repo) > 0 && CodeProjects.toPull(repo) == 0 && state != "no_upstream" {
                action("arrow.up", "Subir") { await model.runCodeAction("code_project_push", repo) }
            }
            if state == "no_upstream" && !repo["branch"].string.isEmpty {
                action("arrow.up.to.line", "Publicar la rama en el remoto") { await model.runCodeAction("code_project_push", repo, publish: true) }
            }
            if repo["remote"] != .null {
                action("arrow.triangle.2.circlepath", "Traer del remoto (fetch)") { await model.runCodeAction("code_project_fetch", repo) }
            }
            if ["diverged", "conflict"].contains(state) || ["needs_terminal", "diverged", "rejected", "local_changes"].contains(reason) {
                Button { CodeTools.openInTerminal(repo) } label: { Image(systemName: "terminal") }
                    .help("Abrir en la terminal").accessibilityLabel("Abrir en la terminal")
            }
            if state == "conflict" || reason == "local_changes" {
                Button { CodeTools.openInEditor(repo) } label: { Image(systemName: "pencil.and.list.clipboard") }
                    .help("Abrir en el editor").accessibilityLabel("Abrir en el editor")
            }
            Button { CodeRepoText.reveal(repo) } label: { Image(systemName: "folder") }
                .help("Mostrar en Finder").accessibilityLabel("Mostrar en Finder")
        }
        .buttonStyle(.borderless)
    }

    private func action(_ symbol: String, _ title: LocalizedStringKey, _ run: @escaping () async -> Void) -> some View {
        Button { Task { await run() } } label: { Image(systemName: symbol) }
            .disabled(busy).help(Text(title)).accessibilityLabel(Text(title))
    }
}

/// What git said the last time an action on this repo did not go through, in a line, with its words on hover.
struct CodeRepoNote: View {
    @Bindable var model: Model
    let repo: JSONValue
    var body: some View {
        if let note = model.codeNotes[repo["path"].string] {
            HStack(spacing: 6) {
                Label(Self.title(note["reason"].string), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                Spacer(minLength: 4)
                Button("Descartar") { model.codeNotes[repo["path"].string] = nil }.buttonStyle(.link)
            }
            .font(.caption)
            .help(Text(verbatim: note["message"].string))
        }
    }

    static func title(_ reason: String) -> LocalizedStringKey {
        switch reason {
        case "needs_terminal": "Pide contraseña o llave: ábrelo en la terminal"
        case "diverged": "Las ramas divergieron: no se mezcla desde aquí"
        case "rejected": "El remoto tiene commits que faltan aquí: baja primero"
        case "local_changes": "Hay cambios sin commit que se pisarían"
        case "timeout": "El remoto no respondió a tiempo"
        default: "Git no pudo hacerlo"
        }
    }
}

/// The terminal and editor the person prefers, by app path; the terminal defaults to macOS's.
enum CodeTools {
    static let editorKey = "nuun.codeEditor"
    static let terminalKey = "nuun.codeTerminal"
    static var editor: String? { UserDefaults.standard.string(forKey: editorKey) }
    static var terminal: String? { UserDefaults.standard.string(forKey: terminalKey) }
    static func name(_ path: String?) -> String? { path.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } }

    @MainActor private static func chooseApp(_ message: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]; panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = message
        return panel.runModal() == .OK ? panel.url?.path : nil
    }
    @MainActor static func chooseEditor() {
        if let path = chooseApp(String(localized: "Elige el editor donde abrir un repo con conflictos")) { UserDefaults.standard.set(path, forKey: editorKey) }
    }
    @MainActor static func chooseTerminal() {
        if let path = chooseApp(String(localized: "Elige la terminal donde abrir un repo")) { UserDefaults.standard.set(path, forKey: terminalKey) }
    }

    private static func open(_ repo: JSONValue, with app: String) {
        NSWorkspace.shared.open([URL(fileURLWithPath: repo["path"].string)], withApplicationAt: URL(fileURLWithPath: app),
                                configuration: NSWorkspace.OpenConfiguration())
    }
    @MainActor static func openInTerminal(_ repo: JSONValue) {
        open(repo, with: terminal ?? "/System/Applications/Utilities/Terminal.app")
    }
    @MainActor static func openInEditor(_ repo: JSONValue) {
        if editor == nil { chooseEditor() }
        if let editor { open(repo, with: editor) }
    }
}
