import AppKit
import Foundation
import Nu9veMIDI
import Nu9veSurface
import Nu9veTheme
import NuunCore
import OSLog

// nüün on the Launchpad (core docs/surface-effects-next.md §5, E2). `CatchupSurface` (NuunCore) holds the cycle and the
// surface client; this file says what nüün's state means for it and what each press does on screen.
//
// Decided by the user (2026-11-29): the button opens «Poner al día» in front, like the app's button; green presses the
// screen's main button, one step at a time; red goes back a step, closes from the first one (back to the view and the
// background nüün was in) and pauses while it applies.

/// Where nüün was when the controller opened a screen, to go back there with red.
struct ControllerReturn {
    let route: Route
    let presentation: WindowMode
    let wasActive: Bool
}

extension Model {
    /// Sheets and expanded panels can cover Inicio without changing its route.
    var controllerLightsAvailable: Bool {
        route == .home && presentation == .full && flowRun == nil && !busy && runningAction.isEmpty
            && !showActionPanel && !showRelease && !showClosure && !showAccumulations && workCopyRequest == nil
            && musicReview == nil && !showMusicDestinations && !homeLinksExpanded
            && homeDiscardReview == nil && quickLookURL == nil && remotePreview == nil
    }

    /// Files «Poner al día» would copy now: the units of the reviewed plans in the batch, plus one per selected item
    /// that has no plan yet (a card, a Stalker library), whose files are not known until it is planned.
    var controllerPending: Int {
        let included = saveAllPlans.filter { !excludedSaveAllItems.contains($0.key) }
        let files = included.values.reduce(0) { total, plan in
            let units = plan.display["units"].array.filter { !$0["support"].bool }.count
            return total + max(1, units)
        }
        let unplanned = saveAllItems.filter { saveAllPlans[$0.id] == nil && saveAllSelectable($0) }.count
        return files + unplanned
    }

    /// The controller's batch is running: its progress is `actionMonitors[.action]`.
    var controllerRunning: Bool { runningAction == "catchup" }

    /// A flow that is clear without asking (decided by the user, 2026-11-29): finals to back up, a card the recipe
    /// recognizes and a Stalker library whose sessions have a project. Everything else is shown, not checked.
    func saveAllClear(_ item: SaveAllItem) -> Bool {
        switch item.action {
        case .finals(let group): return !group["published_folder"].string.isEmpty
        case .card(let path): return !(card(path)?["hint"]["recommendation"].string.isEmpty ?? true)
        case .stalker(let root):
            let captures = pendingCaptures.filter { $0["root"].string == root }
            return !captures.isEmpty && captures.allSatisfy {
                !$0["tag"]["name"].string.isEmpty || !$0["project_hint"]["name"].string.isEmpty
            }
        case .music: return item.blocked == nil
        case .suite: return catchupQuick(item)
        case .plan: return true
        case .missions, .work, .closure, .localRelease, .job: return false
        }
    }

    /// The first time an item is seen, one that is not clear starts unchecked; after that, the person's choice stays
    /// (the engine keeps `excluded`, this keeps which items were already decided).
    func applyDefaultSelection() {
        let key = "saveAllDecided"
        var decided = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let items = saveAllItems
        let fresh = items.filter { !decided.contains($0.id) && saveAllPlans[$0.id] == nil }
        guard !fresh.isEmpty else { return }
        let unclear = fresh.filter { !saveAllClear($0) }.map(\.id)
        decided.formUnion(fresh.map(\.id))
        // Only the items still pending are remembered.
        UserDefaults.standard.set(Array(decided.intersection(items.map(\.id) + Array(saveAllPlans.keys))).sorted(), forKey: key)
        guard !unclear.isEmpty else { return }
        let excluded = excludedSaveAllItems.union(unclear)
        updateSaveAll(["excluded": .array(excluded.sorted().map(JSONValue.string))])
    }

    /// The item has a plan in the batch: by its own key, or by its source (a plan saved under another key, such as
    /// a finals plan saved as `delivery:` when its group was not known).
    func saveAllPlanned(_ item: SaveAllItem) -> Bool {
        if saveAllPlans[item.id] != nil { return true }
        // A quick step is planned once there is nothing left to show: a music batch with its plan read, conversations.
        if catchupQuick(item) { return catchupQuickReady(item) }
        let source: String
        switch item.action {
        case .card(let path): source = path
        case .stalker(let root): source = root
        case .finals(let group): source = group["folder"].string
        default: return false
        }
        guard !source.isEmpty else { return false }
        return saveAllPlans.values.contains { $0.display["source"].string == source }
    }

    /// The review of «Poner al día» is what the window shows: its rows are on the pads.
    var controllerReviewVisible: Bool {
        guard route == .ingest, let run = flowRun, !run.preparing, !run.ingest, run.stage == .review else { return false }
        return !((workCopyRequest != nil || showClosure) && flowRunHostsPages)
    }

    /// Each row of the review as a pad (decided by the user, 2026-12-04): checked rows and the other pending ones, in a
    /// stable order, colored by kind.
    var controllerPendingPads: [CatchupCycle.PendingPad] {
        // Inicio: its «Poner al día» list as it is, checked by the same selection as its checkboxes.
        if route == .home && flowRun == nil {
            if !controllerPadOrder.isEmpty { controllerPadOrder = [] }
            return saveAllItems.map { item in
                CatchupCycle.PendingPad(id: item.id, color: Self.padColor(item.action),
                                        checked: saveAllSelectable(item), blocked: item.blocked != nil)
            }
        }
        // A step page (FlowRunSteps.swift): its options, then «Saltar este».
        if let pads = controllerStepPads { return pads }
        guard controllerReviewVisible, let run = flowRun else {
            // A review opened again starts in the list's order.
            if !controllerPadOrder.isEmpty { controllerPadOrder = [] }
            return []
        }
        let rows = flowRunItems + flowRunOthers
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let order = controllerPadOrder.filter { byID[$0] != nil } + rows.map(\.id).filter { !controllerPadOrder.contains($0) }
        if order != controllerPadOrder { controllerPadOrder = order }
        let included = Set(run.ids)
        return order.compactMap { byID[$0] }.map { item in
            CatchupCycle.PendingPad(id: item.id, color: Self.padColor(item.action),
                                    checked: included.contains(item.id) && item.blocked == nil, blocked: item.blocked != nil)
        }
    }

    static func padColor(_ action: SaveAllItem.Action) -> MIDIColor {
        switch action {
        case .card: .blue
        case .stalker: .purple
        case .finals: .orange
        case .work: .cyan
        case .closure, .localRelease: .yellow
        case .music, .suite: .pink
        case .missions, .job, .plan: .white
        }
    }

    /// Where a row's pad is, for the badge next to its checkbox: `3·2` (row·column) and its color, only with a
    /// controller there and on the page it shows.
    func controllerPadBadge(_ id: String) -> (label: String, color: MIDIColor, checked: Bool)? {
        guard controllerHasDevice, catchupSurface?.enabled == true else { return nil }
        let pads = controllerPendingPads
        guard let index = pads.firstIndex(where: { $0.id == id }) else { return nil }
        let slots = CatchupCycle.pendingSlots.count
        guard index / slots == controllerPadPage else { return nil }
        let slot = index % slots
        return ("\(3 + slot / 8)·\(1 + slot % 8)", pads[index].color, pads[index].checked)
    }

    /// A pad of Inicio's list or of the review: checks or unchecks its row, and marks it a moment in the list.
    func toggleFromController(_ id: String) {
        guard !busy else { return }
        if route == .home && flowRun == nil {
            guard !saveAllUpdating, let item = saveAllItems.first(where: { $0.id == id }), item.blocked == nil else { return }
            var excluded = excludedSaveAllItems
            if excluded.contains(id) { excluded.remove(id) } else { excluded.insert(id) }
            updateSaveAll(["excluded": .array(excluded.sorted().map(JSONValue.string))])
        } else if id.hasPrefix("option:") {
            guard controllerReviewVisible else { return }
            pressStepOption(id)
        } else {
            guard controllerReviewVisible, let run = flowRun,
                  let item = (flowRunItems + flowRunOthers).first(where: { $0.id == id }), item.blocked == nil else { return }
            includeInFlowRun(item, !run.ids.contains(id))
        }
        controllerHighlight = id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            if self.controllerHighlight == id { self.controllerHighlight = nil }
        }
    }

    /// Red at Inicio: the compact window closes; the full one hides nüün, back to the app that was in front.
    func dismissFromController() {
        guard route == .home, !busy else { return }
        if presentation == .compact, let dismissCompact { dismissCompact() } else { NSApp.hide(nil) }
    }

    /// `catchup.start` at Inicio: nüün comes to the front on «Poner al día», as with its button.
    func openSaveAllFromController() {
        controllerVisited = []
        Logger(subsystem: "app.nu9ve.media", category: "controller").info("abre «Poner al día» desde el controlador")
        controllerReturn = ControllerReturn(route: route, presentation: presentation, wasActive: NSApp.isActive)
        openWindow?()
        NSApp.activate()
        openSaveAll()
    }

    /// Red on the first step: the screen closes and nüün goes back to the view it had, and to the background if it was
    /// there. Without a remembered view (the person opened it), only the screen closes.
    func leaveFromController() {
        controllerVisited = []
        if let back = controllerReturn {
            route = back.route
            if back.presentation != presentation { changeMode?(back.presentation) }
            if !back.wasActive { NSApp.hide(nil) }
        }
        controllerReturn = nil
    }

    /// «Aplicar lote» from the sheet or from green: the reviewed batch, with a `progress_id` so the controller's glow
    /// follows its record. `failure` gets what the sheet shows.
    func applySaveAllBatch(_ request: [String: JSONValue], snapshot: [(key: String, value: ReviewedPlan)],
                           failure: @escaping @MainActor (String) -> Void) {
        guard let client, !busy, !saveAllUpdating else { return }
        let progressID = newProgressID()
        var request = request
        request["progress_id"] = .string(progressID)
        catchupSurface?.started()
        controllerVisited = []
        operation(String(localized: "Aplicando planes revisados"), scope: .space) {
            var success = false
            defer {
                self.runningAction = ""; self.stopAction(.action)
                self.catchupSurface?.finished(success: success)
            }
            do {
                self.watchAction("catchup", progressID)
                let result = try await client.call("save_all_apply", request)
                if !result["draft_warning"].string.isEmpty { failure(result["draft_warning"].string) }
                self.recordSaveAllResult(result, applied: snapshot)
                let rows = result["results"].array
                success = !rows.isEmpty && rows.count == Int(result["total"].double) && rows.allSatisfy { $0["error"] == .null }
            } catch { failure(error.localizedDescription) }
            self.loadSaveAll()
        }
    }

    /// What «Aplicar lote» keeps after a batch: the result, and the applied plans leave the draft.
    func recordSaveAllResult(_ result: JSONValue, applied snapshot: [(key: String, value: ReviewedPlan)]) {
        flowRun?.batchResult = result
        let attempted = Set(result["results"].array.filter { $0["error"] == .null }.map(\.["id"].string))
        for (key, plan) in snapshot where attempted.contains(plan.display["id"].string) {
            saveAllPlans.removeValue(forKey: key)
            ingestDrafts.removeValue(forKey: plan.display["source"].string)
        }
        if let active = self.plan, attempted.contains(active["id"].string) {
            invalidatePlan()
            loadedSourceKey = ""
        }
        finals = nil
        finalsCheckedAt = nil
        if snapshot.contains(where: { $0.value.display["origin"]["kind"].string == "remote_capture" }) { refreshRemoteCaptures() }
    }

    func ingestResultAction(_ action: CatchupCycle.ResultAction) {
        guard route == .ingest, ingestStep == .run, lastResult != nil, !busy else { return }
        if action != .eject { leaveIngestRun() }
        switch action {
        case .eject: ejectSource()
        case .library: open(.files); changeMode?(.full)
        case .activity: open(.activity); changeMode?(.full)
        case .home: route = .home; changeMode?(.full)
        case .newIngest: newIngest()
        }
    }

    private func leaveIngestResult() {
        if presentation == .compact { dismissCompact?() }
        else { route = .home }
    }

    /// Green and red in the ingest (a pending item of «Poner al día», or the compact window): its footer's buttons.
    func ingestControllerStep(_ step: CatchupSurface.Step) {
        if ingestStep == .run, lastResult != nil {
            guard !busy else { return }
            if step == .primary { newIngest() }
            leaveIngestResult()
            return
        }
        switch step {
        case .primary:
            guard ingestStep != .run else { return }
            nextStep()
        case .secondary:
            if busy { cancel(); return }
            switch ingestStep {
            case .destinations where !ingestLocked, .review where !ingestLocked:
                previousStep()
            default:
                // From the first step: back to «Poner al día» if it came from there, else to where nüün was.
                if ingestFromSaveAll && flowRun != nil { flowRun?.preparing = false; route = .ingest }
                else if ingestFromSaveAll { openSaveAll() }
                else if presentation == .compact { dismissCompact?() }
                else if controllerReturn != nil { leaveFromController() }
                else { route = .home }
            }
        }
    }
}

extension AppDelegate {
    /// nüün as a client of the suite's controller. Not in QA snapshots, which never touch the controller.
    func startController() {
        let env = EngineEnvironment.values
        let home = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory(), isDirectory: true)
        let surface = CatchupSurface(agentFolder: SurfaceClient.agentFolder(environment: env, home: home),
                                     controllers: SurfaceMaps.folder(environment: env, home: home))
        surface.onOpen = { [weak self] in
            guard let self, self.controllerScreen == .home, !self.model.homeLinksExpanded else { return }
            self.model.openSaveAllFromController()
        }
        surface.onResult = { [weak self] action in self?.model.ingestResultAction(action) }
        surface.onPending = { [weak self] id in
            guard let self, self.controllerScreen != .lights, !self.model.homeLinksExpanded else { return }
            self.model.toggleFromController(id)
        }
        surface.onLight = { [weak self] target, command in
            Task { @MainActor in
                guard let self, self.homeAcceptsLightPads else { return }
                await self.model.homeLights.applyController(command, target: target)
            }
        }
        surface.onDismiss = { [weak self] in
            guard let self else { return }
            if self.controllerScreen == .lights { self.model.homeLightsExpanded = false }
            // Enlaces expanded covers Inicio as Luces does (2026-12-08): red goes back to Inicio first.
            else if self.controllerScreen == .home && self.model.homeLinksExpanded { self.model.homeLinksExpanded = false }
            else if self.controllerScreen == .home { self.model.dismissFromController() }
        }
        surface.onStep = { [weak self] step in
            guard let self else { return }
            if self.model.route == .ingest, let run = self.model.flowRun, !run.preparing { self.model.flowRunControllerStep(step) }
            else if self.model.route == .ingest { self.model.ingestControllerStep(step) }
        }
        surface.onSource = { [weak self] path in
            guard let self, self.controllerScreen == .panel, self.model.presentation == .compact,
                  [.source, .content].contains(self.model.ingestStep) else { return }
            if path == "stalker" { self.model.selectIngestStalker() }
            else { self.model.selectIngestCard(path) }
        }
        surface.onScrollSources = { [weak self] direction in
            guard let self, self.controllerScreen == .panel, self.model.presentation == .compact else { return }
            self.model.sourceScrollDirection = direction
            self.model.sourceScrollRequest += 1
        }
        surface.onScrollPreviews = { [weak self] direction in
            guard let self, self.controllerScreen == .panel, self.model.presentation == .compact else { return }
            self.model.previewScrollDirection = direction
            self.model.previewScrollRequest += 1
        }
        surface.onResize = { [weak self] in
            guard let self, [.home, .panel].contains(self.controllerScreen), !self.model.busy else { return }
            self.model.toggleWindowMode()
        }
        surface.onChange = { [weak self, weak surface] in
            guard let self else { return }
            let first = surface?.cycle.shownSources.first ?? ""
            if self.model.controllerPageFirstSource != first { self.model.controllerPageFirstSource = first }
            let page = surface?.cycle.pendingPage ?? 0
            if self.model.controllerPadPage != page { self.model.controllerPadPage = page }
            let device = surface?.hasDevice ?? false
            if self.model.controllerHasDevice != device { self.model.controllerHasDevice = device }
            let lightPanel = surface?.lightPanel ?? HomeLightPads.Panel()
            if self.model.homeLightPanel != lightPanel { self.model.homeLightPanel = lightPanel }
        }
        model.catchupSurface = surface
        surface.setColor(Self.controllerColor())
        // Started at login without a window (`--background`): its `hello` says hidden, so it never takes the page.
        surface.setHidden(CommandLine.arguments.contains("--background"))
        surface.start()
        trackController()
        // Surface §5: the page follows nüün when it comes to the front, with a window: activating it from the menu bar
        // with every window closed does not take the page back (§7.1).
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.hasOpenWindow { self.model.catchupSurface?.focus() }
                self.trackController()
            }
        })
        // The window's visibility is not observable: closing, minimizing or hiding nüün turns its buttons and effects off.
        for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didEndSheetNotification,
                     NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // After AppKit has finished closing or showing the window.
                Task { @MainActor in self?.updateSurfaceHidden(); self?.trackController() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.catchupSurface?.setColor(Self.controllerColor()) }
        })
    }

    /// nüün's own windows: the main one, Ajustes and Acerca de. Minimized still counts as open.
    var hasOpenWindow: Bool {
        [window, settingsWindow, aboutWindow].contains { $0.map { $0.isVisible || $0.isMiniaturized } ?? false }
    }

    /// Surface §7.1: closing the last window lets the page go (the suite page comes back on the Launchpad); opening
    /// one takes it back, before `focus()`. nüün stays connected in the menu bar.
    func updateSurfaceHidden() {
        model.catchupSurface?.setHidden(!hasOpenWindow)
    }

    /// Which screen is in front, for the controller.
    private var controllerScreen: CatchupCycle.Screen {
        guard let window, window.isVisible, !window.isMiniaturized, !NSApp.isHidden else { return .other }
        if model.route == .ingest { return .panel }
        guard model.route == .home else { return .other }
        return model.homeLightsExpanded && model.presentation == .full ? .lights : .home
    }

    private var homeAcceptsLightPads: Bool {
        let screen = controllerScreen
        return (screen == .home || screen == .lights) && model.controllerLightsAvailable && window?.attachedSheet == nil
    }

    /// Feeds the cycle whenever what it reads changes (Observation, no timer).
    func trackController() {
        guard let surface = model.catchupSurface else { return }
        withObservationTracking {
            let screen = controllerScreen
            let showsLights = screen == .home || screen == .lights
            // The compact ingest: «Transferir», with the plan waiting and the copy's progress.
            let reviewing = screen == .panel && model.controllerReviewVisible
            let compact = screen == .panel && model.presentation == .compact
            let result = !reviewing && model.ingestStep == .run && model.lastResult != nil
            let copying = model.busy && model.ingestStep == .run && !result
            let sources = compact && !reviewing && [.source, .content].contains(model.ingestStep)
                ? model.controllerIngestSources : []
            surface.update(screen: screen, pending: model.controllerPending, busy: model.busy, compact: compact,
                           // A run's step prepared in Ingreso answers green as Ingreso does (`onStep`), so it lights as Ingreso.
                           advance: screen == .panel && model.flowRun.map({ !$0.preparing }) == true ? model.flowRunControllerAdvance
                               : result ? .ready : model.ingestStep == .run ? .off : model.canAdvanceIngest ? .ready : .blocked,
                           transfer: copying ? (model.actionMonitors[.ingest]?.snapshot.record?.fraction ?? 0) : nil,
                           sources: sources, selectedSource: model.sourceKind == "stalker" ? "stalker" : model.source,
                           canResize: [.home, .panel].contains(screen), scrollEdges: model.sourceScrollEdges,
                           previewsVisible: compact && !reviewing && [.source, .content].contains(model.ingestStep) && !model.visibleUnits.isEmpty,
                           previewEdges: model.previewScrollEdges, resultVisible: result, canEject: model.selectedCard != nil,
                           transferUpward: model.plan?["source_kind"].string == "card",
                           pendingPads: reviewing || screen == .home ? model.controllerPendingPads : [],
                           lightTargets: showsLights ? model.homeLights.controllerTargets : [],
                           lightPresets: showsLights ? model.homeLights.controllerRoomPresets : [],
                           lightLevelsAvailable: showsLights && model.homeLights.controllerRoomLevelsAvailable,
                           lightsAvailable: homeAcceptsLightPads)
            if model.controllerRunning, let fraction = model.actionMonitors[.action]?.snapshot.record?.fraction {
                surface.progress(fraction)
            }
            _ = model.presentation
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackController() }
        }
    }

    /// The theme's accent (nu9ve-theme-v1), bright as on a dark canvas, for the button and the effects.
    static func controllerColor() -> MIDILight.RGB {
        let record = NuunAppearance.load()
        let accent = CreatorPalette(skin: record.catalogSkin ?? .glass, dark: true, base: record.base, era: record.era).roles.accent
        func byte(_ value: Double) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
        return MIDILight.RGB(byte(accent.red), byte(accent.green), byte(accent.blue))
    }
}
