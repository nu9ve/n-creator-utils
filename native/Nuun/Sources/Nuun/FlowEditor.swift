import AppKit
import NuMacShell
import SwiftUI
import NuunCore

// Flujos as a canvas (docs/features/flow-editor.md, F2 and F3). Presets never change: the first option changed starts a
// variant, which the engine checks and keeps. What each block admits comes from the recipe (`editable`), and what can be
// connected, added or removed, from `flow_check`; never from here.

extension Model {
    func recipeFlow(_ id: String) -> JSONValue? { recipeFlows.first { $0["id"].string == id } }
    /// The preset a flow comes from, with the options nobody changed.
    func presetFlow(of flow: JSONValue) -> JSONValue {
        let base = flow["base"].string
        return base.isEmpty ? flow : recipeFlow(base) ?? flow
    }
    static let flowNode = CGSize(width: 158, height: 100)
    static let flowGap = CGSize(width: 44, height: 20)
    static func arranged(_ graph: FlowGraph) -> [String: CGPoint] {
        NodeLayout.columns(graph.columns, node: flowNode, gap: flowGap)
    }
    /// Every block a flow can have, as its preset has it: its own and the ones that can be added.
    func flowLibrary(_ flow: JSONValue) -> [JSONValue] {
        let preset = presetFlow(of: flow), all = preset["library"].array
        return all.isEmpty ? FlowRules.blocks(preset) : all
    }
    func presetGraph(of flow: JSONValue) -> FlowGraph {
        FlowGraph(stages: presetFlow(of: flow)["stages"].array.map { $0.array.map { $0["id"].string } })
    }
    /// How a draft is connected: its own way, or the preset's.
    func flowGraph(_ flow: JSONValue, _ draft: FlowDraft) -> FlowGraph { draft.graph ?? presetGraph(of: flow) }

    /// The flow as it opens: its places over the automatic ones, so a block the preset gains has where to go.
    func newFlowEdit(_ flow: JSONValue) -> FlowEditing {
        var places = Self.arranged(FlowGraph(flow["own_graph"]) ?? presetGraph(of: flow))
        for (id, spot) in flow["layout"].object where places[id] != nil && spot.array.count == 2 {
            places[id] = CGPoint(x: spot.array[0].double, y: spot.array[1].double)
        }
        let title = Self.recipeText(presetFlow(of: flow)["title"].string)
        return FlowEditing(FlowDraft(flow, newTitle: String(localized: "\(title) · mi versión")), places: places)
    }
    func flowEdit(_ flow: JSONValue) -> FlowEditing { flowEdits[flow["id"].string] ?? newFlowEdit(flow) }

    func editFlow(_ flow: JSONValue, _ change: (inout FlowEditing) -> Void) {
        let id = flow["id"].string
        var edit = flowEdit(flow)
        let before = edit.state.places
        change(&edit)
        flowEdits[id] = edit
        if edit.state.places != before { saveFlowPlaces(id, edit.state.places) }
    }
    /// The flow connected as the engine says. While it is as «Ordenar» leaves it, it stays that way; otherwise only
    /// what a new node covers moves.
    func connectFlow(_ flow: JSONValue, _ graph: FlowGraph, at point: CGPoint? = nil) {
        let edit = flowEdit(flow), old = flowGraph(flow, edit.draft)
        var places = edit.state.places
        if point == nil, places == Self.arranged(old) {
            places = Self.arranged(graph)
        } else {
            for id in graph.nodes where places[id] == nil {
                let before = graph.links.filter { $0.to == id }.compactMap { places[$0.from] }
                let after = graph.links.filter { $0.from == id }.compactMap { places[$0.to] }
                let level = after.isEmpty ? before : after
                let place = point ?? CGPoint(x: (before.map(\.x).max() ?? 0) + Self.flowNode.width + Self.flowGap.width,
                                             y: level.isEmpty ? 0 : level.map(\.y).reduce(0, +) / CGFloat(level.count))
                places = NodeLayout.inserting(id, at: place, in: places, node: Self.flowNode, gap: Self.flowGap)
            }
        }
        editFlow(flow) { $0.connect(graph, preset: presetGraph(of: flow), places: places) }
    }
    /// Where the nodes were left is only a drawing: it is kept at once, and a failure (another operation is writing)
    /// is not worth a warning, since the places stay while the app is open.
    private func saveFlowPlaces(_ id: String, _ places: [String: CGPoint]) {
        let layout = JSONValue.object(places.mapValues { .array([.number(Double($0.x)), .number(Double($0.y))]) })
        flowPlacesTask?.cancel()
        flowPlacesTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            _ = try? await oneShot("flow_layout", ["id": .string(id), "layout": layout])
        }
    }

    /// Saves the variant, and opens it if it was a preset being changed.
    func saveFlow(_ flow: JSONValue) async {
        let opened = flow["id"].string, edit = flowEdit(flow)
        guard edit.isDirty, !flowSaving else { return }
        flowSaving = true; flowError = ""
        defer { flowSaving = false }
        do {
            let saved = try await oneShot("flow_save", edit.draft.request)
            let id = saved["id"].string
            if edit.draft.id == nil {
                let layout = JSONValue.object(edit.state.places.mapValues { .array([.number(Double($0.x)), .number(Double($0.y))]) })
                _ = try? await oneShot("flow_layout", ["id": .string(id), "layout": layout])
            }
            await reloadRecipe()
            // Typed while it was saving: it stays as an unsaved change of the same draft.
            if flowEdits[opened]?.draft == edit.draft { flowEdits[opened] = nil }
            if flowSelection == opened { flowSelection = id }
        } catch let failure as BackendFailure where failure.code == "flow_changed" {
            await reloadRecipe()
            flowError = String(localized: "Este flujo cambió en otra ventana. Descarta tus cambios para ver el guardado.")
        } catch { flowError = error.localizedDescription }
    }
    /// One change of the saved flows: use, delete or go back to an earlier revision.
    func flowAction(_ method: String, _ params: [String: JSONValue]) async {
        guard !flowSaving else { return }
        flowSaving = true; flowError = ""
        defer { flowSaving = false }
        do {
            _ = try await oneShot(method, params)
            if method != "flow_activate", let id = params["id"]?.string { flowEdits[id] = nil }
            await reloadRecipe()
        } catch { flowError = error.localizedDescription }
    }
    /// ⌘D: the same flow under another name, as a new variant still to save.
    func duplicateFlow(_ flow: JSONValue) async {
        guard !flowSaving else { return }
        var copy = flowEdit(flow).draft
        copy.id = nil; copy.revision = 0
        copy.title = String(localized: "\(copy.title) (copia)")
        flowSaving = true; flowError = ""
        do {
            let saved = try await oneShot("flow_save", copy.request)
            await reloadRecipe()
            flowSelection = saved["id"].string
        } catch { flowError = error.localizedDescription }
        flowSaving = false
    }
    /// What is wrong with a draft and what its canvas can offer, as the engine sees it.
    func flowCheck(_ draft: FlowDraft, _ graph: FlowGraph) async -> FlowCheck? {
        guard let answer = try? await oneShot("flow_check", draft.request) else { return nil }
        return FlowCheck(answer, of: graph)
    }

    /// What is connected now that this flow could start from.
    func flowTrialSources(_ flow: JSONValue) -> [(path: String, name: String)] {
        let kind = FlowRules(flow).source
        var found = kind == "stalker" ? captureRoots.map { (path: $0, name: URL(fileURLWithPath: $0).lastPathComponent) }
            : sourceCards.map { (path: $0["path"].string, name: $0["name"].string) }
        if !source.isEmpty, sourceKind == kind, !found.contains(where: { $0.path == source }) {
            found.insert((path: source, name: URL(fileURLWithPath: source).lastPathComponent), at: 0)
        }
        return found
    }
    /// The plan this draft gives with a source, without keeping it: nothing is copied nor deleted.
    func tryFlow(_ draft: FlowDraft, source: (path: String, name: String)) async throws -> FlowTrial {
        var params: [String: JSONValue] = ["flow": draft.request["flow"] ?? .null, "source": .string(source.path),
                                           "archive": .string(archive), "work": .string(work)]
        // What the person already said of these files in Ingreso, so a DJI card does not ask again.
        if source.path == self.source {
            var said: [String: JSONValue] = [:]
            for unit in units where unit.camera != "auto" && !unit.isSupport && !unit.isOther {
                for path in unit.paths { said[path] = .object(["camera": .string(unit.camera)]) }
            }
            params["assignments"] = .object(said)
        }
        return FlowTrial(try await oneShot("flow_try", params), source: source.name)
    }
    static func flowTrialFailure(_ failure: Error) -> String {
        switch (failure as? BackendFailure)?.code {
        case "work_filter_empty": String(localized: "El filtro no deja pasar nada de esta fuente a la copia para editar.")
        case "camera_review_required": String(localized: "Tiene archivos DJI por clasificar: ábrela en Ingreso, clasifícalos y vuelve a probar.")
        case "empty_source": String(localized: "No hay nada que respaldar en esta fuente.")
        case "work_required": String(localized: "Este flujo espera a que el disco de edición esté conectado.")
        case "volume_offline", "volume_replaced", "unknown_volume": String(localized: "Conecta el disco de respaldo para probar.")
        default: failure.localizedDescription
        }
    }

    /// `other` is the name of the other step of the problem.
    static func flowProblem(_ code: String, other: String = "") -> String {
        switch code {
        case "loose": String(localized: "No está conectado: nada llega a este paso")
        case "before_source": String(localized: "Nada va antes de la fuente")
        case "out_of_order": String(localized: "Va después de «\(other)»")
        case "backup_filtered": String(localized: "El respaldo guarda todo: no puede ir después del filtro")
        case "filters_nothing": String(localized: "El filtro no lleva a la copia para editar")
        case "filter_skipped": String(localized: "También le llega todo por otra línea, sin pasar por el filtro")
        case "passes_nothing": String(localized: "No deja pasar nada: elige al menos un tipo")
        case "cleans_early": String(localized: "Limpiar va después de «\(other)»: primero se verifica toda copia")
        case "after_exit": String(localized: "Una copia no puede ir después de «\(other)»")
        case "goes_around": String(localized: "Las conexiones dan la vuelta: quita una")
        case "missing_step": String(localized: "Falta un paso que siempre ocurre")
        case "no_title": String(localized: "Ponle nombre a este flujo")
        case "long_title": String(localized: "El nombre es demasiado largo")
        case "waits_for_nothing": String(localized: "Espera su disco, pero empieza sin copiar nada: cambia una de las dos")
        case "unknown_block": String(localized: "Este paso ya no existe en el preset")
        default: String(localized: "Esta opción no se puede usar aquí")
        }
    }
}

struct FlowEditor: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let flow: JSONValue
    let product: ProductFlow
    @State private var selection: String?
    @State private var picked: NodeLink?
    @State private var check: FlowCheck?
    @State private var confirmsDelete = false
    @State private var trial: FlowTrial?
    @State private var trialGroup = ""
    @State private var trialError = ""
    @State private var trying = false

    private var edit: FlowEditing { model.flowEdit(flow) }
    private var editable: Bool { flow["plannable"].bool }
    private var library: [String: JSONValue] { Dictionary(model.flowLibrary(flow).map { ($0["id"].string, $0) }) { first, _ in first } }
    private var graph: FlowGraph { model.flowGraph(flow, edit.draft) }
    /// What the engine offers, only while it is about what is on the canvas.
    private var offered: FlowCheck? { check?.graph == graph ? check : nil }
    /// A preset as it is has nothing to correct.
    private var problems: [FlowCheck.Problem] { edit.isDirty ? check?.problems ?? [] : [] }
    private func title(_ id: String) -> String { product.blocks[id]?.title ?? id }
    private func words(_ problem: FlowCheck.Problem) -> String { Model.flowProblem(problem.code, other: title(problem.other)) }

    var body: some View {
        let edit = edit
        VStack(spacing: 0) {
            bar(edit)
            Divider()
            GeometryReader { geometry in
                // Narrow windows keep the panel, under the canvas.
                if geometry.size.width >= 560 {
                    HStack(spacing: 0) {
                        canvas(edit)
                        Divider()
                        inspector(edit).frame(width: 256)
                    }
                } else {
                    VStack(spacing: 0) {
                        canvas(edit)
                        Divider()
                        inspector(edit).frame(height: min(240, geometry.size.height * 0.5))
                    }
                }
            }
        }
        .onChange(of: flow["id"].string) { _, _ in selection = nil; picked = nil; check = nil; model.flowError = ""; endTrial() }
        .onChange(of: edit.draft) { _, _ in endTrial() }
        .onChange(of: selection) { _, next in if next != nil { picked = nil; endTrial() } }
        .onChange(of: picked) { _, next in if next != nil { endTrial() } }
        .task(id: edit.draft) {
            guard editable else { return }
            let draft = edit.draft, graph = graph
            // Typing waits; a new connection is asked at once, so the next one can be pulled.
            if check?.graph == graph { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let found = await model.flowCheck(draft, graph)
            if !Task.isCancelled { check = found }
        }
    }

    // MARK: Bar

    private func bar(_ edit: FlowEditing) -> some View {
        HStack(spacing: 8) {
            if edit.draft.id != nil || edit.isDirty {
                TextField("Nombre del flujo", text: Binding { edit.draft.title } set: { title in model.editFlow(flow) { $0.rename(title) } })
                    .textFieldStyle(Nu9veTextFieldStyle()).frame(minWidth: 120, maxWidth: 260)
            } else {
                Text(product.title).font(.headline).lineLimit(1)
                Text("Preset").font(.caption).foregroundStyle(.secondary)
            }
            if editable && !edit.isDirty {
                if flow["active"].bool {
                    Label("En uso", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(palette.accentText).fixedSize()
                        .help("Ingreso empieza con este flujo")
                } else {
                    Button("Usar en Ingreso") { Task { await model.flowAction("flow_activate", ["id": flow["id"]]) } }
                        .controlSize(.small).fixedSize().help("Ingreso empezará con este flujo en vez del actual")
                }
            }
            Spacer(minLength: 4)
            if model.flowSaving { ProgressView().controlSize(.small) }
            SquareIconButton("Deshacer", systemImage: "arrow.uturn.backward") { model.editFlow(flow) { $0.undo() } }
                .disabled(!edit.canUndo)
            SquareIconButton("Rehacer", systemImage: "arrow.uturn.forward") { model.editFlow(flow) { $0.redo() } }
                .disabled(!edit.canRedo)
            if editable {
                trialButton(edit)
                SquareIconButton("Duplicar como otro flujo", systemImage: "plus.square.on.square") { Task { await model.duplicateFlow(flow) } }
                    .keyboardShortcut("d", modifiers: .command)
                if edit.isDirty {
                    Button("Descartar") { model.flowEdits[flow["id"].string] = nil; model.flowError = "" }.controlSize(.small).fixedSize()
                    Button(edit.draft.id == nil ? "Guardar como mío" : "Guardar") { Task { await model.saveFlow(flow) } }
                        .buttonStyle(Nu9veButtonStyle(prominent: true)).controlSize(.small).fixedSize()
                        .keyboardShortcut("s", modifiers: .command).disabled(!problems.isEmpty)
                }
            }
        }
        .disabled(model.flowSaving)
        .padding(.horizontal, 14).padding(.vertical, 8)
        // Not two `keyboardShortcut`: SwiftUI took ⌘Z and ⇧⌘Z for one another, now undoing and now redoing.
        .background(EventCatcher(.keyDown) { event, _ in
            guard event.charactersIgnoringModifiers?.lowercased() == "z", !model.flowSaving else { return false }
            switch event.modifierFlags.intersection([.command, .shift, .option, .control]) {
            case .command: model.editFlow(flow) { $0.undo() }
            case [.command, .shift]: model.editFlow(flow) { $0.redo() }
            default: return false
            }
            return true
        })
    }

    // MARK: Canvas

    private func canvas(_ edit: FlowEditing) -> some View {
        let graph = graph, library = library, problems = problems
        let edges = graph.links.map { link in
            NodeCanvasEdge(link: link, quiet: [link.from, link.to].contains { id in
                library[id].map(edit.draft.isOff) == true || product.blocks[id]?.step == .missing
            })
        }
        return NodeCanvas(order: graph.columns.flatMap { $0 }, edges: edges, size: Model.flowNode,
                          places: edit.state.places, selection: $selection, picked: $picked, wiring: wiring(edit),
                          lit: trial?.groups.first { $0.id == trialGroup }.map { ($0.nodes, $0.links) },
                          graph: flow["id"].string, label: Text(product.title),
                          moved: { places in model.editFlow(flow) { $0.place(places) } },
                          arrange: { model.editFlow(flow) { $0.place(Model.arranged(graph)) } },
                          remove: remove) { id, isPicked in
            if let block = library[id], let shown = product.blocks[id] {
                FlowNode(block: shown, note: note(block, edit.draft), off: edit.draft.isOff(block), picked: isPicked,
                         problem: problems.first { $0.block == id }.map(words))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    /// What can change on the canvas, as the engine answered for this same graph.
    private func wiring(_ edit: FlowEditing) -> NodeWiring? {
        guard editable, !model.flowSaving else { return nil }
        let offered = offered
        return NodeWiring(targets: offered?.targets ?? [:],
                          offers: { from, to in offers(from, to) },
                          connect: { model.connectFlow(flow, graph.with($0)) },
                          cut: cut,
                          add: { add($0, from: $1, to: $2, at: $3) })
    }
    private func offers(_ from: String?, _ to: String?) -> [NodeOffer] {
        (offered?.additions ?? []).filter { $0.from == from && $0.to == to }.compactMap { item in
            product.blocks[item.node].map { NodeOffer(id: item.node, title: $0.title, symbol: $0.symbol) }
        }
    }
    private func add(_ node: String, from: String?, to: String?, at point: CGPoint? = nil) {
        guard let place = offered?.addition(node, from: from, to: to) else { return }
        model.connectFlow(flow, place.graph, at: point)
        picked = nil; selection = node
    }
    private func cut(_ link: NodeLink) { picked = nil; model.connectFlow(flow, graph.without(link)) }
    /// Suprimir takes away the steps that admit it; the others stay, and the panel says why.
    private func remove(_ id: String) {
        guard editable, let left = offered?.removals[id] else { return }
        selection = nil
        model.connectFlow(flow, left)
    }
    /// What this flow changes in a node, in a few words.
    private func note(_ block: JSONValue, _ draft: FlowDraft) -> String {
        if draft.isOff(block) { return String(localized: "Apagado") }
        if block["id"].string == "type" {
            let photos = switch draft.value("photos", of: block).string {
            case "jpg": String(localized: "Fotos JPG")
            case "raw": String(localized: "Fotos RAW")
            default: String(localized: "Fotos")
            }
            return [("video", String(localized: "Video")), ("photo", photos), ("audio", String(localized: "Audio"))]
                .filter { draft.value($0.0, of: block).bool }.map(\.1).joined(separator: " · ")
        }
        guard let own = draft.blocks[block["id"].string] else { return "" }
        var words: [String] = []
        if let disk = own["volume"]?.string, !disk.isEmpty { words.append(model.volume(disk)?["name"].string ?? String(localized: "Otro disco")) }
        if own["start"]?.string == "some" { words.append(String(localized: "Eliges archivos")) }
        if own["start"]?.string == "none" { words.append(String(localized: "Empieza sin copiar")) }
        if own["start"] == .bool(false) { words.append(String(localized: "Sin marcar")) }
        if own["absent"]?.string == "wait" { words.append(String(localized: "Espera el disco")) }
        return words.joined(separator: " · ")
    }

    // MARK: Panel

    private func inspector(_ edit: FlowEditing) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !model.flowError.isEmpty {
                    Label(model.flowError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(palette.warning)
                }
                if trial != nil || trying || !trialError.isEmpty {
                    trialPanel
                } else if let id = selection, let block = library[id], graph.nodes.contains(id) {
                    FlowBlockPanel(model: model, block: block, shown: product.blocks[id], draft: edit.draft, plannable: editable,
                                   set: { option, value in model.editFlow(flow) { $0.set(option, value, preset: block) } },
                                   restore: { model.editFlow(flow) { $0.restore(block: id) } }) { solve(id) }
                    if editable { connections(id, removable: block["removable"].bool) }
                } else if let link = picked, graph.links.contains(link) {
                    connection(link)
                } else {
                    whole(edit)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
    }

    @ViewBuilder private func whole(_ edit: FlowEditing) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Nu9veSectionHeader("Este flujo")
            if edit.draft.id != nil {
                Text("Sale de «\(Model.recipeText(model.presetFlow(of: flow)["title"].string))».").font(.caption).foregroundStyle(.secondary)
            }
            Text(product.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        solve("")
        // What is wrong in the nodes is said here too: with one click, the canvas goes to it.
        ForEach(Array(Set(problems.map(\.block))).filter { !$0.isEmpty }.sorted(), id: \.self) { id in
            Button { selection = id } label: { Label(title(id), systemImage: "exclamationmark.triangle") }
                .buttonStyle(.link).foregroundStyle(palette.warning)
        }
        if editable {
            let fits = offers(nil, nil)
            if !fits.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Nu9veSectionHeader("Agregar")
                    ForEach(fits) { offer in
                        Button { add(offer.id, from: nil, to: nil) } label: { Label(offer.title, systemImage: offer.symbol) }.buttonStyle(.link)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Nu9veSectionHeader("Llegan escritos")
                field("Proyecto", "project", edit)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Perfil").font(.caption).foregroundStyle(.secondary)
                    SkinSelect(title: "", selection: Binding { edit.draft.defaults["profile"] ?? "" } set: { value in model.editFlow(flow) { $0.setDefault("profile", value) } },
                               options: [(id: "", label: String(localized: "El de Ingreso"))] + model.profiles.map { (id: $0["id"].string, label: $0["name"].string) })
                        .accessibilityLabel(Text("Perfil"))
                }
                field("País", "country", edit)
                field("Ciudad", "city", edit)
                Text("Se pueden cambiar en cada ingreso.").font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Nu9veSectionHeader("Siempre")
                Text("Toda copia se verifica, la tarjeta se limpia sólo después y con tu confirmación, y un plan revisado no cambia.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if edit.draft.id != nil { saved(edit) }
        } else {
            Text("Este flujo todavía no se edita: aquí puedes ver qué hace cada paso y acomodar sus nodos.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // Versions this preset no longer admits: kept, but not used.
        let broken = (model.recipeSummary?["flows_broken"].array ?? []).filter { $0["base"] == flow["id"] }
        if !broken.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Nu9veSectionHeader("Ya no se pueden usar")
                ForEach(broken, id: \.["id"].string) { own in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(own["title"].string).font(.callout).lineLimit(1)
                            Text(Model.flowProblem(own["problems"].array.first?["code"].string ?? "", other: title(own["problems"].array.first?["other"].string ?? "")))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button("Eliminar") { Task { await model.flowAction("flow_delete", ["id": own["id"]]) } }.controlSize(.small)
                    }
                }
            }
        }
        if let reason = model.recipeSummary?["flows_error"].string, !reason.isEmpty {
            Label(String(localized: "La receta guardada no se puede dibujar: \(reason)"), systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(palette.warning)
        }
    }
    /// What is wrong in a step, with its way out when there is one.
    private func solve(_ id: String) -> some View {
        ForEach(Array(problems.filter { $0.block == id }.enumerated()), id: \.offset) { _, problem in
            VStack(alignment: .leading, spacing: 4) {
                Label(words(problem), systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(palette.warning)
                    .fixedSize(horizontal: false, vertical: true)
                if let fix = problem.fix, offered != nil {
                    Button("Arreglar") { model.connectFlow(flow, fix) }.controlSize(.small)
                }
            }
        }
    }
    /// The connections of a node, for who does not pull them with the pointer.
    private func connections(_ id: String, removable: Bool) -> some View {
        let links = graph.links.filter { $0.from == id || $0.to == id }
        let targets = (offered?.targets[id] ?? []).sorted()
        return VStack(alignment: .leading, spacing: 6) {
            Nu9veSectionHeader("Conexiones")
            ForEach(links, id: \.self) { link in
                HStack(spacing: 6) {
                    Image(systemName: link.from == id ? "arrow.right" : "arrow.left").font(.caption).foregroundStyle(palette.muted)
                        .accessibilityLabel(Text(link.from == id ? "Sigue a" : "Viene de"))
                    Text(verbatim: title(link.from == id ? link.to : link.from)).font(.callout).lineLimit(1)
                    Spacer(minLength: 4)
                    SquareIconButton("Quitar conexión", systemImage: "minus") { cut(link) }.scaleEffect(0.85)
                }
            }
            if !targets.isEmpty {
                Menu("Conectar con…") {
                    ForEach(targets, id: \.self) { target in
                        Button(title(target)) { model.connectFlow(flow, graph.with(NodeLink(id, target))) }
                    }
                }
                .controlSize(.small).fixedSize()
            }
            if removable {
                Button("Quitar este paso", role: .destructive) { remove(id) }.controlSize(.small).disabled(offered?.removals[id] == nil)
            } else {
                Text("Este paso siempre ocurre: no se puede quitar.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(model.flowSaving)
    }
    @ViewBuilder private func connection(_ link: NodeLink) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Nu9veSectionHeader("Conexión")
            Text("De «\(title(link.from))» a «\(title(link.to))»").font(.callout).fixedSize(horizontal: false, vertical: true)
            Button("Quitar conexión", role: .destructive) { cut(link) }.controlSize(.small)
        }
        let fits = offers(link.from, link.to)
        if !fits.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Nu9veSectionHeader("Agregar en medio")
                ForEach(fits) { offer in
                    Button { add(offer.id, from: link.from, to: link.to) } label: { Label(offer.title, systemImage: offer.symbol) }.buttonStyle(.link)
                }
            }
        }
    }

    // MARK: Trial

    @ViewBuilder private func trialButton(_ edit: FlowEditing) -> some View {
        let sources = model.flowTrialSources(flow)
        Group {
            if sources.count > 1 {
                Menu("Probar") { ForEach(sources, id: \.path) { source in Button(source.name) { run(source) } } }.fixedSize()
            } else {
                Button("Probar") { if let source = sources.first { run(source) } }.fixedSize()
            }
        }
        .controlSize(.small).disabled(sources.isEmpty || trying || !problems.isEmpty)
        .help(sources.isEmpty ? "Conecta una fuente para probar este flujo" : "Arma el plan con lo conectado, sin copiar ni borrar nada")
    }
    private func run(_ source: (path: String, name: String)) {
        let draft = edit.draft
        selection = nil; picked = nil; trial = nil; trialError = ""; trying = true
        Task {
            do {
                let found = try await model.tryFlow(draft, source: source)
                // Changed or closed meanwhile: it is about another flow.
                guard trying, draft == edit.draft else { return }
                trial = found; trialGroup = found.groups.first?.id ?? ""
            } catch { if trying { trialError = Model.flowTrialFailure(error) } }
            trying = false
        }
    }
    private func endTrial() { trial = nil; trialError = ""; trying = false }

    @ViewBuilder private var trialPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Nu9veSectionHeader("Prueba")
                Spacer(minLength: 4)
                SquareIconButton("Cerrar la prueba", systemImage: "xmark") { endTrial() }
            }
            if trying { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Armando el plan…").font(.callout) } }
            if !trialError.isEmpty {
                Label(trialError, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(palette.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let trial {
                Text(verbatim: "\(trial.source) · \(bytesLabel(trial.bytes))").font(.callout.weight(.semibold)).lineLimit(2)
                Text("Sólo es el plan: no se copió ni se borró nada.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        if let trial {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(trial.groups) { group in trialRow(group) }
            }
            if let group = trial.groups.first(where: { $0.id == trialGroup }) {
                VStack(alignment: .leading, spacing: 4) {
                    Nu9veSectionHeader("Por ejemplo")
                    path("Respaldo", group.example["archive"].string)
                    if group.work { path("Edición", group.example["work"].string) }
                }
            }
            if trial.pending {
                Label("El disco de edición no está conectado: esa copia quedaría pendiente.", systemImage: "hourglass").font(.caption)
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if trial.retained > 0 {
                Label("Sin clasificar, se quedan en la fuente: \(trial.retained)", systemImage: "questionmark.folder").font(.caption)
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func path(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value).font(.caption.monospaced()).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
        }
    }
    private func trialRow(_ group: FlowTrial.Group) -> some View {
        let (name, symbol): (LocalizedStringKey, String) = switch group.kind {
        case "session": ("Sesiones de Stalker", "record.circle")
        case "video": ("Video", "video")
        case "image": ("Fotos JPG", "photo")
        case "raw_image": ("Fotos RAW", "camera.aperture")
        case "audio": ("Audio", "waveform")
        default: ("Índices y miniaturas", "doc")
        }
        return Button { trialGroup = group.id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: symbol).frame(width: 16).foregroundStyle(palette.accentText)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.callout.weight(.semibold))
                    Text("Archivos: \(group.files) · \(bytesLabel(group.bytes))").font(.caption).foregroundStyle(palette.muted)
                    Text(group.work ? "Respaldo y edición" : group.stopped ? "Sólo respaldo: lo detiene el filtro" : "Sólo respaldo")
                        .font(.caption).foregroundStyle(palette.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(8).contentShape(Rectangle())
            .background(trialGroup == group.id ? palette.accentSoft : .clear, in: palette.control)
        }
        .buttonStyle(.plain).accessibilityAddTraits(trialGroup == group.id ? .isSelected : [])
    }

    private func field(_ title: LocalizedStringKey, _ key: String, _ edit: FlowEditing) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: Binding { edit.draft.defaults[key] ?? "" } set: { value in model.editFlow(flow) { $0.setDefault(key, value) } },
                      prompt: Text("Preguntar"))
                .textFieldStyle(Nu9veTextFieldStyle())
        }
    }
    @ViewBuilder private func saved(_ edit: FlowEditing) -> some View {
        let history = flow["history"].array
        VStack(alignment: .leading, spacing: 6) {
            Nu9veSectionHeader("Guardado")
            Text("Versión \(edit.draft.revision)").font(.caption).foregroundStyle(.secondary)
            ForEach(history, id: \.["revision"].double) { old in
                HStack {
                    Text("Versión \(Int(old["revision"].double)) · \(old["title"].string)").font(.caption).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Volver a ésta") { Task { await model.flowAction("flow_restore", ["id": flow["id"], "revision": old["revision"]]) } }
                        .buttonStyle(.link).font(.caption).disabled(edit.isDirty)
                }
            }
            Button("Eliminar flujo…", role: .destructive) { confirmsDelete = true }.controlSize(.small)
                .confirmationDialog("¿Eliminar «\(edit.draft.title)»?", isPresented: $confirmsDelete) {
                    Button("Eliminar flujo", role: .destructive) {
                        let base = flow["base"].string
                        Task {
                            await model.flowAction("flow_delete", ["id": flow["id"]])
                            if model.flowError.isEmpty { model.flowSelection = base }
                        }
                    }
                } message: { Text("Ingreso vuelve a usar el preset. Los respaldos hechos con este flujo no cambian.") }
        }
        .disabled(model.flowSaving)
    }
}

/// A block on the canvas: what it is, what happens there and what this flow changes.
struct FlowNode: View {
    @Environment(\.creatorPalette) private var palette
    let block: FlowBlock
    let note: String
    let off: Bool
    let picked: Bool
    let problem: String?
    var body: some View {
        let quiet = off || block.step == .missing
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: block.symbol).foregroundStyle(quiet ? palette.muted : palette.accentText).frame(width: 16)
                Text(verbatim: block.title).font(.callout.weight(.semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(quiet ? palette.muted : palette.ink)
                Spacer(minLength: 0)
                if problem != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(palette.warning) }
            }
            if !note.isEmpty {
                Text(verbatim: note).font(.caption.weight(.medium)).foregroundStyle(off ? palette.muted : palette.accentText).lineLimit(2)
            } else if !block.detail.isEmpty {
                Text(verbatim: block.detail).font(.caption).foregroundStyle(palette.muted).lineLimit(2)
            }
            Spacer(minLength: 0)
            Label { Text(block.step.title).lineLimit(1).minimumScaleFactor(0.8) } icon: { Image(systemName: block.step.symbol) }
                .font(.caption2).foregroundStyle(palette.muted)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surface, in: palette.panel)
        .background(palette.raised, in: palette.panel)
        .overlay {
            palette.panel.stroke(problem != nil ? palette.warning : picked ? palette.accentText : palette.ink.opacity(quiet ? 0.3 : 0.2),
                                 style: StrokeStyle(lineWidth: picked ? 2 : 1, dash: quiet && !picked ? [4, 3] : []))
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: problem ?? ""))
    }
}

/// The panel of a picked node: what it does, what can change, what it needs and what happens without it.
struct FlowBlockPanel<Problems: View>: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let block: JSONValue
    let shown: FlowBlock?
    let draft: FlowDraft
    let plannable: Bool
    let set: (String, JSONValue) -> Void
    let restore: () -> Void
    @ViewBuilder let problems: () -> Problems

    private var options: [String] { block["editable"].array.map(\.string) }
    private var id: String { block["id"].string }
    private var isBackup: Bool { block["disk"].string == "archive" }
    private var off: Bool { draft.isOff(block) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: block["symbol"].string).foregroundStyle(palette.accentText)
                Text(verbatim: Model.recipeText(block["title"].string)).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            if let shown {
                Label { Text(shown.step.title) } icon: { Image(systemName: shown.step.symbol) }.font(.caption).foregroundStyle(.secondary)
            }
            Text(verbatim: Model.recipeText(block["detail"].string)).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        problems()
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Nu9veSectionHeader("Opciones")
                if options.contains("off") {
                    Toggle(block["kind"].string == "copy" ? "Hacer esta copia" : "Ofrecer la limpieza", isOn: Binding { !off } set: { set("off", .bool(!$0)) })
                }
                if options.contains("video") {
                    Toggle("Video", isOn: passes("video"))
                    Toggle("Fotos", isOn: passes("photo"))
                    if draft.value("photo", of: block).bool {
                        choice("De las fotos", "photos", [("both", String(localized: "RAW y JPG")), ("jpg", String(localized: "Sólo JPG")), ("raw", String(localized: "Sólo RAW"))])
                    }
                    Toggle("Audio", isOn: passes("audio"))
                }
                Group {
                    if options.contains("volume") {
                        choice("Disco", "volume", disks)
                    }
                    if options.contains("start") {
                        if block["options"]["start"] == .bool(true) {
                            Toggle("Llega marcada", isOn: Binding { draft.value("start", of: block).bool } set: { set("start", .bool($0)) })
                        } else {
                            choice("Al empezar", "start", [("all", String(localized: "Todo el lote")), ("some", String(localized: "Elegir archivos")), ("none", String(localized: "Ninguno · sólo respaldo"))])
                        }
                    }
                    if options.contains("absent") {
                        choice("Si falta el disco", "absent", [("defer", String(localized: "Respaldar y dejarla pendiente")), ("wait", String(localized: "Esperar a que esté"))])
                    }
                }
                .disabled(off)
                if draft.blocks[id] != nil {
                    Button("Volver al preset", action: restore).buttonStyle(.link).font(.caption)
                }
            }
            .toggleStyle(.switch).controlSize(.small)
        }
        VStack(alignment: .leading, spacing: 6) {
            Nu9veSectionHeader("Cómo se comporta")
            ForEach(facts, id: \.self) { fact in
                Text(verbatim: fact).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let recognizes = shown?.recognizes, !recognizes.isEmpty {
                Text("Reconoce: \(recognizes.joined(separator: " · "))").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func passes(_ kind: String) -> Binding<Bool> {
        Binding { draft.value(kind, of: block).bool } set: { set(kind, .bool($0)) }
    }
    private var disks: [(String, String)] {
        let role = isBackup ? "archive" : "work"
        var found = [("", String(localized: "El elegido en Ingreso"))]
        found += model.volumes.filter { $0["role"].string == role }.map { ($0["id"].string, $0["name"].string) }
        let chosen = draft.value("volume", of: block).string
        if !chosen.isEmpty, !found.contains(where: { $0.0 == chosen }) { found.append((chosen, String(localized: "Un disco que esta Mac no conoce"))) }
        return found
    }
    private func choice(_ title: LocalizedStringKey, _ option: String, _ values: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            SkinSelect(title: "", selection: Binding { draft.value(option, of: block).string } set: { set(option, $0.isEmpty ? .null : .string($0)) },
                       options: values.map { (id: $0.0, label: $0.1) })
                .accessibilityLabel(Text(title))
        }
    }
    /// What it needs and what happens without it, by the kind of block; nothing here is a setting.
    private var facts: [String] {
        var facts: [String] = []
        switch block["kind"].string {
        case "source": facts.append(String(localized: "Aquí empieza el flujo. Sólo se lee: nada cambia en el origen hasta el final."))
        case "filter" where id == "type":
            facts.append(String(localized: "Decide qué llega a la copia para editar. El respaldo siempre recibe todo."))
            facts.append(String(localized: "Lo que marcas a mano en Ingreso se copia aunque el filtro no lo deje pasar."))
        case "filter": facts.append(String(localized: "Separa lo que sigue de lo que no, sin mover nada."))
        case "copy":
            facts.append(isBackup && plannable ? String(localized: "Es la copia obligatoria: sin su disco, el flujo no empieza.")
                         : String(localized: "Necesita su disco conectado."))
            facts.append(String(localized: "Cada archivo se lee de nuevo y se compara con el original. Si no coincide, no cuenta como copiado."))
        case "exit":
            facts.append(String(localized: "Sólo después de verificar todas las copias requeridas, y cuando lo confirmas en el plan."))
            if off { facts.append(String(localized: "Apagada: la tarjeta queda como está.")) }
        default: facts.append(String(localized: "Un paso entre copias: no toca los archivos ya respaldados."))
        }
        if plannable && options.isEmpty { facts.append(String(localized: "Este paso no tiene opciones.")) }
        return facts
    }
}
