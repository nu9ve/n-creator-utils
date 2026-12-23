#if DEBUG
import AppKit
import Nu9veAction
import Nu9veAgentOffer
import Nu9veTheme
import NuMacShell
import NuunCore
import SwiftUI

/// nüün's side of the screen catalog (nu9ve-screens-v1, `screens.json`): how to reach each screen with the demo data of
/// QADemo.swift. The core's `ScreenRun` walks the plan, sizes, captures and quits; the windows stay behind every other
/// one. docs/development.md, «Catálogo de pantallas».
@MainActor enum QAScreens {
    nonisolated static var isRunning: Bool { ScreenRun.isRequested }

    /// Refuses to run outside the root the command made: preferences, controller maps and the recording signal of the
    /// person would be one missing variable away (`qa.env` in screens.json).
    private static let root: URL = {
        let env = ProcessInfo.processInfo.environment
        let root = env["NUUN_QA_ROOT"] ?? ""
        let inside = ["HOME", "CFFIXED_USER_HOME", "NU9VE_CONTROLLERS_DIR", "NU9VE_RECORDING_DIR"].allSatisfy { env[$0]?.hasPrefix(root + "/") == true }
        guard root.hasPrefix("/"), inside else {
            print("QA screens: not isolated; run it with vendor/nu9ve-core/scripts/nu9ve_screens.py capture")
            exit(2)
        }
        return URL(fileURLWithPath: root, isDirectory: true)
    }()

    /// Before the first window and before anything could ask the engine.
    static func install(_ model: Model) {
        QADemo.root = root
        EngineDouble.answer = QADemo.answers()
        let nobody = BackendConfiguration()
        model.client = BackendClient(configuration: nobody)
        model.reader = PersistentReader(configuration: nobody)
        for (key, value) in ["nuun.dj.work.id": "w", "nuun.dj.archive.id": "a", "projectFilter": "all", "projectLayout": "grid"] { UserDefaults.standard.set(value, forKey: key) }
        model.suiteAgent = SuiteAgentStatus(state: "running", installedVersion: "0.15.1", bundledVersion: "0.15.1", action: "keep", problem: "")
    }

    /// An agent that is there and runs, without a process.
    static var agentOffer: AgentOffer {
        AgentOffer(app: "nuun", runner: AgentRunner { _ in .init(stdout: Data(#"{"state": "running", "action": "keep"}"#.utf8)) },
                   text: AgentOfferText(appName: "nüün", enables: ""), defaults: .standard, ownCheck: { nil })
    }

    static func start(_ delegate: AppDelegate) {
        do {
            try QADemo.writePictures()
            try QADemo.writeControllers(URL(fileURLWithPath: ProcessInfo.processInfo.environment["NU9VE_CONTROLLERS_DIR"]!))
        } catch { print("QA screens: \(error)"); exit(1) }
        // `present` animates its frame and remembers it: here a mode is only what the window draws.
        delegate.model.changeMode = { [model = delegate.model] in model.presentation = $0 }
        ScreenRun.start(stops(delegate)) { look in
            // The run's own preferences: `CFFIXED_USER_HOME` puts them under the root.
            NuunAppearance.update { $0.skin = look.theme; $0.mode = look.dark ? .dark : .light }
            delegate.applySkinChrome(force: true)
            // Time for the theme to settle. Not shown to be needed: runs with and without it lose the real window in a few dark Macintosh shots.
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    // MARK: Screens

    private static func stops(_ delegate: AppDelegate) -> [ScreenRun.Stop] {
        let model = delegate.model
        /// The main window with fresh demo data, then what this screen changes.
        func main(_ id: String, _ mode: WindowMode = .full, settle: Duration = .milliseconds(900),
                  play: (@MainActor () async throws -> Void)? = nil, _ change: @escaping @MainActor () async -> Void) -> ScreenRun.Stop {
            ScreenRun.Stop(id, settle: settle, show: {
                await clear(model)
                QADemo.show(model)
                await change()
                // At once, last: a run in progress asks for a mode of its own.
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { model.presentation = mode }
                let shown = window(delegate, mode)
                // The first screen of a run would otherwise show a focus ring that the others do not have.
                try? await Task.sleep(for: .milliseconds(150))
                shown.makeFirstResponder(nil)
                return shown
            }, play: play)
        }
        func library(_ section: LibrarySection, _ id: String) -> ScreenRun.Stop {
            main(id) { model.route = .library; model.librarySection = section }
        }
        func settings(_ section: String) -> ScreenRun.Stop {
            ScreenRun.Stop("settings." + section, settle: .milliseconds(700), show: {
                await clear(model)
                QADemo.show(model)
                delegate.openSettings(section)
                return delegate.settingsWindow
            })
        }
        return [
            main("home") { model.route = .home },
            main("home.empty") { empty(model); model.route = .home },
            main("ingest") { model.route = .ingest; model.ingestStep = .content },
            main("ingest.plan") { model.route = .ingest; showPlan(model) },
            main("ingest.progress", play: { try await copy(model, from: 0.34, to: 0.5) }) {
                model.route = .ingest; model.ingestStep = .run; model.activeScope = .ingest; model.activeJobID = "job-32"
                model.message = String(localized: "Copiando y verificando")
                await progress(model, 0.34)
            },
            main("ingest.result") {
                model.route = .ingest; model.ingestStep = .run
                model.lastResult = QADemo.json(#"{"id": "job-32", "state": "camera_action_required", "cleanup_profile": "sony_clips_then_format", "source_kind": "card"}"#)
            },
            main("ingest.error") {
                model.route = .ingest; model.ingestStep = .run; model.activeJobID = "job-32"
                model.jobs.insert(QADemo.json(#"{"id": "job-32", "state": "interrupted", "updated_at": "2026-12-20T20:58:00Z", "cleanup_profile": "files", "source_kind": "card"}"#), at: 0)
                model.volumes[0] = .object(model.volumes[0].object.merging(["online": .bool(false), "free": .null]) { $1 })
                model.error = "Se desconectó RESPALDO. Lo verificado se conserva; conéctalo y reanuda."
            },
            main("ingest.compact", .compact) { model.route = .ingest; model.ingestStep = .source },
            main("flows") { model.route = .flows; model.flowSelection = "camera" },
            main("catchup") { startRun(model) },
            main("catchup.progress", .processing) { startRun(model); await applyRun(model) },
            library(.projects, "library.projects"),
            library(.files, "library.files"),
            library(.items, "library.tray"),
            main("library.disks") { model.route = .library; model.librarySection = .disks; QADemo.showDisks(model) },
            library(.controllers, "library.controllers"),
            library(.activity, "library.activity"),
            main("library.empty") { empty(model); model.route = .library; model.librarySection = .projects },
            main("projects.closure", settle: .milliseconds(1200)) {
                model.route = .library; model.librarySection = .projects
                model.closureProject = QADemo.projects[5]
                model.closureCandidates = QADemo.closureCandidates
                model.closureSettings = .object(["required": .array([.string("horizontal"), .string("vertical"), .string("thumbnail")]), "no_more": .bool(true),
                                                 "finals": .array(QADemo.closureCandidates)])
                model.showClosure = true
            },
            main("disks.accumulated", settle: .milliseconds(1200)) {
                model.route = .library; model.librarySection = .disks; QADemo.showDisks(model)
                model.accumulations = QADemo.accumulations
                model.showAccumulations = true
            },
            settings("profiles"), settings("disks"), settings("suite"), settings("appearance"),
            ScreenRun.Stop("about", settle: .milliseconds(700), show: { delegate.showAbout(); return delegate.aboutWindow }),
        ]
    }

    /// A new window in `mode`, as when nüün opens in it: a reused root keeps what the last screen unfolded and does not
    /// always take the new mode. The run sets the size itself.
    private static func window(_ delegate: AppDelegate, _ mode: WindowMode) -> NSWindow {
        delegate.window?.orderOut(nil)
        delegate.window?.contentView = nil
        let window = delegate.makeWindow(mode)
        delegate.window = window
        delegate.applySkinChrome(force: true)
        window.level = .normal; window.orderBack(nil)  // `prepare` turns any level into its own
        window.minSize = NSSize(width: mode.minWidth, height: mode.minHeight)
        return window
    }

    // MARK: States

    /// A sheet of the last screen leaves before the next one is drawn.
    private static func clear(_ model: Model) async {
        guard model.showClosure || model.showAccumulations else { return }
        model.showClosure = false; model.showAccumulations = false
        try? await Task.sleep(for: .milliseconds(700))
    }

    private static func empty(_ model: Model) {
        model.volumes = []; model.archive = ""; model.work = ""; model.sourceCards = []; model.cardSuggestions = []; model.projectIndex = []
        model.pendingCaptures = []; model.captureRoots = []; model.remoteCaptureDevices = []; model.assets = []; model.jobs = []; model.finals = nil; model.downloadBatches = []
        model.suiteSuggestions = []; model.musicPlans = [:]; model.codeInventory = .null; model.source = ""; model.units = []; model.project = ""
        model.homeLights.show(nil, view: nil)
    }

    private static func showPlan(_ model: Model) {
        model.ingestStep = .review
        let plan = QADemo.plan(model.units)
        guard let data = try? JSONEncoder().encode(plan), let reviewed = try? ReviewedPlan(document: String(decoding: data, as: UTF8.self)) else { return }
        model.reviewedPlan = reviewed; model.plan = reviewed.display
    }

    private static func startRun(_ model: Model) {
        model.route = .ingest
        model.startCatchupRun()
        // Every step counts as already prepared: the demo engine plans nothing.
        let steps = Set(model.flowRunItems.map(\.id))
        model.flowRun?.autoPrepared = steps
    }

    private static func applyRun(_ model: Model) async {
        guard let step = model.flowRunItems.first(where: { $0.id == "music:set-de-diciembre" }) else { return }
        model.flowRun?.stage = .applying
        model.beginFlowRunStep(step)
        model.flowRun?.position = 2; model.flowRun?.count = 3
        await model.showQAAction(.action, action: "copy", stage: "copying", [
            "overall_done": .integer(74_000_000), "overall_total": .integer(118_000_000), "files_done": .integer(7), "files_total": .integer(12),
            "current": QADemo.json(#"{"name": "08.mp3", "from": "Descargas", "to": "EDICION", "action": "copy"}"#)])
    }

    // MARK: A copy that moves

    private static func record(_ fraction: Double) -> [String: JSONValue] {
        // The same card and the same bytes as the plan's screen.
        let sizes = QADemo.units().map { $0.bytes + QADemo.stillBytes }, total = sizes.reduce(0, +), done = total * fraction
        var clip = 0, inClip = done
        while clip < sizes.count - 1, inClip >= sizes[clip] { inClip -= sizes[clip]; clip += 1 }
        return ["overall_done": .integer(Int64(done)), "overall_total": .integer(Int64(total)), "files_done": .integer(Int64(clip * 2)), "files_total": .integer(24),
                "current": .object(["name": .string(String(format: "C%04d.MP4", 101 + clip)), "from": .string("CAM-A"), "to": .string("EDICION + RESPALDO"), "action": .string("copy"),
                                    "file_done": .integer(Int64(inClip)), "file_total": .integer(Int64(sizes[clip]))]),
                "log": .array((max(0, clip - 3)..<max(1, clip)).map { Model.qaLogLine("copied", String(format: "C%04d.MP4", 101 + $0), "EDICION + RESPALDO") })]
    }
    private static func progress(_ model: Model, _ fraction: Double) async {
        await model.showQAAction(.ingest, action: "ingest", stage: "copying", record(fraction))
    }
    private static func copy(_ model: Model, from start: Double, to end: Double) async throws {
        for step in 1...20 {
            await progress(model, start + (end - start) * Double(step) / 20)
            try await Task.sleep(for: .milliseconds(240))
        }
    }
}
#endif
