import NuMacShell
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
    var batchResult: JSONValue?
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
    /// Fase 4: steps whose plan is being read here (copies to edit, a folder backup), and what each found.
    var loading: Set<String> = []
    var details: [String: JSONValue] = [:]
    /// A note for the whole run that is not a failure («La carpeta ya está al día»).
    var notice: String?
    /// The steps as they were when Aplicar started: a row that leaves the list once done (conversations backed up)
    /// still shows in the trail and in Resultado.
    var snapshot: [String: SaveAllItem] = [:]
    /// A copy between disks or a closure applying in its own page (or sheet): its title, and the stage the run had
    /// before it, to go back to. A run opened only for it ends with it (`pageOnly`).
    var pageTitle = ""
    var pageReturn: Stage?
    var pageOnly = false
    /// Finals steps already planned on their own in this run (2026-12-06): once, so a failure waits for the person.
    var autoPrepared: Set<String> = []
    /// At Aplicar: each step's state, which ones were quick, and the plan id and source kind of those in the batch,
    /// so Resultado says what happened to every row (FlowRunGate.outcome).
    var applyStates: [String: FlowRunGate.StepState] = [:]
    var quickIDs: Set<String> = []
    var batchPlans: [String: String] = [:]
    var batchKinds: [String: String] = [:]
    /// The step page open in Revisar («Paso 3 de 7»), the pages visited before it (for «Volver»), and the steps whose
    /// release, retirement or Trash the person went on from (FlowRunSteps.swift).
    var focus: String?
    var visitTrail: [String] = []
    var confirmed: Set<String> = []
    /// A closeout prepared as a step: the choice behind its plan. Finals: keep the working copy, per step.
    var closureChoices: [String: ClosureDefaults.Choice] = [:]
    var finalsKeep: [String: Bool] = [:]

    static let plansStep = "flow-run-plans"
    static let ingestStep = "flow-run-ingest"
    static let pageStep = "flow-run-page"

    /// «Paso N de M: …», or nil before the first step starts (the view then says «Preparando»).
    func stepTitle(_ title: String) -> LocalizedStringKey? {
        guard current != nil else { return nil }
        if ingest { return "Respaldando \(title)" }
        if current == Self.pageStep { return LocalizedStringKey(title) }
        return "Paso \(position) de \(max(count, position)): \(title)"
    }
}

extension Model {
    /// The catch-up of what is checked, or one row on its own: both start at Revisar.
    func startFlowRun(_ items: [SaveAllItem], title: String) {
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
        return flowRun.ids.compactMap { all[$0] ?? flowRun.snapshot[$0] }
    }

    /// Plans in the batch draft that no pending row stands for: a folder backup, or a plan saved before whose card or
    /// session is not here now («el lote guardado» of the old sheet). Each one is a step.
    func draftPlanItems(besides items: [SaveAllItem]) -> [SaveAllItem] {
        let ids = Set(items.map(\.id))
        let sources = Set(items.compactMap { item -> String? in
            switch item.action {
            case .card(let path): path
            case .stalker(let root): root
            case .finals(let group): group["folder"].string
            default: nil
            }
        })
        return saveAllPlans.sorted { $0.key < $1.key }.compactMap { key, plan in
            let display = plan.display
            guard !ids.contains(key), !sources.contains(display["source"].string) else { return nil }
            let name = URL(fileURLWithPath: display["source"].string).lastPathComponent
            switch display["schema"].string {
            case "nuun-save-all-living/1":
                let collection = saveAllCollections.first { $0["source"].string == display["source"].string }
                return SaveAllItem(id: key, title: String(localized: "Respaldar \(collection?["name"].string ?? name)"),
                                   detail: display["source"].string, action: .plan(key))
            case "nuun-save-all-work/1":
                return SaveAllItem(id: key, title: display["title"].string.isEmpty ? String(localized: "Copias para editar") : display["title"].string,
                                   detail: String(localized: "Plan guardado"), action: .plan(key))
            default:
                return SaveAllItem(id: key, title: display["title"].string.isEmpty ? name : display["title"].string,
                                   detail: String(localized: "Plan guardado"), action: .plan(key))
            }
        }
    }

    /// Saves one plan in the batch draft and waits for it (the run's own steps; `updateSaveAll` is fire and forget).
    func saveDraft(_ params: [String: JSONValue]) async throws {
        while saveAllUpdating { try? await Task.sleep(for: .milliseconds(100)) }
        saveAllUpdating = true
        defer { saveAllUpdating = false }
        let data = try await oneShot("save_all_save_draft", params)
        saveAllPlans = try data["plans"].object.mapValues { try ReviewedPlan(document: $0.string) }
        excludedSaveAllItems = Set(data["excluded"].array.map(\.string))
    }

    /// Copies to edit (fase 4): their plan is read here and becomes the step's, without leaving the run.
    func prepareWorkStep(_ item: SaveAllItem, ids: Set<String>) async {
        flowRun?.loading.insert(item.id)
        flowRun?.failure = nil
        defer { flowRun?.loading.remove(item.id) }
        do {
            var plan = try await oneShot("save_all_work_plan", [
                "asset_ids": .array(ids.sorted().map(JSONValue.string)), "work": .string(work)
            ]).object
            plan["title"] = .string(item.title)
            let document = String(decoding: try JSONEncoder().encode(JSONValue.object(plan)), as: UTF8.self)
            try await saveDraft(["key": .string(item.id), "document": .string(document), "include": .bool(true)])
        } catch { flowRun?.failure = error.localizedDescription }
    }

    /// «Respaldar carpeta…» (fase 4): the folder's incremental plan joins the run as a step.
    func addFolderToFlowRun(_ collection: JSONValue) async {
        let pending = "living:" + collection["id"].string
        flowRun?.loading.insert(pending)
        flowRun?.failure = nil; flowRun?.notice = nil
        defer { flowRun?.loading.remove(pending) }
        do {
            let plan = try await oneShot("living_plan", [
                "source": collection["source"], "archive": collection["archive_id"],
                "folder": collection["folder"], "name": collection["name"], "batch_managed": .bool(true)
            ])
            if plan["new"].array.isEmpty && plan["changed"].array.isEmpty {
                flowRun?.notice = String(localized: "\(collection["name"].string): la carpeta ya está al día.")
                return
            }
            let key = "living:" + plan["collection_id"].string
            let reference = JSONValue.object(["schema": .string("nuun-save-all-living/1"),
                "id": plan["id"], "digest": plan["digest"], "source": plan["source"]])
            let document = String(decoding: try JSONEncoder().encode(reference), as: UTF8.self)
            try await saveDraft(["key": .string(key), "document": .string(document), "include": .bool(true)])
            flowRun?.details[key] = plan
            if flowRun?.ids.contains(key) == false { flowRun?.ids.append(key) }
        } catch { flowRun?.failure = error.localizedDescription }
    }

    /// The reviewed ingest plans of this run: a row whose plan is in the batch draft and not unchecked.
    var flowRunPlans: [(key: String, value: ReviewedPlan)] {
        let ids = Set(flowRun?.ids ?? [])
        return saveAllPlans.filter { ids.contains($0.key) && !excludedSaveAllItems.contains($0.key)
            && !closureOverlaps(source: $0.value.display["source"].string) }
            .sorted { $0.key < $1.key }.map { (key: $0.key, value: $0.value) }
    }

    /// A published-folder plan and a reviewed closure must never handle the same working delivery in a pass.
    func closureOverlaps(source: String) -> Bool {
        guard let run = flowRun, source.hasPrefix("/") else { return false }
        let folder = URL(fileURLWithPath: source).standardizedFileURL.path
        return run.ids.contains { id in
            guard let plan = run.details[id], plan["schema"].string == "nu9ve-release/1" else { return false }
            let root = URL(fileURLWithPath: plan["source_root"].string)
            return plan["closure_finals"].array.contains { final in
                guard final["original"]["volume_id"] == plan["work_id"] else { return false }
                let path = root.appendingPathComponent(final["original"]["path"].string).standardizedFileURL.path
                return path == folder || path.hasPrefix(folder + "/")
            }
        }
    }

    func addClosureToFlowRun(_ plan: JSONValue) {
        guard var run = flowRun, run.stage == .review else { return }
        let id = "closure:" + plan["closure_project_id"].string
        if !run.ids.contains(id) { run.ids.append(id) }
        run.details[id] = plan
        // Reviewed in its sheet: confirmed, and not prepared again on its own.
        run.confirmed.insert(id)
        run.autoPrepared.insert(id)
        run.closureChoices[id] = nil
        run.snapshot[id] = SaveAllItem(id: id, title: plan["project"].string,
            detail: String(localized: "Cierre revisado"), action: .closure(closureProject ?? .null))
        run.review = nil
        flowRun = run
        showClosure = false
        Task { await reviewFlowRun() }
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

    /// Each step as the gate sees it (FlowRunGate, 2026-12-06): a checked step is meant to run, so one without a plan
    /// holds Aplicar until it is prepared.
    func flowRunStepState(_ item: SaveAllItem) -> FlowRunGate.StepState {
        let state = flowRunPlanState(item)
        // What releases, retires or trashes stops for the person, once, on its page.
        if state == .ready && flowRunStepReleases(item) && flowRun?.confirmed.contains(item.id) != true { return .toConfirm }
        return state
    }

    private func flowRunPlanState(_ item: SaveAllItem) -> FlowRunGate.StepState {
        if item.blocked != nil { return .blocked }
        if case .job = item.action { return .outside }
        if flowRun?.loading.contains(item.id) == true { return .loading }
        if catchupQuick(item) { return catchupQuickReady(item) ? .ready : .loading }
        if let plan = saveAllPlans[item.id], closureOverlaps(source: plan.display["source"].string) { return .outside }
        if flowRunPlans.contains(where: { $0.key == item.id }) { return flowRun?.review == nil ? .loading : .ready }
        // Finals and closeouts are prepared on their own as soon as the run reads its steps (FlowRunSteps.swift).
        switch item.action {
        case .finals, .closure:
            if flowRun?.autoPrepared.contains(item.id) == false { return .loading }
        case .stalker(let root) where stalkerSessionsTagged(root):
            if flowRun?.autoPrepared.contains(item.id) == false { return .loading }
        default: break
        }
        return .needsPreparing
    }

    var flowRunSteps: [(id: String, state: FlowRunGate.StepState)] {
        flowRunItems.map { (id: $0.id, state: flowRunStepState($0)) }
    }

    /// What happened to a step, for Resultado.
    func flowRunOutcome(_ item: SaveAllItem) -> FlowRunGate.Outcome {
        guard let run = flowRun else { return .notApplied(.stopped) }
        let planID = run.batchPlans[item.id]
        let row = planID.flatMap { id in run.batchResult?["results"].array.first { $0["id"].string == id } }
        let error = row.flatMap { $0["error"] == .null ? nil : $0["error"]["message"].string }
        return FlowRunGate.outcome(state: run.applyStates[item.id] ?? flowRunStepState(item),
                                   quick: run.quickIDs.contains(item.id), quickOutcome: catchupOutcomes[item.id],
                                   inBatch: planID != nil, batchState: row?["state"].string, batchError: error)
    }

    /// Finals of a profile (2026-12-06): the same plan as «Preparar plan», read here without leaving the run, with the
    /// same setting for keeping the source. Its line in Revisar says what it copies and releases before Aplicar.
    func prepareFinalsStep(_ item: SaveAllItem, group: JSONValue) async {
        flowRun?.loading.insert(item.id)
        catchupOutcomes[item.id] = nil
        defer { flowRun?.loading.remove(item.id) }
        do {
            let keep = flowRun?.finalsKeep[item.id] ?? finalsKeepSource
            let document = try await oneShot("plan_finals_document", [
                "profile": group["profile"], "archive": .string(archive), "work": group["work"],
                "release": .bool(!keep)
            ]).string
            // One plan per source: a plan of the same folder saved before under another key leaves the batch first.
            let folder = group["folder"].string
            for key in saveAllPlans.filter({ $0.key != item.id && $0.value.display["source"].string == folder }).map(\.key).sorted() {
                try await saveDraft(["key": .string(key)])
            }
            try await saveDraft(["key": .string(item.id), "document": .string(document), "include": .bool(true)])
        } catch { catchupOutcomes[item.id] = error.localizedDescription }
    }

    /// Green and red of the controller on the run (the sheet's steps, 2026-11-29): green reads or prepares the next
    /// step without a plan, once per visit, then applies; red goes back and leaves from the first screen.
    func flowRunControllerStep(_ step: CatchupSurface.Step) {
        guard let run = flowRun else { return }
        switch step {
        case .secondary:
            if run.stage == .applying { stopFlowRun(); return }
            if run.stage == .review && run.focus != nil { backFlowRunStep(); return }
            if busy { cancel(); return }
            endFlowRun()
            leaveFromController()
        case .primary:
            guard !busy, !saveAllUpdating else { return }
            if run.stage == .result { endFlowRun(); leaveFromController(); return }
            guard run.stage == .review else { return }
            // The same main action as the button: prepare the next checked step without a plan, and apply only
            // once all are ready (2026-12-06). A step visited and still without a plan comes back after the others.
            if run.focus != nil { advanceFlowRunStep(); return }
            switch FlowRunGate.primary(flowRunSteps) {
            case .visit:
                startFlowRunVisit()
            case .apply:
                if run.review?["volumes"].array.allSatisfy({ $0["fits"].bool }) ?? true { applyFlowRun() }
            case .wait, .nothing:
                break
            }
        }
    }

    /// Reads what each step will do: music plans, and the engine's review of the ingest plans together.
    func reviewFlowRun() async {
        guard !flowRunReviewing else { flowRunReviewAgain = true; return }
        flowRunReviewing = true
        defer { flowRunReviewing = false }
        repeat {
            flowRunReviewAgain = false
            await reviewFlowRunOnce()
        } while flowRunReviewAgain && flowRun != nil
    }

    private func reviewFlowRunOnce(retried: Bool = false) async {
        for item in flowRunItems where item.blocked == nil {
            if case .music = item.action, musicPlans[item.id] == nil { await planMusic(item) }
            if case .finals(let group) = item.action, saveAllPlans[item.id] == nil, flowRun?.autoPrepared.contains(item.id) == false {
                flowRun?.autoPrepared.insert(item.id)
                await prepareFinalsStep(item, group: group)
            }
            if case .closure(let project) = item.action, flowRun?.details[item.id] == nil, flowRun?.autoPrepared.contains(item.id) == false {
                flowRun?.autoPrepared.insert(item.id)
                await prepareClosureStep(item, project: project, choice: nil)
            }
            // Only while reviewing: after Aplicar the sessions are gone (released), and planning again would only
            // report a missing project on the result (2026-12-07).
            if case .stalker(let root) = item.action, flowRun?.stage == .review, saveAllPlans[item.id] == nil,
               stalkerSessionsTagged(root), flowRun?.autoPrepared.contains(item.id) == false {
                flowRun?.autoPrepared.insert(item.id)
                await prepareTaggedStalkerStep(item, root: root)
            }
        }
        let plans = flowRunPlans
        guard !plans.isEmpty else { flowRun?.review = nil; return }
        do {
            let review = try await oneShot("save_all_review", ["plans": .array(plans.map { .string($0.value.document) })])
            // A saved finals plan whose files a closeout already took (2026-12-07, 03_subidos): it leaves the batch
            // and, if the folder still has something pending, its step prepares it again from what is there now.
            let stale = Set(review["stale"].array.map(\.["id"].string))
            if !stale.isEmpty, !retried {
                for (key, plan) in plans where stale.contains(plan.display["id"].string) {
                    try await saveDraft(["key": .string(key)])
                    flowRun?.autoPrepared.remove(key)
                }
                await reviewFlowRunOnce(retried: true)
                return
            }
            flowRun?.review = review
        } catch { flowRun?.failure = error.localizedDescription }
    }

    func applyFlowRun() {
        guard var run = flowRun, run.stage == .review, !busy, !saveAllUpdating else { return }
        // Never part of what was checked (2026-12-06): Aplicar waits until every checked step is ready.
        guard case .apply = FlowRunGate.primary(flowRunSteps) else { return }
        let quick = flowRunItems.filter(catchupQuickReady)
        let plans = flowRunPlans
        run.applyStates = Dictionary(flowRunItems.map { ($0.id, flowRunStepState($0)) }, uniquingKeysWith: { a, _ in a })
        run.quickIDs = Set(quick.map(\.id))
        run.batchPlans = Dictionary(plans.map { ($0.key, $0.value.display["id"].string) }, uniquingKeysWith: { a, _ in a })
        run.batchKinds = Dictionary(plans.map { ($0.key, $0.value.display["source_kind"].string) }, uniquingKeysWith: { a, _ in a })
        let batch = run.review != nil && !plans.isEmpty
        run.stage = .applying; run.failure = nil; run.stopping = false
        run.batchResult = nil
        run.applied = []; run.current = nil; run.position = 0
        run.count = quick.count + (batch ? 1 : 0)
        run.snapshot = Dictionary(flowRunItems.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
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
    /// Without a mode to go back to it goes to the full window: the progress view never outlives its run
    /// (2026-12-07: a conversations copy ended and the window kept «Preparando · Cerrando» with no step).
    func leaveFlowRunProcessing() {
        let back = flowRun?.returnMode ?? .full
        flowRun?.returnMode = nil
        if presentation == .processing { changeMode?(back == .processing ? .full : back) }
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

    /// Fase 4b: a copy between work disks or a closure's «Completar y liberar» shrinks a window left as a window to
    /// `processing` while it copies, as a run step does, and goes back when it ends. Its own page or sheet keeps its
    /// progress, review and result; «Vista grande» shows them.
    func beginPageProcessing(_ title: String, slot: ActionSlot) {
        guard presentation == .full else { return }
        if flowRun == nil {
            var run = FlowRun(ids: [], title: title)
            run.pageOnly = true
            flowRun = run
        } else if flowRun?.stage == .applying { return }
        let stage = flowRun?.stage
        flowRun?.pageReturn = stage
        flowRun?.pageTitle = title
        flowRun?.stage = .applying
        flowRun?.slot = slot
        flowRun?.current = FlowRun.pageStep
        flowRun?.stopping = false
        flowRun?.processingDetails = false
        enterFlowRunProcessing()
        if presentation != .processing { endPageProcessing() }
    }

    func endPageProcessing() {
        guard flowRun?.current == FlowRun.pageStep else { return }
        leaveFlowRunProcessing()
        if flowRun?.pageOnly == true { flowRun = nil; return }
        let back = flowRun?.pageReturn ?? .review
        flowRun?.stage = back
        flowRun?.pageReturn = nil
        flowRun?.current = nil
        flowRun?.slot = .action
        flowRun?.stopping = false
    }

    /// An ingest's own result action or «Volver a revisar» leaves its one-step run for Ingreso as it always was.
    func leaveIngestRun() {
        if flowRun?.ingest == true { flowRun = nil }
    }

    /// Stalker with every session tagged (2026-12-07): its plan is prepared as soon as the run reads its steps, like
    /// finals, without leaving Revisar. It is the same plan as Ingreso's (`requestPlan`, the units' projects from their
    /// tags), read in the background. Whatever blocks leaves the step «sin plan» with its reason, and visiting it
    /// opens Ingreso as before.
    func prepareTaggedStalkerStep(_ item: SaveAllItem, root: String) async {
        flowRun?.loading.insert(item.id)
        catchupOutcomes[item.id] = nil
        defer { flowRun?.loading.remove(item.id) }
        while busy || saveAllUpdating { try? await Task.sleep(for: .milliseconds(100)) }
        guard flowRun?.stage == .review, flowRun?.preparing != true else { return }
        if ingestDrafts[root] != nil { restoreIngestDraft(root) } else { prepareCaptureBatch(root) }
        ingestFromSaveAll = true
        let key = sourceKey
        await discoverAndWait()
        // Nothing left to plan (backed up and released meanwhile): no step, no warning.
        guard sourceKey == key, flowRun?.stage == .review, !units.isEmpty else { return }
        guard planBlockers.isEmpty, canEnterIngestFlow else {
            catchupOutcomes[item.id] = planBlockers.first ?? String(localized: "Falta elegir algo en Ingreso")
            return
        }
        if reviewedPlan == nil {
            requestPlan()
            while busy { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard sourceKey == key, let reviewed = reviewedPlan, error.isEmpty else {
            catchupOutcomes[item.id] = error.isEmpty ? String(localized: "No se pudo preparar el plan") : error
            return
        }
        do {
            // One plan per source, as «Agregar al recorrido»: an older plan of the same folder leaves the batch first.
            for other in saveAllPlans.filter({ $0.key != item.id && $0.value.display["source"].string == reviewed.display["source"].string }).map(\.key).sorted() {
                try await saveDraft(["key": .string(other)])
            }
            try await saveDraft(["key": .string(item.id), "document": .string(reviewed.document), "include": .bool(true)])
        } catch { catchupOutcomes[item.id] = error.localizedDescription }
    }

    /// «Preparar plan» when nothing is left to choose (every Stalker session tagged); otherwise the row's own label.
    func flowRunPrepareLabel(_ item: SaveAllItem) -> LocalizedStringKey {
        if case .stalker(let root) = item.action, stalkerSessionsTagged(root) { return "Preparar plan" }
        return item.action.label
    }

    /// Every finished Stalker session waiting under `root` already has its project (assigned at Inicio): nothing is
    /// left to choose in Entrada.
    func stalkerSessionsTagged(_ root: String) -> Bool {
        let sessions = pendingCaptures.filter { $0["root"].string == root }
        return !sessions.isEmpty && sessions.allSatisfy { !$0["tag"]["name"].string.isEmpty }
    }

    /// A Stalker step with every session tagged goes straight to its plan and back to the run's Revisar, where the
    /// plan is reviewed and applied with the rest (2026-12-07: assigning at Inicio and then pressing «Continuar» and
    /// «Agregar al recorrido» was two steps with nothing to decide). Whatever blocks (a session without a project
    /// after reading, an offline SSD, an error) stays in Ingreso, exactly where the manual path would stop.
    func planTaggedStalkerStep(_ item: SaveAllItem) {
        flowRun?.preparing = true
        flowRun?.preparingID = item.id
        openSaveAllItem(item)
        let key = sourceKey
        Task {
            await discoverAndWait()
            guard sourceKey == key, flowRun?.preparing == true, !busy else { return }
            guard planBlockers.isEmpty, canEnterIngestFlow else { ingestInputRequest += 1; return }
            goToStep(.destinations)
            requestPlan()
            // The plan is an operation: wait until it settles, then add it as «Agregar al recorrido» would.
            while busy { try? await Task.sleep(for: .milliseconds(50)) }
            guard sourceKey == key, flowRun?.preparing == true, reviewedPlan != nil, error.isEmpty else { return }
            addToSaveAll()
        }
    }

    /// Elegir: back to Revisar without adding the step; what was chosen stays as the source's draft.
    func returnToFlowRun() {
        flowRun?.preparing = false
        flowRun?.preparingID = nil
        route = .ingest
    }

    /// A quick step starts: conversations read their own place, music and the batch read `.action`.
    func beginFlowRunStep(_ item: SaveAllItem) {
        switch item.action {
        case .suite: beginFlowRunStep(id: item.id, slot: .conversations)
        case .closure: beginFlowRunStep(id: item.id, slot: .closure)
        default: beginFlowRunStep(id: item.id, slot: .action)
        }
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
        if current == FlowRun.pageStep { return flowRun?.pageTitle ?? "" }
        if current == FlowRun.plansStep { return String(localized: "Planes revisados (\(flowRunPlans.count))") }
        return saveAllItems.first { $0.id == current }?.title
            ?? musicCatchupItems.first { $0.id == current }?.title ?? ""
    }

    /// A step without a plan yet goes to Ingreso to prepare it; «Agregar al lote» brings it back to the run.
    /// Fase 4: copies to edit and mission exports are prepared on their own row; a closure, a release or the activity
    /// open where they are reviewed and the run stays.
    func prepareFlowRunStep(_ item: SaveAllItem) {
        switch item.action {
        case .work(let ids):
            Task { await prepareWorkStep(item, ids: ids) }
        case .missions:
            incorporateMissions(inBatch: true)
        case .stalker(let root) where stalkerSessionsTagged(root):
            planTaggedStalkerStep(item)
        case .card, .stalker, .finals:
            flowRun?.preparing = true
            flowRun?.preparingID = item.id
            openSaveAllItem(item)
        default:
            openSaveAllItem(item)
        }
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
                    FlowRunOverall(run: run, fraction: model.actionSnapshot(run.slot).fraction, bar: false).frame(maxWidth: 560)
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
            } else if run.stage == .review, let focus = run.focus, let item = items.first(where: { $0.id == focus }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        PageHeader(title: LocalizedStringKey(run.title), subtitle: "Un paso a la vez. Nada se mueve hasta «Aplicar».") { EmptyView() }
                        if let failure = run.failure {
                            Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(palette.warning)
                        }
                        FlowRunStepPage(model: model, item: item, run: run).background(padMark(item.id))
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
                    if let notice = run.notice {
                        Label(notice, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary)
                    }
                    let pending = FlowRunGate.pending(model.flowRunSteps).count
                    if run.stage == .review && pending > 0 {
                        Label(pending == 1
                              ? String(localized: "Falta 1 paso por revisar. «Aplicar» llega cuando todo lo elegido esté listo; lo que no quieras, quítalo con ×.")
                              : String(localized: "Faltan \(pending) pasos por revisar. «Aplicar» llega cuando todo lo elegido esté listo; lo que no quieras, quítalo con ×."),
                              systemImage: "list.bullet.clipboard").font(.callout).foregroundStyle(.secondary)
                    }
                    if run.stage == .review {
                        // Fase 4: what the old sheet's «Más opciones…» had is here; a folder backup becomes a step.
                        HStack(spacing: 12) {
                            Button("Histórico Handycam…", systemImage: "film.stack") { model.chooseHandycamHistory(fromSaveAll: true) }
                            if model.saveAllProject == nil, !model.saveAllCollections.isEmpty {
                                Menu("Respaldar carpeta…", systemImage: "folder.badge.plus") {
                                    ForEach(model.saveAllCollections, id: \.["id"].string) { collection in
                                        Button(collection["name"].string) { Task { await model.addFolderToFlowRun(collection) } }
                                    }
                                }
                                .menuStyle(.borderlessButton).fixedSize()
                                .disabled(!run.loading.isEmpty || model.saveAllUpdating)
                            }
                        }.buttonStyle(.link).font(.caption).disabled(model.busy)
                    }
                    if items.isEmpty { Text("Nada que revisar. Agrega pendientes de abajo.").foregroundStyle(.secondary) }
                    ForEach(items) { item in
                        FlowRunStep(model: model, item: item, stage: run.stage, run: run).background(padMark(item.id))
                    }
                    let others = model.flowRunOthers
                    if run.stage == .review && !others.isEmpty {
                        SectionTitle("Otros pendientes").padding(.top, 6)
                        ForEach(others) { item in
                            HStack(spacing: 8) {
                                PadBadge(model: model, id: item.id)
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
                            .background(padMark(item.id))
                        }
                    }
                    if run.stage == .result, let result = run.batchResult {
                        FlowRunBatchResult(result: result) { row in
                            let key = run.batchPlans.first { $0.value == row["id"].string }?.key
                            return model.stateLabel(row["state"].string, kind: key.flatMap { run.batchKinds[$0] } ?? "card")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            }
            Divider()
            HStack {
                if run.stage == .review && run.focus != nil {
                    // On a step page: Volver (Esc, red) and Saltar este; Avanzar is the main button.
                    Button("Volver") { model.backFlowRunStep() }.keyboardShortcut(.cancelAction).disabled(model.busy)
                    Button("Saltar este") { model.skipFlowRunStep() }.disabled(model.busy)
                } else {
                    Button(run.stage == .result ? "Volver a Inicio" : "Cancelar") { model.endFlowRun() }
                        .disabled(run.stage == .applying)
                }
                Spacer()
                if run.stage != .applying && model.busy {
                    ActionLine(snapshot: model.actionSnapshot(.action), idle: model.message)
                }
                if run.stage == .review {
                    if let focus = run.focus, let item = items.first(where: { $0.id == focus }) { advanceButton(item) }
                    else { primaryButton(items) }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        // A plan that joins or changes (copies to edit, a new DJI plan) is reviewed again with the rest.
        .task(id: run.ids + model.flowRunPlans.map { $0.value.display["digest"].string }) { await model.reviewFlowRun() }
    }

    private func stepTitle(_ run: FlowRun) -> LocalizedStringKey? { run.stepTitle(model.flowRunCurrentTitle) }

    /// The row whose Launchpad pad was just pressed (ControllerCatchup.swift).
    @ViewBuilder private func padMark(_ id: String) -> some View {
        if model.controllerHighlight == id {
            RoundedRectangle(cornerRadius: 8).fill(palette.accentSoft).padding(-4)
        }
    }

    private func stopNote(_ run: FlowRun) -> LocalizedStringKey {
        run.stopping
            ? "Se detiene al terminar este paso; los siguientes no empiezan."
            : "Detener cancela este paso en un punto recuperable cuando se puede, y no empieza los siguientes. Lo verificado se conserva."
    }

    /// Revisar's main button is the gate's action (2026-12-06): prepare the next checked step while one has no plan,
    /// then Aplicar with everything. Return presses it, as the green does on the controller.
    @ViewBuilder private func primaryButton(_ items: [SaveAllItem]) -> some View {
        let idle = !model.busy && !model.saveAllUpdating
        switch FlowRunGate.primary(model.flowRunSteps) {
        case .visit(_, let remaining):
            Button("Revisar paso a paso · faltan \(remaining)", systemImage: "arrow.right.circle") { model.startFlowRunVisit() }
                .buttonStyle(Nu9veButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!idle)
        case .wait:
            Button("Aplicar", systemImage: "checkmark.shield") {}
                .buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(true)
        case .apply(let count):
            Button("Aplicar (\(count))", systemImage: "checkmark.shield") { model.applyFlowRun() }
                .buttonStyle(Nu9veButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!idle)
        case .nothing:
            Button("Aplicar", systemImage: "checkmark.shield") {}
                .buttonStyle(Nu9veButtonStyle(prominent: true)).disabled(true)
        }
    }

    /// The step page's main button (Return, green): what Avanzar does on this step.
    @ViewBuilder private func advanceButton(_ item: SaveAllItem) -> some View {
        let idle = !model.busy && !model.saveAllUpdating
        let state = model.flowRunStepState(item)
        Group {
            switch state {
            case .needsPreparing: Button("Preparar «\(item.title)»", systemImage: "arrow.right.circle") { model.advanceFlowRunStep() }
            case .toConfirm: Button("Confirmar y seguir", systemImage: "checkmark.circle") { model.advanceFlowRunStep() }
            default: Button("Avanzar", systemImage: "arrow.right.circle") { model.advanceFlowRunStep() }
            }
        }
        .buttonStyle(Nu9veButtonStyle(prominent: true))
        .keyboardShortcut(.defaultAction)
        .disabled(!idle || state == .loading)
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
    @Environment(\.creatorPalette) private var palette
    let item: SaveAllItem
    let stage: FlowRun.Stage
    var run = FlowRun(ids: [], title: "")
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if stage == .review { PadBadge(model: model, id: item.id) }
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
            } else if let plan = run.details[item.id], plan["schema"].string == "nu9ve-release/1", stage == .review {
                let kept = plan["closure_finals"].array.filter { $0["keep_work"].bool }.count
                Text("\(kept) entregas se conservan en el SSD · \(plan["entries"].array.count) archivos para retirar")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let plan = model.saveAllPlans[item.id], stage == .review {
                if model.closureOverlaps(source: plan.display["source"].string) {
                    Text("Se omite en este recorrido porque comparte entregas con un cierre revisado.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    FlowRunPlanLine(model: model, key: item.id, plan: plan, details: run.details[item.id])
                }
            }
            if let outcome = model.catchupOutcomes[item.id], !outcome.isEmpty {
                Label(outcome, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
        }
        .modifier(Panel())
    }

    /// Mission exports are incorporated into the backup disk's registry: without it, the step waits.
    private var missionsOffline: Bool {
        if case .missions = item.action { return !model.missionArchiveOnline }
        return false
    }

    /// In Revisar, what the step still needs; in Resultado, what happened to it. No row is left without a word.
    @ViewBuilder private var status: some View {
        if stage == .result {
            outcome(model.flowRunOutcome(item))
        } else if item.blocked != nil {
            Button("Resolver") { model.openSaveAllFix(item) }.controlSize(.small)
        } else {
            switch model.flowRunStepState(item) {
            case .loading:
                ProgressView().controlSize(.small)
            case .needsPreparing, .outside:
                Button(model.flowRunPrepareLabel(item)) { model.prepareFlowRunStep(item) }.controlSize(.small)
                    .disabled(stage != .review || model.busy || model.saveAllUpdating || missionsOffline)
            case .toConfirm:
                if model.flowRun?.focus == item.id {
                    Label("Por confirmar", systemImage: "hand.raised").font(.caption).foregroundStyle(palette.warning)
                } else {
                    Button("Revisar y confirmar") { model.openFlowRunStep(item.id) }.controlSize(.small)
                        .disabled(stage != .review || model.busy)
                }
            case .ready:
                Label("Listo", systemImage: "checkmark.shield").font(.caption).foregroundStyle(.secondary)
            case .blocked:
                EmptyView()
            }
        }
    }

    @ViewBuilder private func outcome(_ outcome: FlowRunGate.Outcome) -> some View {
        switch outcome {
        case .done:
            Label("Hecho", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
        case .applied(let state):
            let kind = model.flowRun?.batchKinds[item.id] ?? ""
            Label(model.stateLabel(state, kind: kind.isEmpty ? "card" : kind), systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.trailing)
        case .failed:
            Label("Falló", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(palette.warning)
        case .notApplied(let reason):
            Label(Self.reasonText(reason), systemImage: "minus.circle").font(.caption).foregroundStyle(palette.warning)
        }
    }

    static func reasonText(_ reason: FlowRunGate.Reason) -> LocalizedStringKey {
        switch reason {
        case .notPrepared: "Sin aplicar · faltaba prepararlo"
        case .blocked: "Sin aplicar · bloqueado"
        case .stopped: "Sin aplicar · se detuvo antes"
        case .outside: "Se atiende aparte"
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
                // One bar, the skin's (2026-12-07): with several steps it is the whole run, and the step in hand is
                // its number and its own percentage in the line under it.
                let overall = FlowRunOverall.shown(run) ? FlowRunOverall.value(position: run.position, count: max(run.count, run.position), fraction: snapshot.fraction) : nil
                ActionProgressBar(fraction: overall ?? snapshot.fraction)
                    .accessibilityLabel(overall == nil ? Text("Avance del paso") : Text("Avance del recorrido"))
                HStack(spacing: 8) {
                    Text(verbatim: stepLine(snapshot, overall: overall != nil))
                        .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if let overall { Text(verbatim: "Total \(Int((overall * 100).rounded(.down)))\u{00A0}%") }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                Button(run.processingDetails ? "Ocultar detalles" : "Detalles",
                       systemImage: run.processingDetails ? "chevron.up" : "chevron.down") { model.toggleProcessingDetails() }
                Button("Vista grande", systemImage: "arrow.up.left.and.arrow.down.right") { model.changeMode?(.full) }
                    .labelStyle(.iconOnly).help(Text("Abre la vista grande; el paso sigue"))
                Spacer(minLength: 0)
                // A copy between disks or a closure stops only where its record says it can.
                let page = run.current == FlowRun.pageStep
                Button(run.stopping ? "Deteniendo…" : "Detener", systemImage: "stop.fill") { model.stopFlowRun() }
                    .disabled(run.stopping || run.stage != .applying
                              || (page && !(model.busy && snapshot.record?.cancellable == true)))
            }
            .controlSize(.small)
            if run.processingDetails {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if run.current != FlowRun.pageStep {
                            Text("Pasos").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            FlowRunTrail(model: model, items: model.flowRunItems, run: run, vertical: true)
                        }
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

    /// Under the bar: the step's own percentage when the bar is the run's, then its amounts (files, time left).
    private func stepLine(_ snapshot: ActionSnapshot, overall: Bool) -> String {
        let detail = amounts(snapshot).isEmpty ? model.actionStageText(snapshot.record) : amounts(snapshot)
        guard overall, let fraction = snapshot.fraction else { return detail }
        let step = String(localized: "Paso \(Int((min(max(fraction, 0), 1) * 100).rounded(.down)))\u{00A0}%")
        return detail.isEmpty ? step : step + " · " + detail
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

/// Fase 4b: a copy between work disks or a project's closure opened from the run is a page of the main window, under
/// the run's stages, instead of a sheet. It reviews and applies with its own plan and progress, as before; «Volver al
/// recorrido» (or its own Cerrar) goes back to Revisar.
struct FlowRunPage<Content: View>: View {
    @Bindable var model: Model
    let title: LocalizedStringKey
    let close: () -> Void
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            FlowRunStages(stage: .review, choosing: false) {
                HStack(spacing: 10) {
                    Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Button("Volver al recorrido", systemImage: "arrow.uturn.backward") { close() }
                        .disabled(model.busy)
                }
            }
            Divider()
            content().frame(maxWidth: 900, maxHeight: .infinity).frame(maxWidth: .infinity)
        }
    }
}

extension Model {
    /// The run is the page in front: a copy or a closure it opens shows as its page, not as a sheet.
    var flowRunHostsPages: Bool { flowRun != nil && route == .ingest && presentation == .full }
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

/// What a planned step will do (fase 4): an ingest plan's cleanup, the copies to edit, a folder backup; a plan with
/// drone stills can be planned again once mission exports arrived (the old sheet's «Recalcular DJI»).
struct FlowRunPlanLine: View {
    @Bindable var model: Model
    let key: String
    let plan: ReviewedPlan
    let details: JSONValue?
    @Environment(\.creatorPalette) private var palette
    @State private var update: JSONValue?
    @State private var failure: String?
    @State private var inFlight = false

    var body: some View {
        let display = plan.display
        VStack(alignment: .leading, spacing: 4) {
            switch display["schema"].string {
            case "nuun-save-all-work/1":
                Text("\(Int(display["files"].double)) archivos · \(bytesLabel(display["bytes"].double)) → \(model.volume(display["work"].string)?["name"].string ?? "")")
            case "nuun-save-all-living/1":
                if let details {
                    Text("\(details["new"].array.count) nuevos · \(details["changed"].array.count) cambiados · \(bytesLabel(details["bytes"].double))")
                    if details["ableton"]["missing"].double > 0 || !details["ableton"]["not_covered"].array.isEmpty || !details["ableton"]["unreadable"].array.isEmpty {
                        Label("Revisa las referencias externas de Ableton", systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning)
                    }
                }
                Text("Respaldo incremental · conserva el origen")
            default:
                Text(PlanReview(model: model).cleanupText(display))
                let discarded = display["discarded"].array.count
                if discarded > 0 && display["cleanup"].bool {
                    Text("\(discarded) archivos se descartan sin respaldo.")
                }
            }
            if !display["missions"].object.isEmpty { dji }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var dji: some View {
        if let update {
            VStack(alignment: .leading, spacing: 3) {
                Text("Plan DJI actualizado").fontWeight(.medium).foregroundStyle(.primary)
                Text("\(Int(update["changed"].double)) cambian de ruta o acción · \(Int(update["added"].double)) entran · \(Int(update["removed"].double)) salen")
                ForEach(update["after"].object.keys.sorted(), id: \.self) { flow in
                    Text("Por asignar a misión: \(Int(update["before"][flow]["units"]["pending_export"].double)) → \(Int(update["after"][flow]["units"]["pending_export"].double))")
                }
                HStack {
                    Button("Cerrar revisión") { self.update = nil }
                    Button("Usar el nuevo plan") { accept(update) }.disabled(inFlight || model.saveAllUpdating || model.busy)
                }.controlSize(.small)
            }
        } else {
            Button("Recalcular DJI") { replan() }.buttonStyle(.link)
                .disabled(inFlight || model.busy || model.saveAllUpdating)
        }
        if let failure { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(palette.warning) }
    }

    private func replan() {
        inFlight = true; failure = nil
        Task {
            defer { inFlight = false }
            do { update = try await model.oneShot("save_all_replan_dji", ["key": .string(key)]) }
            catch { failure = error.localizedDescription }
        }
    }

    private func accept(_ update: JSONValue) {
        inFlight = true; failure = nil
        Task {
            defer { inFlight = false }
            do {
                try await model.saveDraft(["key": .string(key), "document": update["document"], "previous_digest": update["previous_digest"]])
                self.update = nil
            } catch { failure = error.localizedDescription }
        }
    }
}

/// Resultado of the reviewed plans: how many applied, and each one that did not, with why (the old sheet's summary).
struct FlowRunBatchResult: View {
    let result: JSONValue
    /// The job state in words (`Model.stateLabel` with the plan's source kind).
    let stateText: (JSONValue) -> String
    var body: some View {
        let rows = result["results"].array
        VStack(alignment: .leading, spacing: 6) {
            Text("Lote: \(rows.filter { $0["error"] == .null && $0["state"].string != "stale" }.count) de \(Int(result["total"].double)) planes aplicados")
                .font(.callout).foregroundStyle(.secondary)
            // Every plan by name with what happened to it (2026-12-06), and what needs a look under it.
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                let notes = notes(row)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(URL(fileURLWithPath: row["source"].string).lastPathComponent).fontWeight(.medium)
                        Spacer(minLength: 6)
                        if row["error"] == .null { Text(stateText(row)).foregroundStyle(.secondary) }
                    }
                    ForEach(notes, id: \.self) { Text($0) }
                }
                .font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                .modifier(Panel())
            }
        }
    }

    /// Only what needs a look: the error, a catalog not backed up, files that changed, originals kept.
    private func notes(_ row: JSONValue) -> [String] {
        var notes: [String] = []
        if row["error"] != .null { notes.append(row["error"]["message"].string) }
        if row["state"].string == "stale" { notes.append(row["message"].string) }
        if !row["metadata_backup_error"].string.isEmpty { notes.append(row["metadata_backup_error"].string) }
        if row["changed_since_review"].double > 0 {
            notes.append(String(localized: "\(Int(row["changed_since_review"].double)) archivos cambiaron y siguen pendientes."))
        }
        notes += row["stalker_release"]["retained"].array.map(\.["reason"].string)
        return notes
    }
}

/// How far the whole run is (asked by the user, 2026-12-06): «Paso 2 de 6» alone felt open-ended. The steps behind
/// count whole and the one in hand by its own fraction, when it has one; a run of one step shows nothing extra.
struct FlowRunOverall: View {
    let run: FlowRun
    let fraction: Double?
    /// Off where another bar is already on screen (the core's `ActionProgressScreen` draws the step's): then the run
    /// is its line only, so there is one bar.
    var bar = true

    static func value(position: Int, count: Int, fraction: Double?) -> Double {
        let count = max(count, position, 1)
        let done = Double(max(position - 1, 0)) + min(max(fraction ?? 0, 0), 1)
        return min(done / Double(count), 1)
    }

    /// Whether the run has a total to show: several steps, not an ingest on its own, not a page step.
    static func shown(_ run: FlowRun) -> Bool {
        max(run.count, run.position) > 1 && !run.ingest && run.current != FlowRun.pageStep
    }

    var body: some View {
        let count = max(run.count, run.position)
        if Self.shown(run) {
            let value = Self.value(position: run.position, count: count, fraction: fraction)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Recorrido: paso \(min(max(run.position, 1), count)) de \(count)")
                    Spacer(minLength: 8)
                    Text(verbatim: "\(Int((value * 100).rounded(.down)))\u{00A0}%")
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                // The skin's bar, as the step's (a system bar ignored the theme, 2026-12-07).
                if bar {
                    ActionProgressBar(fraction: value, height: 6)
                        .accessibilityLabel(Text("Avance del recorrido"))
                }
            }
        }
    }
}
