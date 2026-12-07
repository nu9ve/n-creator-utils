import SwiftUI
import NuunCore

/// «Poner al día» step by step (decided by the user, 2026-12-06). What only copies and verifies is prepared on its own
/// and applies without a stop. Each step that needs the person (a plan to prepare in its own screen, or one that
/// releases space, retires a Clipper edit or sends a folder to the Trash) opens as a page, «Paso 3 de 7», in the
/// run's order. The page's actions are the same for the mouse, the keyboard and any controller mapped to nüün's
/// actions: Avanzar (Return, `nuun.confirm`), Volver (Esc, `nuun.cancel`), Saltar este and each option
/// (`nuun.pending.N`). The rules are in NuunCore: `FlowRunGate` (what runs) and `ClosureDefaults` (a closeout's defaults).

/// One option of a step page.
struct FlowRunOption: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let isOn: Bool
    let enabled: Bool
}

extension Model {
    // MARK: What a step does

    /// Where a closeout copies to, from its project's profile (`closureDestination` reads the open sheet's project).
    func closureDestination(_ role: String, project: JSONValue) -> String {
        let configured = profiles.first { $0["id"].string == project["profile"].string }?[role].string ?? ""
        if !configured.isEmpty { return configured }
        return role == "archive" ? archive : work
    }

    /// The step's plan releases space, retires an edit or trashes a folder: it stops on its page before Aplicar.
    func flowRunStepReleases(_ item: SaveAllItem) -> Bool {
        switch item.action {
        case .closure:
            guard let plan = flowRun?.details[item.id] else { return false }
            return !plan["closure_backup_only"].bool
        case .finals:
            return saveAllPlans[item.id]?.display["cleanup"].bool ?? false
        default:
            return false
        }
    }

    // MARK: Closeouts prepared on their own

    /// A closeout as a step: its finals and defaults by the project's state (`ClosureDefaults`), saved and planned as
    /// the sheet would. A choice changed on the page plans again. Without finals to choose from, or when its
    /// dependencies block it, the step waits for its sheet.
    func prepareClosureStep(_ item: SaveAllItem, project: JSONValue, choice given: ClosureDefaults.Choice?) async {
        flowRun?.loading.insert(item.id)
        catchupOutcomes[item.id] = nil
        defer { flowRun?.loading.remove(item.id) }
        let projectID = project["project_id"].string.isEmpty ? project["id"] : project["project_id"]
        do {
            // A closeout of this project left halfway (2026-12-07) is resumed with its same reviewed plan: planning
            // again looked for the finals it had already removed and failed with «FileNotFoundError».
            if given == nil {
                let saved = (try? await oneShot("release_plans", [:])) ?? .null
                let plans = saved.array.isEmpty ? saved["plans"].array : saved.array
                if let stuck = ClosureDefaults.interrupted(plans + releaseHistory, project: projectID.string) {
                    flowRun?.closureChoices[item.id] = nil
                    flowRun?.confirmed.remove(item.id)
                    flowRun?.details[item.id] = stuck
                    return
                }
            }
            var choice = given
            if choice == nil {
                let data = try await oneShot("closure_candidates", ["project_id": projectID])
                choice = ClosureDefaults.choice(settings: data["settings"], candidates: data["files"].array,
                                                deliveries: data["deliveries"].array, group: data["group"].array)
            }
            guard let choice else {
                flowRun?.details[item.id] = nil
                catchupOutcomes[item.id] = String(localized: "Sin entregas sugeridas: elígelas en el cierre.")
                return
            }
            flowRun?.closureChoices[item.id] = choice
            _ = try await oneShot("closure_save", ClosureDefaults.saveParams(choice, projectID: projectID))
            var params = ClosureDefaults.planParams(choice, projectID: projectID)
            params["archive"] = .string(closureDestination("archive", project: project))
            params["work"] = .string(closureDestination("work", project: project))
            params["review_id"] = .string(newProgressID())
            let plan = try await oneShot("closure_plan", params)
            flowRun?.confirmed.remove(item.id)
            if plan["already_complete"].bool {
                flowRun?.details[item.id] = nil
                catchupOutcomes[item.id] = String(localized: "Ya está completo; no queda nada por aplicar.")
            } else if !plan["consumers"]["blockers"].array.isEmpty && plan["clipper_retirements"].array.isEmpty {
                flowRun?.details[item.id] = nil
                catchupOutcomes[item.id] = String(localized: "Otra app depende de estos archivos: revísalo en el cierre.")
            } else {
                flowRun?.details[item.id] = plan
            }
        } catch {
            flowRun?.details[item.id] = nil
            catchupOutcomes[item.id] = error.localizedDescription
        }
    }

    // MARK: Options of a step

    func flowRunOptions(_ item: SaveAllItem) -> [FlowRunOption] {
        let idle = flowRun?.loading.contains(item.id) != true
        switch item.action {
        case .closure:
            guard let choice = flowRun?.closureChoices[item.id] else { return [] }
            return ClosureDefaults.Option.allCases.compactMap { option in
                // «Esperar a que se publiquen» only means something with deliveries still unpublished.
                if option == .waitForPublication && choice.allPublished { return nil }
                return FlowRunOption(id: option.rawValue, title: Self.closureOptionTitle(option),
                                     isOn: ClosureDefaults.isOn(option, choice),
                                     enabled: idle && ClosureDefaults.enabled(option, choice))
            }
        case .finals:
            return [FlowRunOption(id: "keepWork", title: "Conservar la copia de edición",
                                  isOn: flowRun?.finalsKeep[item.id] ?? finalsKeepSource, enabled: idle)]
        default:
            return []
        }
    }

    static func closureOptionTitle(_ option: ClosureDefaults.Option) -> LocalizedStringKey {
        switch option {
        case .noMore: "Ya son todas las entregas"
        case .release: "Completar y liberar (si no, sólo respaldar)"
        case .retireClipper: "Retirar la edición de Clipper"
        case .trashEditor: "Carpeta editorial a la Papelera"
        case .waitForPublication: "Esperar a que se publiquen todas"
        }
    }

    func toggleFlowRunOption(_ item: SaveAllItem, _ id: String) {
        guard !busy, flowRun?.stage == .review, flowRun?.loading.contains(item.id) != true else { return }
        switch item.action {
        case .closure(let project):
            guard let option = ClosureDefaults.Option(rawValue: id), let choice = flowRun?.closureChoices[item.id] else { return }
            let next = ClosureDefaults.toggle(option, choice)
            guard next != choice else { return }
            flowRun?.closureChoices[item.id] = next
            Task { await prepareClosureStep(item, project: project, choice: next) }
        case .finals(let group):
            guard id == "keepWork" else { return }
            let keep = !(flowRun?.finalsKeep[item.id] ?? finalsKeepSource)
            flowRun?.finalsKeep[item.id] = keep
            Task { await prepareFinalsStep(item, group: group) }
        default:
            break
        }
    }

    // MARK: Green on the controller

    /// Green during «Poner al día» (2026-12-06): what its main action would do, not the manual ingest's footer, which
    /// can still be at «Transferir» from an earlier copy and turned green off inside the run.
    var flowRunControllerAdvance: CatchupCycle.Advance {
        guard let run = flowRun, !run.preparing else { return .off }
        switch run.stage {
        case .result: return .ready
        case .review:
            if busy || saveAllUpdating { return .off }
            if run.focus != nil { return .ready }
            switch FlowRunGate.primary(flowRunSteps) {
            case .visit: return .ready
            case .apply: return run.review?["volumes"].array.allSatisfy({ $0["fits"].bool }) ?? true ? .ready : .blocked
            case .wait: return .blocked
            case .nothing: return .off
            }
        default: return .off
        }
    }

    // MARK: Going through the steps

    /// The main action of the list: the first step that needs the person.
    func startFlowRunVisit() {
        guard flowRun?.stage == .review else { return }
        // Read first: `flowRun?.x = …` holds write access to flowRun while the right side runs (exclusivity crash, 2026-12-06).
        let first = FlowRunGate.next(after: nil, flowRunSteps)
        flowRun?.visitTrail = []
        flowRun?.focus = first
    }

    func openFlowRunStep(_ id: String) {
        guard flowRun?.stage == .review else { return }
        if let current = flowRun?.focus, current != id { flowRun?.visitTrail.append(current) }
        flowRun?.focus = id
    }

    /// Avanzar: a step without a plan opens its own screen and comes back here; a step that releases is confirmed;
    /// then the next step that needs the person, or the list with Aplicar when none is left.
    func advanceFlowRunStep() {
        guard !busy, !saveAllUpdating, let id = flowRun?.focus,
              let item = flowRunItems.first(where: { $0.id == id }) else { return }
        switch flowRunStepState(item) {
        case .loading:
            return
        case .needsPreparing:
            prepareFlowRunStep(item)
            return
        case .toConfirm:
            flowRun?.confirmed.insert(id)
        case .ready, .blocked, .outside:
            break
        }
        flowRun?.visitTrail.append(id)
        let next = FlowRunGate.next(after: id, flowRunSteps)
        flowRun?.focus = next == id ? nil : next
    }

    /// Volver: the page visited before, or the list.
    func backFlowRunStep() {
        guard flowRun?.focus != nil else { return }
        let previous = flowRun?.visitTrail.last
        if previous != nil { flowRun?.visitTrail.removeLast() }
        flowRun?.focus = previous
    }

    /// Saltar este: the step leaves the run (unchecked, as with ×) and the next one opens.
    func skipFlowRunStep() {
        guard !busy, let id = flowRun?.focus, let item = flowRunItems.first(where: { $0.id == id }) else { return }
        let next = FlowRunGate.next(after: id, flowRunSteps)
        includeInFlowRun(item, false)
        flowRun?.focus = next == id ? nil : next
    }

    /// The step page's options on the controller's pads, and «Saltar este» after them.
    var controllerStepPads: [CatchupCycle.PendingPad]? {
        guard controllerReviewVisible, let focus = flowRun?.focus,
              let item = flowRunItems.first(where: { $0.id == focus }) else { return nil }
        return flowRunOptions(item).map {
            CatchupCycle.PendingPad(id: "option:" + $0.id, color: .green, checked: $0.isOn, blocked: !$0.enabled)
        } + [CatchupCycle.PendingPad(id: "option:skip", color: .red, checked: false)]
    }

    /// A pad of the step page: an option, or «Saltar este».
    func pressStepOption(_ id: String) {
        guard let focus = flowRun?.focus, let item = flowRunItems.first(where: { $0.id == focus }) else { return }
        let option = String(id.dropFirst("option:".count))
        if option == "skip" { skipFlowRunStep() } else { toggleFlowRunOption(item, option) }
    }
}

/// «Paso 3 de 7»: one step, what it will do, and its options. Avanzar, Volver and Saltar are in the run's bar.
struct FlowRunStepPage: View {
    @Bindable var model: Model
    let item: SaveAllItem
    let run: FlowRun
    @Environment(\.creatorPalette) private var palette

    var body: some View {
        let state = model.flowRunStepState(item)
        VStack(alignment: .leading, spacing: 12) {
            if let place = FlowRunGate.position(of: item.id, model.flowRunSteps) {
                Text("Paso \(place.index) de \(place.count)").font(.callout.weight(.medium)).foregroundStyle(.secondary)
            }
            FlowRunStep(model: model, item: item, stage: .review, run: run)
            if case .closure = item.action, let plan = run.details[item.id] { closureSummary(plan) }
            let options = model.flowRunOptions(item)
            if !options.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(options) { option in
                        HStack(spacing: 8) {
                            PadBadge(model: model, id: "option:" + option.id)
                            Toggle(option.title, isOn: Binding(get: { option.isOn },
                                                               set: { _ in model.toggleFlowRunOption(item, option.id) }))
                                .toggleStyle(.checkbox).disabled(!option.enabled || model.busy)
                        }
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.raised, in: palette.panel)
            }
            Text(note(state)).font(.caption).foregroundStyle(.secondary)
            if case .closure = item.action {
                Button("Abrir el cierre completo…") { model.openSaveAllItem(item) }
                    .buttonStyle(.link).font(.caption).disabled(model.busy)
            }
        }
    }

    private func note(_ state: FlowRunGate.StepState) -> LocalizedStringKey {
        switch state {
        case .loading: "Preparando el plan; nada se mueve todavía."
        case .needsPreparing: "Este paso se prepara en su pantalla: «Avanzar» la abre, y al agregarlo vuelves aquí."
        case .toConfirm: "Este plan libera espacio o retira archivos. Revísalo y «Avanzar» lo confirma; se aplica con todo al final."
        case .ready: "Listo. Se aplica con todo al final."
        case .blocked, .outside: "Este paso no se aplica en el recorrido."
        }
    }

    /// What the closeout will do, in one look.
    @ViewBuilder private func closureSummary(_ plan: JSONValue) -> some View {
        let copies = plan["closure_copies"].array.count
        VStack(alignment: .leading, spacing: 3) {
            if plan["closure_backup_only"].bool {
                Label("Respalda \(copies) entregas en MEDIA y verifica su huella. No mueve ni borra nada.", systemImage: "externaldrive.badge.checkmark")
            } else {
                Label("Respalda \(copies) entregas en MEDIA", systemImage: "externaldrive.badge.checkmark")
                let files = plan["entries"].array.count + Int(plan["clipper_files"].double)
                if files > 0 {
                    Label("Libera \(files) archivos · \(bytesLabel(plan["bytes"].double + plan["clipper_bytes"].double)) del disco de edición",
                          systemImage: "arrow.right.circle").foregroundStyle(palette.warning)
                }
                let editors = plan["clipper_retirements"].array.count
                if editors > 0 {
                    Label("Retira \(editors) ediciones de Clipper con su respaldo editorial", systemImage: "scissors").foregroundStyle(palette.warning)
                }
                if run.closureChoices[item.id]?.mayTrash == true {
                    Label("La carpeta editorial va a la Papelera de su disco", systemImage: "trash").foregroundStyle(palette.warning)
                }
            }
        }
        .font(.caption)
    }
}
