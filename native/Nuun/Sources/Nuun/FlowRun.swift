import SwiftUI
import NuunCore
import Nu9veAction
import Nu9veActionProgress

// Phase 1 of «un solo recorrido» (docs/features/flow-runner.md, 2026-12-01, asked by the user): «Poner al día» and a
// single flow («Revisar tanda», «Revisar respaldo») open the Ingreso view at Revisar instead of a sheet. Every step
// shows its reviewed plan, «Aplicar» runs the quick steps and then the reviewed ingest plans, as the sheet did, and
// Resultado says what happened to each. The engine calls are the same (`*_plan`, `save_all_review`/`save_all_apply`).

struct FlowRun {
    enum Stage { case review, applying, result }
    /// The «Poner al día» rows this run covers, in order.
    var ids: [String]
    var title: String
    var stage: Stage = .review
    /// A step left the run to prepare its plan in Ingreso (a card, Stalker); adding it to the batch comes back here.
    var preparing = false
    var review: JSONValue?
    var failure: String?
    /// Aplicar (fase 2b): the step that runs, its place in the order and where its record is read. The reviewed
    /// ingest plans go together as one step (`FlowRun.plansStep`), as `save_all_apply` applies them in one call.
    var current: String?
    var position = 0
    var count = 0
    var slot: ActionSlot = .action
    /// The steps that already ran, in order.
    var applied: [String] = []
    /// «Detener»: the step in hand ends (cancelled when its engine call can be), and no other starts.
    var stopping = false
    /// The window mode Aplicar left for `processing` (fase 2c), to go back to at Resultado; nil when it stayed.
    var returnMode: WindowMode?
    /// The `processing` window grown down with the steps and the log.
    var processingDetails = false
    /// Elegir (fase 3): the step whose source, content or project is being chosen in Ingreso.
    var preparingID: String?
    /// A card or Stalker ingest prepared on its own and applied as a one-step run (fase 3): Aplicar and Resultado
    /// are the run's, the engine call is the ingest's own `apply`.
    var ingest = false

    static let plansStep = "flow-run-plans"
    static let ingestStep = "flow-run-ingest"

    /// «Paso N de M: …», or nil before the first step starts (the view then says «Preparando»).
    func stepTitle(_ title: String) -> LocalizedStringKey? {
        guard current != nil else { return nil }
        if ingest { return "Respaldando \(title)" }
        return "Paso \(position) de \(max(count, position)): \(title)"
    }
}

extension Model {
    /// The catch-up of what is checked, or one row on its own: both start at Revisar.
    func startFlowRun(_ items: [SaveAllItem], title: String) {
        showSaveAll = false
        flowRun = FlowRun(ids: items.map(\.id), title: title)
        changeMode?(.full)
        route = .ingest
        for item in items where catchupQuick(item) { catchupOutcomes[item.id] = nil }
    }

    func startCatchupRun() {
        let selected = saveAllItems.filter(saveAllSelectable)
        startFlowRun(selected, title: String(localized: "Poner al día"))
    }

    var flowRunItems: [SaveAllItem] {
        guard let flowRun else { return [] }
        let all = Dictionary(saveAllItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return flowRun.ids.compactMap { all[$0] }
    }

    /// The reviewed ingest plans of this run: a row whose plan is in the batch draft and not unchecked.
    var flowRunPlans: [(key: String, value: ReviewedPlan)] {
        let ids = Set(flowRun?.ids ?? [])
        return saveAllPlans.filter { ids.contains($0.key) && !excludedSaveAllItems.contains($0.key) }
            .sorted { $0.key < $1.key }.map { (key: $0.key, value: $0.value) }
    }

    func endFlowRun() {
        flowRun = nil
        saveAllProject = nil
        route = .home
    }

    /// Checking or unchecking a step here is the same batch selection the Home rows keep.
    func includeInFlowRun(_ item: SaveAllItem, _ included: Bool) {
        guard var run = flowRun, run.stage == .review else { return }
        if included { if !run.ids.contains(item.id) { run.ids.append(item.id) } } else { run.ids.removeAll { $0 == item.id } }
        flowRun = run
        var excluded = excludedSaveAllItems
        if included { excluded.remove(item.id) } else { excluded.insert(item.id) }
        if excluded != excludedSaveAllItems { updateSaveAll(["excluded": .array(excluded.sorted().map(JSONValue.string))]) }
    }

    /// Pending rows this run does not include yet.
    var flowRunOthers: [SaveAllItem] {
        let ids = Set(flowRun?.ids ?? [])
        return saveAllItems(project: saveAllProject).filter { !ids.contains($0.id) }
    }

    /// Green and red of the controller on the run (the sheet's steps, 2026-11-29): green reads or prepares the next
    /// step without a plan, once per visit, then applies; red goes back and leaves from the first screen.
    func flowRunControllerStep(_ step: CatchupSurface.Step) {
        guard let run = flowRun else { return }
        switch step {
        case .secondary:
            if run.stage == .applying { stopFlowRun(); return }
            if busy { cancel(); return }
            endFlowRun()
            leaveFromController()
        case .primary:
            guard !busy, !saveAllUpdating else { return }
            if run.stage == .result { endFlowRun(); leaveFromController(); return }
            guard run.stage == .review else { return }
            let items = flowRunItems.filter { $0.blocked == nil }
            if let next = items.first(where: { !catchupQuick($0) && !saveAllPlanned($0) && !controllerVisited.contains($0.id) }) {
                controllerVisited.insert(next.id)
                prepareFlowRunStep(next)
            } else if let unread = items.first(where: { if case .music = $0.action { return musicPlans[$0.id] == nil }; return false }) {
                Task { await planMusic(unread) }
            } else if items.contains(where: { catchupQuickReady($0) }) || (run.review != nil && !flowRunPlans.isEmpty) {
                if run.review?["volumes"].array.allSatisfy({ $0["fits"].bool }) ?? true { applyFlowRun() }
            }
        }
    }

    /// Reads what each step will do: music plans, and the engine's review of the ingest plans together.
    func reviewFlowRun() async {
        for item in flowRunItems where item.blocked == nil {
            if case .music = item.action, musicPlans[item.id] == nil { await planMusic(item) }
        }
        let plans = flowRunPlans
        guard !plans.isEmpty else { flowRun?.review = nil; return }
        do {
            flowRun?.review = try await oneShot("save_all_review", ["plans": .array(plans.map { .string($0.value.document) })])
        } catch { flowRun?.failure = error.localizedDescription }
    }

    func applyFlowRun() {
        guard var run = flowRun, run.stage == .review, !busy, !saveAllUpdating else { return }
        let quick = flowRunItems.filter(catchupQuickReady)
        let plans = flowRunPlans
        let batch = run.review != nil && !plans.isEmpty
        run.stage = .applying; run.failure = nil; run.stopping = false
        run.applied = []; run.current = nil; run.position = 0
        run.count = quick.count + (batch ? 1 : 0)
        run.processingDetails = false
        flowRun = run
        enterFlowRunProcessing()
        Task {
            if !quick.isEmpty {
                await runCatchupQuick(quick, step: { [weak self] item in self?.beginFlowRunStep(item) },
                                      stop: { [weak self] in self?.flowRun?.stopping ?? true })
            }
            if let reviewed = flowRun?.review, !plans.isEmpty, flowRun?.stopping == false {
                beginFlowRunStep(id: FlowRun.plansStep, slot: .action)
                let request: [String: JSONValue] = ["plans": .array(plans.map { .string($0.value.document) }), "digest": reviewed["digest"]]
                applySaveAllBatch(request, snapshot: plans) { [weak self] message in self?.flowRun?.failure = message }
                while busy { try? await Task.sleep(for: .milliseconds(250)) }
            }
            if let current = flowRun?.current { flowRun?.applied.append(current) }
            flowRun?.current = nil
            flowRun?.stage = .result
            leaveFlowRunProcessing()
        }
    }

    /// Fase 2c: a window left as a window shrinks to `processing` while it applies; full screen keeps the screen.
    func enterFlowRunProcessing() {
        let before = presentation
        changeMode?(.processing)
        if presentation == .processing { flowRun?.returnMode = before }
    }

    /// At Resultado the window goes back to the mode it had, if it is still `processing`.
    func leaveFlowRunProcessing() {
        let back = flowRun?.returnMode
        flowRun?.returnMode = nil
        if let back, presentation == .processing { changeMode?(back) }
    }

    /// Fase 3: a card or Stalker ingest prepared on its own, in the full window, applies as a one-step run with the
    /// common Aplicar and the processing window. The engine call is the ingest's own `apply()`, unchanged, with its
    /// record in `.ingest`; Resultado shows the ingest's own result and actions (`RunStep`).
    func applyIngestAsRun() {
        guard reviewedPlan != nil, !busy else { return }
        var run = FlowRun(ids: [], title: sourceKind == "stalker" ? "Stalker" : URL(fileURLWithPath: source).lastPathComponent)
        run.ingest = true; run.stage = .applying; run.slot = .ingest
        run.current = FlowRun.ingestStep; run.position = 1; run.count = 1
        flowRun = run
        enterFlowRunProcessing()
        apply()
        Task {
            while busy { try? await Task.sleep(for: .milliseconds(250)) }
            flowRun?.applied = [FlowRun.ingestStep]
            flowRun?.current = nil
            flowRun?.stage = .result
            leaveFlowRunProcessing()
        }
    }

    /// An ingest's own result action or «Volver a revisar» leaves its one-step run for Ingreso as it always was.
    func leaveIngestRun() {
        if flowRun?.ingest == true { flowRun = nil }
    }

    /// Elegir: back to Revisar without adding the step; what was chosen stays as the source's draft.
    func returnToFlowRun() {
        flowRun?.preparing = false
        flowRun?.preparingID = nil
        route = .ingest
    }

    /// A quick step starts: conversations read their own place, music and the batch read `.action`.
    func beginFlowRunStep(_ item: SaveAllItem) {
        if case .suite = item.action { beginFlowRunStep(id: item.id, slot: .conversations) }
        else { beginFlowRunStep(id: item.id, slot: .action) }
    }

    func beginFlowRunStep(id: String, slot: ActionSlot) {
        guard var run = flowRun else { return }
        if let current = run.current { run.applied.append(current) }
        run.current = id
        run.slot = slot
        run.position += 1
        // A step added on the way (the mix backup after a batch reaches the SSD) counts too.
        run.count = max(run.count, run.position)
        flowRun = run
    }

    /// «Detalles» in the `processing` window: it grows down with the steps and the log, or back.
    func toggleProcessingDetails() {
        guard let run = flowRun else { return }
        let details = !run.processingDetails
        flowRun?.processingDetails = details
        resizeProcessing?(details)
    }

    /// «Detener» on Aplicar or red: the step in hand is cancelled when its record says it can be, and no other starts.
    func stopFlowRun() {
        guard flowRun?.stage == .applying else { return }
        flowRun?.stopping = true
        if busy, actionSnapshot(flowRun?.slot ?? .action).record?.cancellable == true { cancel() }
    }

    /// The title of the step in hand.
    var flowRunCurrentTitle: String {
        guard let current = flowRun?.current else { return "" }
        if flowRun?.ingest == true { return flowRun?.title ?? "" }
        if current == FlowRun.plansStep { return String(localized: "Planes revisados (\(flowRunPlans.count))") }
        return saveAllItems.first { $0.id == current }?.title
            ?? musicCatchupItems.first { $0.id == current }?.title ?? ""
    }

    /// A step without a plan yet goes to Ingreso to prepare it; «Agregar al lote» brings it back to the run.
    func prepareFlowRunStep(_ item: SaveAllItem) {
        flowRun?.preparing = true
        flowRun?.preparingID = item.id
        openSaveAllItem(item)
    }
}

/// Ingreso while a run is open: Revisar → Aplicar → Resultado for every step, with the same actions as the rows.
struct FlowRunView: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette
    var body: some View {
        let run = model.flowRun ?? FlowRun(ids: [], title: "")
        let items = model.flowRunItems
        VStack(alignment: .leading, spacing: 0) {
            FlowRunStages(stage: run.stage, choosing: false) { EmptyView() }
            Divider()
            if run.stage == .applying {
                // nu9ve-interaction-v1 §7: the action replaces the review, with the step in hand and the order below.
                VStack(spacing: 14) {
                    ActionProgressScreen(model.actionSnapshot(run.slot), title: stepTitle(run), note: stopNote(run)) {
                        Button(run.stopping ? "Deteniendo…" : "Detener", systemImage: "stop.fill") { model.stopFlowRun() }
                            .disabled(run.stopping)
                    }
                    .frame(minHeight: 380)
                    FlowRunTrail(model: model, items: items, run: run)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if run.ingest {
                // Fase 3: the ingest's own result, with its actions (Expulsar SD, Biblioteca, Inicio…).
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        PageHeader(title: LocalizedStringKey(run.title), subtitle: subtitle(run.stage)) { EmptyView() }
                        RunStep(model: model)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
                }
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PageHeader(title: LocalizedStringKey(run.title), subtitle: subtitle(run.stage)) { EmptyView() }
                    if let failure = run.failure {
                        Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(palette.warning)
                    }
                    if run.stage == .review {
                        HStack(spacing: 12) {
                            Button("Histórico Handycam…", systemImage: "film.stack") { model.chooseHandycamHistory(fromSaveAll: true) }
                            Button("Más opciones…", systemImage: "ellipsis.circle") { model.openSaveAllSheet() }
                                .help(Text("Respaldar una carpeta, exports de misiones y el lote guardado"))
                        }.buttonStyle(.link).font(.caption).disabled(model.busy)
                    }
                    if items.isEmpty { Text("Nada que revisar. Agrega pendientes de abajo.").foregroundStyle(.secondary) }
                    ForEach(items) { item in FlowRunStep(model: model, item: item, stage: run.stage) }
                    let others = model.flowRunOthers
                    if run.stage == .review && !others.isEmpty {
                        SectionTitle("Otros pendientes").padding(.top, 6)
                        ForEach(others) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.action.symbol).foregroundStyle(.secondary).frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title).lineLimit(1)
                                    Text(item.blocked ?? item.detail).font(.caption)
                                        .foregroundStyle(item.blocked == nil ? Color.secondary : Color.orange).lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                if item.blocked != nil { Button("Resolver") { model.openSaveAllFix(item) }.controlSize(.small) }
                                else { Button("Agregar", systemImage: "plus") { model.includeInFlowRun(item, true) }.controlSize(.small) }
                            }
                            .padding(.horizontal, 12)
                        }
                    }
                    if run.stage == .result, let result = model.saveAllResult {
                        Text("Lote: \(result["results"].array.filter { $0["error"] == .null }.count) de \(Int(result["total"].double)) planes aplicados")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            }
            Divider()
            HStack {
                Button(run.stage == .result ? "Volver a Inicio" : "Cancelar") { model.endFlowRun() }
                    .disabled(run.stage == .applying)
                Spacer()
                if run.stage != .applying && model.busy {
                    ActionLine(snapshot: model.actionSnapshot(.action), idle: model.message)
                }
                if run.stage == .review {
                    Button("Aplicar (\(ready(items)))", systemImage: "checkmark.shield") { model.applyFlowRun() }
                        .buttonStyle(CreatorButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                        .disabled(ready(items) == 0 || model.busy || model.saveAllUpdating)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .task(id: run.ids) { await model.reviewFlowRun() }
    }

    private func stepTitle(_ run: FlowRun) -> LocalizedStringKey? { run.stepTitle(model.flowRunCurrentTitle) }

    private func stopNote(_ run: FlowRun) -> LocalizedStringKey {
        run.stopping
            ? "Se detiene al terminar este paso; los siguientes no empiezan."
            : "Detener cancela este paso en un punto recuperable cuando se puede, y no empieza los siguientes. Lo verificado se conserva."
    }

    private func ready(_ items: [SaveAllItem]) -> Int {
        let plans = Set(model.flowRunPlans.map(\.key))
        return items.filter { model.catchupQuickReady($0) || (plans.contains($0.id) && model.flowRun?.review != nil) }.count
    }

    private func subtitle(_ stage: FlowRun.Stage) -> LocalizedStringKey {
        switch stage {
        case .review: "Lo que hará cada paso. Nada se mueve hasta «Aplicar»."
        case .applying: "Aplicando, un paso tras otro."
        case .result: "Lo que pasó con cada paso."
        }
    }
}

/// One step: what it is, its reviewed plan (or what it still needs) and, after applying, its outcome.
struct FlowRunStep: View {
    @Bindable var model: Model
    let item: SaveAllItem
    let stage: FlowRun.Stage
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: item.action.symbol).foregroundStyle(.secondary).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).fontWeight(.medium).lineLimit(1)
                    Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                status
                if stage == .review {
                    SquareIconButton("Quitar del recorrido", systemImage: "xmark") { model.includeInFlowRun(item, false) }
                        .disabled(model.busy)
                }
            }
            if let blocked = item.blocked {
                Text(blocked).font(.caption).foregroundStyle(.orange)
            } else if case .music(let step) = item.action, let plan = model.musicPlans[item.id], stage == .review {
                MusicPlanSummary(plan: plan, step: step)
            } else if let plan = model.saveAllPlans[item.id], stage == .review {
                Text(PlanReview(model: model).cleanupText(plan.display)).font(.caption).foregroundStyle(.secondary)
            }
            if let outcome = model.catchupOutcomes[item.id], !outcome.isEmpty {
                Label(outcome, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .modifier(Panel())
    }

    @ViewBuilder private var status: some View {
        let quick = model.catchupQuick(item)
        let planned = model.saveAllPlans[item.id] != nil
        if item.blocked != nil {
            Button("Resolver") { model.openSaveAllFix(item) }.controlSize(.small)
        } else if stage == .result {
            if quick {
                let outcome = model.catchupOutcomes[item.id]
                Label(outcome == "" ? "Hecho" : outcome == nil ? "Sin aplicar" : "Falló",
                      systemImage: outcome == "" ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else if !quick && !planned {
            Button(item.action.label) { model.prepareFlowRunStep(item) }.controlSize(.small).disabled(stage != .review || model.busy)
        } else if quick && !model.catchupQuickReady(item) {
            ProgressView().controlSize(.small)
        } else {
            Label("Listo", systemImage: "checkmark.shield").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The order of Aplicar under the progress: done, failed, in hand or waiting, one chip per step.
struct FlowRunTrail: View {
    @Bindable var model: Model
    let items: [SaveAllItem]
    let run: FlowRun
    /// One step per line, for the details of the `processing` window.
    var vertical = false
    @Environment(\.creatorPalette) private var palette

    private var steps: [(id: String, title: String, symbol: String)] {
        var steps = items.filter { model.catchupQuick($0) }.map { ($0.id, $0.title, $0.action.symbol) }
        // A step added on the way (the mix backup) shows where it ran.
        for id in run.applied + [run.current].compactMap({ $0 }) where !steps.contains(where: { $0.0 == id }) && id != FlowRun.plansStep {
            if let item = items.first(where: { $0.id == id }) ?? model.musicCatchupItems.first(where: { $0.id == id }) {
                steps.append((item.id, item.title, item.action.symbol))
            }
        }
        if run.current == FlowRun.plansStep || run.applied.contains(FlowRun.plansStep) || !model.flowRunPlans.isEmpty {
            steps.append((FlowRun.plansStep, String(localized: "Planes revisados"), "checkmark.shield"))
        }
        return steps
    }

    var body: some View {
        if vertical {
            VStack(alignment: .leading, spacing: 4) { ForEach(steps, id: \.id) { chip($0.id, $0.title) } }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(steps, id: \.id) { chip($0.id, $0.title) } }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func chip(_ id: String, _ title: String) -> some View {
        let (symbol, tint) = state(id)
        return HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(title).lineLimit(1)
        }
        .font(.caption.weight(run.current == id ? .semibold : .regular))
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(run.current == id ? palette.accentSoft : .clear, in: palette.pill)
        .accessibilityElement(children: .combine)
    }

    private func state(_ id: String) -> (String, Color) {
        if run.current == id { return ("arrow.right.circle.fill", palette.accentText) }
        if run.applied.contains(id) {
            if let outcome = model.catchupOutcomes[id], !outcome.isEmpty { return ("exclamationmark.circle.fill", palette.warning) }
            return ("checkmark.circle.fill", palette.success)
        }
        return ("circle", .secondary)
    }
}

/// The `processing` window (fase 2c): the flow run's Aplicar in a 4:3 window, the skin's travel on top and the step
/// under it. «Detalles» grows the window down with the steps and the log; «Vista grande» goes to the full window.
/// Built from the core's public pieces (`ActionTravel`, `ActionProgressBar`); the amounts line copies the shape of
/// `Nu9veActionProgress`'s internal `ActionText.summary` (origin: vendor/nu9ve-core, ActionProgressStyle.swift)
/// until the core offers this size (proposal in docs/features/flow-runner.md).
struct FlowRunProcessing: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette

    var body: some View {
        let run = model.flowRun ?? FlowRun(ids: [], title: "")
        let snapshot = model.actionSnapshot(run.slot)
        VStack(spacing: 12) {
            ActionTravel(record: snapshot.record)
                .frame(height: 110).frame(maxWidth: 420)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let title = run.stepTitle(model.flowRunCurrentTitle) { Text(title) } else { Text("Preparando") }
                }
                .font(.headline).lineLimit(1).truncationMode(.middle)
                if let name = snapshot.record?.current?.name, !name.isEmpty {
                    Text(verbatim: name).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                ActionProgressBar(fraction: snapshot.fraction)
                Text(verbatim: amounts(snapshot)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button(run.processingDetails ? "Ocultar detalles" : "Detalles",
                       systemImage: run.processingDetails ? "chevron.up" : "chevron.down") { model.toggleProcessingDetails() }
                Button("Vista grande", systemImage: "arrow.up.left.and.arrow.down.right") { model.changeMode?(.full) }
                    .labelStyle(.iconOnly).help(Text("Abre la vista grande; el paso sigue"))
                Spacer(minLength: 0)
                Button(run.stopping ? "Deteniendo…" : "Detener", systemImage: "stop.fill") { model.stopFlowRun() }
                    .disabled(run.stopping || run.stage != .applying)
            }
            .controlSize(.small)
            if run.processingDetails {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Pasos").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        FlowRunTrail(model: model, items: model.flowRunItems, run: run, vertical: true)
                        Text("Registro").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                        log(snapshot)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The engine's short log of the step in hand, newest at the bottom, as the large view's «Detalle».
    @ViewBuilder private func log(_ snapshot: ActionSnapshot) -> some View {
        let lines = snapshot.record?.log ?? []
        if lines.isEmpty {
            Text("Todavía no hay pasos terminados.").font(.caption).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(lines.suffix(40)) { line in
                    HStack(spacing: 6) {
                        Text(verbatim: ["released", "removed", "discarded"].contains(line.kind) ? "−" : "✓")
                            .foregroundStyle(["released", "removed", "discarded"].contains(line.kind) ? palette.warning : palette.success)
                        Text(verbatim: line.name).lineLimit(1).truncationMode(.middle)
                        if !line.target.isEmpty { Text(verbatim: "→ " + line.target).foregroundStyle(.secondary) }
                    }
                    .font(.caption.monospaced())
                }
            }
        }
    }

    private func amounts(_ snapshot: ActionSnapshot) -> String {
        var parts: [String] = []
        if let percent = snapshot.percent { parts.append("\(percent)\u{00A0}%") }
        if let record = snapshot.record, let total = record.filesTotal, total > 0 {
            parts.append(String(localized: "\(record.filesDone ?? 0) de \(total) archivos"))
        }
        if snapshot.eta == .shown, let left = snapshot.secondsLeft {
            let minutes = Int((left / 60).rounded(.up))
            parts.append(minutes <= 1 ? String(localized: "queda menos de un minuto") : String(localized: "quedan ~\(minutes) min"))
        }
        return parts.joined(separator: " · ")
    }
}

/// Elegir · Revisar · Aplicar · Resultado, the stage in hand marked; Elegir only while a step is being prepared.
struct FlowRunStages<Trailing: View>: View {
    let stage: FlowRun.Stage
    let choosing: Bool
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.creatorPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            let entries: [(LocalizedStringKey, Bool)] = [
                ("Elegir", choosing), ("Revisar", !choosing && stage == .review),
                ("Aplicar", !choosing && stage == .applying), ("Resultado", !choosing && stage == .result)]
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                Text(entry.0).font(.callout.weight(entry.1 ? .semibold : .regular))
                    .foregroundStyle(entry.1 ? palette.accentText : .secondary)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }
}

/// Elegir (fase 3): a step of the run that needs its source, content or project chosen shows the ingest's own
/// choosing under the run's stages. «Agregar al recorrido» brings its plan back to Revisar; «Volver al recorrido»
/// goes back without it, keeping what was chosen as the source's draft.
struct FlowRunChoose: View {
    @Bindable var model: Model
    var body: some View {
        let run = model.flowRun ?? FlowRun(ids: [], title: "")
        let title = model.saveAllItems.first { $0.id == run.preparingID }?.title ?? ""
        VStack(spacing: 0) {
            FlowRunStages(stage: run.stage, choosing: true) {
                HStack(spacing: 10) {
                    if !title.isEmpty { Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                    Button("Volver al recorrido", systemImage: "arrow.uturn.backward") { model.returnToFlowRun() }
                        .disabled(model.busy)
                }
            }
            Divider()
            IngestFlow(model: model)
        }
    }
}
