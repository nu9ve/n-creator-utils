#if DEBUG
import AppKit
import Foundation
import Nu9veLights
import NuunCore

/// The invented studio of the catalog captures (QAScreens.swift) and of the checks in QASnapshots.swift: one story in every screen. Disks RESPALDO, EDICION
/// and SONIDO; the card CAM-A from a night market; the projects around it. Nothing here comes from a person, and the
/// repo is public: keep it that way.
@MainActor enum QADemo {
    nonisolated static func json(_ text: String) -> JSONValue {
        do { return try JSONValue.parse(Data(text.utf8)) } catch { fatalError("QA demo: \(error) in \(text.prefix(80))") }
    }

    /// The invented pictures of the run, under its root.
    static var root = FileManager.default.temporaryDirectory.appendingPathComponent("nuun-qa-demo")
    private static let previews = root.appendingPathComponent("previews")
    static let sessions = root.appendingPathComponent("Stalker")
    static let card = root.appendingPathComponent("CAM-A")

    /// The demo studio in `model`, with everything a screen may have changed back in its place. What drops a reviewed plan goes before the plan.
    static func show(_ model: Model) {
        model.capturesFrozenForQA = true
        model.activeScope = nil; model.activeJobID = ""; model.lastResult = nil; model.flowRun = nil; model.actionMonitors = [:]; model.runningAction = ""
        model.error = ""; model.showNote = nil; model.message = String(localized: "Listo")
        model.volumes = volumes; model.archive = "a"; model.work = "w"
        model.profiles = profiles; model.profile = "estudio"; model.country = "mx"; model.city = "oaxaca"
        model.sourceCards = cards(card.path); model.cardSuggestions = model.sourceCards.map { $0["path"].string }
        model.projectIndex = projects; model.pendingCaptures = captures; model.captureRoots = [sessions.path]; model.lastTagged = "taller-de-ceramica"
        model.remoteCaptureDevices = RemoteCaptures.devices((try? JSONValue.parse(Data(#"""
        {"devices": [{"device_id": "estudio", "name_untrusted": "Estudio", "online": true, "sessions": [
          {"offer_id": "a", "session_id": "a", "preview_path": "a.stalker/screen.mov", "preview_bytes": 4000000000, "title_untrusted": "Torno, segunda toma", "bytes": 4100000000, "duration_seconds": 1112, "created_at_local": "2026-12-18T21:10-07:00"},
          {"offer_id": "b", "session_id": "b", "preview_path": "b.stalker/screen.mov", "preview_bytes": 2200000000, "title_untrusted": "Prueba de cámara", "bytes": 2300000000, "duration_seconds": 545, "created_at_local": "2026-12-18T19:42-07:00"}]}]}
        """#.utf8))) ?? .null)
        model.remoteProjects = ["estudio/a": "taller-de-ceramica"]
        for (index, session) in ["a", "b"].enumerated() {
            let file = LinkFile(device: "estudio", offerID: "p", path: session + ".jpg", bytes: 1)
            model.remoteStrips["estudio/" + session] = file
            model.remoteStripImages[file] = strip(index * 3 + 60)
        }
        model.assets = assets; model.jobs = jobs
        model.finals = finals; model.finalsCheckedAt = Date()
        model.downloadBatches = [.object(["name": .string("set-de-diciembre"), "tracks": .integer(12)])]; model.downloadBatchHistory = []
        model.suiteSuggestions = suggestions; model.musicPlans = ["music:set-de-diciembre": musicPlan]
        model.clipperAvailable = true; model.excludedSaveAllItems = []
        model.homeLights.show(lights.inventory, view: lights.view)
        model.storageFixture = true; model.accumulations = nil; model.codeInventory = code
        model.sourceKind = "card"; model.source = card.path; model.units = units(); model.loadedSourceKey = model.sourceKey
        model.copyChoice = "all"; model.cleanup = true; model.gridSelection = []; model.project = "mercado-nocturno"; model.plan = nil
    }

    // MARK: Disks, cards, projects

    static let volumes = json(#"""
    [{"id": "a", "name": "RESPALDO", "role": "archive", "online": true, "free": 1.8e12, "root": "/Volumes/RESPALDO", "prefix": "001_raw"},
     {"id": "w", "name": "EDICION", "role": "work", "online": true, "free": 4.2e11, "root": "/Volumes/EDICION", "prefix": "001_proyectos"},
     {"id": "s", "name": "SONIDO", "role": "work", "online": false, "free": null, "root": "/Volumes/SONIDO", "prefix": "001_proyectos"}]
    """#).array

    static func cards(_ card: String) -> [JSONValue] {
        [.object(["path": .string(card), "name": .string("CAM-A"),
                  "hint": json(#"{"family": "sony", "recommendation": "sony_format_in_camera", "used_bytes": 38e9, "capacity_bytes": 64e9, "last_project": "mercado-nocturno"}"#)]),
         .object(["path": .string("/Volumes/CAM-B"), "name": .string("CAM-B"),
                  "hint": json(#"{"family": "canon", "recommendation": "archive_and_work", "used_bytes": 12e9, "capacity_bytes": 128e9}"#)])]
    }

    static let profiles = json(#"""
    [{"id": "estudio", "name": "Estudio Norte", "clipper_profile": "estudio", "raw_dir": "estudio_raw", "work": "w", "archive": "a"},
     {"id": "diario", "name": "Diario de viaje", "raw_dir": "diario_raw", "work": "w", "archive": "a"}]
    """#).array

    static let projects: [JSONValue] = {
        let rows: [(name: String, profile: String, stage: String, assets: Int64, camera: String, day: Int)] = [
            ("mercado-nocturno", "estudio", "in_progress", 18, "SONYA6400", 20), ("taller-de-ceramica", "estudio", "in_progress", 42, "SONYA6400", 19),
            ("entrevista-vera", "estudio", "in_progress", 27, "SONYA6400", 17), ("sierra-en-bici", "diario", "backed_up", 64, "Canon EOS R7", 14),
            ("sesion-acustica", "estudio", "backed_up", 31, "SONYA6400", 11), ("receta-pan-de-elote", "estudio", "finished", 36, "SONYA6400", 8),
            ("ruta-costera", "diario", "backed_up", 88, "Canon EOS R7", 3)]
        return rows.enumerated().map { index, row in
            let finished = row.stage == "finished"
            return .object(["key": .string("p\(index)"), "project_id": .string("p\(index)"), "project": .string(row.name), "profile": .string(row.profile),
                "stage": .string(row.stage), "state": .string(finished ? "finished" : "active"), "assets": .integer(row.assets),
                "pending_sessions": .integer(index == 1 ? 2 : 0), "work_pending": .integer(index == 2 ? 4 : 0), "work_ready": .integer(row.assets / 2),
                "work_skipped": .integer(index > 2 ? 6 : 0), "jobs": .integer(2), "open_jobs": .integer(0), "pinned": .bool(index == 0),
                "kinds": .object(["camera_bundle": .integer(row.assets), "stalker_session": .integer(index < 3 ? 2 : 0)]),
                "cameras": .array([.string(row.camera)]), "places": .array([.string(index == 6 ? "mx/ensenada" : "mx/oaxaca")]),
                "aliases": .array([]), "preview": .object(["path": .string(previews.path), "preview_path": .string("p\(index).jpg")]), "updated_at": .string(String(format: "2026-12-%02dT18:00:00Z", row.day)),
                "released": .bool(finished), "related": .array([]), "link_suggestions": .array([]),
                "deliveries": finished ? json(#"{"awaiting": 2, "published": 1, "missing": 0, "offline": false, "awaiting_names": ["pan-de-elote_vertical_2.mov", "pan-de-elote_vertical_3.mov"]}"#) : .object([:])])
        }
    }()

    static let captures: [JSONValue] = (0..<3).map { index in
        .object(["path": .string(sessions.appendingPathComponent("Stalker_2026-12-19_1\(index)-20-08.stalker").path), "root": .string(sessions.path),
                 "session_id": .string("00000000-0000-4000-8000-00000000000\(index)"), "status": .string("completed"), "archived": .bool(false),
                 "created_at_local": .string("2026-12-19T1\(index):20:07-07:00"), "duration_seconds": .number(Double(125 + index * 340)), "track_count": .integer(3),
                 "preview_path": .string("screen.jpg"), "project_hint": .object([:]),
                 "tag": index < 2 ? .object(["name": .string("taller-de-ceramica"), "country": .string("mx")]) : .object([:])])
    }

    static let assets: [JSONValue] = {
        let shown = [(0, "camera_bundle", 6), (1, "camera_bundle", 5), (2, "camera_bundle", 4), (3, "camera_bundle", 4), (4, "file", 3), (6, "camera_bundle", 4)]
        var rows: [JSONValue] = []
        for (project, kind, count) in shown {
            let item = projects[project]
            for index in 0..<count {
                rows.append(.object(["id": .string("asset-\(project)-\(index)"), "project": item["project"], "project_id": item["project_id"], "profile": item["profile"],
                    "kind": .string(kind), "camera": item["cameras"].array[0], "country": .string("mx"), "city": .string(project == 6 ? "ensenada" : "oaxaca"),
                    "paths": .array([.string("a"), .string("b")]), "work_delivery_status": .string(project == 2 ? "pending" : project > 2 ? "skipped" : "ready")]))
            }
        }
        return rows
    }()

    static let jobs = json(#"""
    [{"id": "job-31", "state": "camera_action_required", "updated_at": "2026-12-20T20:12:00Z", "cleanup_profile": "sony_clips_then_format", "source_kind": "card"},
     {"id": "job-30", "state": "completed", "updated_at": "2026-12-19T18:40:00Z", "cleanup_profile": "files", "source_kind": "card"},
     {"id": "job-29", "state": "interrupted", "updated_at": "2026-12-18T11:05:00Z", "cleanup_profile": "files", "source_kind": "card", "error": "RESPALDO se desconectó"},
     {"id": "job-28", "state": "completed", "updated_at": "2026-12-17T09:02:00Z", "cleanup_profile": "files", "source_kind": "delivery"},
     {"id": "job-27", "state": "completed", "updated_at": "2026-12-14T16:31:00Z", "cleanup_profile": "files", "source_kind": "card"},
     {"id": "job-26", "state": "completed", "updated_at": "2026-12-11T13:47:00Z", "cleanup_profile": "files", "source_kind": "card"}]
    """#).array

    static let finals = json(#"""
    {"archive": "RESPALDO", "groups": [{"work": "EDICION", "profile": "estudio", "folder": "/Volumes/EDICION/002_finales/estudio",
      "destination": "RESPALDO/002_finales/estudio", "published_folder": "03_subidos", "subfolders": ["02_verticales", "03_subidos"], "total": 24, "published_total": 3,
      "pending": 3, "pending_bytes": 2.4e9, "waiting": 6, "waiting_bytes": 3.1e9, "in_archive": 15, "in_archive_bytes": 8e9, "files": []}]}
    """#)

    static let suggestions = json(#"""
    [{"key": "wc", "flow": "work_copy_changed", "source": {"label": "EDICION", "volume_id": "w"}, "destination": {"label": "SONIDO", "volume_id": "s"}}]
    """#).array

    static let musicPlan: JSONValue = .object(["destination": .string("/Volumes/EDICION/mix/set-de-diciembre"), "existing": .integer(0), "digest": .string("demo"),
        "files": .array((1...12).map { .object(["source": .string(String(format: "Descargas/set-de-diciembre/%02d.mp3", $0)), "target": .string(String(format: "mix/set-de-diciembre/%02d.mp3", $0))]) })])

    // MARK: The card: twelve scenes and their plan

    /// The JPG beside each clip.
    static let stillBytes = 4.1e5

    static func units() -> [DraftUnit] {
        (0..<12).map { index in
            let name = String(format: "C%04d", 101 + index)
            var unit = DraftUnit(id: name, paths: [name + ".MP4", name + ".JPG"])
            unit.category = "video"; unit.detectedCamera = "SONYA6400"; unit.detectedFamily = "sony"
            unit.bytes = 2.1e9 + Double((index * 37) % 12) * 1.7e8
            unit.createdAt = String(format: "2026-12-20T19:%02d:00-07:00", 4 + index * 4)
            unit.duration = Double(38 + (index * 53) % 140); unit.tracks = 2
            if index > 9 { unit.project = "taller-de-ceramica" }
            return unit
        }
    }

    static func plan(_ units: [DraftUnit]) -> JSONValue {
        var preview: [JSONValue] = []
        for unit in units {
            let project = unit.project.isEmpty ? "mercado-nocturno" : unit.project
            for path in unit.paths {
                let name = "26DIC20_SONYA6400_MX-\(path)"
                preview.append(.object(["source": .string(path), "bytes": .number(path.hasSuffix("MP4") ? unit.bytes : stillBytes),
                    "archive_path": .string("/Volumes/RESPALDO/001_raw/video/2026/12/\(project)/\(name)"),
                    "work_path": path.hasSuffix("MP4") ? .string("/Volumes/EDICION/001_proyectos/estudio_raw/\(project)/\(name)") : .null,
                    "source_action": .string("release_verified")]))
            }
        }
        return .object(["id": .string("plan-demo"), "digest": .string("demo"), "archive_id": .string("a"), "work_id": .string("w"), "source_kind": .string("card"),
            "cleanup": .bool(true), "cleanup_profile": .string("sony_clips_then_format"), "work_delivery_status": .string("ready"),
            "destinations": json(#"{"a": {"root": "/Volumes/RESPALDO", "prefix": "001_raw", "role": "archive"}, "w": {"root": "/Volumes/EDICION", "prefix": "001_proyectos", "role": "work"}}"#),
            "files": .array(preview.map { .object(["path": $0["source"], "stamp": .object(["size": $0["bytes"]])]) }), "preview": .array(preview),
            "units": .array(units.map { .object(["id": .string($0.id), "project": .string($0.project.isEmpty ? "mercado-nocturno" : $0.project),
                                                 "kind": .string("camera_bundle"), "paths": .array($0.paths.map { .string($0) })]) })])
    }

    /// What each picture shows; all of them are drawn here, never a photo.
    private enum Scene { case market, workshop, road }

    static func writePictures() throws {
        func write(_ scene: Scene, _ index: Int, to url: URL) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try NSBitmapImageRep(cgImage: picture(scene, index)).representation(using: .jpeg, properties: [.compressionFactor: 0.85])?.write(to: url)
        }
        for (index, unit) in units().enumerated() {
            try write(unit.project.isEmpty ? .market : .workshop, index, to: card.appendingPathComponent(unit.id + ".JPG"))
            try Data(unit.id.utf8).write(to: card.appendingPathComponent(unit.id + ".MP4"))
        }
        for (index, scene) in [Scene.market, .workshop, .workshop, .road, .market, .workshop, .road].enumerated() {
            try write(scene, index + 20, to: previews.appendingPathComponent("p\(index).jpg"))
        }
        for (index, capture) in captures.enumerated() {
            try write(.workshop, index + 40, to: URL(fileURLWithPath: capture["path"].string).appendingPathComponent("screen.jpg"))
        }
    }

    /// Three frames side by side, as `CapturePreviews` makes them.
    private static func strip(_ index: Int) -> CGImage {
        let context = CGContext(data: nil, width: 1440, height: 270, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for place in 0..<3 { context.draw(picture(.workshop, index + place), in: CGRect(x: place * 480, y: 0, width: 480, height: 270)) }
        return context.makeImage()!
    }

    private static func picture(_ scene: Scene, _ index: Int) -> CGImage {
        let width = 960, height = 540, w = CGFloat(width), h = CGFloat(height)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func color(_ hue: CGFloat, _ saturation: CGFloat, _ value: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
            NSColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: value, alpha: alpha).usingColorSpace(.sRGB)!.cgColor
        }
        // A fixed sequence, so the same clip always looks the same.
        var seed = UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
        func random(_ range: ClosedRange<CGFloat>) -> CGFloat {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(seed % 1000) / 1000
        }
        if scene == .workshop {
            // A wall with a window, a table and a row of pots.
            let wall = random(0.05...0.12)
            context.setFillColor(color(wall, 0.32, random(0.62...0.8))); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let x = random(80...560)
            context.setFillColor(color(0.55, 0.22, 0.95)); context.fill(CGRect(x: x, y: h * 0.45, width: 260, height: h * 0.42))
            context.setFillColor(color(wall, 0.5, 0.35))
            for bar in [0, 126, 252] { context.fill(CGRect(x: x + CGFloat(bar), y: h * 0.45, width: 8, height: h * 0.42)) }
            context.fill(CGRect(x: x - 14, y: h * 0.43, width: 288, height: 12))
            context.setFillColor(color(0.06, 0.55, 0.36)); context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.24))
            for pot in 0..<(5 + index % 3) {
                let width = random(60...120), height = random(70...170), left = 40 + CGFloat(pot) * 135
                context.setFillColor(color(random(0.02...0.1), random(0.35...0.7), random(0.45...0.92)))
                context.addPath(CGPath(roundedRect: CGRect(x: left, y: h * 0.2, width: width, height: height), cornerWidth: width * 0.4, cornerHeight: height * 0.3, transform: nil)); context.fillPath()
                context.fill(CGRect(x: left + width * 0.3, y: h * 0.2 + height - 6, width: width * 0.4, height: 18))
            }
            return context.makeImage()!
        }
        if scene == .road {
            // Day, a sun, three ranges and the road to them.
            context.setFillColor(color(0.55, 0.3, 0.96)); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.setFillColor(color(0.13, 0.35, 1)); context.fillEllipse(in: CGRect(x: random(120...760), y: h * 0.7, width: 90, height: 90))
            for range in 0..<3 {
                let base = h * (0.62 - CGFloat(range) * 0.14)
                context.setFillColor(color(0.5 - CGFloat(range) * 0.09, 0.3 + CGFloat(range) * 0.12, 0.72 - CGFloat(range) * 0.14))
                context.move(to: .zero)
                for step in 0...8 { context.addLine(to: CGPoint(x: w * CGFloat(step) / 8, y: base + random(-50...50))) }
                context.addLine(to: CGPoint(x: w, y: 0)); context.closePath(); context.fillPath()
            }
            context.setFillColor(color(0.08, 0.15, 0.4))
            context.addLines(between: [CGPoint(x: w * 0.3, y: 0), CGPoint(x: w * 0.7, y: 0), CGPoint(x: w * 0.53, y: h * 0.3), CGPoint(x: w * 0.51, y: h * 0.3)]); context.fillPath()
            return context.makeImage()!
        }
        // A night market: a warm row of stalls under a string of bulbs.
        let dusk = 0.62 + CGFloat(index % 4) * 0.045
        let sky = CGGradient(colorsSpace: nil, colors: [color(dusk + 0.38, 0.62, 0.86), color(dusk + 0.12, 0.55, 0.45), color(dusk, 0.7, 0.16)] as CFArray, locations: [0, 0.4, 1])!
        context.drawLinearGradient(sky, start: CGPoint(x: 0, y: h * 0.3), end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation])
        for layer in 0..<2 {
            context.setFillColor(color(dusk, 0.5, 0.22 - CGFloat(layer) * 0.08))
            context.move(to: .zero)
            for step in 0...8 { context.addLine(to: CGPoint(x: w * CGFloat(step) / 8, y: h * (0.5 - CGFloat(layer) * 0.09) + random(-30...30))) }
            context.addLine(to: CGPoint(x: w, y: 0)); context.closePath(); context.fillPath()
        }
        context.setFillColor(color(0.07, 0.45, 0.13)); context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.2))
        let stalls = 2 + index % 4, span = w / CGFloat(stalls)
        for stall in 0..<stalls {
            let x = span * CGFloat(stall) + 14, width = span - 28, top = h * random(0.46...0.6), hue = random(0...1)
            context.setFillColor(color(0.1, 0.5, 0.95, 0.9)); context.fill(CGRect(x: x + 8, y: h * 0.2, width: width - 16, height: top - h * 0.2))
            context.setFillColor(color(0.06, 0.6, 0.3)); context.fill(CGRect(x: x, y: h * 0.12, width: width, height: h * 0.16))
            let stripes = max(4, Int(width / 34))
            for stripe in 0..<stripes {
                context.setFillColor(stripe % 2 == 0 ? color(hue, 0.65, 0.85) : color(0.1, 0.08, 0.96))
                context.fill(CGRect(x: x + width * CGFloat(stripe) / CGFloat(stripes), y: top, width: width / CGFloat(stripes) + 1, height: h * 0.09))
            }
            for _ in 0..<5 {
                context.setFillColor(color(random(0...0.35), 0.75, 0.9))
                let size = random(16...30); context.fillEllipse(in: CGRect(x: x + random(10...max(11, width - 40)), y: h * 0.27, width: size, height: size))
            }
        }
        for bulb in 0..<14 {
            let x = w * (CGFloat(bulb) + 0.5) / 14, y = h * 0.8 - 26 * sin(.pi * x / w)
            context.setFillColor(color(0.12, 0.5, 1, 0.25)); context.fillEllipse(in: CGRect(x: x - 16, y: y - 16, width: 32, height: 32))
            context.setFillColor(color(0.13, 0.25, 1)); context.fillEllipse(in: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
        }
        return context.makeImage()!
    }

    // MARK: Discos and Acumulados

    static func showDisks(_ model: Model) {
        func folder(_ name: String, _ gb: Double, _ safety: [String: Double], kind: String = "", opaque: Bool = false) -> JSONValue {
            .object(["path": .string(name), "name": .string(name), "files": .integer(Int64(gb * 40)), "allocated": .number(gb * 1e9), "bytes": .number(gb * 1e9),
                     "kind": .string(kind), "opaque": .bool(opaque), "kinds": .object(["video": .number(gb * 0.8e9), "audio": .number(gb * 0.2e9)]),
                     "safety": .object(safety.mapValues { .number($0 * 1e9) })])
        }
        model.storageFixture = true
        var work = json(#"""
        {"id": "w", "name": "EDICION", "role": "work", "root": "/Volumes/EDICION", "online": true, "indexed": true, "observed": false, "files": 18240,
         "allocated": 445e9, "fs_total": 1000e9, "fs_free": 420e9, "uncounted": 2e9, "unreadable": 0, "samples": [],
         "safety": {"only_here": 96e9, "probable": 44e9, "unknown": 60e9, "verified": 215e9, "derived": 30e9},
         "kinds": {"video": 310e9, "image": 40e9, "audio": 35e9, "editable": 40e9, "other": 20e9}}
        """#).object
        work["indexed_at"] = .string(ISO8601DateFormatter().string(from: Date().addingTimeInterval(-2 * 3600)).replacingOccurrences(of: "Z", with: ".000Z"))
        model.storageTargets = [.object(work),
            json(#"{"id": "a", "name": "RESPALDO", "role": "archive", "root": "/Volumes/RESPALDO", "online": true, "indexed": true, "observed": false, "fs_total": 5e12, "fs_free": 1.8e12}"#),
            json(#"{"id": "s", "name": "SONIDO", "role": "work", "root": "/Volumes/SONIDO", "online": false, "indexed": true, "observed": false, "fs_total": 1e12, "fs_free": 6.4e11}"#)]
        model.storageTargetID = "w"; model.storagePath = ""; model.storageSelection = "mercado-nocturno"; model.storageError = ""
        model.storageTree = .object(["name": .string("EDICION"), "allocated": .number(445e9), "rest": .number(4e9), "safety": model.storageTargets[0]["safety"],
            "files": json(#"[{"path": "entrevista-vera_corte.mov", "name": "entrevista-vera_corte.mov", "allocated": 12e9, "kind": "video", "state": "verified", "copy": {"volume": "RESPALDO", "path": "001_raw/video/entrevista-vera_corte.mov", "origin": "computed"}}]"#),
            "folders": .array([folder("mercado-nocturno", 130, ["only_here": 56, "verified": 60, "derived": 14]), folder("taller-de-ceramica", 110, ["verified": 100, "derived": 10]),
                               folder("sin-ordenar", 60, ["unknown": 60]), folder("sesion-acustica", 55, ["verified": 55]), folder("finales", 44, ["probable": 44]),
                               folder("ruta-costera", 28, ["only_here": 28]), folder("mercado.fcpbundle", 6, ["derived": 6], kind: "editable", opaque: true)])])
    }

    static let accumulations: JSONValue = {
        let rows: [(id: String, path: String, rule: String, label: String, gb: Double, used: String, regenerates: String, cost: String)] = [
            ("r1", "/Users/demo/code/editor/target", "rust-target", "Rust target/", 36, "2026-10-02", "yes", "Se recompila; horas en release"),
            ("m1", "/Users/demo/.cache/modelos", "model-cache", "Modelos y cachés de ML", 12, "2026-09-11", "yes", "Se vuelven a descargar"),
            ("n1", "/Users/demo/code/sitio/node_modules", "node-modules", "node_modules/", 1.8, "2026-12-18", "yes", "npm install (red)"),
            ("n2", "/Users/demo/code/sitio-anterior/node_modules", "node-modules", "node_modules/", 1.1, "2026-07-01", "yes", "npm install (red)"),
            ("x1", "/Users/demo/Library/Developer/Xcode/DerivedData", "xcode-derived", "Xcode DerivedData", 9.4, "2026-11-22", "yes", "Se recompila")]
        func bytes(_ gb: Double) -> JSONValue { .integer(Int64(gb * 1e9)) }
        func total(_ ids: [String]) -> JSONValue { bytes(rows.filter { ids.contains($0.id) }.reduce(0) { $0 + $1.gb }) }
        func pick(_ id: String, _ ids: [String]) -> JSONValue {
            .object(["id": .string(id), "ids": .array(ids.map { .string($0) }), "findings": .integer(Int64(ids.count)), "bytes": total(ids),
                     "held_in_use": json(#"{"findings": 0, "bytes": 0}"#), "confirmations": .integer(1)])
        }
        var groups: [JSONValue] = []
        for rule in ["rust-target", "model-cache", "xcode-derived", "node-modules"] {
            let mine = rows.filter { $0.rule == rule }
            groups.append(.object(["rule": .string(rule), "kind": .string(rule), "label": .string(mine[0].label), "regenerates": .string("yes"), "cost_note": .string(mine[0].cost),
                "action": .string("trash"), "confirmations": .integer(1), "bytes": total(mine.map(\.id)), "findings": .integer(Int64(mine.count)), "ids": .array(mine.map { .string($0.id) })]))
        }
        return .object(["state": .string("ok"), "scanned_at": .string("2026-12-20T09:00:00Z"), "kinds": .null, "history": .array([]), "libraries": .array([]), "settings": .object([:]), "analysis_kinds": .array([]),
            "volumes": json(#"[{"mount": "/", "label": "Macintosh HD", "internal": true, "free_bytes": 98e9, "total_bytes": 494e9, "min_free_bytes": 21474836480, "almost_full": false, "accumulated": {"bytes": 60.3e9}}]"#),
            "summary": .object(["bytes": total(rows.map(\.id)), "findings": .integer(Int64(rows.count))]),
            "findings": .array(rows.map { row in .object(["id": .string(row.id), "path": .string(row.path), "rule": .string(row.rule), "kind": .string(row.rule), "label": .string(row.label),
                "bytes_on_disk": bytes(row.gb), "last_used_at": .string(row.used + "T10:00:00Z"), "regenerates": .string(row.regenerates), "action": .string("trash"),
                "confirmations": .integer(1), "cost_note": .string(row.cost), "repo": .null]) }),
            "plan": .object(["groups": .array(groups), "in_use_days": .integer(14),
                             "selections": .array([pick("regenerable_caches", ["r1", "n2", "x1"]), pick("hidden_downloads", ["m1"]), pick("everything", rows.map(\.id))])])])
    }()

    // MARK: Closeout

    static let closureCandidates: [JSONValue] = [("pan-de-elote_final.mov", "horizontal", true), ("pan-de-elote_vertical_1.mov", "vertical", true),
                                                 ("pan-de-elote_vertical_2.mov", "vertical", false), ("pan-de-elote_vertical_3.mov", "vertical", false),
                                                 ("pan-de-elote_miniatura.jpg", "thumbnail", true)].map { name, role, published in
        .object(["volume_id": .string("w"), "volume": .string("EDICION"), "path": .string("002_finales/estudio/" + name), "role": .string(role),
                 "published": .bool(published), "suggested": .bool(true)])
    }

    // MARK: The engine's answers

    private static let tray = json(#"""
    {"migration": {"state": "done"}, "note_links": [{"url": "https://example.com/permisos-de-grabacion", "saved": "", "from": {"app": "navi", "id": "n2", "kind": "note", "title": "Permisos del mercado", "excerpt": "Pedir permiso antes del viernes", "created_at": "2026-12-19T17:20:00Z", "source": {"trigger": "ui"}}}],
     "facets": {"kinds": {"note": 4, "link": 2, "idea": 1, "sound": 1}, "profiles": ["estudio"], "projects": ["mercado-nocturno", "taller-de-ceramica"], "apps": ["nuun", "navi", "stalker", "soundbender"]},
     "items": [
      {"app": "nuun", "id": "n1", "kind": "note", "own": true, "title": "", "text": "Abrir con el plano de los focos encendiéndose y dejar el ambiente cinco segundos.", "tags": ["montaje"], "pinned": true, "project": "mercado-nocturno", "profile_id": "estudio", "created_at": "2026-12-20T20:41:00Z", "source": {"trigger": "ui"}},
      {"app": "navi", "id": "n2", "kind": "note", "own": false, "title": "Permisos del mercado", "text": "Pedir permiso antes del viernes. Formulario: https://example.com/permisos-de-grabacion", "tags": ["source:mobile"], "project": "mercado-nocturno", "created_at": "2026-12-19T17:20:00Z", "source": {"trigger": "ui"}, "urls": ["https://example.com/permisos-de-grabacion"]},
      {"app": "nuun", "id": "l1", "kind": "link", "own": true, "title": "Biblioteca de ambientes", "url": "https://example.com/ambientes", "urls": ["https://example.com/ambientes"], "favorite": true, "tags": ["sonido"], "created_at": "2026-12-18T12:10:00Z", "source": {"trigger": "ui"}},
      {"app": "stalker", "id": "i1", "kind": "idea", "own": false, "title": "Serie corta: oficios de noche", "text": "Tres capítulos de dos minutos.", "tags": [], "project": "", "created_at": "2026-12-18T10:02:00Z", "source": {"trigger": "hotkey"}},
      {"app": "navi", "id": "n3", "kind": "note", "own": false, "title": "", "text": "La arcilla seca mejor si la grabamos por la mañana, con la ventana abierta.", "voice": true, "duration_s": 14, "tags": ["source:mobile"], "project": "taller-de-ceramica", "created_at": "2026-12-17T09:15:00Z", "source": {"trigger": "voice"}},
      {"app": "soundbender", "id": "s1", "kind": "sound", "own": false, "title": "Campana del puesto de pan", "tags": ["ambiente"], "project": "mercado-nocturno", "created_at": "2026-12-16T21:30:00Z", "source": {"trigger": "midi"}},
      {"app": "nuun", "id": "l2", "kind": "link", "own": true, "title": "Hornos de leña, referencia", "url": "https://example.com/hornos", "urls": ["https://example.com/hornos"], "tags": [], "project": "taller-de-ceramica", "created_at": "2026-12-15T08:44:00Z", "source": {"trigger": "ui"}},
      {"app": "nuun", "id": "n4", "kind": "note", "own": true, "title": "", "text": "Comprar otra tarjeta de 128 GB.", "done": true, "tags": [], "created_at": "2026-12-12T18:00:00Z", "source": {"trigger": "menu"}}]}
    """#)

    static let code: JSONValue = {
        let now = Date().timeIntervalSince1970
        func repo(_ name: String, _ state: String, ahead: Int64 = 0, behind: Int64 = 0, changes: Int64 = 0, days: Double, _ subject: String) -> JSONValue {
            .object(["name": .string(name), "path": .string("/Users/demo/code/" + name), "branch": .string("main"), "state": .string(state), "service": .string("github"),
                     "ahead": .integer(ahead), "behind": .integer(behind), "staged": .integer(0), "unstaged": .integer(changes), "untracked": .integer(0),
                     "last_fetch": .number(now - 3600), "last_commit": .object(["time": .number(now - days * 86_400), "subject": .string(subject)])])
        }
        return .object(["repos": .array([repo("sitio", "dirty", changes: 3, days: 0.2, "Portada con el mercado"), repo("editor", "ahead", ahead: 2, days: 1, "Subtítulos por palabra"),
                                         repo("plantillas", "behind", behind: 1, days: 6, "Rótulos nuevos")])])
    }()

    /// The recipe's flows as the engine would answer them: read from its own template in this checkout, not copied here.
    private static let recipe: JSONValue = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
        let file = root.appendingPathComponent("engine/crates/nuun-recipe/template.json")
        guard let data = try? Data(contentsOf: file), let value = try? JSONValue.parse(data) else { fatalError("QA demo: no recipe in \(file.path)") }
        return .object(value.object.merging(["flows": .array(flows(value["flows"].array))]) { $1 })
    }()
    private static let filteredGraph = json(#"{"nodes": ["card", "assign", "archive", "type", "work", "clean_card", "edit"], "edges": [["card", "assign"], ["assign", "archive"], ["assign", "type"], ["type", "work"], ["archive", "clean_card"], ["work", "clean_card"], ["clean_card", "edit"]]}"#)
    /// What `nuun_recipe::variants` adds to each block, only for the demo, and one person's variant of the first flow.
    private static func flows(_ declared: [JSONValue]) -> [JSONValue] {
        let type = json(#"{"id": "type", "kind": "filter", "symbol": "line.3.horizontal.decrease.circle", "title": "Filtro por tipo", "detail": "Qué llega a la copia para editar", "step": "automatic", "off": false, "removable": true, "editable": ["audio", "photo", "photos", "video"], "options": {"video": true, "photo": true, "audio": true, "photos": "both"}}"#)
        func dressed(_ flow: JSONValue, _ own: [String: [String: JSONValue]], _ extra: [String: JSONValue]) -> JSONValue {
            let source = FlowRules.blocks(flow).first?["id"].string ?? ""
            let plannable = ["card", "stalker"].contains(source)
            var stages = flow["stages"].array.map { stage in
                JSONValue.array(stage.array.map { block in
                    var options: [String: JSONValue] = [:]
                    if plannable && block["kind"].string == "copy" {
                        options["volume"] = .null
                        if block["disk"].string != "archive" { options.merge(["off": .bool(false), "start": .string("all"), "absent": .string("defer")]) { $1 } }
                    } else if plannable && block["id"].string == "clean_card" { options = ["off": .bool(false), "start": .bool(true)] }
                    let editable = options.keys.sorted().map(JSONValue.string)
                    options.merge(own[block["id"].string] ?? [:]) { $1 }
                    return .object(block.object.merging(["options": .object(options), "editable": .array(editable), "off": options["off"] ?? .bool(false)]) { $1 })
                })
            }
            // The engine writes the stages of a flow connected its own way from its graph.
            if extra["own_graph"] != nil {
                stages.insert(.array([.object(type.object.merging(["options": .object(type["options"].object.merging(own["type"] ?? [:]) { $1 })]) { $1 })]), at: 2)
            }
            var made: [String: JSONValue] = ["stages": .array(stages), "plannable": .bool(plannable), "layout": .object([:])]
            if source == "card" && extra["base"] == nil { made["library"] = .array(stages.flatMap(\.array) + [type]) }
            return .object(flow.object.merging(made) { $1 }.merging(extra) { $1 })
        }
        let own: [String: [String: JSONValue]] = ["work": ["absent": .string("wait")], "clean_card": ["off": .bool(true)], "type": ["photo": .bool(false), "audio": .bool(false)]]
        let wedding = dressed(declared[0], own, [
            "id": .string("v-demo"), "base": .string("camera"), "title": .string("Bodas"), "revision": .integer(2), "active": .bool(false),
            "blocks": .object(own.mapValues(JSONValue.object)), "own_graph": filteredGraph, "defaults": .object(["profile": .string("nu9ve")]),
            "history": .array([.object(["revision": .integer(1), "title": .string("Bodas")])]),
        ])
        return declared.map { dressed($0, [:], ["active": .bool(true)]) } + [wedding]
    }

    /// Reads get the demo; anything else is refused and named in the log, so a screen that asks for more is seen.
    static func answers() -> EngineDouble.Answer {
        let known: [String: JSONValue] = [
            "items_inbox": tray, "recipe": recipe, "code_projects": code, "code_projects_accumulations": .object([:]),
            "storage_accumulations": accumulations, "storage_overview": .object(["targets": .array([]), "running": .null]),
            "suite_device": json(#"{"state": "ok", "device": {"name": "Mac del estudio"}}"#), "suite_suggestions": .object(["suggestions": .array([])]),
            "conversations_status": .object([:]), "project_keys": .object([:]), "project_picks": .object(["projects": .array(projects)]),
            "suite_profiles": .object([:]), "save_all_review": .object([:]),
            "internal_space": json(#"{"internal": true, "total_bytes": 494000000000, "free_bytes": 182000000000, "min_free_bytes": 21474836480, "almost_full": false, "index_fits": true}"#),
        ]
        let more = JSONValue.object(["node": .string("type"), "from": .null, "to": .null, "graph": filteredGraph])
        let targets = json(#"{"card": ["archive", "clean_card", "edit"], "assign": ["clean_card", "edit"], "archive": ["edit"]}"#)
        return { method, params in
            if let answer = known[method] { return answer }
            if method == "flow_check" {
                // The filter fits in a flow that does not have it; the engine's own answer has every place.
                let bare = params["flow"]?["graph"] == .null
                return .object(["problems": .array([]), "additions": .array(bare ? [more] : []), "targets": targets])
            }
            if method == "flow_layout" { return .object(["id": params["id"] ?? .null]) }
            if method == "project_preview" { return .object(["name": params["name"] ?? .null]) }
            print("QA screens: no demo answer for \(method)")
            throw CancellationError()
        }
    }

    // MARK: Suite: lights and controller maps

    static let lights: (inventory: LightsInventory, view: LightsView) = {
        func decode<T: Decodable>(_ type: T.Type, _ text: String) -> T {
            do { return try JSONDecoder().decode(type, from: Data(text.utf8)) } catch { fatalError("QA demo lights: \(error)") }
        }
        return (decode(LightsInventory.self, #"""
        {"revision": 1, "bridges": [], "groups": [], "scenes": [], "holds": {}, "protocols": [], "fixtures": [
          {"id": "hue:techo", "brand": "hue", "name": "Techo", "capabilities": ["on", "brightness", "temperature"], "reachable": true, "state": {"on": true, "brightness": 80, "mirek": 366}, "preview": "#ffc58f"},
          {"id": "hue:pie", "brand": "hue", "name": "Lámpara de pie", "capabilities": ["on", "brightness", "color"], "reachable": true, "state": {"on": true, "brightness": 60, "xy": [0.6, 0.3]}, "preview": "#ff7a50"},
          {"id": "hue:escritorio", "brand": "hue", "name": "Escritorio", "capabilities": ["on", "brightness", "color"], "reachable": true, "state": {"on": false}, "preview": null}]}
        """#), decode(LightsView.self, #"""
        {"favorites": ["relax", "grabar"], "own": [], "chosen": [], "suite": ["leer"], "missing": [],
         "transitions": [{"id": "cut", "title": "Corte", "ms": 0}, {"id": "slow", "title": "Lenta", "ms": 3000}],
         "looks": [{"id": "relax", "title": "Relax", "layer": "suite", "color": "#ff8800", "states": []}, {"id": "grabar", "title": "Grabar", "layer": "suite", "color": "#ff4040", "states": []},
                   {"id": "leer", "title": "Leer", "layer": "suite", "color": "#ffe0b0", "states": []}]}
        """#))
    }()

    static func writeControllers(_ folder: URL) throws {
        func map(_ mappings: String, zones: String = "") -> String {
            #"{"schemaVersion":1,"enabled":true,"devices":[{"match":"Launchpad Pro","profile":"novation-launchpad-pro","mappings":[\#(mappings)],"zones":[\#(zones)]}]}"#
        }
        let maps = ["stalker": map(#"{"control":"left-8","action":"recording.toggle"},{"control":"left-7","action":"marker.add"}"#, zones: #"{"when":"recording","controls":["left-8"]}"#),
                    "soundbender": map(#"{"control":"pad-1-1","action":"pad.play","argument":"campana"},{"control":"pad-1-2","action":"pad.play","argument":"aplauso"},{"control":"pad-2-1","action":"pad.play","argument":"lluvia"}"#, zones: #"{"when":"always","controls":["left-8"]}"#),
                    "clipper": map(#"{"control":"pad-8-8","action":"clip.cut"},{"control":"pad-8-7","action":"clip.mark"}"#)]
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("_"), withIntermediateDirectories: true)
        for (app, text) in maps { try Data(text.utf8).write(to: folder.appendingPathComponent("_/\(app).json")) }
    }
}
#endif
