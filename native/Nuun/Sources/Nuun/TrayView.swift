import AppKit
import AVFoundation
import NuMacShell
import Nu9veAccount
import SwiftUI
import NuunCore

/// The Bandeja's state for one view (Biblioteca → Bandeja, or Enlaces locked to `link`): what `items_inbox` answered
/// for its filter, the selected element and the actions. Every action is one engine write, then a fresh read.
@MainActor @Observable final class TrayStore {
    var page = TrayPage.empty
    var filter: TrayFilter
    var selectedID: String?
    var loading = false
    var busy = false
    var status = ""
    /// The old links are migrated once, the first time a Bandeja finds them pending (the engine records it).
    @ObservationIgnored private var migrationTried = false
    @ObservationIgnored private var reads = LatestRead()
    @ObservationIgnored private weak var model: Model?

    init(model: Model, kind: String? = nil) {
        self.model = model
        filter = TrayFilter(kind: kind)
    }

    /// The order chosen for every list of notes, kept between launches; the latest first until one is chosen.
    var order = Tray.Order(rawValue: UserDefaults.standard.string(forKey: "trayOrder") ?? "") ?? .recent {
        didSet { UserDefaults.standard.set(order.rawValue, forKey: "trayOrder") }
    }
    /// What the lists show: the page in the chosen order, of the chosen app.
    var shown: [TrayItem] { Tray.arranged(page.items, by: order, app: filter.app) }

    var selected: TrayItem? { page.items.first { $0.id == selectedID } }

    /// Reads the Bandeja for the current filter. Only the newest read lands, so a slow one never covers a later
    /// one (a filter change and Navi's notice can overlap). Filter, selection and drafts are the view's: kept.
    func load() async {
        guard let client = model?.client else { return }
        let ticket = reads.begin()
        let filter = filter
        loading = true
        defer { if reads.isCurrent(ticket) { loading = false } }
        do {
            var page = TrayPage(try await client.call("items_inbox", filter.params))
            if page.migration == "pending", !migrationTried {
                migrationTried = true
                _ = try await client.call("items_migrate")
                page = TrayPage(try await client.call("items_inbox", filter.params))
            }
            guard reads.isCurrent(ticket) else { return }
            if self.page != page { self.page = page }
            if let selectedID, !page.items.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        } catch is CancellationError {
        } catch { if reads.isCurrent(ticket) { status = error.localizedDescription } }
    }

    /// «Actualizar»: ask the agent for a pass through the account now (another device's notes), then read again.
    func refreshNow() async {
        await SuiteAccountStore.nuun().syncNowQuietly()
        await load()
    }

    /// While the view is open: read again when Navi's receiver or the agent say notes changed (a phone's on this
    /// Mac, or another device's through the account), or when nüün comes back to the front (a notice can be lost).
    /// A burst is one read, a moment after the last notice (inner-core, «Notas móviles» and N2). Opening the view
    /// also asks the agent for a pass now, so a note written elsewhere arrives without waiting for its next poll.
    func follow() async {
        let signal = TrayChangeSignal([(DistributedNotificationCenter.default(), Tray.naviChanged),
                                       (DistributedNotificationCenter.default(), Tray.itemsChanged),
                                       (NotificationCenter.default, NSApplication.didBecomeActiveNotification)])
        defer { signal.stop() }
        Task { await SuiteAccountStore.nuun().syncNowQuietly() }
        for await _ in signal.changes {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    /// One write, then the Bandeja again. The answer, or `nil` after showing why it failed.
    @discardableResult
    func perform(_ method: String, _ params: [String: JSONValue]) async -> JSONValue? {
        guard let client = model?.client else { return nil }
        busy = true
        defer { busy = false }
        do {
            let answer = try await client.call(method, params)
            status = ""
            await load()
            return answer
        } catch {
            status = error.localizedDescription
            return nil
        }
    }

    /// What nüün says of an element, its own or another app's: always an annotation of nüün's (items §5).
    func annotate(_ item: TrayItem, _ set: [String: JSONValue]) async {
        await perform("items_annotate", ["target": .object(["app": .string(item.app), "id": .string(item.itemID)]),
                                         "set": .object(set)])
    }

    /// Only nüün's own elements; the engine refuses another app's.
    func delete(_ item: TrayItem) async {
        guard item.own else { return }
        if await perform("items_delete", ["app": .string(item.app), "id": .string(item.itemID)]) != nil,
           selectedID == item.id {
            selectedID = nil
        }
    }
}

/// Opening what an element points to: a URL in the browser, or in the Brave profile a saved link keeps.
enum LinkOpening {
    static func validURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    /// The downloader a URL can use, if any.
    static func service(_ text: String) -> String? {
        guard let host = validURL(text)?.host()?.lowercased() else { return nil }
        if host == "youtube.com" || host == "youtu.be" || host.hasSuffix(".youtube.com") { return "yt-dlp" }
        if host == "soundcloud.com" || host.hasSuffix(".soundcloud.com") { return "scdl" }
        return nil
    }

    /// Opens `text`; with a Brave profile directory, in that profile. Calls `failed` with what to show.
    @MainActor static func open(_ text: String, profile: String = "", failed: @escaping @MainActor (String) -> Void) {
        guard let url = validURL(text) else { return }
        guard !profile.isEmpty else { NSWorkspace.shared.open(url); return }
        guard !profile.hasPrefix("."), !profile.contains("/"), !profile.contains("\\"),
              let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              FileManager.default.fileExists(atPath: data.appendingPathComponent("BraveSoftware/Brave-Browser")
                .appendingPathComponent(profile).path),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.brave.Browser") else {
            failed(String(localized: "No se encontró ese perfil de Brave."))
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["--profile-directory=\(profile)", url.absoluteString]
        NSWorkspace.shared.openApplication(at: app, configuration: config) { _, error in
            if let error { Task { @MainActor in failed(error.localizedDescription) } }
        }
    }
}

/// How a person reads where an element came from.
enum TrayText {
    static func kind(_ kind: String) -> String {
        switch kind {
        case "note": String(localized: "Nota")
        case "link": String(localized: "Enlace")
        case "idea": String(localized: "Idea")
        case "sound": String(localized: "Sonido")
        default: kind
        }
    }

    static func kinds(_ kind: String) -> String {
        switch kind {
        case "note": String(localized: "Notas")
        case "link": String(localized: "Enlaces")
        case "idea": String(localized: "Ideas")
        case "sound": String(localized: "Sonidos")
        default: kind
        }
    }

    static func trigger(_ trigger: String) -> String {
        switch trigger {
        case "ui": String(localized: "ventana")
        case "hotkey": String(localized: "atajo")
        case "midi": "MIDI"
        case "menu": String(localized: "menú")
        case "mcp": String(localized: "agente")
        case "voice": String(localized: "voz")
        case "automation": String(localized: "automatización")
        case "import": String(localized: "importado")
        default: trigger
        }
    }

    /// «Stalker · MIDI · 13 dic 2026, 18:02»: the app, the trigger and the time, as far as the element says.
    static func origin(app: String, trigger: String, at: String) -> String {
        [Tray.appName(app), trigger.isEmpty ? "" : self.trigger(trigger), at.isEmpty ? "" : Timestamps.label(at)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// What a row calls an element: its label, or «Nota de voz» while its text has not come.
    static func label(_ item: TrayItem) -> String {
        item.untranscribedVoice ? String(localized: "Nota de voz sin texto") : item.label
    }

    /// The app as a row names it: «Navi» for what a phone wrote (Navi is the phone already; the user, 2026-12-17),
    /// «nüün · M1» for another Mac's note that came through the account.
    static func source(_ item: TrayItem) -> String {
        if item.mobile { return Tray.appName(item.app) }
        if item.remote {
            let device = item.remoteName.isEmpty ? String(localized: "otro dispositivo") : item.remoteName
            return "\(Tray.appName(item.app)) · \(device)"
        }
        return Tray.appName(item.app)
    }

    /// A row's origin. A phone's note, or another device's, says where it came from and when; «ventana» would be that
    /// device's window, not one of this Mac's, so its trigger is left out.
    static func origin(_ item: TrayItem) -> String {
        item.mobile || item.remote ? [source(item), item.shownAt.isEmpty ? "" : Timestamps.label(item.shownAt)]
                                         .filter { !$0.isEmpty }.joined(separator: " · ")
                                   : origin(app: item.app, trigger: item.trigger, at: item.createdAt)
    }
}

/// Biblioteca → Bandeja: notes, links, ideas and sounds of every app, filtered by kind, profile and project.
struct TrayView: View {
    @Bindable var model: Model
    @State private var store: TrayStore

    init(model: Model) {
        _model = Bindable(model)
        _store = State(initialValue: TrayStore(model: model))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Bandeja", subtitle: "Notas, enlaces, ideas y sonidos de todas las apps") {
                if store.loading { ProgressView().controlSize(.small) }
                TrayOrderMenu(store: store)
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") { Task { await store.refreshNow() } }
                    .disabled(store.loading)
            }
            TrayFilterBar(store: store)
            if !store.status.isEmpty {
                Nu9veBanner(.warning, message: store.status) { store.status = "" }
            }
            HStack(alignment: .top, spacing: 12) {
                ScrollView { TrayList(store: store) }
                    .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .modifier(Panel(padding: 8))
                if let item = store.selected {
                    ScrollView { TrayDetail(model: model, store: store, item: item) { EmptyView() } }
                        .frame(width: 320).frame(maxHeight: .infinity, alignment: .top)
                        .modifier(Panel())
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: store.filter) {
            if !store.filter.query.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            await store.load()
        }
        .task { await store.follow() }
    }
}

/// How the notes are ordered and of which app, behind one icon: in Inicio's Notas rápidas and in the Bandeja.
struct TrayOrderMenu: View {
    @Bindable var store: TrayStore
    var body: some View {
        SquareIconMenu("Ordenar y filtrar las notas", systemImage: "arrow.up.arrow.down", active: store.filter.app != nil) {
            Picker("Orden", selection: $store.order) {
                Text("Recientes").tag(Tray.Order.recent)
                Text("Últimos cambios").tag(Tray.Order.edited)
                Text("Por app").tag(Tray.Order.source)
                Text("Nombre").tag(Tray.Order.name)
            }.pickerStyle(.inline)
            Picker("Origen", selection: $store.filter.app) {
                Text("Todas las apps").tag(String?.none)
                ForEach(store.page.apps, id: \.self) { Text(verbatim: Tray.appName($0)).tag(Optional($0)) }
            }.pickerStyle(.inline)
        }
    }
}

/// Kind, profile, project, search and whether done ones show. `lockKind` hides the kind picker (Enlaces).
struct TrayFilterBar: View {
    @Bindable var store: TrayStore
    var lockKind = false
    var searchPrompt: LocalizedStringKey = "Buscar en la Bandeja"

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { kindPicker; menus; search }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) { kindPicker; menus }
                search
            }
        }
    }

    @ViewBuilder private var kindPicker: some View {
        if !lockKind {
            Picker("Tipo", selection: $store.filter.kind) {
                Text("Todo").tag(String?.none)
                ForEach(Tray.kinds, id: \.self) { kind in
                    let count = store.page.kinds[kind] ?? 0
                    Text(verbatim: count > 0 ? "\(TrayText.kinds(kind)) · \(count)" : TrayText.kinds(kind)).tag(Optional(kind))
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    private var menus: some View {
        HStack(spacing: 8) {
            Menu {
                Button("Todos los perfiles") { store.filter.profile = nil }
                Button("Sin perfil") { store.filter.profile = "" }
                if !store.page.profiles.isEmpty { Divider() }
                ForEach(store.page.profiles, id: \.self) { profile in
                    Button(profile) { store.filter.profile = profile }
                }
            } label: {
                Label(profileLabel, systemImage: "person.crop.circle")
            }
            .menuStyle(.borderlessButton).fixedSize()
            Menu {
                Button("Todos los proyectos") { store.filter.project = nil }
                Button("Sin proyecto") { store.filter.project = "" }
                if !store.page.projects.isEmpty { Divider() }
                ForEach(store.page.projects, id: \.self) { project in
                    Button(project) { store.filter.project = project }
                }
            } label: {
                Label(projectLabel, systemImage: "folder")
            }
            .menuStyle(.borderlessButton).fixedSize()
            Toggle("Hechos", isOn: $store.filter.showDone).toggleStyle(.checkbox)
                .help("Mostrar también lo marcado como hecho")
        }
    }

    private var search: some View {
        TextField(searchPrompt, text: $store.filter.query).textFieldStyle(.roundedBorder)
            .frame(minWidth: 160)
    }

    private var profileLabel: String {
        switch store.filter.profile {
        case nil: String(localized: "Perfil")
        case ""?: String(localized: "Sin perfil")
        case let profile?: profile
        }
    }

    private var projectLabel: String {
        switch store.filter.project {
        case nil: String(localized: "Proyecto")
        case ""?: String(localized: "Sin proyecto")
        case let project?: project
        }
    }
}

/// The rows of the Bandeja. `selection` adds a checkbox per row (Enlaces: «Preparar tanda»).
struct TrayList: View {
    @Bindable var store: TrayStore
    var selection: Binding<Set<String>>?
    var empty: LocalizedStringKey = "Nada en la Bandeja con estos filtros"

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 2) {
            let items = store.shown
            if items.isEmpty && !store.loading {
                Nu9veEmptyState(empty, systemImage: "tray").frame(maxWidth: .infinity, minHeight: 120)
            }
            ForEach(items) { item in
                HStack(spacing: 6) {
                    if let selection {
                        Toggle(isOn: Binding(get: { selection.wrappedValue.contains(item.id) }, set: { value in
                            if value { selection.wrappedValue.insert(item.id) } else { selection.wrappedValue.remove(item.id) }
                        })) { Text(item.label) }.labelsHidden().toggleStyle(.checkbox)
                    }
                    TrayRow(item: item, selected: store.selectedID == item.id)
                        .contentShape(Rectangle())
                        .onTapGesture { store.selectedID = store.selectedID == item.id ? nil : item.id }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { store.selectedID = item.id }
                }
            }
        }
    }
}

struct TrayRow: View {
    @Environment(\.creatorPalette) private var palette
    let item: TrayItem
    var selected = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: item.symbol).frame(width: 18)
                .foregroundStyle(item.favorite ? palette.accentText : Color.secondary)
                .accessibilityLabel(TrayText.kind(item.kind))
            VStack(alignment: .leading, spacing: 2) {
                Text(TrayText.label(item)).lineLimit(2).strikethrough(item.done)
                    .foregroundStyle(item.done ? palette.muted : palette.ink)
                Text(verbatim: TrayText.origin(item))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if !item.project.isEmpty || !item.shownTags.isEmpty {
                    Text(verbatim: ([item.project] + item.shownTags.map { "#\($0)" }).filter { !$0.isEmpty }.joined(separator: "  "))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if item.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Fijado") }
            if item.done { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(palette.success).accessibilityLabel("Hecho") }
        }
        .padding(.vertical, 5).padding(.horizontal, 6)
        .background(selected ? palette.accentSoft : Color.clear, in: palette.control)
    }
}

/// One element: where it came from, its text or transcript and audio, its URLs, and the actions. `extra` goes
/// before the actions (Enlaces puts the link's own fields there).
struct TrayDetail<Extra: View>: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @Bindable var store: TrayStore
    let item: TrayItem
    @ViewBuilder var extra: () -> Extra
    @State private var tagDraft = ""
    @State private var projectDraft = ""
    @State private var confirmingDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: item.symbol).foregroundStyle(.secondary)
                Text(verbatim: TrayText.kind(item.kind)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                SquareIconButton("Cerrar", systemImage: "xmark") { store.selectedID = nil }
            }
            Text(TrayText.label(item)).font(.headline).textSelection(.enabled)
            origin
            if item.voice || !item.audioPath.isEmpty {
                AudioClipView(path: item.audioPath, duration: item.duration)
            }
            if !item.text.isEmpty && item.text != item.label || item.voice && !item.text.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Nu9veSectionHeader(item.voice ? "Transcripción" : "Texto")
                    Text(item.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if item.voice && !item.transcriptModel.isEmpty {
                        Text(verbatim: item.transcriptModel + (item.transcriptFinal == false ? " · " + String(localized: "provisional") : ""))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if !item.urls.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Nu9veSectionHeader("Enlaces", count: item.urls.count)
                    ForEach(item.urls, id: \.self) { url in
                        Button { LinkOpening.open(url, profile: item.url == url ? item.browserProfile : "") { store.status = $0 } } label: {
                            Label(url, systemImage: "arrow.up.right").lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.link).font(.caption).help(url)
                    }
                }
            }
            tags
            project
            extra()
            actions
            if !item.own {
                Text("Es de \(TrayText.source(item)): nüün le agrega anotaciones y la app dueña lo edita o lo borra.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { reset() }
        .onChange(of: item.id) { reset() }
        .confirmationDialog("¿Borrar «\(item.label)»?", isPresented: $confirmingDelete) {
            Button("Borrar", role: .destructive) { Task { await store.delete(item) } }
        } message: {
            Text("Se borra de nüün y de su registro. No se puede deshacer.")
        }
    }

    private func reset() {
        tagDraft = ""
        projectDraft = item.project
    }

    private var origin: some View {
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent("App", value: TrayText.source(item))
            if !item.trigger.isEmpty {
                LabeledContent("Disparador", value: item.command.isEmpty ? TrayText.trigger(item.trigger)
                                                                          : "\(TrayText.trigger(item.trigger)) · \(item.command)")
            }
            if !item.shownAt.isEmpty { LabeledContent(item.mobile ? "Grabada" : "Hora", value: Timestamps.label(item.shownAt)) }
            if item.mobile, !item.capturedAt.isEmpty, !item.createdAt.isEmpty {
                LabeledContent("Llegó a esta Mac", value: Timestamps.label(item.createdAt))
            }
            if item.remote {
                LabeledContent("Desde", value: item.remoteName.isEmpty ? String(localized: "otro dispositivo") : item.remoteName)
            }
            if !item.profileID.isEmpty { LabeledContent("Perfil", value: item.profileID) }
        }
        .font(.caption)
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: 4) {
            Nu9veSectionHeader("Etiquetas", count: item.tags.isEmpty ? nil : item.tags.count)
            if !item.tags.isEmpty {
                FlowTags(tags: item.tags) { tag in
                    Task { await store.annotate(item, ["tags_remove": .array([.string(tag)])]) }
                }
            }
            HStack(spacing: 6) {
                TextField("Agregar etiquetas", text: $tagDraft).textFieldStyle(.roundedBorder)
                    .onSubmit(addTags)
                Button("Etiquetar", action: addTags)
                    .disabled(store.busy || Tray.tagsToAdd(tagDraft, existing: item.tags) == nil)
            }
        }
    }

    private func addTags() {
        guard let tags = Tray.tagsToAdd(tagDraft, existing: item.tags) else { return }
        tagDraft = ""
        Task { await store.annotate(item, ["tags_add": .array(tags.map(JSONValue.string))]) }
    }

    private var project: some View {
        VStack(alignment: .leading, spacing: 4) {
            Nu9veSectionHeader("Proyecto")
            ProjectPicker(model: model, text: $projectDraft, chips: 0, onSubmit: move)
            HStack(spacing: 6) {
                Button("Mover a este proyecto", action: move)
                    .disabled(store.busy || projectDraft.trimmingCharacters(in: .whitespaces).isEmpty
                              || projectDraft.trimmingCharacters(in: .whitespaces) == item.project)
                if !item.project.isEmpty {
                    Button("Quitar del proyecto") {
                        Task { await store.annotate(item, ["project": .null]) }
                    }.disabled(store.busy)
                }
            }
        }
    }

    private func move() {
        let name = projectDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != item.project else { return }
        Task { await store.annotate(item, ["project": .string(String(name.prefix(128)))]) }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button(item.done ? "Marcar pendiente" : "Marcar hecho", systemImage: item.done ? "arrow.uturn.backward" : "checkmark") {
                Task { await store.annotate(item, ["done": .bool(!item.done)]) }
            }
            .buttonStyle(Nu9veButtonStyle(prominent: !item.done)).disabled(store.busy)
            Button(item.pinned ? "Soltar" : "Fijar", systemImage: item.pinned ? "pin.slash" : "pin") {
                Task { await store.annotate(item, ["pinned": .bool(!item.pinned)]) }
            }
            .disabled(store.busy)
            if let target = item.url.isEmpty ? item.urls.first : item.url {
                Button("Abrir", systemImage: "arrow.up.right") {
                    LinkOpening.open(target, profile: target == item.url ? item.browserProfile : "") { store.status = $0 }
                }
            }
            Spacer()
            if item.own {
                Button("Borrar", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    .disabled(store.busy)
            }
        }
        .controlSize(.small)
    }
}

/// Tags as small chips that wrap; a click on the × removes one (an annotation, as tagging is).
struct FlowTags: View {
    @Environment(\.creatorPalette) private var palette
    let tags: [String]
    let remove: (String) -> Void
    var body: some View {
        WrappingStack(spacing: 4) {
            ForEach(tags, id: \.self) { tag in
                HStack(spacing: 3) {
                    Text(verbatim: tag).font(.caption)
                    Button { remove(tag) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                        .buttonStyle(.plain).accessibilityLabel("Quitar \(tag)")
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(palette.raised.opacity(0.6), in: palette.control)
            }
        }
    }
}

/// Lays children in rows that wrap at the width it gets.
struct WrappingStack: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0; var y: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty && rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// A voice note's audio: play and pause in place, or show it in Finder. The file lives where its app keeps it.
struct AudioClipView: View {
    let path: String
    let duration: Double
    @State private var player: AVPlayer?
    @State private var playing = false

    private var exists: Bool { !path.isEmpty && FileManager.default.fileExists(atPath: path) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button(playing ? "Pausar" : "Escuchar", systemImage: playing ? "pause.fill" : "play.fill") { toggle() }
                    .disabled(!exists)
                if duration > 0 {
                    Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                SquareIconButton("Mostrar en Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
                .disabled(!exists)
            }
            if !exists {
                Text(path.isEmpty ? "Esta nota no trae audio." : "El audio no está en esta Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard let ended = note.object as? AVPlayerItem, ended === player?.currentItem else { return }
            playing = false
            player?.seek(to: .zero)
        }
        .onChange(of: path) { stop() }
        .onDisappear { stop() }
    }

    private func toggle() {
        if player == nil { player = PlaybackRegistry.shared.tracked(AVPlayer(url: URL(fileURLWithPath: path))) }
        if playing { player?.pause() } else { player?.play() }
        playing.toggle()
    }

    private func stop() {
        player?.pause()
        player = nil
        playing = false
    }
}
