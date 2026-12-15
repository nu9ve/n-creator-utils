import Foundation
import Nu9veLights
import NuMacShell
import NuunCore
import SwiftUI

/// Controladores → «Luces de la suite» (L2-nüün, docs/features/home-lights.md#luces-de-la-suite): the suite's looks and
/// groups and nüün's own selection, edited as a draft. Nothing is written until «Revisar cambios…»; then the agent
/// writes it (nu9ve-lights-v1 §5). Fixed to the window: the lists and the inspector each scroll on their own.
struct SuiteLightsView: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var editor: SuiteLightsEditor
    /// QA renders a fixture and never reads the agent.
    var live = true
    /// `look:<id>`, `fav:<id>` (a favorite), `group:<id>`, `new-look` or `new-group`.
    @State var selection: String?
    @State var reviewing = false
    @State private var newTitle = ""
    @State private var newFixtures: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Luces de la suite").font(palette.heading(.headline))
                    Text("Los looks y grupos que ven todas las apps, y lo que nüün muestra de ellos. Los escribe el agente, sólo después de revisar los cambios.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if live { Button("Volver a leer", systemImage: "arrow.clockwise") { Task { await editor.load() } }.disabled(editor.busy) }
            }
            if let error = editor.error { Nu9veBanner(.warning, message: Self.text(error)) { editor.error = nil } }
            if editor.base == nil {
                Nu9veEmptyState(verbatim: editor.busy ? String(localized: "Leyendo las luces de la suite…") : String(localized: "No se pudieron leer las luces de la suite."),
                                systemImage: "lightbulb.2")
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    lists.frame(maxWidth: .infinity, maxHeight: .infinity)
                    ScrollView { inspector.frame(maxWidth: .infinity, alignment: .leading) }
                        .modifier(Panel()).frame(width: 300).frame(maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
                footer
            }
        }
        .task { if live && editor.base == nil { await editor.load() } }
        .sheet(isPresented: $reviewing) { review }
    }

    // MARK: lists

    private var lists: some View {
        List(selection: $selection) {
            Section {
                ForEach(editor.draft.looks, id: \.id) { look in lookRow(look).tag("look:" + look.id) }
                    .onMove { editor.draft.moveLooks(from: $0, to: $1) }
            } header: {
                header("Looks de la suite", add: "Nuevo look") { newTitle = ""; newFixtures = Set(editor.litFixtures); selection = "new-look" }
            }
            Section {
                if editor.draft.groups.isEmpty {
                    Text("Ningún grupo: un grupo junta luces de cualquier marca para pedirles algo de una vez.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(editor.draft.groups) { group in groupRow(group).tag("group:" + group.id) }
                    .onMove { editor.draft.moveGroups(from: $0, to: $1) }
            } header: {
                header("Grupos de la suite", add: "Nuevo grupo") { newTitle = ""; newFixtures = []; selection = "new-group" }
            }
            Section {
                if editor.draft.favorites.isEmpty {
                    Text("Sin favoritos: márcalos en el inspector de cada look.").font(.caption).foregroundStyle(.secondary)
                }
                // Row ids differ from the looks' above: a List row is known by its id across sections.
                ForEach(editor.draft.favorites.map { "fav:" + $0 }, id: \.self) { tag in
                    let id = String(tag.dropFirst(4))
                    HStack {
                        Image(systemName: "star.fill").foregroundStyle(palette.warning)
                        Text(verbatim: editor.draft.look(id)?.title ?? id)
                        Spacer()
                        if editor.draft.own.contains(where: { $0.id == id }) { Text("De nüün").font(.caption).foregroundStyle(.secondary) }
                    }
                    .tag(tag)
                }
                .onMove { editor.draft.moveFavorites(from: $0, to: $1) }
            } header: {
                Text("Favoritos de nüün").font(.caption.weight(.semibold))
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .modifier(Panel(padding: 6))
    }

    private func header(_ title: LocalizedStringKey, add: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.caption.weight(.semibold))
            Spacer()
            Button(action: action) { Label(add, systemImage: "plus") }.buttonStyle(.link).font(.caption)
        }
    }

    private func lookRow(_ look: SuiteLightsLibrary.Look) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Self.swatch(look.color) ?? palette.ink.opacity(0.15)).frame(width: 12, height: 12)
            Text(verbatim: look.title)
            if editor.draft.favorites.contains(look.id) { Image(systemName: "star.fill").font(.caption).foregroundStyle(palette.warning) }
            Spacer()
            if look.id == editor.draft.recordingLook { Label("Grabación", systemImage: "record.circle").font(.caption).foregroundStyle(palette.danger) }
            Text(summary(look)).font(.caption).foregroundStyle(.secondary)
            if editor.base?.looks.contains(where: { $0.id == look.id }) == false { Text("Nuevo").font(.caption).foregroundStyle(palette.accent) }
        }
    }

    private func groupRow(_ group: SuiteLightsLibrary.Group) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.on.square").foregroundStyle(.secondary)
            Text(verbatim: group.title)
            Spacer()
            Text(Self.lights(group.members.count)).font(.caption).foregroundStyle(.secondary)
            if editor.base?.group(group.id) == nil { Text("Nuevo").font(.caption).foregroundStyle(palette.accent) }
        }
    }

    private func summary(_ look: SuiteLightsLibrary.Look) -> String {
        if look.scene != nil { return String(localized: "Escena del puente") }
        return Self.lights(look.targets.count)
    }

    static func lights(_ n: Int) -> String { n == 1 ? String(localized: "1 luz") : String(localized: "\(n) luces") }

    // MARK: inspector

    @ViewBuilder private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            if selection == "new-look" {
                newLook
            } else if selection == "new-group" {
                newGroup
            } else if let id = selection?.dropPrefix("look:") ?? selection?.dropPrefix("fav:"), let look = editor.draft.look(id) {
                lookInspector(look)
            } else if let id = selection?.dropPrefix("group:"), let group = editor.draft.group(id) {
                groupInspector(group)
            } else {
                Text("Elige un look o un grupo para editarlo. Arrastra las filas para ordenarlas.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var newLook: some View {
        VStack(alignment: .leading, spacing: 8) {
            Nu9veSectionHeader("Nuevo look")
            TextField("Nombre", text: $newTitle).textFieldStyle(.roundedBorder)
            Text("Ajusta las luces antes de crearlo: se toma el estado confirmado de las que marques (encendido, brillo y color o temperatura según el foco).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            fixtureToggles($newFixtures, readable: true)
            Button("Crear") {
                let states = editor.capture(newFixtures)
                let id = editor.draft.addLook(title: newTitle, states: states)
                selection = "look:" + id
            }
            .buttonStyle(Nu9veButtonStyle(prominent: true))
            .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty || editor.capture(newFixtures).isEmpty)
        }
    }

    private var newGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Nu9veSectionHeader("Nuevo grupo")
            TextField("Nombre", text: $newTitle).textFieldStyle(.roundedBorder)
            Text("Un grupo de la suite puede mezclar marcas: el agente reparte lo que se le pide a cada puente.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            fixtureToggles($newFixtures, readable: false)
            Button("Crear") {
                let order = editor.fixtures.map(\.id).filter(newFixtures.contains)
                let id = editor.draft.addGroup(title: newTitle, members: order)
                selection = "group:" + id
            }
            .buttonStyle(Nu9veButtonStyle(prominent: true))
            .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty || newFixtures.isEmpty)
        }
    }

    @ViewBuilder private func lookInspector(_ look: SuiteLightsLibrary.Look) -> some View {
        let own = editor.draft.own.contains { $0.id == look.id } && !editor.draft.looks.contains { $0.id == look.id }
        Nu9veSectionHeader(own ? "Look de nüün" : "Look de la suite")
        if own {
            Text("Es propio de nüün (por ejemplo, una escena marcada como favorita en Inicio). Aquí sólo cambia si es favorito.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: look.title)
        } else {
            TextField("Nombre", text: Binding(get: { look.title }, set: { editor.draft.rename(look: look.id, to: $0) }))
                .textFieldStyle(.roundedBorder)
            HStack {
                ColorPicker("Color del botón", selection: Binding(
                    get: { Self.swatch(look.color) ?? .gray },
                    set: { editor.draft.setColor(look: look.id, Self.hex($0)) }), supportsOpacity: false)
                if look.color != nil { Button("Sin color") { editor.draft.setColor(look: look.id, nil) }.buttonStyle(.link).font(.caption) }
            }
            Picker("Transición", selection: Binding(get: { look.transition }, set: { editor.draft.setTransition(look: look.id, $0) })) {
                Text("Por omisión").tag(String?.none)
                ForEach(editor.transitions, id: \.id) { t in Text(verbatim: t.title).tag(Optional(t.id)) }
            }
            if let scene = look.scene {
                Text("Recuerda una escena del puente (\(scene)).").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Pide a: \(look.targets.map(name).joined(separator: ", "))")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            // Only a look aimed at fixtures is taken again: one that names a group, room or zone would lose it.
            if look.targets.allSatisfy({ editor.inventory?.fixture($0) != nil }) {
                Button("Tomar lo que muestran las luces ahora") {
                    let ids = look.targets.isEmpty ? editor.litFixtures : look.targets
                    editor.draft.retake(look: look.id, states: editor.capture(Set(ids)))
                }
                .help("Guarda el estado confirmado de sus luces (o de las encendidas, si es una escena)")
                .disabled(editor.capture(Set(look.targets.isEmpty ? editor.litFixtures : look.targets)).isEmpty)
            } else {
                Text("Pide a un grupo, una habitación o una luz que el agente no ve: sus estados se conservan.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        Divider()
        Toggle("Favorito en nüün", isOn: Binding(get: { editor.draft.favorites.contains(look.id) }, set: { editor.draft.setFavorite(look.id, $0) }))
        if !own {
            Toggle("Mostrar entre los elegidos de nüün", isOn: Binding(get: { editor.draft.show.contains(look.id) }, set: { editor.draft.setShown(look.id, $0) }))
            Divider()
            if editor.draft.blockedDeletion(look: look.id) != nil {
                Text("Es el look de grabación: el agente lo pone mientras algo graba. Para borrarlo, cambia antes el look de grabación en Stalker.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Button("Borrar el look", role: .destructive) { editor.draft.delete(look: look.id); selection = nil }
                .disabled(editor.draft.blockedDeletion(look: look.id) != nil)
        }
    }

    @ViewBuilder private func groupInspector(_ group: SuiteLightsLibrary.Group) -> some View {
        Nu9veSectionHeader("Grupo de la suite")
        TextField("Nombre", text: Binding(get: { group.title }, set: { editor.draft.rename(group: group.id, to: $0) }))
            .textFieldStyle(.roundedBorder)
        Text(verbatim: group.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        fixtureToggles(Binding(get: { Set(group.members) }, set: { members in
            editor.draft.setMembers(group: group.id, editor.fixtures.map(\.id).filter(members.contains) + group.members.filter { m in
                members.contains(m) && editor.inventory?.fixture(m) == nil
            })
        }), readable: false)
        let missing = group.members.filter { editor.inventory?.fixture($0) == nil }
        if !missing.isEmpty {
            Text("El agente no ve ahora: \(missing.joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
        }
        if group.members.isEmpty { Text("Un grupo necesita al menos una luz.").font(.caption).foregroundStyle(palette.warning) }
        Divider()
        let users = editor.draft.looks(using: group.id)
        if !users.isEmpty {
            Text("Lo usan: \(users.map(\.title).joined(separator: ", ")). Para borrarlo, cambia antes esos looks.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Button("Borrar el grupo", role: .destructive) { editor.draft.delete(group: group.id); selection = nil }
            .disabled(!users.isEmpty)
    }

    private func fixtureToggles(_ chosen: Binding<Set<String>>, readable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Luces").font(.caption.weight(.semibold))
            ForEach(editor.fixtures.filter { !readable || (!HomeLights.isReadOnly($0) && $0.state.on != nil) }, id: \.id) { f in
                Toggle(isOn: Binding(get: { chosen.wrappedValue.contains(f.id) }, set: { on in
                    if on { chosen.wrappedValue.insert(f.id) } else { chosen.wrappedValue.remove(f.id) }
                })) {
                    HStack(spacing: 6) {
                        Text(verbatim: f.name)
                        Text(verbatim: f.brand.capitalized).font(.caption).foregroundStyle(.secondary)
                        if f.state.on == true { Image(systemName: "lightbulb.fill").font(.caption).foregroundStyle(palette.warning) }
                    }
                }
            }
        }
    }

    private func name(_ target: String) -> String {
        editor.inventory?.fixture(target)?.name ?? editor.draft.group(target)?.title
            ?? editor.inventory?.groups.first { $0.id == target }?.name ?? target
    }

    // MARK: review

    private var footer: some View {
        let count = editor.changes.count
        return HStack {
            if !editor.saved.isEmpty && count == 0 {
                Label("Guardado: \(editor.saved.count) cambios", systemImage: "checkmark.circle").font(.caption).foregroundStyle(palette.success)
            }
            Spacer()
            if count > 0 { Text("\(count) cambios sin guardar").font(.caption).foregroundStyle(.secondary) }
            Button("Descartar") { editor.discard(); selection = nil }.disabled(count == 0 || editor.busy)
            Button("Revisar cambios…") { reviewing = true }
                .buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(count == 0 || editor.busy)
        }
    }

    var review: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Revisar cambios").font(palette.heading(.headline))
            Text("Se escriben en las luces de la suite (las ven Stalker y las demás apps) y en la selección de nüün, por el agente. Si otra app las cambió mientras editabas, no se escribe nada.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(editor.changes, id: \.self) { change in
                        Label(Self.text(change), systemImage: Self.icon(change)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(minHeight: 120, maxHeight: 320)
            if let problem = editor.draft.problem { Nu9veBanner(.warning, message: Self.text(problem)) }
            HStack {
                Spacer()
                Button("Seguir editando") { reviewing = false }.keyboardShortcut(.cancelAction)
                Button("Guardar") {
                    Task { if await editor.save() { selection = nil }; reviewing = false }
                }
                .buttonStyle(Nu9veButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                .disabled(editor.busy || editor.draft.problem != nil)
            }
        }
        .padding(20).frame(width: 460)
    }

    static func text(_ change: SuiteLightsLibrary.Change) -> String {
        switch change {
        case .lookCreated(let t): String(localized: "Look nuevo: «\(t)»")
        case .lookRenamed(let a, let b): String(localized: "Look renombrado: «\(a)» → «\(b)»")
        case .lookEdited(let t): String(localized: "Look cambiado (color, transición o luces): «\(t)»")
        case .lookDeleted(let t): String(localized: "Look borrado: «\(t)»")
        case .looksReordered: String(localized: "Nuevo orden de los looks")
        case .groupCreated(let t, let n): String(localized: "Grupo nuevo: «\(t)», con \(n) luces")
        case .groupRenamed(let a, let b): String(localized: "Grupo renombrado: «\(a)» → «\(b)»")
        case .groupMembers(let t, let n): String(localized: "Luces del grupo «\(t)»: ahora \(n)")
        case .groupDeleted(let t): String(localized: "Grupo borrado: «\(t)»")
        case .groupsReordered: String(localized: "Nuevo orden de los grupos")
        case .favorites(let list): list.isEmpty ? String(localized: "nüün sin favoritos")
            : String(localized: "Favoritos de nüün: \(list.joined(separator: ", "))")
        case .shown(let list): list.isEmpty ? String(localized: "nüün sin looks elegidos")
            : String(localized: "Elegidos de nüün: \(list.joined(separator: ", "))")
        }
    }

    static func icon(_ change: SuiteLightsLibrary.Change) -> String {
        switch change {
        case .lookCreated, .groupCreated: "plus.circle"
        case .lookDeleted, .groupDeleted: "trash"
        case .looksReordered, .groupsReordered: "arrow.up.arrow.down"
        case .favorites: "star"
        case .shown: "eye"
        default: "pencil"
        }
    }

    static func text(_ problem: SuiteLightsLibrary.Problem) -> String {
        switch problem {
        case .emptyGroup(let t): String(localized: "El grupo «\(t)» no tiene luces: un grupo necesita al menos una.")
        case .untitled: String(localized: "Hay un look o un grupo sin nombre.")
        }
    }

    static func text(_ error: LightsError) -> String {
        switch error.code {
        case "changed_elsewhere": String(localized: "Otra app cambió las luces de la suite mientras editabas: se volvieron a leer y no se escribió nada.")
        case "in_use": String(localized: "No se borró el grupo: lo usa un look de otra app o perfil (\(error.message)). Lo anterior a ese paso sí se guardó.")
        case "invalid_library": String(localized: "El archivo de luces no es válido (\(error.message)): nüün no lo sobrescribe.")
        default: error.message.isEmpty ? error.code : error.message
        }
    }

    static func swatch(_ hex: String?) -> Color? { HomeLights.rgb(hex: hex).map { Color(red: $0.0, green: $0.1, blue: $0.2) } }

    static func hex(_ color: Color) -> String? {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return HomeLights.hex((Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)))
    }
}

private extension String {
    func dropPrefix(_ prefix: String) -> String? { hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil }
}
