import AppKit
import NuMacShell
import SwiftUI
import NuunCore

/// Notas rápidas (2026-12-13, was Enlaces): the Bandeja of every kind (nu9ve-items-v1) with a quick entry. What is
/// typed is a nüün `note` (`items_save`); a text that is only a URL is saved as a `link`, and a pasted list of URLs as
/// one link each. Under the list, «En notas» lists the URLs inside notes and ideas of any app, with the note they come
/// from. In Inicio it is a short list (pinned, favorite links, then the latest); expanded it is the whole manager,
/// with the link actions (Brave profile, «Preparar tanda» downloads) on the links.
struct LinksView: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @Binding var expanded: Bool
    @State private var store: TrayStore
    @State private var input = ""
    @State private var draft: LinkDraft?
    @State private var noteDraft: NoteDraft?
    @State private var selected: Set<String> = []
    @State private var decisions: [String: String] = [:]
    @State private var reviewing = false
    @State private var batch = ""
    @State private var downloadResults: [String: String] = [:]
    @AppStorage("nuun.ytdlp.path") private var youtube = ""
    @AppStorage("nuun.scdl.path") private var soundcloud = ""

    init(model: Model, expanded: Binding<Bool>) {
        _model = Bindable(model)
        _expanded = expanded
        _store = State(initialValue: TrayStore(model: model))
    }

    private var items: [TrayItem] { store.shown }
    /// Approved phones that never sent a note: said here, where the missing notes are looked for.
    private var silentPhones: [String] {
        SuiteDevices.silentPhones(space: model.suiteAccount.space, sync: model.suiteAccount.sync)
    }
    private var links: [TrayItem] { items.filter { $0.kind == "link" } }

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 12 : 8) {
            HomeSectionHeader(symbol: "note.text", title: "Notas rápidas", count: items.count) {
                TrayOrderMenu(store: store)
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") { Task { await store.refreshNow() } }
                    .disabled(store.loading)
                if expanded {
                    Button("Volver a Inicio", systemImage: "arrow.left") { expanded = false }
                } else {
                    SquareIconButton("Ver notas", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
                }
            }
            HStack(alignment: .top, spacing: 6) {
                TextField("Escribe una nota o pega un enlace", text: $input, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(expanded ? 1...4 : 1...2)
                    .onSubmit(saveInput)
                if expanded {
                    Button("Guardar", systemImage: "plus") { saveInput() }
                        .buttonStyle(Nu9veButtonStyle(prominent: true))
                        .disabled(store.busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    SquareIconButton("Guardar", systemImage: "plus") { saveInput() }
                        .disabled(store.busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            ForEach(silentPhones, id: \.self) { device in
                Label { HomeDevicesSection.silentPhone(device) } icon: { Image(systemName: "exclamationmark.triangle") }
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if expanded {
                controls
                if reviewing { ScrollView { review } }
                else {
                    HStack(alignment: .top, spacing: 12) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                TrayList(store: store, selection: $selected, empty: "Nada con estos filtros")
                                noteLinks
                            }
                        }
                        .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        if let item = store.selected {
                            ScrollView {
                                TrayDetail(model: model, store: store, item: item) { linkFields(item); noteFields(item) }
                            }
                            .frame(width: 300).frame(maxHeight: .infinity, alignment: .top)
                            .modifier(Panel())
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            } else {
                quickList
            }
            if !store.status.isEmpty {
                Text(store.status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
            }
        }
        .frame(maxHeight: expanded ? .infinity : nil, alignment: .top)
        .modifier(Panel())
        .task(id: store.filter) {
            if !store.filter.query.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            await store.load()
        }
        .task { await store.follow() }
        .task {
            model.suiteAccount.checkAvailability()
            if model.suiteAccount.isAvailable { await model.suiteAccount.refreshSpace() }
        }
        .onChange(of: expanded) { _, now in
            if !now { store.filter = TrayFilter(); store.selectedID = nil; reviewing = false }
        }
        .onChange(of: store.selectedID) {
            draft = store.selected.flatMap(LinkDraft.init)
            noteDraft = store.selected.flatMap(NoteDraft.init)
        }
    }

    /// Quick access: pinned first, then favorite links, then the latest. A link opens (with its Brave profile); a
    /// note or anything else opens expanded with it selected.
    private var quickList: some View {
        let shown = Tray.quickItems(items)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(shown) { item in
                Button { openQuick(item) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: Tray.symbol(kind: item.kind, voice: item.voice, favorite: item.favorite))
                            .font(.caption)
                            .foregroundStyle(item.favorite || item.pinned ? palette.accentText : Color.secondary)
                        Text(TrayText.label(item)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if !item.own {
                            Text(verbatim: TrayText.source(item)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        } else if !item.browserProfile.isEmpty {
                            Text(item.browserProfile).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain).font(.callout)
                .help(item.kind == "link" ? item.url : item.label)
            }
            if items.count > shown.count {
                Button("Ver las \(items.count)") { expanded = true }.buttonStyle(.link).font(.caption)
            }
        }
    }

    private func openQuick(_ item: TrayItem) {
        if item.kind == "link", !item.url.isEmpty {
            LinkOpening.open(item.url, profile: item.browserProfile) { store.status = $0 }
        } else {
            expanded = true
            store.selectedID = item.id
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            TrayFilterBar(store: store, searchPrompt: "Buscar notas, enlaces y etiquetas")
            HStack {
                Button("Preparar tanda", systemImage: "music.note.list") {
                    decisions = Dictionary(uniqueKeysWithValues: selectedLinks.map { ($0.id, "keep") })
                    downloadResults = [:]
                    reviewing = true
                }.disabled(selectedLinks.isEmpty || store.busy || reviewing)
                .help("Descargar el audio o el video de los enlaces seleccionados")
                Spacer()
                if !selected.isEmpty { Text("\(selected.count) seleccionados").foregroundStyle(.secondary) }
            }
            DisclosureGroup("Descargadores") {
                LabeledContent("yt-dlp") { executableField($youtube, tool: "yt-dlp") }
                LabeledContent("scdl") { executableField($soundcloud, tool: "scdl") }
            }
        }
    }

    /// The selected elements that are links: the only ones «Preparar tanda» downloads.
    private var selectedLinks: [TrayItem] { links.filter { selected.contains($0.id) } }

    /// The URLs inside notes and ideas of every app, each with the note it comes from.
    @ViewBuilder private var noteLinks: some View {
        let found = store.page.noteLinks.filter { store.filter.app == nil || $0.fromApp == store.filter.app }
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Nu9veSectionHeader("En notas", count: found.count)
                ForEach(found) { link in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: Tray.symbol(kind: link.fromKind)).foregroundStyle(.secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: link.url).lineLimit(1).truncationMode(.middle)
                            Text("De \(TrayText.kind(link.fromKind).lowercased()) · \(TrayText.origin(app: link.fromApp, trigger: link.trigger, at: link.createdAt))")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            let quote = link.fromTitle.isEmpty ? link.excerpt : link.fromTitle
                            if !quote.isEmpty {
                                Text(verbatim: "«\(quote)»").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 4)
                        if link.saved.isEmpty {
                            Button("Guardar") { saveFromNote(link) }.controlSize(.small).disabled(store.busy)
                                .help("Guardarlo en tus enlaces, apuntando a la nota")
                        } else {
                            Image(systemName: "checkmark.circle").foregroundStyle(palette.success)
                                .help("Ya está en tus enlaces").accessibilityLabel("Ya está en tus enlaces")
                        }
                        Button { LinkOpening.open(link.url) { store.status = $0 } } label: { Image(systemName: "arrow.up.right") }
                            .buttonStyle(.borderless).accessibilityLabel("Abrir")
                    }
                    .padding(5)
                }
            }
            .modifier(Panel(padding: 8))
        }
    }

    /// A saved link's own fields, as before the Bandeja: title, notes, Brave profile and favorite. Tags, project and
    /// done are the Bandeja's (annotations), above.
    @ViewBuilder private func linkFields(_ item: TrayItem) -> some View {
        if item.own, let binding = Binding($draft), draft?.id == item.itemID {
            VStack(alignment: .leading, spacing: 8) {
                Nu9veSectionHeader("Detalle del enlace")
                TextField("URL", text: binding.url)
                TextField("Título", text: binding.title)
                TextField("Notas", text: binding.notes, axis: .vertical).lineLimit(2...4)
                TextField("Directorio de perfil de Brave", text: binding.profile)
                    .help("Por ejemplo, Default o Profile 2")
                Toggle("Favorito", isOn: binding.favorite)
                Button("Guardar cambios") { persist(binding.wrappedValue) }
                    .disabled(store.busy || LinkOpening.validURL(binding.wrappedValue.url) == nil)
            }
            .textFieldStyle(.roundedBorder)
        }
    }

    /// One of nüün's own notes or ideas: its text and title (`items_save`). Tags, project and done are the
    /// Bandeja's (annotations), above.
    @ViewBuilder private func noteFields(_ item: TrayItem) -> some View {
        if item.own, let binding = Binding($noteDraft), noteDraft?.id == item.itemID {
            VStack(alignment: .leading, spacing: 8) {
                Nu9veSectionHeader(item.kind == "idea" ? "Editar idea" : "Editar nota")
                TextField("Título", text: binding.title)
                TextField("Texto", text: binding.text, axis: .vertical).lineLimit(3...8)
                Button("Guardar cambios") { Task { await store.perform("items_save", binding.wrappedValue.params) } }
                    .disabled(store.busy || binding.wrappedValue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .textFieldStyle(.roundedBorder)
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Nombre de la tanda en Descargas", text: $batch).textFieldStyle(.roundedBorder)
            ForEach(selectedLinks) { link in
                VStack(alignment: .leading, spacing: 4) {
                    Picker(link.label, selection: Binding(get: { decisions[link.id] ?? "keep" },
                                                          set: { decisions[link.id] = $0 })) {
                        Text("Sólo guardar").tag("keep")
                        if LinkOpening.service(link.url) != nil { Text("Descargar audio").tag("audio") }
                        if LinkOpening.service(link.url) == "yt-dlp" { Text("Descargar video").tag("video") }
                    }.disabled(store.busy || downloadResults[link.id] == "")
                    if let result = downloadResults[link.id] {
                        Text(result.isEmpty ? "Descarga lista" : result).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Volver") { reviewing = false }.disabled(store.busy)
                Button("Descargar seleccionados", systemImage: "arrow.down") { download() }
                    .buttonStyle(Nu9veButtonStyle(prominent: true))
                    .disabled(store.busy || batch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              !decisions.contains { $0.value != "keep" && downloadResults[$0.key] != "" })
            }
        }
    }

    private func executableField(_ path: Binding<String>, tool: String) -> some View {
        HStack {
            TextField("Ruta del ejecutable", text: path).textFieldStyle(.roundedBorder)
            Button("Elegir…") {
                let picker = NSOpenPanel()
                picker.canChooseFiles = true
                picker.canChooseDirectories = false
                if picker.runModal() == .OK, let url = picker.url { path.wrappedValue = url.path }
            }
            Image(systemName: executable(path.wrappedValue, tool: tool).isEmpty ? "questionmark.circle" : "checkmark.circle")
                .accessibilityLabel(executable(path.wrappedValue, tool: tool).isEmpty ? "No disponible" : "Disponible")
        }
    }

    private func executable(_ preference: String, tool: String) -> String {
        let paths = ProcessInfo.processInfo.environment["PATH", default: ""]
            .split(separator: ":").map(String.init)
        let directories = paths + ["/opt/homebrew/bin", "/usr/local/bin"]
        let candidates = preference.isEmpty ? directories.map { "\($0)/\(tool)" } : [preference]
        return candidates.first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) } ?? ""
    }

    /// A pasted list of URLs is one link each; anything else is one `items_save` (a lone URL stays a link there).
    private func saveInput() {
        guard let entry = Tray.quickEntry(input) else { return }
        Task {
            switch entry {
            case .links(let urls):
                for url in urls {
                    guard await store.perform("bookmark_save", ["url": .string(url)]) != nil else { return }
                }
                store.status = String(localized: "\(urls.count) enlaces guardados.")
            case .text(let text):
                guard let answer = await store.perform("items_save", ["text": .string(text)]) else { return }
                store.status = answer["saved_as"].string == "link"
                    ? String(localized: "Guardado como enlace.") : String(localized: "Nota guardada.")
            }
            input = ""
        }
    }

    private func saveFromNote(_ link: TrayNoteLink) {
        Task {
            await store.perform("bookmark_save", ["url": .string(link.url),
                                                  "from": .object(["app": .string(link.fromApp), "kind": .string(link.fromKind),
                                                                   "id": .string(link.fromID)])])
        }
    }

    private func persist(_ draft: LinkDraft) {
        Task { await store.perform("bookmark_save", draft.params) }
    }

    private func download() {
        let pending = links.filter { selected.contains($0.id) && decisions[$0.id] != "keep" && downloadResults[$0.id] != "" }
        let name = batch.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            for link in pending {
                guard let tool = LinkOpening.service(link.url), let kind = decisions[link.id] else { continue }
                store.status = String(localized: "Descargando \(link.label)…")
                let answer = await store.perform("bookmark_download", [
                    "item": .object(["app": .string(link.app), "id": .string(link.itemID)]), "kind": .string(kind),
                    "batch": .string(name), "executable": .string(executable(tool == "yt-dlp" ? youtube : soundcloud, tool: tool))])
                downloadResults[link.id] = answer == nil ? store.status : ""
            }
            store.status = ""
        }
    }
}

/// The fields of one of nüün's own notes or ideas being edited.
private struct NoteDraft: Equatable {
    let id: String
    var title: String
    var text: String

    init?(_ item: TrayItem) {
        guard item.own, item.kind == "note" || item.kind == "idea" else { return nil }
        id = item.itemID
        title = item.title
        text = item.text
    }

    var params: [String: JSONValue] {
        ["id": .string(id), "title": .string(title), "text": .string(text)]
    }
}

/// The fields of one of nüün's own links being edited.
private struct LinkDraft: Equatable {
    let id: String
    var url: String
    var title: String
    var notes: String
    var profile: String
    var favorite: Bool

    init?(_ item: TrayItem) {
        guard item.own, item.kind == "link" else { return nil }
        id = item.itemID
        url = item.url
        title = item.title
        notes = item.text
        profile = item.browserProfile
        favorite = item.favorite
    }

    var params: [String: JSONValue] {
        ["id": .string(id), "url": .string(url.trimmingCharacters(in: .whitespacesAndNewlines)), "title": .string(title),
         "notes": .string(notes), "profile": .string(profile), "favorite": .bool(favorite)]
    }
}
