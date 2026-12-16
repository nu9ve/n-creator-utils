#if DEBUG
import AppKit
import SwiftUI
import NuMacShell
import Nu9veLights
import NuunCore
import Nu9veSurface
import Nu9veTheme

/// Debug-only visual QA without screen-recording permission: `--qa-snapshots DIR` renders each
/// route/step with fixture data to PNG; `--qa-fullscreen` logs whether the toolbar stays visible.
@MainActor enum QASnapshots {
    static func run(_ delegate: AppDelegate) -> Bool {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--qa-mission-import"), index + 1 < arguments.count {
            Task { await missionImport(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-ingest-choices"), index + 1 < arguments.count {
            Task { await ingestChoices(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if arguments.contains("--qa-window-levels") {
            Task { await windowLevels(delegate) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-simple"), index + 1 < arguments.count {
            Task { await simpleIngest(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-closeout"), index + 1 < arguments.count {
            Task { await projectCloseout(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-snapshots"), index + 1 < arguments.count {
            Task { await snapshots(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-ingest"), index + 1 < arguments.count {
            Task { await ingest(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-disks"), index + 1 < arguments.count {
            Task { await disks(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-skins"), index + 1 < arguments.count {
            Task { await skins(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if arguments.contains("--qa-titlebar") {
            Task { await titleBar(delegate) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-finals"), index + 1 < arguments.count {
            Task { await finalsRoute(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if let index = arguments.firstIndex(of: "--qa-projects"), index + 1 < arguments.count {
            Task { await projects(delegate, URL(fileURLWithPath: arguments[index + 1])) }
            return true
        }
        if arguments.contains("--qa-fullscreen") {
            Task { await fullscreen(delegate) }
            return true
        }
        return false
    }

    /// Exercise actual AppKit windows, including losing key status and reopening after close.
    static func windowLevels(_ delegate: AppDelegate) async {
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        var passed = true
        for mode: WindowMode in [.compact, .selection, .full, .compact] {
            delegate.present(mode)
            other.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(150))
            let window = delegate.window!
            let expected: NSWindow.Level = mode == .compact ? .floating : .normal
            let valid = window.level == expected && window.isVisible && !window.hidesOnDeactivate
            passed = passed && valid
            print("QA window mode=\(mode) level=\(window.level.rawValue) expected=\(expected.rawValue) visible=\(window.isVisible) OK=\(valid)")
        }
        delegate.window?.performClose(nil)
        passed = passed && delegate.window?.isVisible == false && delegate.window?.level == .normal
        delegate.showImporter()
        passed = passed && delegate.window?.isVisible == true && delegate.window?.level == .floating
        print("QA window close/reopen OK=\(passed)")
        other.close()
        print("QA window levels \(passed ? "OK" : "FAILED")")
        NSApp.terminate(nil)
    }

    static func ingestChoices(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var passed = model.copyChoice == "all"
        model.copyChoice = "none"
        model.newIngest()
        passed = passed && model.copyChoice == "all"
        model.copyChoice = "none"
        model.prepareSource(folder.appendingPathComponent("fixture-card").path, kind: "card")
        passed = passed && model.copyChoice == "all"
        fixture(model, media: folder)
        model.sessionProjects = ["proyecto-de-esta-sesion"]
        // The engine's picks put this window's names right after the pinned ones.
        let picks = await model.projectPicks(query: "", prefer: model.contextProjectNames, limit: 10)
        passed = passed && picks.projects.contains { $0["project"].string == "proyecto-de-esta-sesion" }
        model.project = "buscando baches con el dron"
        if let name = try? await model.reader?.call("project_preview", ["name": .string(model.project)]) {
            passed = passed && name["name"].string == "buscando-baches-con-el-dron"
        } else { passed = false }
        delegate.present(.compact)
        model.route = .ingest; model.ingestStep = .content
        await render(IngestFlow(model: model), size: NSSize(width: 440, height: 660), to: folder.appendingPathComponent("input.png"), visible: true)
        // Deliberately no plan: the destinations must remain visible before preparing one.
        model.copyChoice = "all"; model.ingestStep = .review; model.plan = nil
        model.activeScope = .settings  // suppress automatic plan preparation in this presentation-only fixture
        await render(IngestFlow(model: model), size: NSSize(width: 440, height: 660), to: folder.appendingPathComponent("flow.png"), visible: true)
        model.activeScope = nil
        let handycam = folder.appendingPathComponent("fixture-handycam")
        model.sourceCards = [.object(["path": .string(handycam.path), "name": .string("NO NAME"),
            "hint": .object(["family": .string("sony"), "recommendation": .string("sony_format_in_camera"),
                             "device": .object(["model": .string("DCR-SR42")])])])]
        model.useCard(handycam.path)
        model.units = [DraftUnit(id: "M2U01204", paths: ["M2U01204.MPG"], category: "video",
                                 detectedCamera: "Sony Handycam DCR-SR42", convertsHandycamMovie: true)]
        model.loadedSourceKey = model.sourceKey
        passed = passed && model.isHandycamHDD && model.noWork && !model.cleanup && !model.canPrepareFlow
        passed = passed && model.units.first?.previewPath == "M2U01204.MPG" && model.units.first?.isSupport == false
        delegate.present(.full)
        model.volumes = [.object(["id": .string("a"), "name": .string("QA-MEDIA"), "role": .string("archive"), "online": .bool(true), "free": .number(1.8e12)])]
        model.archive = "a"
        model.ingestStep = .content
        await render(IngestFlow(model: model), size: NSSize(width: 900, height: 640), to: folder.appendingPathComponent("handycam-input.png"))
        model.ingestFromSaveAll = true
        model.ingestStep = .destinations
        await render(IngestFlow(model: model), size: NSSize(width: 900, height: 640), to: folder.appendingPathComponent("handycam-flow.png"))
        model.project = "prueba-handycam"
        model.archive = "a"
        passed = passed && model.canPrepareFlow
        model.ingestStep = .content
        model.project = ""
        let oldInputRequest = model.ingestInputRequest
        model.nextStep()
        passed = passed && model.ingestStep == .content && !model.canAdvanceIngest
            && model.ingestInputRequest == oldInputRequest + 1
        model.project = "prueba-handycam"
        model.nextStep()
        passed = passed && model.ingestStep == .destinations
        // Drone stills that wait for the flight app's export: first with an empty inbox, then once one lands.
        model.ingestFromSaveAll = false
        model.units = (1...2).map { DraftUnit(id: "DJI_000\($0)", paths: ["DCIM/100MEDIA/DJI_000\($0).JPG"], category: "image",
                                              detectedCamera: "DJI Mavic Air 2", deviceCategory: "dji-drone",
                                              missionState: "pending_export", missionLikely: true) }
        model.cleanup = true
        model.copyChoice = "none"
        passed = passed && model.waitsForMissionExport && !model.canPrepareFlow
        model.cleanup = false
        passed = passed && model.canPrepareFlow
        model.cleanup = true
        model.missionInbox = .object(["archive": .string("a"), "files": .array([])])
        model.ingestStep = .content
        await render(IngestFlow(model: model), size: NSSize(width: 900, height: 640), to: folder.appendingPathComponent("drone-waiting-export.png"))
        model.missionInbox = .object(["archive": .string("a"), "files": .array([.object(["state": .string("new"), "name": .string("JSON-qa.json")])])])
        passed = passed && model.pendingMissionExports.count == 1
        await render(IngestFlow(model: model), size: NSSize(width: 900, height: 640), to: folder.appendingPathComponent("drone-export-found.png"))
        print("QA ingest choices \(passed ? "OK" : "FAILED")")
        NSApp.terminate(nil)
    }

    static func fixture(_ model: Model, media: URL) {
        model.captureTask?.cancel()  // a slow first read must not replace the fixture
        model.capturesFrozenForQA = true  // nor a watcher that fires later with the real library
        model.volumes = [
            .object(["id": .string("a"), "name": .string("MEDIA9"), "role": .string("archive"), "online": .bool(true), "free": .number(1.8e12), "root": .string("/Volumes/MEDIA9"), "prefix": .string("001_raw")]),
            .object(["id": .string("w"), "name": .string("EDICION"), "role": .string("work"), "online": .bool(true), "free": .number(4.2e11), "root": .string("/Volumes/EDICION"), "prefix": .string("001_proyectos")]),
            .object(["id": .string("s"), "name": .string("SONIDO"), "role": .string("work"), "online": .bool(false), "free": .null, "root": .string("/Volumes/SONIDO"), "prefix": .string("001_proyectos")])]
        model.archive = "a"; model.work = "w"
        model.sourceCards = [
            .object(["path": .string(media.path), "name": .string("A7IV_64"), "hint": .object(["family": .string("sony"), "recommendation": .string("sony_format_in_camera"), "used_bytes": .number(38e9), "capacity_bytes": .number(64e9), "last_project": .string("mercado-norte")])]),
            .object(["path": .string("/Volumes/DJI"), "name": .string("MINI4"), "hint": .object(["family": .string("dji"), "recommendation": .string("dji_choose_category"), "used_bytes": .number(12e9), "capacity_bytes": .number(128e9)])])]
        model.cardSuggestions = model.sourceCards.map { $0["path"].string }
        model.captureRoots = ["/Users/demo/Stalker"]
        let stages = ["draft", "in_progress", "in_progress", "backed_up", "backed_up", "finished", "backed_up"]
        model.projectIndex = ["mercado-norte", "taller-luz", "entrevista-ana", "clip-intro", "viaje-sonora", "podcast-07", "demo"].enumerated().map { index, title in
            .object(["key": .string(index == 0 ? "draft:" + title : "p\(index)"), "project_id": .string(index == 0 ? "" : "p\(index)"), "project": .string(title), "profile": .string(index == 0 ? "" : "canal-a"),
                     "stage": .string(stages[index]), "state": .string(index == 5 ? "finished" : "active"), "assets": .integer(index == 0 ? 0 : Int64(index * 7)), "pending_sessions": .integer(index < 2 ? 3 : 0),
                     "work_pending": .integer(index == 2 ? 4 : 0), "work_ready": .integer(index > 0 ? 6 : 0), "work_skipped": .integer(index > 2 ? 12 : 0), "jobs": .integer(Int64(index)), "open_jobs": .integer(0),
                     "kinds": .object(index == 0 ? [:] : ["stalker_session": .integer(2), "camera_bundle": .integer(Int64(index * 2)), "file": .integer(Int64(index * 5))]), "cameras": .array([.string("ILCE-6400")]), "places": .array([.string("mx/oaxaca")]),
                     "aliases": .array(index == 3 ? [.string("clip-viejo")] : []), "preview": .object([:]), "updated_at": .string("2026-10-2\(9 - index)T18:00:00.000000Z"),
                     // A closed project with verticals still waiting on the editing disk (closure.delivery_summary).
                     "released": .bool(index == 5),
                     "related": .array(index == 5 ? [.object(["id": .string("p6"), "title": .string("demo")])] : []),
                     "link_suggestions": .array(index == 4 ? [.string("p5")] : []),
                     "deliveries": index == 5 ? .object(["awaiting": .integer(6), "published": .integer(1), "missing": .integer(0), "offline": .bool(false),
                         "awaiting_names": .array((1...6).map { .string("podcast-07_vertical_\($0).mov") })]) : .object([:])]) }
        model.pendingCaptures = (0..<8).map { index in
            .object(["path": .string("/Users/demo/Stalker/Stalker_2026-11-01_1\(index)-20-08.stalker"), "root": .string("/Users/demo/Stalker"), "session_id": .string("00000000-0000-4000-8000-00000000000\(index)"), "status": .string("completed"), "archived": .bool(false),
                     "created_at_local": .string("2026-11-01T1\(index):20-07:00"), "duration_seconds": .number(125), "track_count": .integer(3), "preview_path": .string("screen.mov"),
                     "tag": index == 0 ? .object(["name": .string("mercado-norte"), "country": .string("mx")]) : .object([:]), "project_hint": .object([:])]) }
        model.lastTagged = "mercado-norte"
        // Inicio with a real day's load (2026-12-01): a music batch in Downloads and the suite's suggestions.
        model.downloadBatches = [.object(["name": .string("vergalia"), "tracks": .integer(45)])]
        model.downloadBatchHistory = [.object(["id": .string("b1"), "batch": .string("set-octubre"), "state": .string("completed"), "archived": .bool(false), "tracks": .number(12)])]
        model.suiteSuggestions = [
            .object(["key": .string("conv"), "flow": .string("conversations_backup"), "archive": .object(["name": .string("MEDIA9")])]),
            .object(["key": .string("wc"), "flow": .string("work_copy_changed"), "source": .object(["label": .string("EDICION"), "volume_id": .string("w")]), "destination": .object(["label": .string("SUBSSD"), "volume_id": .string("x")])])]
        model.finals = .object(["archive": .string("MEDIA9"), "groups": .array([.object(["work": .string("EDICION"), "profile": .string("canal-a"), "folder": .string("/Volumes/EDICION/002_finales/canal-a"), "destination": .string("MEDIA9/002_finales/canal-a"), "published_folder": .string("03_subidos"), "subfolders": .array([.string("02_shorts"), .string("02_thumbnails"), .string("03_subidos")]), "total": .integer(74), "published_total": .integer(3), "pending": .integer(3), "pending_bytes": .number(2.4e9), "waiting": .integer(42), "waiting_bytes": .number(1.09e10), "in_archive": .integer(29), "in_archive_bytes": .number(8e9), "files": .array([.object(["path": .string("/Volumes/EDICION/002_finales/canal-a/02_shorts/corto_1.mov"), "name": .string("02_shorts/corto_1.mov"), "bytes": .number(8e8)])])])])])
        model.finalsCheckedAt = Date()
        model.profiles = [.object(["id": .string("canal-a"), "name": .string("estudio-a"), "clipper_profile": .string("estudio-a"), "raw_dir": .string("canal-a_raw")]), .object(["id": .string("blog"), "name": .string("blog"), "raw_dir": .string("blog_raw")])]
        model.assets = (0..<14).map { index in .object(["id": .string("asset\(index)"), "project": .string(["mercado-norte", "taller-luz", "entrevista-ana"][index % 3]), "profile": .string("canal-a"), "kind": .string(index % 4 == 0 ? "camera_bundle" : "file"), "camera": .string(index % 2 == 0 ? "ILCE-6400" : "dji-drone"), "country": .string("mx"), "city": .string("oaxaca"), "paths": .array([.string("a"), .string("b")]), "work_delivery_status": .string(["pending", "ready", "skipped"][index % 3])]) }
        model.jobs = [
            .object(["id": .string("job-1"), "state": .string("copying"), "updated_at": .string("2026-10-29T10:12:00"), "cleanup_profile": .string("files")]),
            .object(["id": .string("job-2"), "state": .string("camera_action_required"), "updated_at": .string("2026-10-28T18:40:00.123456Z"), "cleanup_profile": .string("sony_clips_then_format"), "source_kind": .string("card")]),
            .object(["id": .string("job-3"), "state": .string("completed"), "updated_at": .string("2026-10-27T09:02:00"), "cleanup_profile": .string("files")])]
        let files = (try? FileManager.default.contentsOfDirectory(atPath: media.path))?.sorted() ?? []
        model.source = media.path
        model.units = files.enumerated().map { index, name in
            var unit = DraftUnit(id: name, paths: [name])
            unit.category = name.lowercased().hasSuffix(".mov") || name.lowercased().hasSuffix(".mp4") ? "video" : "image"
            unit.detectedCamera = index == 1 ? "dji" : "ILCE-6400"
            unit.bytes = Double(120_000_000 + index * 9_000_000)
            unit.copyForEditing = index % 2 == 0
            if index == 2 { unit.project = "taller-luz" }
            return unit
        }
        model.loadedSourceKey = model.sourceKey
        model.gridSelection = Set(files.prefix(2))
        model.project = "mercado-norte"
    }

    /// Invented folders and sizes, for the look only: the real reading goes through the engine.
    static func diskFixture(_ model: Model) {
        model.storageFixture = true
        func folder(_ name: String, _ gb: Double, _ safety: [String: Double], kind: String = "", opaque: Bool = false) -> JSONValue {
            .object(["path": .string(name), "name": .string(name), "files": .integer(Int64(gb * 40)), "allocated": .number(gb * 1e9), "bytes": .number(gb * 1e9), "kind": .string(kind), "opaque": .bool(opaque),
                     "kinds": .object(["video": .number(gb * 0.8e9), "audio": .number(gb * 0.2e9)]), "safety": .object(safety.mapValues { .number($0 * 1e9) })])
        }
        model.storageTargets = [
            .object(["id": .string("w"), "name": .string("EDICION"), "role": .string("work"), "root": .string("/Volumes/EDICION"), "online": .bool(true), "indexed": .bool(true), "observed": .bool(false), "indexed_at": .string("2026-10-30T10:00:00.000000Z"), "files": .integer(80061), "allocated": .number(445e9), "fs_total": .number(465e9), "fs_free": .number(20e9), "uncounted": .number(2e9), "unreadable": .integer(2), "samples": .array([.string(".Spotlight-V100")]),
                     "safety": .object(["only_here": .number(130e9), "probable": .number(60e9), "unknown": .number(150e9), "verified": .number(85e9), "derived": .number(20e9)]),
                     "kinds": .object(["video": .number(310e9), "image": .number(40e9), "audio": .number(35e9), "editable": .number(40e9), "other": .number(20e9)])]),
            .object(["id": .string("a"), "name": .string("MEDIA9"), "role": .string("archive"), "root": .string("/Volumes/MEDIA9"), "online": .bool(false), "indexed": .bool(true), "observed": .bool(false), "fs_total": .number(5e12), "fs_free": .number(2.7e12)]),
            .object(["id": .string("new"), "name": .string("Música"), "role": .string("observed"), "root": .string("/Users/demo/Music"), "online": .bool(true), "indexed": .bool(false), "observed": .bool(true), "fs_total": .number(1e12), "fs_free": .number(12e9)])]
        model.storageTargetID = "w"; model.storagePath = ""; model.storageSelection = "acomodar"
        model.storageTree = .object(["name": .string("EDICION"), "allocated": .number(445e9), "rest": .number(4e9), "safety": model.storageTargets[0]["safety"], "files": .array([
            .object(["path": .string("entrevista.mov"), "name": .string("entrevista.mov"), "allocated": .number(12e9), "kind": .string("video"), "state": .string("verified"), "copy": .object(["volume": .string("MEDIA9"), "path": .string("001_raw/videos/entrevista.mov"), "origin": .string("computed")])])]),
            "folders": .array([folder("proyectos", 230, ["only_here": 80, "verified": 85, "probable": 45, "derived": 20]), folder("acomodar", 140, ["unknown": 140]),
                               folder("finales", 43, ["only_here": 28, "probable": 15]), folder("recuerdos", 14, ["only_here": 14]), folder("edicion.fcpbundle", 2, ["only_here": 2], kind: "editable", opaque: true)])])
    }

    static func render<V: View>(_ view: V, size: NSSize, to url: URL, visible: Bool = false) async {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view.modifier(CreatorAppearance()).frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        if visible { window.orderFront(nil) }
        defer { window.orderOut(nil) }
        for _ in 0..<12 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(150)) }
        // The PNG is the core's (ShellSnapshot, 2026-12-08); the settling above stays nüün's: its views load async.
        try? ShellSnapshot.capture(window, to: url)
    }

    /// Real engine behind a fixture-only RPC: no personal disks, catalog or editor is a test input.
    static func simpleIngest(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        func wait(_ label: String, _ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<300 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
            print("QA simple FAILED \(label) error=\(model.error)"); return false
        }
        do {
            let card = folder.appendingPathComponent("card")
            for (name, bytes) in [("PRIVATE/M4ROOT/CLIP/C0001.MP4", Data(repeating: 7, count: 4 * 1024 * 1024)), ("AVF_INFO/AVIN0001.BNP", Data(repeating: 1, count: 8192))] {
                let path = card.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: path)
            }
            try? await Task.sleep(for: .seconds(1))
            await model.refresh()
            model.route = .ingest; model.presentation = .full
            model.prepareSource(card.path, kind: "card"); model.copyChoice = "all"; model.cleanup = true; model.project = ""
            model.goToStep(.content)
            guard await wait("inspect", { model.contentLoaded && !model.discoveryLoading }) else { NSApp.terminate(nil); return }
            model.gridSelection = Set(model.units.filter { !$0.isSupport }.map(\.id))
            model.updateTargets { $0.project = "proyecto-demo" }
            guard model.projectIsReady, model.planBlockers.isEmpty else { print("QA simple FAILED assignments"); NSApp.terminate(nil); return }
            await render(MainView(model: model), size: NSSize(width: 1180, height: 860), to: folder.appendingPathComponent("input-full.png"))
            model.presentation = .compact
            await render(WindowRoot(model: model), size: NSSize(width: 440, height: 700), to: folder.appendingPathComponent("input-compact.png"))
            model.presentation = .full; model.goToStep(.destinations)
            await render(MainView(model: model), size: NSSize(width: 1180, height: 860), to: folder.appendingPathComponent("flow-full.png"))
            guard await wait("automatic plan", { !model.busy && model.plan != nil }) else { NSApp.terminate(nil); return }
            print("QA simple plan batchEmpty=\(model.project.isEmpty) units=\(model.plan!["units"].array.count) support=\(model.plan!["units"].array.filter { $0["support"].bool }.count) confirmationRemoved=true")
            model.presentation = .compact
            await render(WindowRoot(model: model), size: NSSize(width: 440, height: 700), to: folder.appendingPathComponent("flow-compact.png"))
            // Authorized product capture: actual native app window, fixture plan, collapsed paths.
            delegate.present(.compact)
            if let window = delegate.window {
                window.setContentSize(NSSize(width: 440, height: 700))
                try? await Task.sleep(for: .milliseconds(700))
                try ShellSnapshot.capture(window, to: folder.appendingPathComponent("product-compact.png"))
            }
            let stalker = folder.appendingPathComponent("stalker-demo")
            for index in 0..<2 {
                let bundle = stalker.appendingPathComponent("Sesion-\(index).stalker")
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                let manifest: [String: Any] = ["producer": "stalker", "schemaVersion": 3, "status": "completed", "sessionID": UUID().uuidString,
                    "createdAt": "2026-11-05T12:00:00Z", "duration": ["value": 90, "timescale": 1], "tracks": [["relativePath": "screen.mov"]]]
                try JSONSerialization.data(withJSONObject: manifest).write(to: bundle.appendingPathComponent("manifest.json"))
                try Data([1, 2, 3]).write(to: bundle.appendingPathComponent("screen.mov"))
            }
            model.prepareSource(stalker.path, kind: "stalker"); model.goToStep(.content)
            guard await wait("stalker inspection", { model.contentLoaded && !model.discoveryLoading }) else { NSApp.terminate(nil); return }
            for index in model.units.indices { model.units[index].project = "pantalla-demo-\(index)" }
            model.reviewPlan()
            guard await wait("stalker plan", { !model.busy && model.plan != nil }) else { NSApp.terminate(nil); return }
            await render(PlanReview(model: model), size: NSSize(width: 820, height: 600), to: folder.appendingPathComponent("stalker-grouped.png"))
            guard model.plan!["units"].array.count == 2 else { print("QA simple FAILED bundle grouping"); NSApp.terminate(nil); return }
            model.restoreIngestDraft(card.path); model.goToStep(.review)
            model.apply()
            guard await wait("apply", { !model.busy && model.lastResult != nil }) else { NSApp.terminate(nil); return }
            let sonyJob = model.lastResult!["id"].string
            print("QA simple result=\(model.lastResult!["state"].string) global=\(model.lastResult!["progress"]["global_fraction"].double) indexKept=\(FileManager.default.fileExists(atPath: card.appendingPathComponent("AVF_INFO/AVIN0001.BNP").path))")
            try? await Task.sleep(for: .milliseconds(700))
            guard !model.busy && model.ingestStep == .run && model.plan == nil else { print("QA simple FAILED result auto-planned"); NSApp.terminate(nil); return }
            var opened = 0
            model.openImporter = { opened += 1 }
            model.mountChanged(arrival: card.path)
            guard await wait("popup after completed job", { opened == 1 }) else { NSApp.terminate(nil); return }
            guard model.units.isEmpty && !model.discoveryLoading else { print("QA simple FAILED automatic deep scan"); NSApp.terminate(nil); return }
            guard await wait("Sony indexes unchanged", {
                model.jobs.contains { $0["id"].string == sonyJob && $0["state"].string == "camera_action_required" && $0["sony_card_check"].string == "waiting_camera" }
            }) else { NSApp.terminate(nil); return }
            model.project = "borrador-previo"
            let second = folder.appendingPathComponent("card2")
            try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
            model.mountChanged(arrival: second.path)
            guard await wait("second card", { opened == 2 }) else { NSApp.terminate(nil); return }
            guard model.ingestDrafts[card.path]?.project == "borrador-previo" else { print("QA simple FAILED lost draft"); NSApp.terminate(nil); return }
            model.restoreIngestDraft(card.path)
            guard model.project == "borrador-previo" else { print("QA simple FAILED restore"); NSApp.terminate(nil); return }
            model.activeScope = .ingest; model.mountChanged(arrival: second.path)
            try? await Task.sleep(for: .seconds(1))
            guard opened == 2 else { print("QA simple FAILED interrupted job"); NSApp.terminate(nil); return }
            model.activeScope = nil
            let newClip = Data(repeating: 9, count: 4 * 1024 * 1024)
            let reusedPath = card.appendingPathComponent("PRIVATE/M4ROOT/CLIP/C0001.MP4")
            try newClip.write(to: reusedPath)
            try Data([4, 5, 6]).write(to: card.appendingPathComponent("AVF_INFO/AVIN0001.BNP"))
            model.mountChanged(arrival: card.path)
            guard await wait("Sony auto-reconciled", {
                model.jobs.contains { $0["id"].string == sonyJob && $0["state"].string == "completed" && $0["sony_card_check"].string == "ready" }
            }), try Data(contentsOf: reusedPath) == newClip else {
                print("QA simple FAILED Sony recording reuse"); NSApp.terminate(nil); return
            }
            print("QA simple Sony auto-reconciled, new recording kept")
            delegate.present(.full)
            if let window = delegate.window, let bar = window.toolbar?.items.first?.view {
                for width in [760.0, 1180.0, 1600.0] {
                    window.setContentSize(NSSize(width: width, height: 820))
                    try? await Task.sleep(for: .milliseconds(500))
                    let error = abs(model.titlebarCenter + bar.convert(.zero, to: nil).x - window.contentLayoutRect.width / 2)
                    print("QA simple toolbar width=\(width) centerError=\(error)")
                    guard error < 1 else { print("QA simple FAILED centering"); NSApp.terminate(nil); return }
                }
                window.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(2))
                if let barWindow = bar.window {
                    let error = abs(model.titlebarCenter + bar.convert(.zero, to: nil).x - barWindow.contentLayoutRect.width / 2)
                    print("QA simple fullscreen=\(window.styleMask.contains(.fullScreen)) centerError=\(error)")
                    guard error < 1 else { print("QA simple FAILED fullscreen centering"); NSApp.terminate(nil); return }
                }
                window.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(1))
            }
            print("QA simple OK")
        } catch { print("QA simple FAILED \(error)") }
        NSApp.terminate(nil)
    }

    /// Seeded disposable catalog + fixture-volume RPC; exercises the same model actions as the installed UI.
    static func projectCloseout(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        func wait(_ label: String, _ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<300 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            print("QA closeout FAILED \(label): \(model.error)"); return false
        }
        try? await Task.sleep(for: .seconds(1))
        await model.refresh()
        guard await wait("projects", { !model.projectIndex.isEmpty }) else { NSApp.terminate(nil); return }
        guard let project = model.projectIndex.first(where: { $0["project"].string == "demo-cierre" }) else { print("QA closeout FAILED missing fixture"); NSApp.terminate(nil); return }
        model.openProjectClosure(project)
        guard await wait("candidates", { !model.busy && model.closureCandidates.count == 3 }) else { NSApp.terminate(nil); return }
        model.showClosure = false
        await render(ProjectClosureSheet(model: model), size: NSSize(width: 820, height: 680), to: folder.appendingPathComponent("closeout-choose.png"))
        model.saveProjectClosure(required: ["horizontal", "vertical", "thumbnail"], noMore: false, published: false,
                                 finals: model.closureCandidates, profileDefault: false, review: true, releaseWork: false)
        guard await wait("published review", { !model.busy && model.closurePlan != nil }) else { NSApp.terminate(nil); return }
        guard model.closurePlan?["entries"].array.allSatisfy({ $0["category"].string == "final" }) == true else { print("QA closeout FAILED partial scope"); NSApp.terminate(nil); return }
        await render(ProjectClosureSheet(model: model), size: NSSize(width: 820, height: 680), to: folder.appendingPathComponent("published-review.png"))
        model.applyProjectClosure()
        guard await wait("published apply", { !model.busy && model.closurePlan?["state"].string == "completed" }) else { NSApp.terminate(nil); return }
        let intermediate = folder.appendingPathComponent("work/001_proyectos/canal-a/demo-cierre/renders/intermediate.mov")
        guard FileManager.default.fileExists(atPath: intermediate.path), !model.closureSettings["no_more"].bool else { print("QA closeout FAILED premature cleanup"); NSApp.terminate(nil); return }
        print("QA closeout published only: rendersKept=true locations=\(model.closureSettings["finals"].array.map { $0["path"].string })")
        let unpublished = folder.appendingPathComponent("work/002_finales/canal-a/02_shorts/demo-cierre_vertical_2.mov")
        do {
            try FileManager.default.createDirectory(at: unpublished.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("unpublished vertical".utf8).write(to: unpublished)
        } catch { print("QA closeout FAILED fixture \(error)"); NSApp.terminate(nil); return }
        model.findClosureFinals("demo-cierre")
        guard await wait("unpublished delivery", { !model.busy && model.closureCandidates.contains { $0["path"].string.hasSuffix(unpublished.lastPathComponent) } }),
              let waiting = model.closureCandidates.first(where: { $0["path"].string.hasSuffix(unpublished.lastPathComponent) }), !waiting["published"].bool
        else { NSApp.terminate(nil); return }
        model.saveProjectClosure(required: ["horizontal", "vertical", "thumbnail"], noMore: true, published: false,
                                 finals: model.closureSettings["finals"].array + [waiting], profileDefault: false, review: true)
        guard await wait("review", { !model.busy && model.closurePlan != nil }) else { NSApp.terminate(nil); return }
        guard model.closurePlan?["closure_finals"].array.contains(where: { $0["keep_work"].bool && $0["copy_required"].bool }) == true
        else { print("QA closeout FAILED unpublished delivery action"); NSApp.terminate(nil); return }
        print("QA closeout review entries=\(model.closurePlan!["entries"].array.count) copies=\(model.closurePlan!["closure_copies"].array.count) blockers=\(model.closurePlan!["consumers"]["blockers"].array)")
        await render(ProjectClosureSheet(model: model), size: NSSize(width: 820, height: 680), to: folder.appendingPathComponent("closeout-review.png"))
        model.applyProjectClosure()
        guard await wait("apply", { !model.busy && model.closurePlan?["state"].string == "completed" }) else { NSApp.terminate(nil); return }
        await model.refresh()
        await render(ProjectClosureSheet(model: model), size: NSSize(width: 820, height: 680), to: folder.appendingPathComponent("closeout-done.png"))
        // Projects reads the same engine reading as the reopened sheet: finished, one vertical still to publish.
        model.captureChanged([])
        guard await wait("project awaiting publication", { model.projectIndex.contains { $0["project"].string == "demo-cierre" && $0["deliveries"]["awaiting"].double > 0 } }),
              let row = model.projectIndex.first(where: { $0["project"].string == "demo-cierre" })
        else { print("QA closeout FAILED projects awaiting publication"); NSApp.terminate(nil); return }
        let sheetAwaiting = model.closureDeliveries.filter { $0["state"].string == "awaiting" }.map(\.["name"].string).sorted()
        let rowAwaiting = row["deliveries"]["awaiting_names"].array.map(\.string).sorted()
        print("QA closeout projects stage=\(row["stage"].string) awaiting=\(Int(row["deliveries"]["awaiting"].double)) matchesSheet=\(sheetAwaiting == rowAwaiting)")
        await render(ProjectRow(model: model, item: row, expanded: .constant(true)).padding(16), size: NSSize(width: 760, height: 200), to: folder.appendingPathComponent("projects-awaiting.png"))
        let editor = folder.appendingPathComponent("work/001_proyectos/canal-a/demo-cierre")
        let kept = FileManager.default.fileExists(atPath: editor.appendingPathComponent("clipper/clipper-project.json").path)
        let removed = !FileManager.default.fileExists(atPath: editor.appendingPathComponent("renders/intermediate.mov").path)
        let waitingKept = FileManager.default.fileExists(atPath: unpublished.path)
        model.saveProjectClosure(required: ["horizontal", "vertical", "thumbnail"], noMore: true, published: false,
                                 finals: model.closureSettings["finals"].array, profileDefault: false, review: true)
        guard await wait("already absent raw and renders", { !model.busy && model.closurePlan != nil }),
              model.closurePlan?["entries"].array.isEmpty == true, model.closurePlan?["closure_copies"].array.isEmpty == true
        else { print("QA closeout FAILED unnecessary copy or release"); NSApp.terminate(nil); return }
        await render(ProjectClosureSheet(model: model), size: NSSize(width: 820, height: 680), to: folder.appendingPathComponent("closeout-already-empty.png"))
        print("QA closeout \(kept && removed && waitingKept ? "OK" : "FAILED") editableKept=\(kept) rendersRemoved=\(removed) unpublishedKept=\(waitingKept) noFilesToRemove=true")
        NSApp.terminate(nil)
    }

    static func snapshots(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? await Task.sleep(for: .seconds(2))  // let the isolated snapshot refresh settle first
        if CommandLine.arguments.contains("--qa-accumulation-trash") {
            await accumulationTrashSnapshots(model, folder: folder)
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--qa-suite-lights") {
            await suiteLightsSnapshots(folder: folder)
            NSApp.terminate(nil)
            return
        }
        if CommandLine.arguments.contains("--qa-u6") {
            await sharedComponentSnapshots(model, folder: folder)
            NSApp.terminate(nil)
            return
        }
        fixture(model, media: folder.appendingPathComponent("media"))
        let full = NSSize(width: 1180, height: 860), selection = NSSize(width: 780, height: 820), compact = NSSize(width: 440, height: 700)
        model.presentation = .full
        model.route = .home
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("route-home.png"))
        // Fase 4: a folder backup in the batch draft (the old sheet's «Respaldar carpeta…») is a step of the run.
        model.saveAllCollections = [.object(["id": .string("mix"), "name": .string("mix"), "source": .string("/Volumes/SSD1/mix")])]
        if let folder = try? ReviewedPlan(document: #"{"schema":"nuun-save-all-living/1","id":"qa","digest":"qa-mix","source":"/Volumes/SSD1/mix"}"#) {
            model.saveAllPlans["living:mix"] = folder
        }
        // Phase 1 of the flow runner: «Poner al día» opens Ingreso at Revisar with each step's plan.
        model.musicPlans["music:vergalia"] = .object(["destination": .string("/Volumes/EDICION/mix/vergalia"), "existing": .integer(45),
            "files": .array((1...45).map { .object(["source": .string("Downloads/vergalia/\($0).mp3"), "target": .string("mix/vergalia/\($0).mp3")]) })])
        model.startCatchupRun()
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("flow-run-review.png"))
        // Phase 3: Elegir, a step being prepared under the run's stages, with «Volver al recorrido».
        if let first = model.flowRunItems.first {
            model.flowRun?.preparing = true
            model.flowRun?.preparingID = first.id
            await render(MainView(model: model), size: full, to: folder.appendingPathComponent("flow-run-choose.png"))
            model.flowRun?.preparing = false
            model.flowRun?.preparingID = nil
        }
        // Phase 4b: a copy between work disks opened from the run is its page, not a sheet.
        model.workCopyRequest = WorkCopyRequest(source: "", destination: "")
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("flow-run-workcopy.png"))
        model.workCopyRequest = nil
        // Phase 2b: Aplicar replaces the review with the step in hand, its progress (invented here) and the order.
        if let first = model.flowRunItems.first {
            model.flowRun?.stage = .applying
            model.beginFlowRunStep(first)
            let count = max(2, model.flowRunItems.count)
            model.flowRun?.count = count
            await model.showQAAction(.action, action: "copy", stage: "copying", [
                "overall_done": .integer(182_000_000), "overall_total": .integer(410_000_000),
                "files_done": .integer(19), "files_total": .integer(45),
                "log": .array((17...19).map { Model.qaLogLine("copied", "\($0).mp3", "EDICION") }),
                "current": .object(["name": .string("20.mp3"), "from": .string("Downloads"), "to": .string("EDICION"), "action": .string("copy")])])
            await render(MainView(model: model), size: full, to: folder.appendingPathComponent("flow-run-applying.png"))
            // Phase 2c: the same step in the short horizontal window (the content under the title bar).
            await render(FlowRunProcessing(model: model), size: NSSize(width: WindowMode.processing.width, height: WindowMode.processing.height - 30),
                         to: folder.appendingPathComponent("flow-run-processing.png"))
            model.flowRun?.processingDetails = true
            await render(FlowRunProcessing(model: model), size: NSSize(width: WindowMode.processing.width, height: WindowMode.processingDetailsHeight - 30),
                         to: folder.appendingPathComponent("flow-run-processing-details.png"))
            model.flowRun?.processingDetails = false
            // The whole window root in `processing`, as the skin draws it (its own bar on square skins).
            model.presentation = .processing
            await render(WindowRoot(model: model), size: NSSize(width: WindowMode.processing.width, height: WindowMode.processing.height),
                         to: folder.appendingPathComponent("flow-run-processing-window.png"))
            model.presentation = .full
            // Fase 4b: a copy between disks applying in its page uses the same `processing` window, without steps.
            let saved = model.flowRun
            var page = FlowRun(ids: [], title: "")
            page.pageOnly = true; page.stage = .applying; page.current = FlowRun.pageStep
            page.pageTitle = "Copiando a SUBSSD"; page.processingDetails = true
            model.flowRun = page
            await render(FlowRunProcessing(model: model), size: NSSize(width: WindowMode.processing.width, height: WindowMode.processingDetailsHeight - 30),
                         to: folder.appendingPathComponent("flow-run-processing-workcopy.png"))
            model.flowRun = saved
            model.actionMonitors[.action] = nil
        } else { print("QA flow-run-applying SKIPPED: no step in the fixture") }
        model.flowRun = nil
        model.musicPlans = [:]
        model.route = .home
        await render(InboxView(model: model), size: NSSize(width: 1180, height: 1500), to: folder.appendingPathComponent("route-home-full.png"))
        await render(InboxView(model: model), size: NSSize(width: 820, height: 720), to: folder.appendingPathComponent("route-home-narrow.png"))
        await render(VStack { ForEach(model.projectIndex.prefix(4), id: \.["key"].string) { ProjectRow(model: model, item: $0, expanded: .constant(true)) } }.padding(20).frame(maxHeight: .infinity, alignment: .top), size: NSSize(width: 900, height: 500), to: folder.appendingPathComponent("project-details.png"))
        await render(VStack { ForEach(model.projectIndex.filter { $0["stage"].string == "finished" || !$0["link_suggestions"].array.isEmpty }, id: \.["key"].string) { ProjectRow(model: model, item: $0, expanded: .constant(true)) } }.padding(20).frame(maxHeight: .infinity, alignment: .top), size: NSSize(width: 900, height: 480), to: folder.appendingPathComponent("projects-awaiting.png"))
        model.route = .flows
        // Flow blocks come from the engine's recipe; read it before drawing, as FlowsView does on appear.
        if model.recipeSummary == nil { model.recipeSummary = try? await model.oneShot("recipe", [:]) }
        for flow in model.productFlows {
            model.flowSelection = flow.id
            await render(MainView(model: model), size: full, to: folder.appendingPathComponent("flows-\(flow.id).png"))
        }
        model.flowSelection = "disks"
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("flows-disks.png"))
        model.route = .library
        for section in LibrarySection.allCases where section != .disks {
            model.librarySection = section
            await render(MainView(model: model), size: full, to: folder.appendingPathComponent("library-\(section.rawValue).png"))
        }
        // Controladores with fixture maps (a temporary folder, never this Mac's controllers/), read only.
        let controllers = ControllersState()
        controllers.show(controllerFixture(), folder: URL(fileURLWithPath: "/Users/demo/Library/Application Support/nu9ve/controllers"))
        await render(ControllersView(state: controllers, live: false), size: full, to: folder.appendingPathComponent("controllers-conflicts.png"))
        await suiteLightsSnapshots(folder: folder)
        // Acumulados (U2) with a fixture scan: groups to pick and the analysis menu; nothing on this Mac is read.
        model.accumulations = try? JSONValue.parse(Data(#"""
        {"state": "ok", "scanned_at": "2026-11-29T09:00:00Z", "kinds": null, "volumes": [{"mount": "/", "label": "Macintosh HD", "internal": true, "free_bytes": 19327352832, "total_bytes": 530428461056, "min_free_bytes": 21474836480, "almost_full": true, "accumulated": {"bytes": 56041773465}}], "summary": {"bytes": 56041773465, "findings": 7}, "history": [], "findings": [{"id": "r1", "path": "/Users/demo/code/editor/target", "rule": "rust-target", "kind": "rust", "label": "Rust target/", "bytes_on_disk": 38654705664, "last_used_at": "2026-09-02T10:00:00Z", "regenerates": "yes", "action": "trash", "confirmations": 1, "cost_note": "Se recompila; horas en release", "repo": "/Users/demo/code/editor"}, {"id": "m1", "path": "/Users/demo/.cache/huggingface", "rule": "model-cache", "kind": "model-cache", "label": "Modelos y cachés de ML", "bytes_on_disk": 12884901888, "last_used_at": "2026-08-11T10:00:00Z", "regenerates": "yes", "action": "trash", "confirmations": 1, "cost_note": "Se vuelven a descargar", "repo": null}, {"id": "n1", "path": "/Users/demo/code/site/node_modules", "rule": "node-modules", "kind": "node-modules", "label": "node_modules/", "bytes_on_disk": 1932735283, "last_used_at": "2026-11-27T10:00:00Z", "regenerates": "yes", "action": "trash", "confirmations": 1, "cost_note": "npm install (red)", "repo": "/Users/demo/code/site"}, {"id": "n2", "path": "/Users/demo/code/old-web/node_modules", "rule": "node-modules", "kind": "node-modules", "label": "node_modules/", "bytes_on_disk": 1181116006, "last_used_at": "2026-07-01T10:00:00Z", "regenerates": "yes", "action": "trash", "confirmations": 1, "cost_note": "npm install (red)", "repo": "/Users/demo/code/old-web"}, {"id": "b1", "path": "/Users/demo/Library/Application Support/nove-update-backups/2026-11-01", "rule": "nove-update-backups", "kind": "app-backups", "label": "Respaldos de actualización de nove", "bytes_on_disk": 220200960, "last_used_at": "2026-11-01T10:00:00Z", "regenerates": "no", "action": "trash", "confirmations": 2, "cost_note": "No se regenera", "repo": null}, {"id": "b2", "path": "/Users/demo/Library/Application Support/nove-update-backups/2026-11-24", "rule": "nove-update-backups", "kind": "app-backups", "label": "Respaldos de actualización de nove", "bytes_on_disk": 224395264, "last_used_at": "2026-11-24T10:00:00Z", "regenerates": "no", "action": "trash", "confirmations": 2, "cost_note": "No se regenera", "repo": null}, {"id": "g1", "path": "/Users/demo/code/editor/.git", "rule": "git", "kind": "git", "label": "Objetos de git", "bytes_on_disk": 943718400, "last_used_at": "2026-11-28T10:00:00Z", "regenerates": "partial", "action": "manual", "confirmations": 2, "cost_note": "git gc", "repo": "/Users/demo/code/editor"}], "plan": {"groups": [{"rule": "rust-target", "kind": "rust", "label": "Rust target/", "regenerates": "yes", "cost_note": "Se recompila; horas en release", "action": "trash", "confirmations": 1, "bytes": 38654705664, "findings": 1, "ids": ["r1"]}, {"rule": "model-cache", "kind": "model-cache", "label": "Modelos y cachés de ML", "regenerates": "yes", "cost_note": "Se vuelven a descargar", "action": "trash", "confirmations": 1, "bytes": 12884901888, "findings": 1, "ids": ["m1"]}, {"rule": "node-modules", "kind": "node-modules", "label": "node_modules/", "regenerates": "yes", "cost_note": "npm install (red)", "action": "trash", "confirmations": 1, "bytes": 3113851289, "findings": 2, "ids": ["n1", "n2"]}, {"rule": "git", "kind": "git", "label": "Objetos de git", "regenerates": "partial", "cost_note": "git gc", "action": "manual", "confirmations": 2, "bytes": 943718400, "findings": 1, "ids": ["g1"]}, {"rule": "nove-update-backups", "kind": "app-backups", "label": "Respaldos de actualización de nove", "regenerates": "no", "cost_note": "No se regenera", "action": "trash", "confirmations": 2, "bytes": 444596224, "findings": 2, "ids": ["b1", "b2"]}], "in_use_days": 14, "selections": [{"id": "previous_builds", "ids": ["b1"], "findings": 1, "bytes": 220200960, "held_in_use": {"findings": 0, "bytes": 0}, "confirmations": 2}, {"id": "regenerable_caches", "ids": ["r1", "n2"], "findings": 2, "bytes": 39835821670, "held_in_use": {"findings": 1, "bytes": 1932735283}, "confirmations": 1}, {"id": "hidden_downloads", "ids": ["m1"], "findings": 1, "bytes": 12884901888, "held_in_use": {"findings": 0, "bytes": 0}, "confirmations": 1}, {"id": "everything", "ids": ["r1", "m1", "n1", "n2", "b1", "b2"], "findings": 6, "bytes": 55098055065, "held_in_use": {"findings": 0, "bytes": 0}, "confirmations": 2}]}, "settings": {"kinds": null}, "libraries": [], "analysis_kinds": [{"kind": "rust", "rules": []}, {"kind": "js-build", "rules": []}, {"kind": "node-modules", "rules": []}, {"kind": "python", "rules": []}, {"kind": "xcode", "rules": []}, {"kind": "packaging", "rules": []}, {"kind": "git", "rules": []}, {"kind": "model-cache", "rules": []}, {"kind": "caches", "rules": []}, {"kind": "docker", "rules": []}, {"kind": "app-backups", "rules": []}]}
        """#.utf8))
        await render(AccumulationsSheet(model: model), size: NSSize(width: 1100, height: 760), to: folder.appendingPathComponent("accumulations-groups.png"))
        // Marked by hand: a cache and the node_modules still in use (the warning), not the manual git objects.
        await render(AccumulationsSheet(model: model, marked: ["r1", "n1"]), size: NSSize(width: 1100, height: 760), to: folder.appendingPathComponent("accumulations-marked.png"))
        // U3: a release that stopped midway («Reintentar») and the outcome of a conversations backup, fixture only.
        model.releasePlan = try? JSONValue.parse(Data(#"{"id":"r1","state":"applying","project":"Baches con el dron","source_root":"/Volumes/EDICION","scope":"001_proyectos/baches","bytes":8140000000,"entries":[{"path":"a.mov","archive_path":"a.mov"},{"path":"b.mov","archive_path":"b.mov"}],"consumers":{"blockers":[],"relinks":[]}}"#.utf8))
        model.releaseStop = .failed("MEDIA9 no está conectado")
        await render(ReleaseSheet(model: model), size: NSSize(width: 640, height: 520), to: folder.appendingPathComponent("release-retry.png"))
        model.releasePlan = nil; model.releaseStop = nil
        let outcome = ConversationsOutcome(archive: "MEDIA9", failure: nil, receipts: [.init(title: "Claude Code", path: "004_datos/conversaciones/claude-code/m1/_nuun/receipts/x.json", copied: 42), .init(title: "Codex", path: "y.json", copied: 3)])
        await render(ConversationsOutcomeView(model: model, outcome: outcome).padding(16), size: NSSize(width: 560, height: 130), to: folder.appendingPathComponent("conversations-outcome.png"))
        model.librarySection = .disks
        diskFixture(model)
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("library-disks.png"))
        model.storageTargetID = "new"; model.storageTree = nil
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("library-disks-empty.png"))
        model.route = .ingest
        for step in IngestStep.allCases where step != .run {
            model.ingestStep = step
            await render(MainView(model: model), size: full, to: folder.appendingPathComponent("ingest-\(step.rawValue)-\(step).png"))
        }
        model.ingestStep = .run; model.activeScope = .ingest; model.activeJobID = "job-1"
        model.jobProgress = .object(["state": .string("copying"), "progress": .object(["phase": .string("copying"), "copied_bytes": .number(21e9), "bytes_total": .number(38e9), "bytes_per_second": .number(180e6), "files_done": .integer(120), "files_total": .integer(212),
            "overall_done": .number(52e9), "overall_total": .number(152e9), "file_done": .number(1.6e9), "file_total": .number(4.2e9),
            "current": .object(["name": .string("C0121.MP4"), "from": .string("A7IV_64"), "to": .string("EDICION + MEDIA9"), "action": .string("copy")]),
            "log": .array((118...120).map { .object(["kind": .string("copied"), "name": .string("C0\($0).MP4"), "target": .string("EDICION + MEDIA9")]) }),
            "destinations": .array([.object(["name": .string("MEDIA9"), "files_done": .integer(120), "files_total": .integer(212)]), .object(["name": .string("EDICION"), "files_done": .integer(96), "files_total": .integer(110)])])])])
        await model.showQAAction(.ingest, action: "ingest", stage: "copying", [
            "overall_done": .integer(52_000_000_000), "overall_total": .integer(152_000_000_000), "files_done": .integer(120), "files_total": .integer(212),
            "current": .object(["name": .string("C0121.MP4"), "from": .string("A7IV_64"), "to": .string("EDICION + MEDIA9"), "action": .string("copy"),
                                "file_done": .integer(1_600_000_000), "file_total": .integer(4_200_000_000)]),
            "log": .array((118...120).map { Model.qaLogLine("copied", "C0\($0).MP4", "EDICION + MEDIA9") })])
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("ingest-4-run.png"))
        model.activeScope = nil
        model.presentation = .compact
        for step in [IngestStep.source, .destinations] {
            model.ingestStep = step
            await render(WindowRoot(model: model), size: compact, to: folder.appendingPathComponent("compact-\(step).png"))
        }
        model.presentation = .selection; model.ingestStep = .content
        await render(WindowRoot(model: model), size: selection, to: folder.appendingPathComponent("selection-content.png"))
        model.presentation = .full
        for width in [1400.0, 1180.0, 900.0, 700.0, 430.0] {
            model.presentation = width < 600 ? .compact : .full
            await render(WindowTopBar(model: model), size: NSSize(width: width, height: 30), to: folder.appendingPathComponent("topbar-\(Int(width)).png"))
        }
        await render(SettingsView(model: model), size: NSSize(width: 760, height: 600), to: folder.appendingPathComponent("settings.png"))
        UserDefaults.standard.set("appearance", forKey: "settingsSection")
        await render(SettingsView(model: model), size: NSSize(width: 760, height: 600), to: folder.appendingPathComponent("settings-appearance.png"))
        UserDefaults.standard.removeObject(forKey: "settingsSection")
        // Drone plan review at real scale (1,342 units): grouped destinations + virtualized table, fixture data only.
        let drone = dronePlanFixture()
        let clock = ContinuousClock(), started = clock.now
        let built = PlanRows.make(drone)
        print("QA plan rows: \(built.units.count) units, \(built.groups.count) groups in \(clock.now - started)")
        model.plan = drone
        await render(ScrollView { PlanReview(model: model).padding(16) }, size: full, to: folder.appendingPathComponent("plan-review-drone.png"))
        model.plan = nil
        // README image: compact window, fixture data only (no real libraries, sessions or paths).
        model.captureRoots = ["/Users/demo/Stalker"]; model.pendingCaptures = []; model.captureSessions = []; model.finals = nil
        if model.units.count > 1 { model.units[1].camera = "dji-drone" }
        model.gridSelection = []; model.error = ""; model.route = .ingest; model.presentation = .compact; model.ingestStep = .source
        await render(ReadmeFrame(model: model), size: NSSize(width: 440, height: 730), to: folder.appendingPathComponent("readme-compact.png"))
        // Empty states: nothing connected, nothing backed up.
        model.storageTargets = []; model.storageTargetID = ""; model.storageTree = nil; model.assets = []; model.jobs = []; model.projectIndex = []
        model.sourceCards = []; model.cardSuggestions = []; model.pendingCaptures = []; model.captureRoots = []; model.source = ""; model.units = []
        model.presentation = .full; model.route = .home
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("empty-home.png"))
        model.route = .library
        for section in LibrarySection.allCases {
            model.librarySection = section
            await render(MainView(model: model), size: full, to: folder.appendingPathComponent("empty-\(section.rawValue).png"))
        }
        model.route = .ingest; model.ingestStep = .content
        await render(MainView(model: model), size: full, to: folder.appendingPathComponent("empty-content.png"))
        print("QA snapshots written to \(folder.path)")
        NSApp.terminate(nil)
    }

    /// Controladores › Luces de la suite (L2-nüün) with a fixture library and inventory: no agent, no lights of this Mac.
    /// The draft has pending edits, so the footer and the review show them.
    static func suiteLightsSnapshots(folder: URL) async {
        let full = NSSize(width: 1180, height: 860)
        func editor() -> SuiteLightsEditor {
            let inventory = try! JSONDecoder().decode(LightsInventory.self, from: Data(#"""
            {"revision": 1, "bridges": [], "groups": [], "scenes": [], "holds": {}, "protocols": [],
             "fixtures": [
              {"id": "hue:techo", "brand": "hue", "name": "Techo", "capabilities": ["on", "brightness", "temperature"], "reachable": true, "state": {"on": true, "brightness": 80, "mirek": 366}, "preview": "#ffc58f"},
              {"id": "hue:pie", "brand": "hue", "name": "Lámpara de pie", "capabilities": ["on", "brightness", "color"], "reachable": true, "state": {"on": true, "brightness": 60, "xy": [0.6, 0.3]}, "preview": "#ff4030"},
              {"id": "hue:escritorio", "brand": "hue", "name": "Escritorio", "capabilities": ["on", "brightness", "color"], "reachable": true, "state": {"on": false}, "preview": null},
              {"id": "kasa:letrero", "brand": "kasa", "name": "Letrero EN EL AIRE", "capabilities": ["on", "switch"], "reachable": true, "state": {"on": false}, "preview": null}]}
            """#.utf8))
            let library = SuiteLightsLibrary(suite: [
                "looks": [["id": "relax", "title": "Relax", "color": "#ff8800", "states": [["target": "hue:techo", "state": ["on": true]]]],
                          ["id": "aire", "title": "En el aire", "color": "#ff2020", "transition": "fast",
                           "states": [["target": "suite:group:estudio", "state": ["on": true]], ["target": "kasa:letrero", "state": ["on": true]]]],
                          ["id": "leer", "title": "Leer", "scene": "hue:scene:leer"],
                          ["id": "vela", "title": "Vela", "color": "#ffb060", "transition": "slow", "states": [["target": "hue:pie", "state": ["on": true, "brightness": 20]]]]],
                "groups": [["id": "suite:group:estudio", "title": "Estudio", "members": ["hue:techo", "hue:escritorio", "kasa:letrero"]],
                           ["id": "suite:group:sala", "title": "Sala", "members": ["hue:pie"]]],
                "recording": ["look": "aire"]
            ], app: ["looks": [["id": "tenue", "title": "Tenue", "scene": "hue:scene:tenue"]],
                     "selection": ["show": ["relax"], "favorites": ["relax", "tenue"]]])
            let transitions = try! JSONDecoder().decode([LightsTransitionInfo].self, from: Data(#"""
            [{"id": "cut", "title": "Corte", "ms": 0}, {"id": "fast", "title": "Rápida", "ms": 300}, {"id": "slow", "title": "Lenta", "ms": 3000}]
            """#.utf8))
            let editor = SuiteLightsEditor(fixture: library, inventory: inventory, transitions: transitions)
            editor.draft.rename(look: "relax", to: "Relax cálido")
            editor.draft.addLook(title: "Noche", states: editor.capture(["hue:pie"]), color: "#3040ff")
            editor.draft.moveLooks(from: [3], to: 0)
            editor.draft.addGroup(title: "Escritorio y letrero", members: ["hue:escritorio", "kasa:letrero"])
            editor.draft.setFavorite("vela", true)
            return editor
        }
        let state = ControllersState()
        state.show(controllerFixture(), folder: URL(fileURLWithPath: "/Users/demo/Library/Application Support/nu9ve/controllers"))
        await render(ControllersView(state: state, live: false, showLights: true, lights: editor(), selectedLook: "look:relax"),
                     size: full, to: folder.appendingPathComponent("controllers-lights-look.png"))
        await render(ControllersView(state: state, live: false, showLights: true, lights: editor(), selectedLook: "group:suite:group:estudio"),
                     size: full, to: folder.appendingPathComponent("controllers-lights-group.png"))
        await render(ControllersView(state: state, live: false, showLights: true, lights: editor(), selectedLook: "look:aire"),
                     size: full, to: folder.appendingPathComponent("controllers-lights-recording.png"))
        await render(SuiteLightsView(editor: editor(), live: false).review, size: NSSize(width: 460, height: 520),
                     to: folder.appendingPathComponent("controllers-lights-review.png"))
        print("QA suite lights written to \(folder.path)")
    }

    private static func sharedComponentSnapshots(_ model: Model, folder: URL) async {
        let size = NSSize(width: 980, height: 680)
        model.presentation = .full
        model.route = .library
        model.librarySection = .projects
        model.showNote = "Revisa el proyecto antes de continuar."
        model.error = "No se encontró el disco del catálogo de prueba."
        await render(WindowRoot(model: model), size: size, to: folder.appendingPathComponent("u6-projects.png"))

        model.showAccumulations = true
        model.accumulationPendingReceipt = [:]
        await render(WindowRoot(model: model), size: size, to: folder.appendingPathComponent("u6-dialog.png"))

        model.showAccumulations = false
        model.accumulationPendingReceipt = nil
        model.showNote = nil
        model.error = ""
        model.capturesFrozenForQA = true
        model.captureError = ""
        model.route = .home
        await render(WindowRoot(model: model), size: size, to: folder.appendingPathComponent("u6-home.png"))
    }

    /// Render the same dialog host with a reviewed plan, a move in flight and a receipt. No Trash calls.
    private static func accumulationTrashSnapshots(_ model: Model, folder: URL) async {
        let entries: [JSONValue] = (1...6).map { index in
            .object(["id": .string("folder-\(index)"), "path": .string("/qa/project-\(index)/target"),
                     "label": .string("Rust target/"), "regenerates": .string("yes"),
                     "stamp": .object(["bytes_on_disk": .integer(22_680_000_000)])])
        }
        let dialog = Color.clear.skinSheet(isPresented: .constant(true)) { AccumulationsSheet(model: model) }
        let size = NSSize(width: 1180, height: 760)
        model.accumulationRelease = .object(["entries": .array(entries), "selection": .string("everything"),
                                              "bytes": .integer(136_080_000_000)])
        await render(dialog, size: size, to: folder.appendingPathComponent("accumulations-review.png"))
        model.accumulationTrashProgress = .moving(processed: 3, total: entries.count, folder: "project-4/target")
        await render(dialog, size: size, to: folder.appendingPathComponent("accumulations-trash-progress.png"))
        model.accumulationTrashProgress = nil
        model.accumulationRelease = nil
        model.accumulationReceipt = .object(["receipt": .object([
            "moved": .array(entries), "moved_bytes": .integer(136_080_000_000), "kept": .array([]),
        ])])
        await render(dialog, size: size, to: folder.appendingPathComponent("accumulations-receipt.png"))
        model.accumulationReceipt = .object(["receipt": .object([
            "moved": .array(entries.dropLast()), "moved_bytes": .integer(125_000_000_000),
            "kept": .array(Array(entries.suffix(1))),
        ])])
        await render(dialog, size: size, to: folder.appendingPathComponent("accumulations-partial-receipt.png"))
    }

    /// Three apps' maps on a Launchpad Pro: a zone two of them want, an action on the page control and a broken map.
    static func controllerFixture() -> ControllerOverview {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nuun-qa-controllers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ text: String, _ path: String) {
            let url = root.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: url)
        }
        func map(_ device: String) -> String { #"{"schemaVersion":1,"enabled":true,"devices":[\#(device)]}"# }
        write(map(#"{"match":"Launchpad Pro","profile":"novation-launchpad-pro","mappings":[{"control":"left-8","action":"recording.toggle"},{"control":"left-7","action":"marker.add"}],"zones":[{"when":"recording","controls":["left-8"]}]}"#), "_/stalker.json")
        write(map(#"{"match":"Launchpad Pro","profile":"novation-launchpad-pro","mappings":[{"control":"top-5","action":"bank.next"},{"control":"pad-1-1","action":"pad.play","argument":"kick"},{"control":"pad-1-2","action":"pad.play","argument":"snare"},{"control":"pad-2-1","action":"pad.play","argument":"hat"}],"zones":[{"when":"always","controls":["left-8"]}]}"#), "_/soundbender.json")
        write(map(#"{"match":"Launchpad Pro","profile":"novation-launchpad-pro","mappings":[{"control":"pad-8-8","action":"clip.cut"},{"control":"pad-8-7","action":"clip.mark"}]}"#), "_/clipper.json")
        write("{", "_/kyu.json")
        return ControllerOverview.build(SurfaceMaps.read(root))
    }

    /// A drone card plan shaped like the planner's: mission sessions, unregistered survey, already on SSD, a discard.
    static func dronePlanFixture() -> JSONValue {
        var units: [JSONValue] = [], preview: [JSONValue] = []
        for index in 0..<1342 {
            let stem = String(format: "DJI_%04d", index % 999 + 1), session = index / 54
            let matched = index >= 64
            let folder = matched ? "dron/misiones/2026/11/26NOV07-\(String(format: "%02d", session))0000_CALLESHUECOS-45M-1107" : "dron/fotos/2026/08"
            let existing = index < 572
            var unit: [String: JSONValue] = ["id": .string("u\(index)"), "project": .string(matched ? "subaereo" : "dron"), "kind": .string("camera_bundle"),
                "paths": .array([.string("DCIM/10\(index / 999 + 1)MEDIA/\(stem).DNG"), .string("DCIM/10\(index / 999 + 1)MEDIA/\(stem).JPG")]),
                "mission": .object(["state": .string(matched ? "matched" : "none"), "plan_name": .string("CallesHuecos-45m-1107"), "likely_mission": .bool(!matched)])]
            if existing { unit["work_existing"] = .object(["x": .string("102MEDIA/\(stem).JPG")]) }
            units.append(.object(unit))
            for ext in ["DNG", "JPG"] {
                let name = "26NOV07-1545\(String(format: "%02d", index % 60))_MAVICAIR2_MX-SUBAEREO[].\(ext)"
                preview.append(.object(["source": .string("DCIM/10\(index / 999 + 1)MEDIA/\(stem).\(ext)"), "bytes": .number(ext == "DNG" ? 30.5e6 : 5.3e6),
                    "archive_path": .string("/Volumes/MEDIA9/001_raw/\(folder)/\(name)"),
                    "work_path": ext == "JPG" && !existing ? .string("/Volumes/EDICION/001_proyectos/atlas-subaereo/misiones/\(name)") : .null,
                    "source_action": .string("release_verified")]))
            }
        }
        units.append(.object(["id": .string("support"), "support": .bool(true), "kind": .string("file"), "project": .string("camera-support"), "paths": .array([.string("MISC/IDX/a.idx")])]))
        preview.append(.object(["source": .string("MISC/IDX/a.idx"), "bytes": .number(4e6), "archive_path": .string("/Volumes/MEDIA9/001_raw/metadata/dji/support/2026/11/x/MISC/IDX/a.idx"), "work_path": .null, "source_action": .string("release_verified")]))
        return .object(["id": .string("drone-plan"), "digest": .string("qa"), "archive_id": .string("media"), "work_id": .string("edicion"), "source_kind": .string("card"),
            "cleanup": .bool(true), "cleanup_profile": .string("files"), "work_delivery_status": .string("ready"),
            "destinations": .object(["media": .object(["root": .string("/Volumes/MEDIA9"), "prefix": .string("001_raw"), "role": .string("archive")])]),
            "files": .array(preview.map { .object(["path": $0["source"], "stamp": .object(["size": $0["bytes"]])]) }),
            "units": .array(units), "preview": .array(preview),
            "discarded": .array([.object(["paths": .array([.string("DCIM/102MEDIA/DJI_0340.DNG"), .string("DCIM/102MEDIA/DJI_0340.JPG")]), "bytes": .number(35.8e6)])]),
            "missions": .object(["subaereo": .object(["project": .string("subaereo"), "units": .object(["matched": .integer(1278), "none": .integer(64), "pending_export": .integer(0)]),
                                                       "likely": .integer(0), "unregistered_likely": .integer(64), "work_existing": .integer(572)])])])
    }

    /// Real engine and real Model paths on whatever `NU9VE_MEDIA_HOME` registers: scans each online disk, read-only.
    static func disks(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let engine = ProcessInfo.processInfo.environment["NUUN_ENGINE"] { model.enginePath = engine }
        model.configure()
        await model.refresh()
        model.route = .library; model.librarySection = .disks; model.presentation = .full
        await model.loadStorage()
        let size = NSSize(width: 1180, height: 860)
        for target in model.storageTargets where target["online"].bool {
            model.selectStorageTarget(target["id"].string, reload: false)
            model.scanStorage()
            for _ in 0..<1200 where model.storageRunning { try? await Task.sleep(for: .milliseconds(250)) }
            print("QA disks \(target["name"].string) error=\(model.storageError) folders=\(model.storageTree?["folders"].array.count ?? -1)")
            let slug = target["name"].string
            await render(MainView(model: model), size: size, to: folder.appendingPathComponent("disks-\(slug)-safety.png"))
            if let first = model.storageTree?["folders"].array.first {
                model.openStorageFolder(first["path"].string)
                try? await Task.sleep(for: .seconds(1))
                await render(MainView(model: model), size: size, to: folder.appendingPathComponent("disks-\(slug)-folder.png"))
            }
        }
        NSApp.terminate(nil)
    }

    /// Real engine, isolated state, local fixture folders: source → review → run → result.
    static func missionImport(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        func wait(_ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<150 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
            return false
        }
        func check(_ value: Bool, _ label: String) {
            precondition(value, "QA mission import: \(label) · \(model.error) · \(model.discoveryError)")
        }
        await model.refresh()
        model.archive = model.volumes.first { $0["name"].string == "QA-MEDIA" }?["id"].string ?? ""
        model.prepareSource(folder.appendingPathComponent("card").path, kind: "card")
        model.cleanup = false; model.copyChoice = "none"; model.archiveExceptionConfirmed = true
        model.goToStep(.content)
        check(await wait { model.contentLoaded && model.pendingMissionExports.count == 1 }, "initial read")
        check(model.units.count == 2 && model.units.allSatisfy { $0.missionState == "pending_export" }, "awaiting export")
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("shots"), withIntermediateDirectories: true)
        await render(IngestFlow(model: model), size: NSSize(width: 900, height: 640), to: folder.appendingPathComponent("shots/content-waiting-export.png"))
        model.gridSelection = [model.units[0].id]
        model.updateTargets { $0.project = "qa-manual" }
        model.project = "qa-batch"
        model.reviewPlan()
        check(await wait { !model.busy && model.plan != nil }, "initial plan")
        check(model.plan?["missions"]["subaereo"]["units"]["pending_export"].double == 2, "initial plan counts")
        model.parkIngestDraft()
        let path = model.source
        model.ingestStep = .content
        model.project = ""
        check(model.ingestPrimaryImportsMissions && model.canAdvanceIngest, "mission import before project")
        model.nextStep()
        check(await wait { !model.busy && model.contentLoaded && model.units.allSatisfy { $0.missionState == "matched" } }, "refresh after import")
        check(model.ingestStep == .content && model.projectIsReady && !model.ingestPrimaryImportsMissions, "first step only imports")
        check(model.plan == nil && model.reviewedPlan == nil, "old plan invalidated")
        check(model.ingestDrafts[path]?.loadedKey == "" && model.ingestDrafts[path]?.reviewed == nil, "parked plan invalidated")
        check(Set(model.units.map(\.project)) == ["qa-manual", "subaereo"], "manual assignment kept and new match suggested")
        await render(IngestFlow(model: model), size: NSSize(width: 900, height: 640), to: folder.appendingPathComponent("shots/content-linked.png"))
        model.nextStep()
        check(model.ingestStep == .destinations, "second step opens workflow")
        model.reviewPlan()
        check(await wait { !model.busy && model.plan != nil }, "new plan")
        check(model.plan?["missions"]["subaereo"]["units"]["matched"].double == 2, "new plan counts")
        print("QA mission import OK")
        NSApp.terminate(nil)
    }

    /// Real engine, isolated state, local fixture folders: source → review → run → result.
    static func ingest(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        func wait(_ label: String, _ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<300 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
            print("QA ingest timeout: \(label) error=\(model.error) message=\(model.message)"); return false
        }
        do {
            try? await Task.sleep(for: .seconds(1))
            for (name, role) in [("QA-MEDIA", "archive"), ("QA-EDICION", "work")] {
                let root = folder.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                _ = try await model.client!.call("register_volume", ["root": .string(root.path), "name": .string(name), "role": .string(role), "allow_local": .bool(true)])
            }
            await model.refresh()
            model.archive = model.volumes.first { $0["role"].string == "archive" }?["id"].string ?? ""
            model.work = model.volumes.first { $0["role"].string == "work" }?["id"].string ?? ""
            print("QA ingest volumes=\(model.volumes.count) online=\(model.volumes.filter { $0["online"].bool }.count)")
            model.route = .ingest
            model.prepareSource(folder.appendingPathComponent("card").path, kind: "card")
            model.cleanup = false; model.copyChoice = "none"; model.project = "qa-flujo"
            print("QA ingest blockers=\(model.planBlockers)")
            model.goToStep(.content)
            guard await wait("discover", { model.contentLoaded && !model.discoveryLoading }) else { NSApp.terminate(nil); return }
            print("QA ingest units=\(model.units.count)")
            model.gridSelection = [model.units[0].id]
            model.updateTargets { $0.project = "qa-otro" }
            model.reviewPlan()
            // The final action on the displayed backup-only plan is the operation consent.
            guard await wait("plan", { model.plan != nil && !model.busy }) else { NSApp.terminate(nil); return }
            print("QA ingest step=\(model.ingestStep) files=\(model.plan?["files"].array.count ?? 0) projects=\(Set(model.plan?["units"].array.map { $0["project"].string } ?? []).sorted())")
            model.apply()
            guard await wait("apply", { model.lastResult != nil && !model.busy }) else { NSApp.terminate(nil); return }
            print("QA ingest result=\(model.lastResult?["state"].string ?? "") label=\(model.jobLabel(model.lastResult!)) step=\(model.ingestStep) error=\(model.error)")
            await model.refresh()
            print("QA ingest library=\(model.assets.count) jobs=\(model.jobs.count) pendingWork=\(model.assets.filter { $0["work_delivery_status"].string == "pending" }.count)")
        } catch { print("QA ingest failed: \(error)") }
        NSApp.terminate(nil)
    }

    /// Real window and AppKit dispatch: what a double click on an empty part of the bar reaches, and what it does.
    static func titleBar(_ delegate: AppDelegate) async {
        delegate.show()
        try? await Task.sleep(for: .seconds(1))
        guard let window = delegate.window, let frameView = window.contentView?.superview else { NSApp.terminate(nil); return }
        func doubleClick(at point: NSPoint) async {
            for (type, count) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1), (.leftMouseDown, 2), (.leftMouseUp, 2)] where count == 2 {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) { window.sendEvent(event) }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        let row = window.frame.height - 15
        for (label, x) in [("empty", 170.0), ("right", window.frame.width * 0.62)] {
            let point = NSPoint(x: x, y: row)
            let start = window.frame
            print("QA titlebar \(label) hit=\(frameView.hitTest(point).map { String(describing: type(of: $0)) } ?? "nil")")
            await doubleClick(at: point)
            let zoomed = window.frame
            await doubleClick(at: NSPoint(x: x, y: window.frame.height - 15))
            print("QA titlebar \(label) start=\(Int(start.width))x\(Int(start.height)) afterFirst=\(Int(zoomed.width))x\(Int(zoomed.height)) afterSecond=\(Int(window.frame.width))x\(Int(window.frame.height))")
        }
        // Full click sequences along the row, as real hands make them: a tab switches, empty space zooms, nothing does both.
        func send(_ type: NSEvent.EventType, _ x: CGFloat, _ count: Int) {
            if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.frame.height - 15), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) { window.sendEvent(event) }
        }
        for x in stride(from: CGFloat(120), to: window.frame.width - 60, by: 50) {
            delegate.model.route = .home
            let before = window.frame
            send(.leftMouseDown, x, 1); send(.leftMouseUp, x, 1)
            try? await Task.sleep(for: .milliseconds(150))
            let single = delegate.model.route
            send(.leftMouseDown, x, 2); send(.leftMouseUp, x, 2)
            try? await Task.sleep(for: .milliseconds(700))
            let zoomed = window.frame != before
            print("QA titlebar x=\(Int(x)) single=\(single) route=\(delegate.model.route) zoomed=\(zoomed)")
            if zoomed { window.zoom(nil); try? await Task.sleep(for: .milliseconds(500)) }
        }
        NSApp.terminate(nil)
    }

    /// Real engine, isolated state, invented files in temporary folders: detect → plan → review → copy and verify → settled.
    static func finalsRoute(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        func wait(_ label: String, _ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<300 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
            print("QA finals FAILED \(label) error=\(model.error) message=\(model.message)"); return false
        }
        do {
            try? await Task.sleep(for: .seconds(1))
            for (name, role) in [("QA-MEDIA", "archive"), ("QA-EDICION", "work")] {
                let root = folder.appendingPathComponent(name)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                _ = try await model.client!.call("register_volume", ["root": .string(root.path), "name": .string(name), "role": .string(role), "allow_local": .bool(true)])
            }
            let finals = folder.appendingPathComponent("QA-EDICION/002_finales/canal-a")
            for (path, size) in [("03_subidos/26-10-27-master.mov", 300), ("03_subidos/shorts/corto.mov", 200), ("02_shorts/en-uso.mov", 400)] {
                let file = finals.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(count: size).write(to: file)
            }
            await model.refresh()
            model.archive = model.volumes.first { $0["role"].string == "archive" }?["id"].string ?? ""
            model.work = model.volumes.first { $0["role"].string == "work" }?["id"].string ?? ""
            model.checkFinals(force: true)
            guard await wait("status", { !model.finalsChecking && !(model.finals?["groups"].array.isEmpty ?? true) }) else { NSApp.terminate(nil); return }
            let group = model.finals!["groups"].array[0]
            print("QA finals status folder=\(group["published_folder"].string) due=\(group["pending"].double) waiting=\(group["waiting"].double)")
            model.planFinals(group)
            guard await wait("same disk refused", { !model.busy && !model.error.isEmpty }) else { NSApp.terminate(nil); return }
            print("QA finals moveOnOneDisk error=\(model.error) copiedAnything=\(FileManager.default.fileExists(atPath: folder.appendingPathComponent("QA-MEDIA/002_finales").path))")
            model.error = ""; model.finalsKeepSource = true
            model.planFinals(group)
            guard await wait("plan", { model.plan != nil && !model.busy }) else { NSApp.terminate(nil); return }
            print("QA finals plan step=\(model.ingestStep) files=\(model.plan!["files"].array.count) cleanup=\(model.plan!["cleanup"].bool) kind=\(model.plan!["source_kind"].string)")
            print("QA finals routes=\(model.plan!["preview"].array.map { String($0["archive_path"].string.split(separator: "/").suffix(4).joined(separator: "/")) })")
            await render(MainView(model: model), size: NSSize(width: 1180, height: 860), to: folder.appendingPathComponent("finals-review.png"))
            // Reviewing again has to stay on the finals route.
            model.plan = nil; model.reviewedPlan = nil; model.reviewPlan()
            guard await wait("replan", { model.plan != nil && !model.busy }) else { NSApp.terminate(nil); return }
            print("QA finals replan layout=\(model.plan!["layout"].object.count)")
            model.apply()
            guard await wait("apply", { model.lastResult != nil && !model.busy }) else { NSApp.terminate(nil); return }
            print("QA finals result=\(model.lastResult?["state"].string ?? "") label=\(model.jobLabel(model.lastResult!)) error=\(model.error)")
            let target = folder.appendingPathComponent("QA-MEDIA/002_finales/canal-a")
            print("QA finals copied master=\(FileManager.default.fileExists(atPath: target.appendingPathComponent("2026/26-10-27-master.mov").path)) short=\(FileManager.default.fileExists(atPath: target.appendingPathComponent("shorts/corto.mov").path)) waitingCopied=\(FileManager.default.fileExists(atPath: target.appendingPathComponent("02_shorts/en-uso.mov").path)) sourceKept=\(FileManager.default.fileExists(atPath: finals.appendingPathComponent("03_subidos/shorts/corto.mov").path))")
            await render(MainView(model: model), size: NSSize(width: 1180, height: 860), to: folder.appendingPathComponent("finals-done.png"))
            model.checkFinals(force: true)
            guard await wait("settled", { !model.finalsChecking && model.finals!["groups"].array[0]["pending"].double == 0 }) else { NSApp.terminate(nil); return }
            await model.refresh()
            print("QA finals settled inArchive=\(model.finals!["groups"].array[0]["in_archive"].double) waiting=\(model.finals!["groups"].array[0]["waiting"].double) picks=\(model.recentProjects.map { $0["project"].string }) projects=\(model.projectIndex.map { $0["project"].string + ":" + $0["stage"].string })")
            UserDefaults.standard.removeObject(forKey: "finalsKeepSource")
            print("QA finals OK")
        } catch { print("QA finals failed: \(error)") }
        NSApp.terminate(nil)
    }

    /// Real engine, isolated state, invented bundles: assign → reuse → rename → bump → finish → dismiss.
    static func projects(_ delegate: AppDelegate, _ folder: URL) async {
        let model = delegate.model
        func wait(_ label: String, _ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<150 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(100)) }
            print("QA projects FAILED \(label) error=\(model.error) captureError=\(model.captureError)"); return false
        }
        func titles() -> [String] { model.recentProjects.map { $0["project"].string } }
        do {
            let root = folder.appendingPathComponent("Stalker")
            for index in 0..<3 {
                let bundle = root.appendingPathComponent("Stalker_\(index).stalker")
                try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
                let manifest = ["producer": "stalker", "schemaVersion": 3, "sessionID": UUID().uuidString, "status": "completed", "createdAt": "2026-11-01T1\(index):00:00Z", "tracks": []] as [String: Any]
                try JSONSerialization.data(withJSONObject: manifest).write(to: bundle.appendingPathComponent("manifest.json"))
            }
            try? await Task.sleep(for: .seconds(1))
            model.captureRoot = root.path
            await model.refresh()
            guard await wait("sessions", { model.pendingSessions(in: root.path) == 3 }) else { NSApp.terminate(nil); return }
            let first = model.pendingCaptures.first { $0["root"].string == root.path }!
            model.tagCaptures([first], project: "Mi Proyecto", country: "mx")
            guard await wait("draft in quick picks", { titles().first == "Mi-Proyecto" && model.lastTagged == "Mi-Proyecto" }) else { NSApp.terminate(nil); return }
            print("QA projects saved tag=\(model.pendingCaptures.first { $0["path"] == first["path"] }?["tag"]["name"].string ?? "") picks=\(titles())")
            let rest = model.pendingCaptures.filter { $0["root"].string == root.path && $0["tag"]["name"].string.isEmpty }
            model.tagCaptures(rest, project: model.lastTagged, country: "mx")
            guard await wait("bulk reuse", { model.projectIndex.first { $0["project"].string == "Mi-Proyecto" }?["pending_sessions"].double == 3 }) else { NSApp.terminate(nil); return }
            let draft = model.projectIndex.first { $0["project"].string == "Mi-Proyecto" }!
            print("QA projects bulk stage=\(draft["stage"].string) pending=\(draft["pending_sessions"].double)")
            model.renameProject(draft, to: "Otro Nombre")
            guard await wait("rename", { !model.busy && titles().contains("Otro-Nombre") && !titles().contains("Mi-Proyecto") }) else { NSApp.terminate(nil); return }
            print("QA projects renamed tags=\(Set(model.pendingCaptures.filter { $0["root"].string == root.path }.map { $0["tag"]["name"].string })) lastTagged=\(model.lastTagged)")
            model.tagCaptures([first], project: "segundo", country: "mx")
            guard await wait("second", { titles().first == "segundo" }) else { NSApp.terminate(nil); return }
            let renamed = model.projectIndex.first { $0["project"].string == "Otro-Nombre" }!
            model.bumpProject(renamed)
            guard await wait("bump", { titles().first == "Otro-Nombre" }) else { NSApp.terminate(nil); return }
            try? await Task.sleep(for: .seconds(1))
            print("QA projects bumped picks=\(titles())")
            let source = folder.appendingPathComponent("card")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            print("QA projects kinds stalker=\(Model.holdsStalkerSessions(root)) bundle=\(Model.holdsStalkerSessions(root.appendingPathComponent("Stalker_0.stalker"))) folder=\(Model.holdsStalkerSessions(source))")
            // The real bundle-to-Trash path on an invented session; only this invented bundle is ever touched.
            let name = "QA-discard-" + UUID().uuidString + ".stalker"
            let doomed = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: doomed, withIntermediateDirectories: true)
            let manifest: [String: Any] = ["producer": "stalker", "schemaVersion": 3, "sessionID": UUID().uuidString, "status": "completed", "createdAt": "2026-11-01T13:00:00Z", "tracks": []]
            try JSONSerialization.data(withJSONObject: manifest).write(to: doomed.appendingPathComponent("manifest.json"))
            model.captureChanged([])
            guard await wait("discard candidate", { model.pendingCaptures.contains { $0["path"].string == doomed.path } }) else { NSApp.terminate(nil); return }
            let candidate = model.pendingCaptures.first { $0["path"].string == doomed.path }!
            guard let review = await model.reviewDiscard(candidate) else { print("QA projects FAILED review \(model.error)"); NSApp.terminate(nil); return }
            print("QA projects discard review bytes=\(review["bytes"].double) blockers=\(review["blockers"].array.map(\.string)) warnings=\(review["warnings"].array.map(\.string))")
            model.discardCapture(review)
            guard await wait("discard", { !model.busy && !FileManager.default.fileExists(atPath: doomed.path) && !model.pendingCaptures.contains { $0["path"].string == doomed.path } }) else { NSApp.terminate(nil); return }
            let trash = try FileManager.default.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false).appendingPathComponent(name)
            let inTrash = FileManager.default.fileExists(atPath: trash.path)
            if inTrash { try? FileManager.default.removeItem(at: trash) }
            print("QA projects discarded inTrash=\(inTrash) cleaned=\(!FileManager.default.fileExists(atPath: trash.path)) message=\(model.message)")
            print("QA projects OK")
        } catch { print("QA projects failed: \(error)") }
        NSApp.terminate(nil)
    }

    struct ReadmeFrame: View {
        let model: Model
        @Environment(\.creatorPalette) private var palette
        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: 12, height: 12) }
                    WindowTopBar(model: model).frame(height: 30)
                }.padding(.horizontal, 12).frame(height: 34)
                WindowRoot(model: model)
            }
        }
    }

    static func fullscreen(_ delegate: AppDelegate) async {
        delegate.show()
        try? await Task.sleep(for: .seconds(1))
        guard let window = delegate.window else { print("QA: no window"); NSApp.terminate(nil); return }
        func report(_ label: String) {
            let item = window.toolbar?.items.first
            let barWindow = item?.view?.window
            let frame = item?.view.map { $0.convert($0.bounds, to: nil) }.flatMap { rect in barWindow?.convertToScreen(rect) } ?? .zero
            print("QA \(label) items=\(window.toolbar?.items.count ?? -1) visible=\(window.toolbar?.visibleItems?.count ?? -1) viewFrame=\(item?.view?.frame ?? .zero) superview=\(String(describing: item?.view?.superview.map { type(of: $0) })) fitting=\(item?.view?.fittingSize ?? .zero)")
            print("QA \(label): fullscreen=\(window.styleMask.contains(.fullScreen)) toolbarVisible=\(window.toolbar?.isVisible ?? false) barWindowVisible=\(barWindow?.isVisible ?? false) barOnScreen=\(barWindow?.occlusionState.contains(.visible) ?? false) barFrame=\(frame) screen=\(window.screen?.frame ?? .zero) options=\(NSApp.currentSystemPresentationOptions.rawValue) autoHideToolbar=\(NSApp.currentSystemPresentationOptions.contains(.autoHideToolbar))")
        }
        report("windowed")
        func dump(_ view: NSView, _ depth: Int) {
            print("QA tree " + String(repeating: "  ", count: depth) + String(describing: type(of: view)) + " \(view.frame)")
            if depth < 6 { view.subviews.forEach { dump($0, depth + 1) } }
        }
        if let viewer = window.toolbar?.items.first?.view?.superview { dump(viewer.superview ?? viewer, 0) }
        window.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(3))
        report("fullscreen")
        if let bar = window.toolbar?.items.first?.view, let barWindow = bar.window, let root = barWindow.contentView?.superview {
            func describe(_ view: NSView, _ depth: Int) {
                let layer = view.layer
                let bg = layer?.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }.map { String(format: "%.2f,%.2f,%.2f,%.2f", $0.redComponent, $0.greenComponent, $0.blueComponent, $0.alphaComponent) } ?? "-"
                print("QA px " + String(repeating: "  ", count: depth) + "\(type(of: view)) hidden=\(view.isHidden) alpha=\(view.alphaValue) opaque=\(view.isOpaque) bg=\(bg) contents=\(layer?.contents != nil) sublayers=\(layer?.sublayers?.count ?? 0) frame=\(view.frame)")
                if depth < 5, !String(describing: type(of: view)).hasPrefix("NSHostingView") { view.subviews.forEach { describe($0, depth + 1) } }
            }
            describe(root, 0)
            print("QA px window bg=\(barWindow.backgroundColor) transparentTitlebar=\(barWindow.titlebarAppearsTransparent) alpha=\(barWindow.alphaValue) style=\(barWindow.styleMask.rawValue)")
            let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nuun-fs-toolbar.png")
            if (try? ShellSnapshot.capture(barWindow, to: out)) != nil { print("QA px png \(out.path)") }
        }
        if let bar = window.toolbar?.items.first?.view, let barWindow = bar.window {
            print("QA fs window \(type(of: barWindow)) bg=\(barWindow.backgroundColor.description) opaque=\(barWindow.isOpaque) appearance=\(barWindow.appearance?.name.rawValue ?? "nil") effective=\(barWindow.effectiveAppearance.name.rawValue) frame=\(barWindow.frame)")
            var chain: [NSView] = []; var current: NSView? = bar
            while let view = current { chain.append(view); current = view.superview }
            for view in chain.reversed() {
                let layer = view.layer
                print("QA fs chain \(type(of: view)) hiddenChildren=\(view.subviews.filter(\.isHidden).map { String(describing: type(of: $0)) }) frame=\(view.frame) layerBg=\(layer?.backgroundColor.map { String(describing: $0) } ?? "nil") subviews=\(view.subviews.map { String(describing: type(of: $0)) })")
            }
        }
        window.toggleFullScreen(nil)
        try? await Task.sleep(for: .seconds(2))
        report("restored")
        NSApp.terminate(nil)
    }

    /// nu9ve-theme-v1 §5: the real window in every skin. Shape, bar, resize edge, zoom, settings and a
    /// full-screen round trip on a square skin. Writes the skin key of this debug build's own defaults
    /// domain and puts the previous value back.
    static func skins(_ delegate: AppDelegate, _ folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let previous = NuunAppearance.load().skin
        defer { NuunAppearance.update { $0.skin = previous } }
        delegate.show()
        // Let the window's own first refresh settle, then replace whatever it read with invented data,
        // as `snapshots` does: no personal capture or disk reaches these pictures.
        try? await Task.sleep(for: .seconds(2))
        fixture(delegate.model, media: folder.appendingPathComponent("media"))
        try? await Task.sleep(for: .milliseconds(500))
        func capture(_ window: NSWindow, _ name: String) {
            try? ShellSnapshot.capture(window, to: folder.appendingPathComponent(name))
        }
        func size(_ rect: NSRect) -> String { "\(Int(rect.width))x\(Int(rect.height))" }
        // stdout is lost when the app terminates under a pipe; the processing round trip also goes to a file.
        let logURL = folder.appendingPathComponent("qa-skins.log")
        func note(_ line: String) {
            print(line)
            let data = Data((line + "\n").utf8)
            if let handle = try? FileHandle(forWritingTo: logURL) { handle.seekToEndOfFile(); handle.write(data); try? handle.close() }
            else { try? data.write(to: logURL) }
        }
        // `--qa-skins-only win9x,gothic`: a shorter run over the named skins, in that order.
        let arguments = CommandLine.arguments
        let only = arguments.firstIndex(of: "--qa-skins-only").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            .map { $0.split(separator: ",").compactMap { ThemeSkin(rawValue: String($0)) } }
        for skin in only ?? ThemeSkin.allCases {
            NuunAppearance.update { $0.skin = skin.rawValue }
            try? await Task.sleep(for: .milliseconds(900))
            guard let window = delegate.window else { break }
            let edge = window.contentView?.superview?.hitTest(NSPoint(x: 2, y: window.frame.height / 2)).map { String(describing: type(of: $0)) } ?? "nil"
            capture(window, "window-\(skin.rawValue).png")
            delegate.model.showClosure = true
            try? await Task.sleep(for: .milliseconds(700))
            capture(window, "dialog-\(skin.rawValue).png")
            // The long-action view with invented progress, open in the closeout dialog.
            let log: [JSONValue] = ["vertical_1.mov", "vertical_2.mov", "vertical_3.mov"].map { Model.qaLogLine("copied", "26-10-27-demo_" + $0, "MEDIA9") }
                + [Model.qaLogLine("released", "demo.thumbnail-01.jpg", "EDICION")]
            await delegate.model.showQAAction(.closure, action: "closeout", stage: "copying", [
                "overall_done": .integer(3_200_000_000), "overall_total": .integer(5_160_000_000),
                "files_done": .integer(4), "files_total": .integer(13), "log": .array(log),
                "current": .object(["name": .string("26-10-27-demo_vertical_4.mov"), "from": .string("EDICION"), "to": .string("MEDIA9"), "action": .string("copy")])])
            delegate.model.closureApplying = true
            try? await Task.sleep(for: .milliseconds(900))
            capture(window, "action-\(skin.rawValue).png")
            delegate.model.closureApplying = false
            delegate.model.actionMonitors[.closure] = nil
            delegate.model.showClosure = false
            try? await Task.sleep(for: .milliseconds(400))
            let start = window.frame
            window.performZoom(nil); try? await Task.sleep(for: .milliseconds(900))
            let zoomed = window.frame
            window.performZoom(nil); try? await Task.sleep(for: .milliseconds(900))
            print("QA skin \(skin.rawValue) square=\(skin.usesSquareWindow) titled=\(window.styleMask.contains(.titled)) toolbar=\(window.toolbar != nil) closeButton=\(window.standardWindowButton(.closeButton) != nil) leftEdge=\(edge) zoom=\(size(start))→\(size(zoomed))→\(size(window.frame)) dark=\(window.effectiveAppearance.name == .darkAqua)")
            delegate.openSettings("appearance")
            try? await Task.sleep(for: .milliseconds(900))
            if let settings = delegate.settingsWindow {
                capture(settings, "settings-\(skin.rawValue).png")
                print("QA skin \(skin.rawValue) settings titled=\(settings.styleMask.contains(.titled))")
                settings.orderOut(nil)
            }
            delegate.showAbout()
            try? await Task.sleep(for: .milliseconds(700))
            if let about = delegate.aboutWindow {
                capture(about, "about-\(skin.rawValue).png")
                print("QA skin \(skin.rawValue) about titled=\(about.styleMask.contains(.titled)) resizable=\(about.styleMask.contains(.resizable)) size=\(size(about.frame))")
                about.orderOut(nil)
            }
            // Flow runner fase 2c: the real window shrinks to `processing` (4:3), grows down with «Detalles», and
            // comes back to the frame it had. Invented progress; nothing is applied.
            let model = delegate.model
            model.startCatchupRun()
            try? await Task.sleep(for: .milliseconds(500))
            let before = window.frame
            model.flowRun?.stage = .applying
            if let first = model.flowRunItems.first { model.beginFlowRunStep(first) }
            let count = max(2, model.flowRunItems.count)
            model.flowRun?.count = count
            await model.showQAAction(.action, action: "copy", stage: "copying", [
                "overall_done": .integer(182_000_000), "overall_total": .integer(410_000_000),
                "files_done": .integer(19), "files_total": .integer(45),
                "log": .array((17...19).map { Model.qaLogLine("copied", "\($0).mp3", "EDICION") }),
                "current": .object(["name": .string("20.mp3"), "from": .string("Downloads"), "to": .string("EDICION"), "action": .string("copy")])])
            note("QA skin \(skin.rawValue) before processing presentation=\(model.presentation) route=\(model.route) run=\(String(describing: model.flowRun?.stage)) zoomed=\(window.isZoomed) frame=\(size(window.frame))")
            delegate.present(.processing)
            note("QA skin \(skin.rawValue) after present presentation=\(model.presentation) returnMode=\(String(describing: model.flowRun?.returnMode))")
            try? await Task.sleep(for: .milliseconds(900))
            note("QA skin \(skin.rawValue) settled presentation=\(model.presentation) route=\(model.route) run=\(model.flowRun != nil) frame=\(size(window.frame))")
            let processing = window.frame
            capture(window, "processing-\(skin.rawValue).png")
            model.toggleProcessingDetails()
            try? await Task.sleep(for: .milliseconds(900))
            let grown = window.frame
            capture(window, "processing-details-\(skin.rawValue).png")
            model.toggleProcessingDetails()
            try? await Task.sleep(for: .milliseconds(900))
            let shrunk = window.frame
            delegate.present(.full)
            try? await Task.sleep(for: .milliseconds(900))
            let back = window.frame
            let ok = model.presentation == .full && processing.width == WindowMode.processing.width
                && grown.maxY == processing.maxY && grown.height > processing.height && shrunk == processing && back == before
            note("QA skin \(skin.rawValue) processing \(size(before))→\(size(processing))→details \(size(grown))→\(size(shrunk))→\(size(back)) topKept=\(grown.maxY == processing.maxY) OK=\(ok)")
            model.actionMonitors[.action] = nil
            model.endFlowRun()
            try? await Task.sleep(for: .milliseconds(400))
        }
        NuunAppearance.update { $0.skin = ThemeSkin.win9x.rawValue }
        try? await Task.sleep(for: .milliseconds(900))
        if let window = delegate.window {
            window.toggleFullScreen(nil)
            try? await Task.sleep(for: .seconds(3))
            print("QA skin fullscreen entered=\(window.styleMask.contains(.fullScreen)) toolbar=\(window.toolbar != nil)")
            capture(window, "fullscreen-win9x.png")
            window.toggleFullScreen(nil)
            try? await Task.sleep(for: .seconds(3))
            print("QA skin fullscreen exited=\(!window.styleMask.contains(.fullScreen)) titledAfterExit=\(window.styleMask.contains(.titled))")
        }
        NuunAppearance.update { $0.skin = ThemeSkin.glass.rawValue }
        try? await Task.sleep(for: .milliseconds(900))
        if let window = delegate.window {
            print("QA skin back to glass titled=\(window.styleMask.contains(.titled)) toolbar=\(window.toolbar != nil) fullSize=\(window.styleMask.contains(.fullSizeContentView))")
        }
        NSApp.terminate(nil)
    }
}
#endif
