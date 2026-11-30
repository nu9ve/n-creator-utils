import AppKit
import Foundation
import Nu9veMIDI
import Nu9veSurface
import Nu9veTheme
import NuunCore

// «Poner al día» from the Launchpad (core docs/surface-effects-next.md §5, E2). `CatchupSurface` (NuunCore) holds the
// cycle and the surface client; this file says what nüün's state means for it and what the second press runs.

extension Model {
    /// Files «Poner al día» would copy now: the units of the reviewed plans in the batch, plus one per pending item
    /// that has no plan yet (a card, a Stalker library), whose files are not known until it is planned.
    var controllerPending: Int {
        let included = saveAllPlans.filter { !excludedSaveAllItems.contains($0.key) }
        let files = included.values.reduce(0) { total, plan in
            let units = plan.display["units"].array.filter { !$0["support"].bool }.count
            return total + max(1, units)
        }
        let unplanned = saveAllItems.filter { saveAllPlans[$0.id] == nil && !excludedSaveAllItems.contains($0.id) }.count
        return files + unplanned
    }

    /// The controller's catch-up is running: its progress is `actionMonitors[.action]`.
    var controllerRunning: Bool { runningAction == "catchup" }

    /// The second press of `catchup.start` (surface §3: no dialog). It applies only the batch the person already
    /// reviewed in «Poner al día», checked again by the engine (`save_all_review`, its digest and the space) exactly
    /// as «Aplicar lote» does. With no reviewed plan it starts nothing: nüün comes to the front on «Poner al día».
    func catchupFromController() -> Bool {
        guard !busy, !saveAllUpdating, let client else { return false }
        let plans = saveAllPlans.filter { !excludedSaveAllItems.contains($0.key) }.sorted { $0.key < $1.key }
        guard !plans.isEmpty else {
            openWindow?()
            NSApp.activate()
            openSaveAll()
            return false
        }
        let payload: [String: JSONValue] = ["plans": .array(plans.map { .string($0.value.document) })]
        let progressID = newProgressID()
        operation(String(localized: "Poniendo al día desde el controlador"), scope: .space) {
            var success = false
            defer {
                self.runningAction = ""; self.stopAction(.action)
                self.catchupSurface?.finished(success: success)
            }
            let review = try await self.oneShot("save_all_review", payload)
            guard review["volumes"].array.allSatisfy({ $0["fits"].bool }) else {
                throw BackendFailure(code: "insufficient_space", message: String(localized: "El lote no cabe en los destinos actuales."))
            }
            self.watchAction("catchup", progressID)
            let result = try await client.call("save_all_apply", payload.merging(["digest": review["digest"], "progress_id": .string(progressID)]) { _, new in new })
            self.recordSaveAllResult(result, applied: plans)
            let rows = result["results"].array
            success = !rows.isEmpty && rows.count == Int(result["total"].double) && rows.allSatisfy { $0["error"] == .null }
            self.loadSaveAll()
        }
        return true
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
}

extension AppDelegate {
    /// nüün as a client of the suite's controller. Not in QA snapshots, which never touch the controller.
    func startController() {
        let env = EngineEnvironment.values
        let home = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory(), isDirectory: true)
        let surface = CatchupSurface(agentFolder: SurfaceClient.agentFolder(environment: env, home: home),
                                     controllers: SurfaceMaps.folder(environment: env, home: home))
        surface.onConfirm = { [weak self] in self?.model.catchupFromController() ?? false }
        model.catchupSurface = surface
        surface.setColor(Self.controllerColor())
        surface.start()
        trackController()
        // Surface §5: the page follows nüün when it comes to the front.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.catchupSurface?.focus() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.catchupSurface?.setColor(Self.controllerColor()) }
        })
    }

    /// Feeds the cycle whenever what it reads changes (Observation, no timer).
    func trackController() {
        guard let surface = model.catchupSurface else { return }
        withObservationTracking {
            surface.update(onHome: model.route == .home, pending: model.controllerPending, busy: model.busy)
            if model.controllerRunning, let fraction = model.actionMonitors[.action]?.snapshot.record?.fraction {
                surface.progress(fraction)
            }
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
