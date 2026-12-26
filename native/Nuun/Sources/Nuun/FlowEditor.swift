import AppKit
import NuMacShell
import SwiftUI
import NuunCore

// Flujos as a canvas (docs/features/flow-editor.md, F2). Presets never change: the first option changed starts a
// variant, which the engine checks and keeps. What each block admits comes from the recipe (`editable`), never from here.

extension Model {
    func recipeFlow(_ id: String) -> JSONValue? { recipeFlows.first { $0["id"].string == id } }
    /// The preset a flow comes from, with the options nobody changed.
    func presetFlow(of flow: JSONValue) -> JSONValue {
        let base = flow["base"].string
        return base.isEmpty ? flow : recipeFlow(base) ?? flow
    }
    static let flowNode = CGSize(width: 158, height: 100)
    static func arranged(_ flow: JSONValue) -> [String: CGPoint] {
        NodeLayout.columns(flow["stages"].array.map { $0.array.map { $0["id"].string } }, node: flowNode, gap: CGSize(width: 32, height: 20))
    }
    /// The flow as it opens: its places over the automatic ones, so a block the preset gains has where to go.
    func newFlowEdit(_ flow: JSONValue) -> FlowEditing {
        var places = Self.arranged(flow)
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
    /// What is wrong with a draft, by block («» for the flow itself), as the engine sees it.
    func flowProblems(_ draft: FlowDraft) async -> [String: String] {
        guard let answer = try? await oneShot("flow_check", draft.request) else { return [:] }
        return Dictionary(answer["problems"].array.map { ($0["block"].string, Self.flowProblem($0["code"].string)) }) { first, _ in first }
    }
    static func flowProblem(_ code: String) -> String {
        switch code {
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
    @State private var problems: [String: String] = [:]
    @State private var confirmsDelete = false

    private var edit: FlowEditing { model.flowEdit(flow) }
    private var blocks: [JSONValue] { FlowRules.blocks(flow) }
    private var editable: Bool { flow["plannable"].bool }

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
        .onChange(of: flow["id"].string) { _, _ in selection = nil; problems = [:]; model.flowError = "" }
        .task(id: edit.draft) {
            guard edit.isDirty else { problems = [:]; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = await model.flowProblems(edit.draft)
            if !Task.isCancelled { problems = found }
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
        let drawn = Dictionary(uniqueKeysWithValues: zip(blocks.map { $0["id"].string }, product.stages.flatMap { $0 }))
        return NodeCanvas(order: blocks.map { $0["id"].string }, edges: edges(edit.draft, drawn), size: Model.flowNode,
                          places: edit.state.places, selection: $selection, graph: flow["id"].string, label: Text(product.title),
                          moved: { places in model.editFlow(flow) { $0.place(places) } },
                          arrange: { model.editFlow(flow) { $0.place(Model.arranged(flow)) } },
                          remove: turnOff) { id, picked in
            if let block = blocks.first(where: { $0["id"].string == id }), let shown = drawn[id] {
                FlowNode(block: shown, note: note(block, edit.draft), off: edit.draft.isOff(block), picked: picked, problem: problems[id])
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func edges(_ draft: FlowDraft, _ drawn: [String: FlowBlock]) -> [NodeCanvasEdge] {
        let stages = flow["stages"].array.map(\.array)
        return zip(stages, stages.dropFirst()).flatMap { from, to in
            from.flatMap { a in to.map { b in
                let quiet = [a, b].contains { draft.isOff($0) || drawn[$0["id"].string]?.step == .missing }
                return NodeCanvasEdge(from: a["id"].string, to: b["id"].string, quiet: quiet)
            } }
        }
    }
    /// Suprimir turns off the steps that admit it; the others stay, and the panel says why.
    private func turnOff(_ id: String) {
        guard let block = blocks.first(where: { $0["id"].string == id }), block["editable"].array.contains(.string("off")) else { return }
        let next = !edit.draft.isOff(block)
        model.editFlow(flow) { $0.set("off", .bool(next), preset: preset(block)) }
    }
    private func preset(_ block: JSONValue) -> JSONValue {
        FlowRules.blocks(model.presetFlow(of: flow)).first { $0["id"].string == block["id"].string } ?? block
    }
    /// What this flow changes in a node, in a few words.
    private func note(_ block: JSONValue, _ draft: FlowDraft) -> String {
        if draft.isOff(block) { return String(localized: "Apagado") }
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
                if let id = selection, let at = blocks.firstIndex(where: { $0["id"].string == id }) {
                    let shown = product.stages.flatMap { $0 }
                    FlowBlockPanel(model: model, block: preset(blocks[at]), shown: shown.indices.contains(at) ? shown[at] : nil,
                                   draft: edit.draft, plannable: editable, problem: problems[id],
                                   set: { option, value in model.editFlow(flow) { $0.set(option, value, preset: preset(blocks[at])) } },
                                   restore: { model.editFlow(flow) { $0.restore(block: id) } })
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
        if let problem = problems[""] {
            Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(palette.warning)
        }
        if editable {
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
        if let reason = model.recipeSummary?["flows_error"].string, !reason.isEmpty {
            Label(String(localized: "La receta guardada no se puede dibujar: \(reason)"), systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(palette.warning)
        }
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
struct FlowBlockPanel: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let block: JSONValue
    let shown: FlowBlock?
    let draft: FlowDraft
    let plannable: Bool
    let problem: String?
    let set: (String, JSONValue) -> Void
    let restore: () -> Void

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
        if let problem {
            Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(palette.warning)
        }
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Nu9veSectionHeader("Opciones")
                if options.contains("off") {
                    Toggle(block["kind"].string == "copy" ? "Hacer esta copia" : "Ofrecer la limpieza", isOn: Binding { !off } set: { set("off", .bool(!$0)) })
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
