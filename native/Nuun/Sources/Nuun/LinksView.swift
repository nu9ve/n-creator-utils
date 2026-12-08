import AppKit
import NuMacShell
import SwiftUI
import NuunCore

struct LinksView: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @Binding var expanded: Bool
    @State private var input = ""
    @State private var query = ""
    @State private var entries: JSONValue = .null
    @State private var editor: LinkDraft?
    @State private var selected: Set<String> = []
    @State private var decisions: [String: String] = [:]
    @State private var reviewing = false
    @State private var batch = ""
    @State private var busy = false
    @State private var status = ""
    @State private var downloadResults: [String: String] = [:]
    @AppStorage("nuun.ytdlp.path") private var youtube = ""
    @AppStorage("nuun.scdl.path") private var soundcloud = ""

    var body: some View {
        VStack(alignment: .leading, spacing: expanded ? 12 : 8) {
            HStack {
                SectionTitle("Enlaces")
                if !links.isEmpty { Text("\(links.count)").foregroundStyle(.secondary) }
                Spacer()
                if expanded {
                    Button("Volver a Inicio", systemImage: "arrow.left") { expanded = false }
                } else {
                    SquareIconButton("Ver enlaces", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
                }
            }
            HStack(alignment: .top, spacing: 6) {
                TextField("Pega una URL o una lista de enlaces", text: $input, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(expanded ? 1...4 : 1...2)
                    .onSubmit(saveInput)
                if expanded {
                    Button("Guardar", systemImage: "plus") { saveInput() }
                        .buttonStyle(Nu9veButtonStyle(prominent: true))
                        .disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    SquareIconButton("Guardar", systemImage: "plus") { saveInput() }
                        .disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if expanded {
                controls
                if reviewing { ScrollView { review } }
                else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            ScrollView { linkList }.frame(minWidth: 300, maxWidth: .infinity, alignment: .leading)
                            if editor != nil { ScrollView { inspector }.frame(width: 280) }
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                linkList
                                if editor != nil { inspector }
                            }
                        }
                    }
                }
            } else {
                quickList
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3) }
        }
        .frame(maxHeight: expanded ? .infinity : nil, alignment: .top)
        .modifier(Panel())
        .task(id: expanded) { await fetch() }
    }

    /// Quick access: favorites first, a click opens them (with their Brave profile); the rest live in «Ver enlaces».
    private var quickList: some View {
        let shown = Array(links.prefix(5))
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(shown) { link in
                Button { open(link) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: link.favorite ? "star.fill" : "link").font(.caption)
                            .foregroundStyle(link.favorite ? palette.accentText : Color.secondary)
                        Text(link.label).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if !link.profile.isEmpty { Text(link.profile).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain).font(.callout)
                .help(link.url)
            }
            if links.count > shown.count {
                Button("Ver los \(links.count)") { expanded = true }.buttonStyle(.link).font(.caption)
            }
        }
    }

    private var links: [LinkDraft] {
        entries.object.values.map(LinkDraft.init).sorted {
            if $0.favorite != $1.favorite { return $0.favorite }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Buscar enlaces y etiquetas", text: $query).textFieldStyle(.roundedBorder)
            HStack {
                Button("Preparar tanda", systemImage: "music.note.list") {
                    decisions = Dictionary(uniqueKeysWithValues: selected.map { ($0, "keep") })
                    downloadResults = [:]
                    reviewing = true
                }.disabled(selected.isEmpty || busy || reviewing)
                Spacer()
                if !selected.isEmpty { Text("\(selected.count) seleccionados").foregroundStyle(.secondary) }
            }
            DisclosureGroup("Descargadores") {
                LabeledContent("yt-dlp") { executableField($youtube, tool: "yt-dlp") }
                LabeledContent("scdl") { executableField($soundcloud, tool: "scdl") }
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

    private var linkList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(links.filter { link in
                query.isEmpty || [link.label, link.url, link.tags, link.notes].contains { $0.localizedCaseInsensitiveContains(query) }
            }) { link in
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(get: { selected.contains(link.id) }, set: { value in
                        if value { selected.insert(link.id) } else { selected.remove(link.id) }
                    })) { Text(link.label) }.labelsHidden().toggleStyle(.checkbox)
                    Button { editor = link } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(link.label, systemImage: link.favorite ? "star.fill" : "link")
                            Text(link.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    Button { open(link) } label: { Image(systemName: "arrow.up.right") }
                        .buttonStyle(.borderless).accessibilityLabel("Abrir")
                }.padding(5)
                Divider()
            }
        }
    }

    @ViewBuilder private var inspector: some View {
        if let draft = Binding($editor) {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Detalle del enlace")
                TextField("Título", text: draft.title)
                TextField("Etiquetas", text: draft.tags)
                TextField("Notas", text: draft.notes, axis: .vertical).lineLimit(2...4)
                TextField("Directorio de perfil de Brave", text: draft.profile)
                    .help("Por ejemplo, Default o Profile 2")
                Toggle("Favorito", isOn: draft.favorite)
                HStack {
                    Button("Guardar cambios") { persist(draft.wrappedValue) }.disabled(busy)
                    Button("Abrir", systemImage: "arrow.up.right") { open(draft.wrappedValue) }
                }
                Button("Quitar enlace", role: .destructive) { persist(draft.wrappedValue, remove: true) }
                    .disabled(busy)
            }.textFieldStyle(.roundedBorder).modifier(Panel())
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Nombre de la tanda en Descargas", text: $batch).textFieldStyle(.roundedBorder)
            ForEach(links.filter { selected.contains($0.id) }) { link in
                VStack(alignment: .leading, spacing: 4) {
                    Picker(link.label, selection: Binding(get: { decisions[link.id] ?? "keep" },
                                                          set: { decisions[link.id] = $0 })) {
                        Text("Sólo guardar").tag("keep")
                        if link.service != nil { Text("Descargar audio").tag("audio") }
                        if link.service == "yt-dlp" { Text("Descargar video").tag("video") }
                    }.disabled(busy || downloadResults[link.id] == "")
                    if let result = downloadResults[link.id] {
                        Text(result.isEmpty ? "Descarga lista" : result).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Button("Volver") { reviewing = false }.disabled(busy)
                Button("Descargar seleccionados", systemImage: "arrow.down") { download() }
                    .buttonStyle(Nu9veButtonStyle(prominent: true))
                    .disabled(busy || batch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              !decisions.contains { $0.value != "keep" && downloadResults[$0.key] != "" })
            }
        }
    }

    private func executable(_ preference: String, tool: String) -> String {
        let paths = ProcessInfo.processInfo.environment["PATH", default: ""]
            .split(separator: ":").map(String.init)
        let directories = paths + ["/opt/homebrew/bin", "/usr/local/bin"]
        let candidates = preference.isEmpty ? directories.map { "\($0)/\(tool)" } : [preference]
        return candidates.first { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) } ?? ""
    }

    private func fetch() async {
        guard let client = model.client else { return }
        do { entries = try await client.call("bookmarks") }
        catch { status = error.localizedDescription }
    }

    private func saveInput() {
        guard let client = model.client else { return }
        let urls = input.split(whereSeparator: \.isWhitespace).map(String.init)
        guard urls.allSatisfy({ LinkDraft.validURL($0) != nil }) else {
            status = String(localized: "Usa enlaces HTTP o HTTPS, uno por línea.")
            return
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                for url in urls { entries = try await client.call("bookmark_save", ["url": .string(url)]) }
                input = ""
                status = String(localized: "Enlaces guardados.")
            } catch { status = error.localizedDescription }
        }
    }

    private func persist(_ draft: LinkDraft, remove: Bool = false) {
        guard let client = model.client else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                var params = draft.params
                params["remove"] = .bool(remove)
                entries = try await client.call("bookmark_save", params)
                if remove { selected.remove(draft.id); editor = nil }
                status = ""
            } catch { status = error.localizedDescription }
        }
    }

    private func open(_ draft: LinkDraft) {
        guard let url = LinkDraft.validURL(draft.url) else { return }
        guard !draft.profile.isEmpty else { NSWorkspace.shared.open(url); return }
        guard !draft.profile.hasPrefix("."), !draft.profile.contains("/"), !draft.profile.contains("\\"),
              let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              FileManager.default.fileExists(atPath: data.appendingPathComponent("BraveSoftware/Brave-Browser")
                .appendingPathComponent(draft.profile).path),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.brave.Browser") else {
            status = String(localized: "No se encontró ese perfil de Brave.")
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["--profile-directory=\(draft.profile)", url.absoluteString]
        NSWorkspace.shared.openApplication(at: app, configuration: config) { _, error in
            if let error { Task { @MainActor in status = error.localizedDescription } }
        }
    }

    private func download() {
        guard let client = model.client else { return }
        let pending = links.filter { selected.contains($0.id) && decisions[$0.id] != "keep" && downloadResults[$0.id] != "" }
        let name = batch.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        Task {
            defer { busy = false }
            for link in pending {
                guard let tool = link.service, let kind = decisions[link.id] else { continue }
                status = String(localized: "Descargando \(link.label)…")
                do {
                    _ = try await client.call("bookmark_download", ["url": .string(link.url), "kind": .string(kind),
                        "batch": .string(name), "executable": .string(executable(tool == "yt-dlp" ? youtube : soundcloud, tool: tool))])
                    downloadResults[link.id] = ""
                } catch { downloadResults[link.id] = error.localizedDescription }
            }
            status = ""
        }
    }
}

private struct LinkDraft: Identifiable {
    let url: String
    var title: String
    var tags: String
    var notes: String
    var profile: String
    var favorite: Bool
    var id: String { url }
    var label: String { title.isEmpty ? url : title }

    init(_ value: JSONValue) {
        url = value["url"].string
        title = value["title"].string
        tags = value["tags"].string
        notes = value["notes"].string
        profile = value["profile"].string
        favorite = value["favorite"].bool
    }

    static func validURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    var service: String? {
        guard let host = Self.validURL(url)?.host()?.lowercased() else { return nil }
        if host == "youtube.com" || host == "youtu.be" || host.hasSuffix(".youtube.com") { return "yt-dlp" }
        if host == "soundcloud.com" || host.hasSuffix(".soundcloud.com") { return "scdl" }
        return nil
    }

    var params: [String: JSONValue] {
        ["url": .string(url), "title": .string(title), "tags": .string(tags),
         "notes": .string(notes), "profile": .string(profile), "favorite": .bool(favorite)]
    }
}
