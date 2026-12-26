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
        await loadCodeAccumulations()
    }

    /// Read-only; without a scan the cards simply show no piles.
    func loadCodeAccumulations() async {
        if let read = try? await oneShot("code_projects_accumulations", [:]) { codeAccumulations = read }
    }

    /// «Limpiar builds viejas…» of a card: the same reviewed plan as Acumulados, with only this repo's old builds
    /// (every build of a folder but the newest). The Acumulados sheet shows the review; nothing moves before it.
    func reviewOldBuilds(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        planAccumulationRelease("previous_builds", ids: ids)
        showAccumulations = true
    }

    func replaceCodeRepo(_ repo: JSONValue) {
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
    /// `dormantToo`: also the repos without a commit in six months (`CodeProjects.isDormant`); only «Actualizar todo»
    /// asks for them, so opening the view or the daily pass do not ask a hundred old remotes every time (21 dic).
    func fetchCode(staleOnly: Bool, dormantToo: Bool = false) async {
        guard codeFetchProgress == nil else { return }
        let now = Date().timeIntervalSince1970
        let repos = codeRepos.filter {
            $0["remote"] != .null && (dormantToo || !CodeProjects.isDormant($0))
                && (!staleOnly || now - $0["last_fetch"].double > 15 * 60)
        }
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

    /// `code_project_groups` (C3), then the inventory again: it is local and says each repo's group.
    func codeGroups(_ action: String, _ params: [String: JSONValue]) {
        var params = params
        params["action"] = .string(action)
        Task {
            do { _ = try await oneShot("code_project_groups", params) }
            catch { self.error = error.localizedDescription; return }
            await loadCodeProjects()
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
    @AppStorage("codeProjectOrder") private var orderKey = CodeProjects.Order.recent.rawValue
    @State private var renaming: JSONValue?
    @State private var newName = ""
    private var filter: CodeProjects.Filter { CodeProjects.Filter(rawValue: filterKey) ?? .all }
    private var order: CodeProjects.Order { CodeProjects.Order(rawValue: orderKey) ?? .recent }
    private var rows: [JSONValue] {
        let shown = model.codeRepos.filter { repo in
            CodeProjects.matches(repo, filter) && (model.projectsQuery.isEmpty
                || [repo["name"].string, repo["key"].string, repo["branch"].string].contains { $0.localizedCaseInsensitiveContains(model.projectsQuery) })
        }
        return CodeProjects.sorted(shown, by: order)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // One icon each (26 dic): with their names they were squeezed until every letter had its own line.
            HStack(spacing: 6) {
                SkinTabs("Estado", selection: $filterKey, tabs: CodeProjects.offered(model.codeRepos, chosen: filter).map { item, count in
                    SkinTab(item.rawValue, Self.title(item), count: count)
                }).layoutPriority(1)
                Spacer(minLength: 6)
                if let progress = model.codeFetchProgress {
                    ProgressView().controlSize(.small)
                    Text(verbatim: "\(progress.done)/\(progress.total)").font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                        .help(Text("Trayendo \(progress.done) de \(progress.total)"))
                        .accessibilityLabel(Text("Trayendo \(progress.done) de \(progress.total)"))
                } else if model.codeLoading { ProgressView().controlSize(.small) }
                SquareIconMenu("Ordenar los repos", systemImage: "arrow.up.arrow.down") {
                    Picker("Orden", selection: $orderKey) {
                        Text("Últimos cambios").tag(CodeProjects.Order.recent.rawValue)
                        Text("Pendientes primero").tag(CodeProjects.Order.pending.rawValue)
                        Text("Más cambios").tag(CodeProjects.Order.changes.rawValue)
                        Text("Nombre").tag(CodeProjects.Order.name.rawValue)
                    }.pickerStyle(.inline)
                }
                SquareIconButton("Nuevo grupo…", systemImage: "folder.badge.plus") { model.codeNewGroup = NewCodeGroup() }
                    .disabled(model.codeRepos.isEmpty)
                SquareIconButton("Actualizar todo: pregunta a cada remoto qué hay de nuevo (fetch), también a los dormidos. No baja ni sube nada.",
                                 systemImage: "arrow.triangle.2.circlepath") { Task { await model.fetchCode(staleOnly: false, dormantToo: true) } }
                    .disabled(model.codeLoading || model.codeFetchProgress != nil)
                CodeFoldersMenu(model: model)
            }
            Text("Con la vista abierta, cada 15 minutos se pregunta a los remotos de los repos activos (con commits en los últimos seis meses); los dormidos, con «Actualizar todo». Bajar es sólo fast-forward y subir nunca fuerza; lo que no se resuelve aquí se abre en la terminal o el editor.")
                .font(.caption).foregroundStyle(.secondary)
            // 18 dic: the piles come from the last Acumulados scan; say how old it is, and where to scan again.
            HStack(spacing: 6) {
                Image(systemName: "shippingbox").foregroundStyle(.secondary)
                if let at = Self.scanDate(model.codeAccumulations["scanned_at"].string) {
                    Text("Builds y acumulados del escaneo \(at.formatted(.relative(presentation: .named)))")
                } else {
                    Text("Para ver builds viejas y acumulados por repo, escanea en Acumulados.")
                }
                Button("Acumulados…") { model.showAccumulations = true }.buttonStyle(.link)
            }
            .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // C3: the person's groups in their order, then what is in none. An empty group shows only with
                    // no filter or search, so a filter never leads to empty headers.
                    ForEach(model.codeInventory["groups"].array, id: \.["id"].string) { group in
                        let inGroup = rows.filter { $0["group"] == group["id"] }
                        if !inGroup.isEmpty || (filter == .all && model.projectsQuery.isEmpty) {
                            section(inGroup, group: group)
                        }
                    }
                    let loose = rows.filter { $0["group"] == .null }
                    if !loose.isEmpty { section(loose, group: nil) }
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
        .sheet(item: $model.codeNewGroup) { draft in NewCodeGroupSheet(model: model, draft: draft) }
        .skinSheet(item: $model.codeCommit) { target in CodeCommitSheet(model: model, repo: target.repo) }
        .alert("Renombrar grupo", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nombre", text: $newName)
            Button("Renombrar") {
                if let group = renaming { model.codeGroups("rename", ["id": group["id"], "name": .string(newName)]) }
            }
            Button("Cancelar", role: .cancel) {}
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

    @ViewBuilder private func section(_ repos: [JSONValue], group: JSONValue?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Nu9veSectionHeader(group.map { LocalizedStringKey($0["name"].string) } ?? "Sin grupo")
                Text(Self.summaryText(CodeProjects.summary(repos), count: repos.count)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let group {
                    Menu {
                        Button("Renombrar…") { newName = group["name"].string; renaming = group }
                        Button("Borrar el grupo", role: .destructive) { model.codeGroups("delete", ["id": group["id"]]) }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Acciones del grupo")
                }
            }
            if repos.isEmpty {
                Text("Vacío: mueve repos aquí desde su menú.").font(.caption).foregroundStyle(.secondary)
            } else if layout == "grid" {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 12)], alignment: .leading, spacing: 12) {
                    ForEach(repos, id: \.["path"].string) { CodeRepoCard(model: model, repo: $0).modifier(CodeRepoMenu(model: model, repo: $0)) }
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(repos, id: \.["path"].string) { CodeRepoRow(model: model, repo: $0).modifier(CodeRepoMenu(model: model, repo: $0)); Divider() }
                }
            }
        }
    }

    /// «3 repos · 1 por bajar · 2 por subir».
    static func summaryText(_ s: CodeProjects.Summary, count: Int) -> String {
        var parts = [String(localized: "\(count) repos")]
        if s.pull > 0 { parts.append(String(localized: "\(s.pull) por bajar")) }
        if s.push > 0 { parts.append(String(localized: "\(s.push) por subir")) }
        if s.changes > 0 { parts.append(String(localized: "\(s.changes) con cambios")) }
        if s.attention > 0 { parts.append(String(localized: "\(s.attention) por revisar")) }
        return parts.joined(separator: " · ")
    }

    /// The scan's `scanned_at` (UTC, `…Z`).
    static func scanDate(_ text: String) -> Date? {
        text.isEmpty ? nil : ISO8601DateFormatter().date(from: text)
    }

    static func title(_ filter: CodeProjects.Filter) -> LocalizedStringKey {
        switch filter {
        case .all: "Todos"
        case .active: "Activos"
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
        SquareIconMenu("Carpetas", systemImage: "folder") {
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
        }
    }

    /// The roots are replaced by what the person picks (several at once).
    @MainActor static func chooseRoots(_ model: Model) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
        panel.message = String(localized: "Elige las carpetas donde tienes repos de git; se buscan todos los que haya debajo")
        if panel.runModal() == .OK { model.setCodeFolders(roots: .some(panel.urls.map(\.path))) }
    }
}

/// What piles up in a repo (18 dic), apart from its git state: the old builds with their one action, then the rest,
/// only named (other accumulations, branches only here, worktrees). Nothing when nothing piles up.
struct CodeRepoPilesView: View {
    @Bindable var model: Model
    let repo: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        let piles = CodeRepoPiles(repo: repo, accumulations: model.codeAccumulations)
        if !piles.isEmpty {
            HStack(spacing: 8) {
                if !piles.oldBuildIDs.isEmpty {
                    Button { model.reviewOldBuilds(piles.oldBuildIDs) } label: {
                        Label("\(piles.oldBuildIDs.count) builds viejas · \(bytesLabel(piles.oldBuildBytes))", systemImage: "shippingbox")
                    }
                    .buttonStyle(.borderless).foregroundStyle(palette.warning)
                    .disabled(model.busy)
                    .help("Limpiar builds viejas…: revisa las builds de este repo menos la más reciente de cada carpeta y las manda a la Papelera")
                }
                if !piles.other.isEmpty {
                    Label(bytesLabel(piles.otherBytes), systemImage: "archivebox").foregroundStyle(.secondary)
                        .help(Text(verbatim: piles.other.map { item in
                            "\(item.label) · \(bytesLabel(item.bytes))" + (item.inUse ? " · " + String(localized: "en uso") : "")
                        }.joined(separator: "\n")))
                }
                if !piles.localBranches.isEmpty {
                    Label("\(piles.localBranches.count)", systemImage: "arrow.triangle.branch").foregroundStyle(.secondary)
                        .help(Text(String(localized: "Ramas sólo en esta Mac: \(piles.localBranches.joined(separator: ", "))")))
                }
                if piles.extraWorktrees > 0 {
                    Label("\(piles.extraWorktrees)", systemImage: "square.stack.3d.up").foregroundStyle(.secondary)
                        .help(piles.prunableWorktrees > 0
                              ? Text("\(piles.extraWorktrees) worktrees aparte; \(piles.prunableWorktrees) ya sin carpeta (git worktree prune)")
                              : Text("\(piles.extraWorktrees) worktrees aparte"))
                }
            }
            .font(.caption).lineLimit(1)
        }
    }
}

/// The state of a repo in a few words, with its color.
struct CodeRepoBadges: View {
    let repo: JSONValue
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        HStack(spacing: 8) {
            switch repo["state"].string {
            case "conflict": badge("Conflicto", "exclamationmark.triangle.fill", palette.warning)
            case "error": badge("Git no respondió", "exclamationmark.triangle", palette.warning).help(Text(verbatim: repo["error"].string))
            case "no_upstream": badge("Sin rama en el remoto", "arrow.up.circle", palette.warning)
            case "no_remote": badge("Sin remoto", "icloud.slash", .secondary)
            case "clean": badge("Al día", "checkmark.circle", palette.success)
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
                    CodeRepoPilesView(model: model, repo: repo)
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
            CodeRepoPilesView(model: model, repo: repo)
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
            // Commit first (18 dic): pushing would leave the changes out.
            if CodeProjects.changes(repo) > 0 && state != "conflict" {
                Button { model.codeCommit = CodeCommitTarget(repo: repo) } label: { Image(systemName: "checkmark.circle") }
                    .disabled(busy).help("Hacer commit…").accessibilityLabel("Hacer commit…")
            }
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
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let repo: JSONValue
    var body: some View {
        if let note = model.codeNotes[repo["path"].string] {
            HStack(spacing: 6) {
                Label(Self.title(note["reason"].string), systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning)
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

/// A group being made: the repos the person picked so far.
struct NewCodeGroup: Identifiable {
    let id = UUID()
    var repos: Set<String> = []
}

/// A repo's menu: move it to a group, make a group with it, or take it out (C3).
struct CodeRepoMenu: ViewModifier {
    @Bindable var model: Model
    let repo: JSONValue
    func body(content: Content) -> some View {
        content.contextMenu {
            let groups = model.codeInventory["groups"].array
            Menu("Mover a") {
                ForEach(groups.filter { $0["id"] != repo["group"] }, id: \.["id"].string) { group in
                    Button(group["name"].string) { model.codeGroups("assign", ["key": repo["key"], "group": group["id"]]) }
                }
                if !groups.isEmpty { Divider() }
                Button("Nuevo grupo…") { model.codeNewGroup = NewCodeGroup(repos: [repo["key"].string]) }
            }
            if repo["group"] != .null {
                Button("Quitar del grupo") { model.codeGroups("assign", ["key": repo["key"], "group": .null]) }
            }
            Divider()
            Button("Mostrar en Finder") { CodeRepoText.reveal(repo) }
        }
    }
}

/// «Nuevo grupo»: a name and the repos the person picks. Repos that seem to go with the picked ones are listed
/// apart as suggestions, never picked by nüün (decided 17 dic).
struct NewCodeGroupSheet: View {
    @Bindable var model: Model
    @State var draft: NewCodeGroup
    @State private var name = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let repos = CodeProjects.sorted(model.codeRepos)
        let suggested = CodeProjects.suggestions(for: draft.repos, in: repos)
        VStack(alignment: .leading, spacing: 12) {
            Text("Nuevo grupo").font(.title3.weight(.semibold))
            TextField("Nombre del grupo", text: $name)
            if !suggested.isEmpty {
                Nu9veSectionHeader("Parecen ir juntos",
                                   subtitle: "Misma carpeta o mismo dueño en el remoto que los que elegiste. No se agregan solos.")
                list(repos.filter { suggested.contains($0["key"].string) })
            }
            Nu9veSectionHeader("Repos")
            ScrollView { list(repos.filter { !suggested.contains($0["key"].string) }) }.frame(minHeight: 160)
            Text("Un repo que ya está en otro grupo se mueve a este.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Crear grupo") {
                    model.codeGroups("create", ["name": .string(name), "repos": .array(draft.repos.sorted().map(JSONValue.string))])
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 460, height: 520)
    }

    private func list(_ repos: [JSONValue]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(repos, id: \.["key"].string) { repo in
                let key = repo["key"].string
                Toggle(isOn: Binding(get: { draft.repos.contains(key) }, set: { if $0 { draft.repos.insert(key) } else { draft.repos.remove(key) } })) {
                    HStack(spacing: 6) {
                        Text(repo["name"].string)
                        if let group = model.codeInventory["groups"].array.first(where: { $0["id"] == repo["group"] }) {
                            Text(verbatim: group["name"].string).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(verbatim: (repo["path"].string as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
    }
}

// MARK: Inicio and the daily pass (C3)

extension Model {
    /// The repos changed: the publisher decides whether the agent gets a new snapshot (off: never).
    func offerProjects() {
        guard projectsPublisher.enabled else { return }
        Task { await projectsPublisher.offer { [self] in try await oneShot("code_projects_snapshot", [:]) } }
    }

    static let codeDailyKey = "nuun.code.lastDailyPass"

    /// Opens Biblioteca → Proyectos → Código.
    func openCode() {
        UserDefaults.standard.set("code", forKey: "projectsKind")
        open(.projects)
    }

    /// Inicio's «Código» rows: active repos (`CodeProjects.isDormant`, 21 dic) with changes to commit, commits to
    /// pull or to push, or that diverged, in the order chosen in the panel (by default the most recent commit first).
    /// Each offers one step (`CodeProjects.step`): commit before push, since pushing would leave the changes out
    /// (18 dic). Nothing runs by itself (decided 17 dic).
    var codeRows: [HomeFlowRow] { codeRows(order: .recent) }

    /// Repos left out of Inicio because they are dormant but have something pending.
    var codeDormantPending: Int {
        codeRepos.filter { CodeProjects.isDormant($0) && Self.codePending($0) }.count
    }

    static func codePending(_ repo: JSONValue) -> Bool {
        CodeProjects.toPull(repo) > 0 || CodeProjects.toPush(repo) > 0 || CodeProjects.changes(repo) > 0
    }

    func codeRows(order: CodeProjects.Order) -> [HomeFlowRow] {
        CodeProjects.sorted(codeRepos.filter { !CodeProjects.isDormant($0) && Self.codePending($0) }, by: order).map { repo in
            let pull = CodeProjects.toPull(repo), push = CodeProjects.toPush(repo), changes = CodeProjects.changes(repo)
            let detail = [pull > 0 ? "↓\(pull)" : nil, push > 0 ? "↑\(push)" : nil,
                          changes > 0 ? String(localized: "\(changes) cambios") : nil, repo["branch"].string].compactMap { $0 }.joined(separator: " · ")
            let busy = codeBusy.contains(repo["path"].string)
            let id = "code:" + repo["path"].string
            switch CodeProjects.step(repo) {
            case .commit:
                return HomeFlowRow(id: id, symbol: "checkmark.circle", title: repo["name"].string, detail: detail,
                                   label: "Commit…", disabled: busy) { [self] in codeCommit = CodeCommitTarget(repo: repo) }
            case .pull:
                return HomeFlowRow(id: id, symbol: "arrow.down", title: repo["name"].string, detail: detail,
                                   label: "Bajar", disabled: busy) { [self] in Task { await runCodeAction("code_project_pull", repo) } }
            case .push:
                return HomeFlowRow(id: id, symbol: "arrow.up", title: repo["name"].string, detail: detail,
                                   label: "Subir", disabled: busy) { [self] in Task { await runCodeAction("code_project_push", repo) } }
            case .look:
                return HomeFlowRow(id: id, symbol: "arrow.triangle.branch", title: repo["name"].string, detail: detail,
                                   warning: true, label: "Ver…") { [self] in openCode() }
            }
        }
    }

    /// At most once a day, on launch or wake: the repos are read (local) and fetched, and a notice says how many have
    /// commits to push or to pull. Quiet: no error banner, since nobody asked for it right now.
    func codeDailyPass() async {
        if codeInventory == .null, let inventory = try? await oneShot("code_projects", [:]) { codeInventory = inventory }
        let now = Date().timeIntervalSince1970
        guard !codeRepos.isEmpty, now - UserDefaults.standard.double(forKey: Self.codeDailyKey) > 24 * 60 * 60 else { return }
        UserDefaults.standard.set(now, forKey: Self.codeDailyKey)
        await fetchCode(staleOnly: false)  // the active ones; dormant repos only with «Actualizar todo»
        // P1b: the daily pass publishes even if nothing changed, so the snapshot's age says something.
        await projectsPublisher.offer(daily: true) { [self] in try await oneShot("code_projects_snapshot", [:]) }
        let push = codeRepos.filter { CodeProjects.toPush($0) > 0 }.count
        let pull = codeRepos.filter { CodeProjects.toPull($0) > 0 }.count
        guard push + pull > 0 else { return }
        let body = [push > 0 ? String(localized: "\(push) con commits por subir") : nil,
                    pull > 0 ? String(localized: "\(pull) con cambios por bajar") : nil].compactMap { $0 }.joined(separator: " · ")
        NuunNotices.offer(kind: "action", id: "code:daily", title: String(localized: "Repos de código"), body: body)
    }
}

/// Inicio's «Código» panel: what to pull or push, each with its button, and the whole list one click away.
struct CodeQuickPanel: View {
    @Bindable var model: Model
    var limit: Int? = nil
    var showAll: Binding<Bool>? = nil
    var collapsed: Binding<Bool>? = nil
    /// 21 dic: which repos lead the panel, behind one icon: the latest commits, what needs something, the most changes.
    @AppStorage("homeCodeOrder") private var orderKey = CodeProjects.Order.recent.rawValue
    private var order: CodeProjects.Order { CodeProjects.Order(rawValue: orderKey) ?? .recent }
    var body: some View {
        let rows = model.codeRows(order: order)
        VStack(alignment: .leading, spacing: 6) {
            HomeSectionHeader(symbol: "chevron.left.forwardslash.chevron.right", title: "Código", collapsed: collapsed,
                              count: rows.isEmpty ? nil : rows.count, empty: rows.isEmpty ? "Sin repos activos por subir o bajar" : nil) {
                if !rows.isEmpty {
                    SquareIconMenu("Qué repos van primero", systemImage: "arrow.up.arrow.down") {
                        Picker("Orden", selection: $orderKey) {
                            Text("Recientes").tag(CodeProjects.Order.recent.rawValue)
                            Text("Pendientes").tag(CodeProjects.Order.pending.rawValue)
                            Text("Más cambios").tag(CodeProjects.Order.changes.rawValue)
                        }.pickerStyle(.inline)
                    }
                }
                Button("Ver repos") { model.openCode() }.controlSize(.small).fixedSize()
            }
            if !(collapsed?.wrappedValue ?? false) {
                HomeFlowRows(rows: rows, limit: limit, showAll: showAll)
                let dormant = model.codeDormantPending
                if dormant > 0 {
                    Text("\(dormant) repos sin commits en seis meses también tienen pendientes: están en Ver repos.")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .modifier(Panel())
    }
}

// MARK: Commit (C4)

struct CodeCommitTarget: Identifiable {
    let repo: JSONValue
    var id: String { repo["path"].string }
}

/// A commit from nüün, so the terminal is not needed for it: the uncommitted paths to pick and a message. It uses
/// the person's own git identity, hooks and signing, and commits only what is picked (other staged paths stay
/// staged). What looks like a secret is never picked by default and needs an explicit «sí».
struct CodeCommitSheet: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let repo: JSONValue
    @Environment(\.closeSheet) private var closeSheet
    @State private var files: [JSONValue] = []
    @State private var picked: Set<String> = []
    @State private var message = ""
    @State private var allowSecrets = false
    @State private var loading = true
    @State private var working = false
    @State private var failure = ""
    /// What .gitignore got, or that it changed nothing.
    @State private var ignored = ""
    /// The commit is made and only the push is left (it failed): the sheet stays to try again.
    @State private var committed = false
    /// `Commit y subir`: a remote to push to and, as far as the last fetch knows, nothing to pull first.
    private var publishes: Bool { repo["state"].string == "no_upstream" }
    private var canPush: Bool { repo["remote"] != .null && CodeProjects.toPull(repo) == 0 && !repo["branch"].string.isEmpty }
    private var ready: Bool {
        !working && !picked.isEmpty && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (!pickedSecrets || allowSecrets)
    }
    private var pickedSecrets: Bool { files.contains { picked.contains($0["path"].string) && $0["secret_like"].bool } }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Commit en \(repo["name"].string)").font(.title3.weight(.semibold))
                Spacer()
                if !repo["branch"].string.isEmpty { Text(verbatim: repo["branch"].string).font(.callout.monospaced()).foregroundStyle(.secondary) }
            }
            HStack {
                Nu9veSectionHeader("Cambios")
                Spacer()
                Button("Todos") { picked = Set(files.filter { !$0["secret_like"].bool }.map(\.["path"].string)) }.buttonStyle(.link)
                Button("Ninguno") { picked = [] }.buttonStyle(.link)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if loading { ProgressView().controlSize(.small) }
                    ForEach(files, id: \.["path"].string) { file in
                        let path = file["path"].string
                        HStack(spacing: 6) {
                            Toggle(isOn: Binding(get: { picked.contains(path) }, set: { if $0 { picked.insert(path) } else { picked.remove(path) } })) {
                                HStack(spacing: 6) {
                                    Text(verbatim: Self.mark(file)).font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 18)
                                    Text(verbatim: path).lineLimit(1).truncationMode(.middle).help(Text(verbatim: path))
                                    if file["secret_like"].bool {
                                        Label("Parece un secreto", systemImage: "key").font(.caption).foregroundStyle(palette.warning)
                                    }
                                }
                            }
                            Spacer(minLength: 4)
                            // Only what git does not track: ignoring a tracked file does nothing.
                            if file["untracked"].bool {
                                Menu { ignoreMenu(path) } label: { Image(systemName: "eye.slash") }
                                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                    .help("Agregar a .gitignore").accessibilityLabel(Text("Agregar a .gitignore"))
                            }
                        }
                        .contentShape(Rectangle())
                        .contextMenu { if file["untracked"].bool { ignoreMenu(path) } }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 180)
            .disabled(working || committed)
            if !ignored.isEmpty {
                Label(ignored, systemImage: "eye.slash").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if pickedSecrets {
                Toggle("Sí, incluir lo que parece un secreto (un secreto va en la bóveda, no en git)", isOn: $allowSecrets)
                    .foregroundStyle(palette.warning)
            }
            Nu9veSectionHeader("Mensaje")
            TextEditor(text: $message).font(.body).frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            if !failure.isEmpty {
                Label(failure, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning).lineLimit(4).textSelection(.enabled)
            }
            HStack {
                if committed {
                    Text("El commit ya está en esta Mac; falta subirlo.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Con tu nombre de git y tus hooks.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                if committed {
                    Button("Cerrar", role: .cancel) { closeSheet() }.keyboardShortcut(.cancelAction).disabled(working)
                    Button("Volver a subir") { Task { await push() } }.keyboardShortcut(.defaultAction).disabled(working)
                } else {
                    Button("Cancelar", role: .cancel) { closeSheet() }.keyboardShortcut(.cancelAction).disabled(working)
                    // Two different things (26 dic): the commit stays here; the other also pushes it.
                    Button("Commit") { Task { await commit(pushing: false) } }
                        .keyboardShortcut(.defaultAction).disabled(!ready)
                        .help("Se queda en esta Mac hasta que lo subas")
                    Button(publishes ? "Commit y publicar la rama" : "Commit y subir") { Task { await commit(pushing: true) } }
                        .keyboardShortcut(.return, modifiers: [.command, .shift]).disabled(!ready || !canPush)
                        .help(pushHelp)
                }
            }
        }
        .padding(20).frame(width: 600, height: 560)
        .task { await load() }
    }

    /// `M `, ` M`, `??`, `UU`: what git shows, staged first.
    static func mark(_ file: JSONValue) -> String {
        if file["untracked"].bool { return "??" }
        if file["conflict"].bool { return "UU" }
        return (file["staged"].bool ? "●" : "·") + (file["unstaged"].bool ? "●" : "·")
    }

    private func load() async {
        defer { loading = false }
        do {
            let reply = try await model.oneShot("code_project_changes", ["path": repo["path"]])
            files = reply["files"].array
            // What is staged, if anything is; otherwise every change. Never what looks like a secret.
            let staged = files.filter { $0["staged"].bool && !$0["secret_like"].bool }
            let base = staged.isEmpty ? files.filter { !$0["secret_like"].bool && !$0["conflict"].bool } : staged
            picked = Set(base.map(\.["path"].string))
        } catch { failure = error.localizedDescription }
    }

    private var pushHelp: LocalizedStringKey {
        if repo["remote"] == .null { return "Este repo no tiene remoto a donde subir" }
        if CodeProjects.toPull(repo) > 0 { return "El remoto tiene commits que faltan aquí: baja primero" }
        return publishes ? "La rama se crea en el remoto; nunca fuerza" : "Sube también los commits que ya tenías pendientes; nunca fuerza"
    }

    /// The file, each folder that holds it (the outermost first) and its extension.
    @ViewBuilder private func ignoreMenu(_ path: String) -> some View {
        Section("Agregar a .gitignore") {
            Button { Task { await ignore("file", path) } } label: { Text("Este archivo") }
            ForEach(CodeProjects.folders(of: path), id: \.self) { folder in
                Button { Task { await ignore("folder", folder) } } label: { Text("Toda la carpeta \(folder)/") }
            }
            if let ending = CodeProjects.ending(of: path) {
                Button { Task { await ignore("extension", ending) } } label: { Text("Todos los .\(ending)") }
            }
        }
    }

    private func ignore(_ kind: String, _ target: String) async {
        working = true
        defer { working = false }
        failure = ""
        do {
            let reply = try await model.oneShot("code_project_ignore", ["path": repo["path"], "kind": .string(kind), "target": .string(target)])
            let known = Set(files.map(\.["path"].string))
            files = reply["files"].array
            let present = Set(files.map(\.["path"].string))
            picked.formIntersection(present)
            // .gitignore is now one more change: picked if it was not in the list, to go in this commit.
            if present.contains(".gitignore"), !known.contains(".gitignore") { picked.insert(".gitignore") }
            if reply["repo"] != .null { model.replaceCodeRepo(reply["repo"]) }
            let pattern = reply["pattern"].string
            ignored = reply["still_listed"].bool ? String(localized: "«\(pattern)» está en .gitignore, pero otra regla lo sigue mostrando.")
                : String(localized: "Se agregó «\(pattern)» a .gitignore; va en el commit si lo dejas marcado.")
        } catch { failure = error.localizedDescription }
    }

    private func push() async {
        working = true
        defer { working = false }
        failure = ""
        var params: [String: JSONValue] = ["path": repo["path"]]
        if publishes { params["publish"] = .bool(true) }
        do {
            let reply = try await model.oneShot("code_project_push", params)
            if reply["repo"] != .null { model.replaceCodeRepo(reply["repo"]) }
            model.codeNotes[repo["path"].string] = reply["ok"].bool ? nil : reply
            if reply["ok"].bool { closeSheet() } else { failure = reply["message"].string }
        } catch { failure = error.localizedDescription }
    }

    private func commit(pushing: Bool) async {
        working = true
        defer { working = false }
        failure = ""
        var params: [String: JSONValue] = ["path": repo["path"], "message": .string(message),
                                           "files": .array(picked.sorted().map(JSONValue.string))]
        if allowSecrets { params["allow_secrets"] = .bool(true) }
        do {
            let reply = try await model.oneShot("code_project_commit", params)
            if reply["repo"] != .null { model.replaceCodeRepo(reply["repo"]) }
            guard reply["ok"].bool else { failure = reply["message"].string; return }
            guard pushing else { closeSheet(); return }
            committed = true
        } catch { failure = error.localizedDescription; return }
        await push()
    }
}
