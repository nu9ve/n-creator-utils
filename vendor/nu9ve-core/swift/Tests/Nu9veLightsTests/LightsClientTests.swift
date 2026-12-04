import Darwin
import Foundation
import Testing
@testable import Nu9veLights

/// A fake agent: the `suite` engine's socket and its registry record, answering one frame per connection
/// with what `answer` says for each method, and keeping every request it got.
final class FakeAgent: @unchecked Sendable {
    let folder: URL
    let engines: URL
    let path: String
    private let listener: Int32
    private let lock = NSLock()
    private var requests: [[String: Any]] = []
    private let answer: @Sendable (String, [String: Any]) -> [String: Any]

    /// `answer` gives `["data": …]` or `["error": ["code": …, "message": …]]`.
    init(capabilities: [String] = ["devices_v1", "lights_v1"], startUS: Int64? = nil, socketMode: mode_t = 0o600,
         answer: @escaping @Sendable (String, [String: Any]) -> [String: Any]) throws {
        folder = URL(fileURLWithPath: "/tmp/nu9ve-lights-\(UUID().uuidString.prefix(8))", isDirectory: true)
        engines = folder.appendingPathComponent("engines")
        try FileManager.default.createDirectory(at: engines, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        path = folder.appendingPathComponent("suite.sock").path
        self.answer = answer
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        precondition(bound == 0 && listen(listener, 8) == 0)
        chmod(path, socketMode)
        let record: [String: Any] = [
            "contract": "nu9ve-registry/1", "app": "suite", "app_version": "0.4.0", "pid": Int(getpid()),
            "process_start_us": startUS ?? Self.ownStart(), "transport": ["kind": "unix", "path": path],
            "engine": ["contract": "nu9ve-engine/1", "protocol": "nu9ve-suite/1", "engine": "rust", "version": "0.4.0"],
            "capabilities": capabilities, "written_at": "2026-11-29T20:00:00Z"
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: engines.appendingPathComponent("suite.json"))
        Thread.detachNewThread { [self] in serve() }
    }

    static func ownStart() -> Int64 {
        var info = proc_bsdinfo()
        _ = proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        return Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)
    }

    private func serve() {
        while true {
            let fd = accept(listener, nil, nil)
            if fd < 0 { return }
            Thread.detachNewThread { [self] in
                defer { close(fd) }
                var header = [UInt8](repeating: 0, count: 4)
                guard recv(fd, &header, 4, MSG_WAITALL) == 4 else { return }
                let size = header.reduce(0) { $0 << 8 | Int($1) }
                var payload = [UInt8](repeating: 0, count: size)
                guard recv(fd, &payload, size, MSG_WAITALL) == size,
                      let m = try? JSONSerialization.jsonObject(with: Data(payload)) as? [String: Any] else { return }
                lock.withLock { requests.append(m) }
                var reply = answer(m["method"] as? String ?? "", m["params"] as? [String: Any] ?? [:])
                reply["id"] = m["id"]
                reply["ok"] = reply["error"] == nil
                let out = try! JSONSerialization.data(withJSONObject: reply)
                let n = out.count
                let frame = [UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] + [UInt8](out)
                _ = frame.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            }
        }
    }

    var received: [[String: Any]] { lock.withLock { requests } }
    func params(of method: String) -> [[String: Any]] {
        received.filter { $0["method"] as? String == method }.map { $0["params"] as? [String: Any] ?? [:] }
    }

    func stop() {
        shutdown(listener, SHUT_RDWR); close(listener)
        try? FileManager.default.removeItem(at: folder)
    }
}

func inventoryJSON() -> [String: Any] { [
    "contract": "nu9ve-lights/1", "revision": 7,
    "bridges": [["id": "hue:bridge:001788fffe123456", "brand": "hue", "model": "BSB002", "name": "Puente", "firmware": NSNull(), "state": "paired"]],
    "fixtures": [
        ["id": "hue:techo", "brand": "hue", "model": "LCA001", "firmware": "1.104.2", "name": "Techo",
         "capabilities": ["on", "brightness", "color", "temperature"], "room": "hue:room:sala", "bridge": "hue:bridge:001788fffe123456",
         "reachable": true, "state": ["on": true, "brightness": 80, "mirek": 366], "expected": ["brightness": 40],
         "preview": "#ffc58f", "writable": true],
        ["id": "kasa:8006A1", "brand": "kasa", "model": "KP125M(US)", "firmware": NSNull(), "name": "Letrero",
         "capabilities": ["switch"], "room": NSNull(), "bridge": NSNull(), "reachable": false, "state": [:],
         "preview": NSNull(), "needs_klap": true, "writable": false,
         "read_only": ["code": "needs_klap", "message": "Este Kasa usa KLAP: el agente todavía no sabe escribirlo."]]],
    "groups": [["id": "hue:room:sala", "name": "Sala", "members": ["hue:techo"]]],
    "scenes": [["id": "hue:scene:leer", "name": "Leer", "group": "hue:room:sala", "active": false]],
    "holds": ["rec": ["hue:techo"]],
    "protocols": [["name": "hue", "state": "ok"], ["name": "discovery", "state": "error",
                   "error": ["code": "local_network", "message": "Red local"]]]
] }

@Test func availabilityFollowsTheRecord() throws {
    let none = LightsClient(engines: URL(fileURLWithPath: "/tmp/nu9ve-lights-none-\(UUID().uuidString)"))
    #expect(!none.isAvailable)
    let agent = try FakeAgent { _, _ in ["data": [:]] }
    defer { agent.stop() }
    #expect(LightsClient(engines: agent.engines).isAvailable)
    // A record whose process started at another time is from a process that is gone.
    let stale = try FakeAgent(startUS: FakeAgent.ownStart() - 1) { _, _ in ["data": [:]] }
    defer { stale.stop() }
    #expect(!LightsClient(engines: stale.engines).isAvailable)
    // An agent before 0.4.0 serves no lights.
    let old = try FakeAgent(capabilities: ["devices_v1", "surface_v1"]) { _, _ in ["data": [:]] }
    defer { old.stop() }
    #expect(!LightsClient(engines: old.engines).isAvailable)
    #expect(LightsClient.enginesFolder(environment: ["NU9VE_ENGINES_DIR": "relative"]) == nil)
    #expect(LightsClient.enginesFolder(environment: ["NU9VE_ENGINES_DIR": "/x/engines"])?.path == "/x/engines")
}

@Test func readsTheInventory() async throws {
    let agent = try FakeAgent { method, _ in method == "lights" ? ["data": inventoryJSON()] : ["error": ["code": "not_found", "message": ""]] }
    defer { agent.stop() }
    let lights = LightsClient(engines: agent.engines)
    let all = try await lights.inventory()
    #expect(all.revision == 7)
    #expect(all.fixture("hue:techo")?.state == LightState(on: true, brightness: 80, mirek: 366))
    #expect(all.fixture("hue:techo")?.preview == "#ffc58f")
    #expect(all.fixture("kasa:8006A1")?.needsKlap == true)
    // The state is what the device said; what is on its way is apart, and `shown` merges both.
    #expect(all.fixture("hue:techo")?.shown == LightState(on: true, brightness: 40, mirek: 366))
    #expect(all.fixture("kasa:8006A1")?.writable == false)
    #expect(all.fixture("kasa:8006A1")?.readOnly?.code == "needs_klap")
    #expect(all.holds["rec"] == ["hue:techo"])
    #expect(all.localNetworkRefused)
    #expect(all.scenes.first?.id == "hue:scene:leer")
}

@Test func sendsLooksStatesAndHolds() async throws {
    let agent = try FakeAgent { method, _ in
        let result: [String: Any] = ["transition_ms": 300, "queued": ["hue:techo"], "unreachable": [],
                                     "skipped": [["target": "kasa:a1b2", "reason": "unsupported", "code": "needs_klap",
                                                  "message": "Este Kasa usa KLAP: el agente todavía no sabe escribirlo."]],
                                     "look": "recording", "scene": NSNull()]
        return switch method {
        case "lights_look_set", "lights_set": ["data": result]
        case "lights_look_release": ["data": ["hold": "rec", "transition_ms": 3000, "restored": [], "kept": ["hue:techo"], "queued": []]]
        case "lights_looks": ["data": ["favorites": ["recording"], "own": ["dim"], "chosen": [], "suite": ["relax"], "missing": [],
                                       "looks": [["id": "recording", "title": "Grabación", "layer": "suite", "color": "#ff2020", "states": []],
                                                 ["id": "dim", "title": "Tenue", "layer": "app"],
                                                 ["id": "relax", "title": "Relax", "layer": "suite"]],
                                       "transitions": [["id": "cut", "title": "Corte", "ms": 0]]]]
        default: ["error": ["code": "link_button", "message": "Pulsa el botón del puente Hue."]]
        }
    }
    defer { agent.stop() }
    let lights = LightsClient(engines: agent.engines)
    let view = try await lights.looks(app: "demo", profileID: "estudio")
    #expect(view.ordered.map(\.id) == ["recording", "dim", "relax"])
    #expect(view.look("recording")?.color == "#ff2020")
    let r = try await lights.setLook("recording", app: "demo", transition: .fast, hold: "rec")
    #expect(r.queued == ["hue:techo"] && r.transitionMS == 300)
    // What the agent could not write comes back with its reason, to show it unchanged.
    #expect(r.skipped == [LightsSkip(target: "kasa:a1b2", reason: "unsupported", code: "needs_klap",
                                     message: "Este Kasa usa KLAP: el agente todavía no sabe escribirlo.")])
    _ = try await lights.set("hue:room:sala", LightState(on: true, brightness: 40), transition: .milliseconds(1200))
    _ = try await lights.recall(scene: "hue:scene:leer", hold: "lectura")
    let back = try await lights.release(hold: "rec")
    #expect(back.kept == ["hue:techo"])
    let looks = agent.params(of: "lights_look_set")
    #expect(looks[0]["look"] as? String == "recording" && looks[0]["hold"] as? String == "rec")
    #expect(looks[0]["transition"] as? String == "fast" && looks[0]["app"] as? String == "demo")
    #expect(looks[1]["scene"] as? String == "hue:scene:leer" && looks[1]["look"] == nil)
    let set = agent.params(of: "lights_set")[0]
    #expect(set["transition"] as? Int == 1200)
    #expect((set["state"] as? [String: Any])?["brightness"] as? Double == 40)
    #expect(agent.params(of: "lights_looks")[0]["profile_id"] as? String == "estudio")
    // The agent's errors keep their code.
    await #expect(throws: LightsError(code: "link_button", message: "Pulsa el botón del puente Hue.")) {
        try await lights.pair(bridge: "hue:bridge:001788fffe123456")
    }
}

@Test func theLibraryGoesThroughTheAgent() async throws {
    let agent = try FakeAgent { method, params in
        switch method {
        case "lights_library": ["data": ["layer": params["layer"] ?? "", "document": ["contract": "nu9ve-lights/1", "layer": "suite", "looks": []], "problem": NSNull()]]
        case "lights_library_write": ["data": ["written": true, "revision": 9]]
        default: ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let lights = LightsClient(engines: agent.engines)
    let (document, problem) = try await lights.library(.suite)
    #expect(problem == nil)
    let doc = try #require(document.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
    #expect(doc["layer"] as? String == "suite")
    try await lights.writeLibrary(.profile("estudio", app: "demo"), document: Data(#"{"contract":"nu9ve-lights/1","layer":"profile","app":"demo","looks":[]}"#.utf8))
    let w = agent.params(of: "lights_library_write")[0]
    #expect(w["layer"] as? String == "profile" && w["profile_id"] as? String == "estudio" && w["app"] as? String == "demo")
    #expect((w["document"] as? [String: Any])?["layer"] as? String == "profile")
    await #expect(throws: LightsError.self) { try await lights.writeLibrary(.suite, document: Data("[]".utf8)) }
}

@Test func watchFollowsEventsAndResets() async throws {
    final class Counter: @unchecked Sendable {
        let lock = NSLock()
        var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }
    let counter = Counter()
    let agent = try FakeAgent { method, params in
        switch method {
        case "lights": return ["data": inventoryJSON()]
        case "lights_events":
            let n = counter.next()
            let after = (params["after"] as? NSNumber)?.intValue ?? 0
            if n == 1 {
                usleep(100_000)   // the agent waits until something changes
                return ["data": ["revision": after + 1, "reset": false, "events": [
                    ["seq": after + 1, "type": "state", "fixture": "hue:techo", "state": ["on": false], "expected": true]]]]
            }
            if n == 2 { return ["data": ["revision": 99, "reset": true, "events": []]] }
            usleep(200_000)
            return ["data": ["revision": after, "reset": false, "events": [] as [Any]]]
        default: return ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let lights = LightsClient(engines: agent.engines)
    var seen: [String] = []
    for await update in lights.watch() {
        switch update {
        case .inventory(let i): seen.append("inventory \(i.revision)")
        case .events(let e): seen.append("events \(e.map(\.type).joined()) \(e.first?.expected == true)")
        case .unavailable: seen.append("unavailable")
        }
        if seen.count == 3 { break }
    }
    #expect(seen == ["inventory 7", "events state true", "inventory 7"])
    let events = agent.params(of: "lights_events")
    #expect(events[0]["after"] as? Int == 7)
    #expect((events[0]["wait_ms"] as? Int ?? 0) > 0)
}

@Test func refusesASocketOthersCanOpen() async throws {
    let agent = try FakeAgent(socketMode: 0o666) { _, _ in ["data": inventoryJSON()] }
    defer { agent.stop() }
    do {
        _ = try await LightsClient(engines: agent.engines).inventory()
        Issue.record("an open socket was used")
    } catch let e as LightsError {
        #expect(e.code == "unsafe_endpoint")
    }
    #expect(agent.received.isEmpty)
}

@Test func withoutTheAgentWatchSaysSo() async throws {
    let lights = LightsClient(engines: URL(fileURLWithPath: "/tmp/nu9ve-lights-none-\(UUID().uuidString)"))
    for await update in lights.watch(retry: .milliseconds(10)) {
        guard case .unavailable(let e) = update else { Issue.record("\(update)"); break }
        #expect(e?.code == "engine_unavailable")
        break
    }
}
