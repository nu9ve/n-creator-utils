import SwiftUI
import NuunCore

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
            if busy { cancel(); return }
            guard run.stage != .applying else { return }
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
        run.stage = .applying; run.failure = nil
        flowRun = run
        Task {
            if !quick.isEmpty { await runCatchupQuick(quick) }
            if let reviewed = flowRun?.review, !plans.isEmpty {
                let request: [String: JSONValue] = ["plans": .array(plans.map { .string($0.value.document) }), "digest": reviewed["digest"]]
                applySaveAllBatch(request, snapshot: plans) { [weak self] message in self?.flowRun?.failure = message }
                while busy { try? await Task.sleep(for: .milliseconds(250)) }
            }
            flowRun?.stage = .result
        }
    }

    /// A step without a plan yet goes to Ingreso to prepare it; «Agregar al lote» brings it back to the run.
    func prepareFlowRunStep(_ item: SaveAllItem) {
        flowRun?.preparing = true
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
            HStack(spacing: 10) {
                ForEach(Array([("Revisar", FlowRun.Stage.review), ("Aplicar", .applying), ("Resultado", .result)].enumerated()), id: \.offset) { index, entry in
                    if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                    Text(LocalizedStringKey(entry.0)).font(.callout.weight(run.stage == entry.1 ? .semibold : .regular))
                        .foregroundStyle(run.stage == entry.1 ? palette.accentText : .secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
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
            Divider()
            HStack {
                Button(run.stage == .result ? "Volver a Inicio" : "Cancelar") { model.endFlowRun() }
                    .disabled(run.stage == .applying)
                Spacer()
                if run.stage == .applying || model.busy {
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
