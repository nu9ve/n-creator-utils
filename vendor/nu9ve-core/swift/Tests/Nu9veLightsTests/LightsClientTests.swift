import Darwin
import Foundation
import Testing
@testable import Nu9veLights
import Nu9veLightsTesting

/// The published fake agent, under the name these tests used.
typealias FakeAgent = FakeLightsAgent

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
    let stale = try FakeAgent(startUS: FakeAgent.ownStartUS() - 1) { _, _ in ["data": [:]] }
    defer { stale.stop() }
    #expect(!LightsClient(engines: stale.engines).isAvailable)
    // An agent before 0.4.0 serves no lights.
    let old = try FakeAgent(capabilities: ["devices_v1", "surface_v1"]) { _, _ in ["data": [:]] }
    defer { old.stop() }
    #expect(!LightsClient(engines: old.engines).isAvailable)
    #expect(LightsClient.enginesFolder(environment: ["NU9VE_ENGINES_DIR": "relative"]) == nil)
    #expect(LightsClient.enginesFolder(environment: ["NU9VE_ENGINES_DIR": "/x/engines"])?.path == "/x/engines")
    #expect(LightsClient.enginesFolder(environment: ["NU9VE_AGENT_DIR": "/x/agent"]) == nil)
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
                                       "looks": [["id": "recording", "title": "Grabación", "layer": "suite", "color": "#ff2020",
                                                  "states": [["target": "hue:room:sala", "state": ["on": true, "brightness": 100, "mirek": 233]],
                                                             ["target": "kasa:8006A1", "state": ["on": true]]]],
                                                 ["id": "dim", "title": "Tenue", "layer": "app"],
                                                 ["id": "relax", "title": "Relax", "layer": "suite", "scene": "hue:scene:leer"]],
                                       "transitions": [["id": "cut", "title": "Corte", "ms": 0]]]]
        default: ["error": ["code": "link_button", "message": "Pulsa el botón del puente Hue."]]
        }
    }
    defer { agent.stop() }
    let lights = LightsClient(engines: agent.engines)
    let view = try await lights.looks(app: "demo", profileID: "estudio")
    #expect(view.ordered.map(\.id) == ["recording", "dim", "relax"])
    #expect(view.look("recording")?.color == "#ff2020")
    // A look's states come with it, so an editor needs no read of the layer's file (§4).
    #expect(view.look("recording")?.states == [
        LightsLookState(target: "hue:room:sala", state: LightState(on: true, brightness: 100, mirek: 233)),
        LightsLookState(target: "kasa:8006A1", state: LightState(on: true))])
    #expect(view.look("relax")?.states == nil && view.look("relax")?.scene == "hue:scene:leer")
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
                    ["seq": after + 1, "type": "state", "fixture": "hue:techo", "state": ["on": false], "expected": true,
                     "preview": NSNull()]]]]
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
        case .events(let e):
            seen.append("events \(e.map(\.type).joined()) \(e.first?.expected == true) \(e.first?.previewSent == true)")
        case .unavailable: seen.append("unavailable")
        }
        if seen.count == 3 { break }
    }
    #expect(seen == ["inventory 7", "events state true true", "inventory 7"])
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

@Test func theFakeAgentGoesAwayCleanly() throws {
    let agent = try FakeLightsAgent { _, _ in ["data": [:]] }
    #expect(FileManager.default.fileExists(atPath: agent.engines.appendingPathComponent("suite.json").path))
    agent.stop()
    agent.stop()
    #expect(!FileManager.default.fileExists(atPath: agent.folder.path))
    #expect(!LightsClient(engines: agent.engines).isAvailable)
    // A socket path past 104 bytes is refused, not cut.
    let long = URL(fileURLWithPath: "/tmp/" + String(repeating: "x", count: 120), isDirectory: true)
    #expect(throws: POSIXError.self) { try FakeLightsAgent(folder: long) { _, _ in [:] } }
    try? FileManager.default.removeItem(at: long)
}

@Test func aStateEventSaysWhetherItBroughtItsColor() throws {
    func event(_ json: String) throws -> LightsEvent { try JSONDecoder().decode(LightsEvent.self, from: Data(json.utf8)) }
    let lit = try event(##"{"seq": 3, "type": "state", "fixture": "hue:techo", "state": {"mirek": 366}, "preview": "#ffc58f"}"##)
    #expect(lit.preview == "#ffc58f" && lit.previewSent)
    let off = try event(#"{"seq": 4, "type": "state", "fixture": "hue:techo", "state": {"on": false}, "preview": null}"#)
    #expect(off.preview == nil && off.previewSent)
    // An agent before 0.6.4: the app works the color out itself.
    let old = try event(#"{"seq": 5, "type": "state", "fixture": "hue:techo", "state": {"on": true}}"#)
    #expect(old.preview == nil && !old.previewSent)
    #expect(try event(#"{"seq": 6, "type": "inventory"}"#).fixture == nil)
}

@Test func editsTheSuiteGroupsThroughTheAgent() async throws {
    let agent = try FakeLightsAgent { method, params in
        switch method {
        case "lights_group_set": ["data": ["group": (params["group"] as? [String: Any])?["id"] ?? "", "created": true, "revision": 3]]
        case "lights_group_delete": ["error": ["code": "in_use", "message": "Lo usan estos looks: suite.json:trabajo."]]
        case "lights_groups_order": ["data": ["order": params["order"] ?? [], "revision": 4]]
        default: ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let lights = LightsClient(engines: agent.engines)
    let created = try await lights.setGroup(id: "suite:group:estudio", title: "Estudio", members: ["hue:techo", "kasa:8006A1"])
    #expect(created)
    let group = try #require(agent.params(of: "lights_group_set").first?["group"] as? [String: Any])
    #expect(group["members"] as? [String] == ["hue:techo", "kasa:8006A1"] && group["title"] as? String == "Estudio")
    try await lights.orderGroups(["suite:group:sala", "suite:group:estudio"])
    #expect(agent.params(of: "lights_groups_order").first?["order"] as? [String] == ["suite:group:sala", "suite:group:estudio"])
    await #expect(throws: LightsError(code: "in_use", message: "Lo usan estos looks: suite.json:trabajo.")) {
        try await lights.deleteGroup("suite:group:estudio")
    }
    #expect(LightsClient.recordingHold == "suite:recording")
}

/// An agent stopped before its thread reached `accept()` must not take the connections of the next one, whose
/// socket may have the same descriptor number.
@Test func aStoppedAgentNeverTakesTheConnectionsOfAnother() async throws {
    // Many at once: the threads start late and the descriptor numbers are reused.
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<16 {
            group.addTask {
                for _ in 0..<50 {
                    try FakeAgent { _, _ in ["data": [:]] }.stop()
                    let next = try FakeAgent { _, _ in ["data": inventoryJSON()] }
                    defer { next.stop() }
                    _ = try await LightsClient(engines: next.engines).inventory()
                }
            }
        }
        try await group.waitForAll()
    }
}
