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

/// A green or red press for the screen in front. The sheet and the ingest footer read it and press their own button.
struct ControllerCommand: Equatable {
    let step: CatchupSurface.Step
    let id = UUID()
}

/// Where nüün was when the controller opened a screen, to go back there with red.
struct ControllerReturn {
    let route: Route
    let presentation: WindowMode
    let wasActive: Bool
}

extension Model {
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
        showSaveAll = false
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
        saveAllResult = result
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
        surface.onOpen = { [weak self] in self?.model.openSaveAllFromController() }
        surface.onResult = { [weak self] action in self?.model.ingestResultAction(action) }
        surface.onStep = { [weak self] step in
            guard let self else { return }
            if self.model.showSaveAll { self.model.controllerCommand = ControllerCommand(step: step) }
            else if self.model.route == .ingest, let run = self.model.flowRun, !run.preparing { self.model.flowRunControllerStep(step) }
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
        }
        model.catchupSurface = surface
        surface.setColor(Self.controllerColor())
        surface.start()
        trackController()
        // Surface §5: the page follows nüün when it comes to the front.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.catchupSurface?.focus(); self?.trackController() }
        })
        // The window's visibility is not observable: closing, minimizing or hiding nüün turns its buttons and effects off.
        for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                     NSWindow.didBecomeKeyNotification, NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // After AppKit has finished closing or showing the window.
                Task { @MainActor in self?.trackController() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.catchupSurface?.setColor(Self.controllerColor()) }
        })
    }

    /// Which screen is in front, for the controller.
    private var controllerScreen: CatchupCycle.Screen {
        guard let window, window.isVisible, !window.isMiniaturized, !NSApp.isHidden else { return .other }
        if model.showSaveAll { return .sheet }
        if model.route == .ingest { return .panel }
        return model.route == .home ? .home : .other
    }

    /// Feeds the cycle whenever what it reads changes (Observation, no timer).
    func trackController() {
        guard let surface = model.catchupSurface else { return }
        withObservationTracking {
            let screen = controllerScreen
            // The compact ingest: «Transferir», with the plan waiting and the copy's progress.
            let compact = screen == .panel && model.presentation == .compact
            let result = model.ingestStep == .run && model.lastResult != nil
            let copying = model.busy && model.ingestStep == .run && !result
            let sources = compact && [.source, .content].contains(model.ingestStep)
                ? model.controllerIngestSources : []
            surface.update(screen: screen, pending: model.controllerPending, busy: model.busy, compact: compact,
                           advance: result ? .ready : model.ingestStep == .run ? .off : model.canAdvanceIngest ? .ready : .blocked,
                           transfer: copying ? (model.actionMonitors[.ingest]?.snapshot.record?.fraction ?? 0) : nil,
                           sources: sources, selectedSource: model.sourceKind == "stalker" ? "stalker" : model.source,
                           canResize: [.home, .panel].contains(screen), scrollEdges: model.sourceScrollEdges,
                           previewsVisible: compact && [.source, .content].contains(model.ingestStep) && !model.visibleUnits.isEmpty,
                           previewEdges: model.previewScrollEdges, resultVisible: result, canEject: model.selectedCard != nil,
                           transferUpward: model.plan?["source_kind"].string == "card")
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
        let defaults = UserDefaults.standard
        let hue = defaults.object(forKey: "accentHue") as? Double ?? CreatorPalette.defaultHue
        let saturation = defaults.object(forKey: "accentSaturation") as? Double ?? CreatorPalette.defaultSaturation
        let brightness = defaults.object(forKey: "accentBrightness") as? Double ?? 1
        let skin = ThemeSkin(rawValue: defaults.string(forKey: "skin") ?? "") ?? .glass
        let era = ThemeEra(rawValue: defaults.string(forKey: "era") ?? "") ?? .tinted
        let accent = CreatorPalette(skin: skin, dark: true, hue: hue, saturation: saturation, brightness: brightness, era: era).roles.accent
        func byte(_ value: Double) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
        return MIDILight.RGB(byte(accent.red), byte(accent.green), byte(accent.blue))
    }
}
