import Darwin
import Foundation
import Testing
import Nu9veLights
@testable import NuunCore

/// A fake suite agent: its registry record and a socket that answers one frame per connection.
/// Copied from nu9ve/core `swift/Tests/Nu9veLightsTests/LightsClientTests.swift` (`FakeAgent`, core pinned in this repo):
/// the core keeps it in a test target, not a product. When the core publishes it (like `Nu9veSurfaceTesting`), use that.
final class FakeLightsAgent: @unchecked Sendable {
    let folder: URL
    let engines: URL
    private let listener: Int32
    private let lock = NSLock()
    private var requests: [[String: Any]] = []
    private let answer: @Sendable (String, [String: Any]) -> [String: Any]

    init(capabilities: [String] = ["devices_v1", "lights_v1"], answer: @escaping @Sendable (String, [String: Any]) -> [String: Any]) throws {
        folder = URL(fileURLWithPath: "/tmp/nuun-lights-\(UUID().uuidString.prefix(8))", isDirectory: true)
        engines = folder.appendingPathComponent("engines")
        try FileManager.default.createDirectory(at: engines, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = folder.appendingPathComponent("suite.sock").path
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
        chmod(path, 0o600)
        var info = proc_bsdinfo()
        _ = proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        let record: [String: Any] = [
            "contract": "nu9ve-registry/1", "app": "suite", "app_version": "0.4.0", "pid": Int(getpid()),
            "process_start_us": Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec),
            "transport": ["kind": "unix", "path": path],
            "engine": ["contract": "nu9ve-engine/1", "protocol": "nu9ve-suite/1", "engine": "rust", "version": "0.4.0"],
            "capabilities": capabilities, "written_at": "2026-12-03T10:00:00Z"
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: engines.appendingPathComponent("suite.json"))
        Thread.detachNewThread { [self] in serve() }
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

    func params(of method: String) -> [[String: Any]] {
        lock.withLock { requests }.filter { $0["method"] as? String == method }.map { $0["params"] as? [String: Any] ?? [:] }
    }

    func stop() {
        shutdown(listener, SHUT_RDWR); close(listener)
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Two rooms of a fake bridge, a lamp in no room and a Kasa that needs KLAP. No IPs, no keys (contract §2).
private func inventoryJSON(revision: Int = 7) -> [String: Any] { [
    "contract": "nu9ve-lights/1", "revision": revision,
    "bridges": [["id": "hue:bridge:001788fffe123456", "brand": "hue", "model": "BSB002", "name": "Puente", "state": "paired"],
                ["id": "hue:bridge:001788fffe999999", "brand": "hue", "name": "Puente 2", "state": "needs_pairing"]],
    "fixtures": [
        ["id": "hue:techo", "brand": "hue", "name": "Techo", "capabilities": ["on", "brightness", "color", "temperature"],
         "room": "hue:room:sala", "reachable": true, "state": ["on": true, "brightness": 80, "mirek": 366], "preview": "#ffc58f"],
        ["id": "hue:pie", "brand": "hue", "name": "Pie", "capabilities": ["on", "brightness", "color"],
         "room": "hue:room:sala", "reachable": true, "state": ["on": false, "brightness": 40, "xy": [0.6, 0.3]], "preview": NSNull()],
        ["id": "hue:buro", "brand": "hue", "name": "Buró", "capabilities": ["on", "brightness"],
         "room": "hue:room:cuarto", "reachable": false, "state": ["on": true, "brightness": 20], "preview": "#ffe2b5"],
        ["id": "hue:escritorio", "brand": "hue", "name": "Escritorio", "capabilities": ["on", "brightness", "color"],
         "reachable": true, "state": ["on": true, "brightness": 100, "xy": [0.17, 0.7]], "preview": "#00ff00"],
        ["id": "kasa:8006A1", "brand": "kasa", "name": "Letrero", "capabilities": ["switch"], "reachable": false,
         "state": [:], "preview": NSNull(), "needs_klap": true]],
    "groups": [["id": "hue:room:sala", "name": "Sala", "members": ["hue:techo", "hue:pie"]],
               ["id": "hue:room:cuarto", "name": "Cuarto", "members": ["hue:buro"]],
               ["id": "suite:group:vacio", "name": "Vacío", "members": ["hue:otro"]]],
    "scenes": [["id": "hue:scene:leer", "name": "Leer", "group": "hue:room:sala", "active": true],
               ["id": "hue:scene:noche", "name": "Noche", "group": "hue:room:cuarto", "active": false],
               ["id": "hue:scene:atardecer", "name": "Atardecer", "group": "hue:room:sala", "active": false]],
    "holds": [:],
    "protocols": [["name": "hue", "state": "ok"]]
] }

private func viewJSON() -> [String: Any] { [
    "favorites": ["relax"], "own": ["tenue"], "chosen": [], "suite": ["foco"], "missing": [],
    "looks": [["id": "relax", "title": "Relax", "layer": "suite", "color": "#ff8800"],
              ["id": "tenue", "title": "Tenue", "layer": "app"],
              ["id": "foco", "title": "Foco", "layer": "suite", "scene": "hue:scene:leer"]],
    "transitions": [["id": "cut", "title": "Corte", "ms": 0], ["id": "fast", "title": "Rápida", "ms": 300], ["id": "slow", "title": "Lenta", "ms": 3000]]
] }

private func decode<T: Decodable>(_ value: [String: Any], as: T.Type) throws -> T {
    try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: value))
}

private var sent: [String: Any] { ["transition_ms": 300, "queued": ["hue:techo"], "unreachable": [], "skipped": [], "look": NSNull(), "scene": NSNull()] }

// MARK: the pure part

@Test func cardsGroupRoomsAndKeepLooseFixtures() throws {
    let inventory = try decode(inventoryJSON(), as: LightsInventory.self)
    let cards = HomeLights.cards(inventory)
    // A group whose members the agent does not know is not a card; Escritorio and the Kasa are in no group.
    #expect(cards.map(\.id) == ["hue:room:sala", "hue:room:cuarto", "hue:escritorio", "kasa:8006A1"])
    let sala = cards[0]
    #expect(sala.kind == .group && sala.on && sala.brightness == 80 && sala.preview == "#ffc58f" && sala.writable && sala.dimmable)
    // Unreachable fixtures still show, but nothing can be sent; a KLAP device is read-only (§10).
    #expect(!cards[1].reachable && !cards[1].writable)
    #expect(cards[3].kind == .fixture && !cards[3].writable && !cards[3].dimmable && !cards[3].on)
}

@Test func presetsAreLooksThenScenesByRoom() throws {
    let inventory = try decode(inventoryJSON(), as: LightsInventory.self)
    let view = try decode(viewJSON(), as: LightsView.self)
    let presets = HomeLights.presets(inventory, view: view, applied: "look:tenue")
    #expect(presets.map(\.id) == ["look:relax", "look:tenue", "look:foco", "hue:scene:noche", "hue:scene:atardecer", "hue:scene:leer"])
    #expect(presets[0].color == "#ff8800" && presets[0].editable)
    #expect(presets[1].active && !presets[1].editable)
    // A look that recalls the active scene takes the room's color; a scene says its room.
    #expect(presets[2].color == "#ffc58f")
    #expect(presets[5].active && presets[5].detail == "Sala" && presets[5].color == "#ffc58f")
    #expect(presets[3].detail == "Cuarto" && presets[3].color == nil && !presets[3].editable)
    // Without the view (an agent that does not answer lights_looks) the scenes are still there.
    #expect(HomeLights.presets(inventory, view: nil).count == 3)
}

@Test func eventsChangeStateModeAndPreview() throws {
    let inventory = try decode(inventoryJSON(), as: LightsInventory.self)
    let events = try decode(["revision": 9, "reset": false, "events": [
        ["seq": 8, "type": "state", "fixture": "hue:techo", "state": ["xy": [0.7, 0.29]], "expected": true],
        ["seq": 9, "type": "state", "fixture": "hue:pie", "state": ["on": true], "reachable": true],
        ["seq": 9, "type": "look", "scene": "hue:scene:atardecer"],
        ["seq": 9, "type": "bridge", "bridge": "hue:bridge:001788fffe999999", "bridge_state": "paired"]]], as: LightsEvents.self)
    let after = HomeLights.apply(events.events, to: inventory)
    #expect(after.revision == 9)
    // What was sent is expected, not state: state stays what the device said until a read confirms it (§8).
    let techo = try #require(after.fixture("hue:techo"))
    #expect(techo.state.mirek == 366 && techo.state.xy == nil && techo.preview == "#ffc58f")
    #expect(techo.expected?.xy == [0.7, 0.29])
    #expect(techo.shown.xy == [0.7, 0.29] && techo.shown.mirek == nil && techo.shown.brightness == 80)
    #expect(HomeLights.shownPreview(techo)?.hasPrefix("#ff") == true && HomeLights.shownPreview(techo) != techo.preview)
    #expect(after.fixture("hue:pie")?.state.on == true && after.fixture("hue:pie")?.preview != nil)
    #expect(after.scenes.first { $0.id == "hue:scene:atardecer" }?.active == true)
    #expect(after.scenes.first { $0.id == "hue:scene:leer" }?.active == false)
    #expect(after.scenes.first { $0.id == "hue:scene:noche" }?.active == false)
    #expect(after.bridges[1].state == "paired")
    // Off has no preview.
    #expect(HomeLights.preview(LightState(on: false, brightness: 50), capabilities: ["on"]) == nil)
}

@Test func aHueConfirmationKeepsRedInThePadPreview() throws {
    let inventory = try decode(inventoryJSON(), as: LightsInventory.self)
    let events = try decode(["revision": 9, "reset": false, "events": [
        ["seq": 8, "type": "state", "fixture": "hue:techo", "state": ["xy": [0.7006, 0.2993]], "expected": true],
        ["seq": 9, "type": "state", "fixture": "hue:techo", "state": ["xy": [0.6915, 0.3083]]],
    ]], as: LightsEvents.self)
    let sending = HomeLights.apply(Array(events.events.prefix(1)), to: inventory)
    #expect(HomeLights.shownPreview(try #require(sending.fixture("hue:techo"))) == "#ff0000")
    let confirmed = HomeLights.apply(Array(events.events.suffix(1)), to: sending)
    #expect(HomeLights.shownPreview(try #require(confirmed.fixture("hue:techo"))) == "#ff0000")
}

@Test func aReadWinsAndAFailureDropsWhatWasExpected() throws {
    let inventory = try decode(inventoryJSON(), as: LightsInventory.self)
    let sentOff = try decode(["revision": 2, "reset": false, "events": [
        ["seq": 1, "type": "state", "fixture": "hue:techo", "state": ["on": false], "expected": true],
        ["seq": 2, "type": "state", "fixture": "hue:pie", "state": ["on": true], "expected": true]]], as: LightsEvents.self)
    let sending = HomeLights.apply(sentOff.events, to: inventory)
    let sala = try #require(HomeLights.cards(sending).first { $0.id == "hue:room:sala" })
    #expect(sala.on && sala.preview != nil)
    #expect(sending.fixture("hue:techo")?.shown.on == false && sending.fixture("hue:techo")?.state.on == true)
    // The device read back as it was: the read wins. The other command was rejected: its expected goes too.
    let answered = try decode(["revision": 4, "reset": false, "events": [
        ["seq": 3, "type": "state", "fixture": "hue:techo", "state": ["on": true]],
        ["seq": 4, "type": "failed", "target": "hue:room:sala", "code": "rejected"]]], as: LightsEvents.self)
    let after = HomeLights.apply(answered.events, to: sending)
    #expect(after.fixture("hue:techo")?.expected == nil && after.fixture("hue:techo")?.shown.on == true)
    #expect(after.fixture("hue:pie")?.expected == nil && after.fixture("hue:pie")?.shown.on == false)
    let failure = try #require(HomeLights.failure(answered.events[1], in: after))
    #expect(failure.code == "rejected" && failure.message == "Sala")
    #expect(HomeLights.failure(answered.events[0], in: after) == nil)
}

@Test func aFixtureTheAgentCannotWriteIsReadOnlyWithItsReason() throws {
    var json = inventoryJSON()
    var fixtures = json["fixtures"] as! [[String: Any]]
    fixtures.append(["id": "kasa:strip:00", "brand": "kasa", "name": "izq", "capabilities": ["switch"], "reachable": true,
                     "state": ["on": true], "preview": "#ffd68a", "writable": false,
                     "read_only": ["code": "unsupported", "message": "Este modelo todavía no se puede controlar."]])
    json["fixtures"] = fixtures
    let inventory = try decode(json, as: LightsInventory.self)
    let strip = try #require(inventory.fixture("kasa:strip:00"))
    #expect(!HomeLights.isWritable(strip) && HomeLights.isReadOnly(strip))
    #expect(HomeLights.readOnlyText(strip) == "Este modelo todavía no se puede controlar.")
    let card = try #require(HomeLights.cards(inventory).first { $0.id == "kasa:strip:00" })
    #expect(card.readOnly && !card.writable && card.on)
    // KLAP without a message: read-only, no text of its own; a writable fixture has none.
    let klap = try #require(inventory.fixture("kasa:8006A1"))
    #expect(HomeLights.isReadOnly(klap) && HomeLights.readOnlyText(klap) == nil)
    #expect(HomeLights.readOnlyText(try #require(inventory.fixture("hue:techo"))) == nil)
    #expect(HomeLights.cards(inventory).first { $0.id == "hue:room:sala" }?.readOnly == false)
    // Its state is not taken into a look.
    #expect(HomeLights.capture(inventory, fixtures: ["kasa:strip:00"]).isEmpty)
}

@Test func colorsRoundTrip() {
    let red = HomeLights.xy(red: 1, green: 0, blue: 0)
    #expect(abs(red[0] - 0.7006) < 0.001 && abs(red[1] - 0.2993) < 0.001)
    #expect(HomeLights.xy(red: 0, green: 0, blue: 0) == [0.3127, 0.3290])
    let back = HomeLights.rgb(x: red[0], y: red[1])
    #expect(abs(back.0 - 1) < 0.001 && back.1 < 0.2 && back.2 < 0.2)
    let warm = HomeLights.rgb(mirek: 500), cold = HomeLights.rgb(mirek: 153)
    #expect(warm.0 == 1 && warm.2 < 0.4 && cold.2 > 0.95 && cold.0 > 0.95)
    #expect(HomeLights.hex((1, 0.5, 0)) == "#ff8000")
    #expect(HomeLights.rgb(hex: "#ff8000")?.0 == 1)
    #expect(HomeLights.rgb(hex: "ff8000") == nil && HomeLights.rgb(hex: "#zzzzzz") == nil)
}

@Test func captureTakesOnlyWhatEachFixtureCan() throws {
    let inventory = try decode(inventoryJSON(), as: LightsInventory.self)
    let states = HomeLights.capture(inventory, fixtures: ["hue:techo", "hue:pie", "kasa:8006A1", "hue:nada"])
    #expect(states.count == 2)
    let techo = try #require(states[0]["state"] as? [String: Any])
    #expect(states[0]["target"] as? String == "hue:techo")
    #expect(techo["on"] as? Bool == true && techo["brightness"] as? Double == 80 && techo["mirek"] as? Int == 366 && techo["xy"] == nil)
    // Off is only off (§3): its remembered color is not part of the look.
    let pie = try #require(states[1]["state"] as? [String: Any])
    #expect(pie.count == 1 && pie["on"] as? Bool == false)
}

@Test func lookIDsFollowTheContract() {
    #expect(HomeLights.lookID(title: "Cine en casa", taken: []) == "cine-en-casa")
    #expect(HomeLights.lookID(title: "Áñejo ☆ Noche!", taken: ["anejo-noche"]) == "anejo-noche-2")
    #expect(HomeLights.lookID(title: "☆☆", taken: []) == "look")
    let long = HomeLights.lookID(title: String(repeating: "abc ", count: 30), taken: [])
    #expect(long.count <= 48 && !long.hasSuffix("-"))
    #expect(long.range(of: "^[a-z0-9][a-z0-9-]{0,47}$", options: .regularExpression) != nil)
}

@Test func editingTheSuiteKeepsWhatNuunDoesNotKnow() {
    let doc: [String: Any] = ["contract": "nu9ve-lights/1", "layer": "suite",
                              "transitions": [["id": "muy-lenta", "title": "Muy lenta", "ms": 10000]],
                              "groups": [["id": "suite:group:desk", "title": "Escritorio", "members": ["hue:escritorio"]]],
                              "looks": [["id": "relax", "title": "Relax", "scene": "hue:scene:leer"]]]
    let added = HomeLights.upsert(look: ["id": "cine", "title": "Cine", "states": []], in: doc)
    #expect((added["looks"] as? [[String: Any]])?.map { $0["id"] as? String } == ["relax", "cine"])
    #expect((added["transitions"] as? [Any])?.count == 1 && (added["groups"] as? [Any])?.count == 1)
    let replaced = HomeLights.upsert(look: ["id": "relax", "title": "Relax 2"], in: added)
    #expect(HomeLights.look("relax", in: replaced)?["title"] as? String == "Relax 2")
    #expect((replaced["looks"] as? [Any])?.count == 2)
    let removed = HomeLights.remove(look: "relax", from: replaced)
    #expect((removed["looks"] as? [[String: Any]])?.map { $0["id"] as? String } == ["cine"])
    // No file yet: a new suite document.
    #expect(HomeLights.upsert(look: ["id": "a", "title": "A"], in: nil)["layer"] as? String == "suite")
}

@Test func qaRunsNeverShowThisMacsLights() {
    #expect(HomeLightsStore.defaultClient(arguments: ["Nuun", "--qa-skins", "/tmp/x"], environment: [:]) == nil)
    #expect(HomeLightsStore.defaultClient(arguments: ["Nuun", "--qa-skins", "/tmp/x"], environment: ["NU9VE_ENGINES_DIR": "/tmp/e"])?.engines.path == "/tmp/e")
    #expect(HomeLightsStore.defaultClient(arguments: ["Nuun"], environment: ["NU9VE_ENGINES_DIR": "relative"]) == nil)
}

// MARK: against the fake agent

@MainActor @Test func withoutLightsTheSectionIsNotThere() async throws {
    // No agent at all.
    let none = HomeLightsStore(client: LightsClient(engines: URL(fileURLWithPath: "/tmp/nuun-lights-none-\(UUID().uuidString)")))
    await none.reload()
    #expect(!none.isVisible && none.cards.isEmpty && none.presets.isEmpty)
    // An agent before 0.4.0, without lights_v1.
    let old = try FakeLightsAgent(capabilities: ["devices_v1"]) { _, _ in ["data": inventoryJSON()] }
    defer { old.stop() }
    let oldStore = HomeLightsStore(client: LightsClient(engines: old.engines))
    await oldStore.reload()
    #expect(!oldStore.isVisible)
    #expect(old.params(of: "lights").isEmpty)
    // An agent with lights but no fixtures (no bridge, no network).
    let empty = try FakeLightsAgent { method, _ in
        method == "lights" ? ["data": ["revision": 1, "bridges": [], "fixtures": [], "groups": [], "scenes": [], "holds": [:], "protocols": []]]
            : ["data": viewJSON()]
    }
    defer { empty.stop() }
    let emptyStore = HomeLightsStore(client: LightsClient(engines: empty.engines))
    await emptyStore.reload()
    #expect(!emptyStore.isVisible)
    // No client (a QA run).
    let qa = HomeLightsStore(client: nil)
    await qa.reload()
    #expect(!qa.isVisible)
}

@MainActor @Test func presetsAndCardsActThroughTheAgent() async throws {
    let agent = try FakeLightsAgent { method, params in
        switch method {
        case "lights": ["data": inventoryJSON()]
        case "lights_looks": ["data": viewJSON()]
        case "lights_look_set", "lights_set": ["data": sent]
        default: ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    await store.reload()
    #expect(store.isVisible)
    #expect(store.cards.count == 4 && store.presets.count == 6 && store.transitions.count == 3)
    #expect(agent.params(of: "lights_looks").first?["app"] as? String == "nuun")

    await store.apply(store.presets[0])
    await store.apply(try #require(store.presets.first { $0.id == "hue:scene:noche" }))
    let looks = agent.params(of: "lights_look_set")
    #expect(looks[0]["look"] as? String == "relax" && looks[0]["app"] as? String == "nuun" && looks[0]["hold"] == nil)
    #expect(looks[1]["scene"] as? String == "hue:scene:noche" && looks[1]["look"] == nil)
    #expect(store.presets.first { $0.id == "hue:scene:noche" }?.active == true)

    await store.toggle("hue:room:sala", on: false)
    await store.brightness("hue:techo", 42.26)
    await store.color("hue:pie", red: 1, green: 0, blue: 0)
    await store.temperature("hue:techo", mirek: 900)
    let sets = agent.params(of: "lights_set")
    #expect(sets.map { $0["target"] as? String } == ["hue:room:sala", "hue:techo", "hue:pie", "hue:techo"])
    // Off is only off; brightness and color also turn the light on; mirek stays in 153–500.
    #expect((sets[0]["state"] as? [String: Any])?.count == 1 && (sets[0]["state"] as? [String: Any])?["on"] as? Bool == false)
    #expect((sets[1]["state"] as? [String: Any])?["brightness"] as? Double == 42.3 && (sets[1]["state"] as? [String: Any])?["on"] as? Bool == true)
    #expect((sets[2]["state"] as? [String: Any])?["xy"] as? [Double] != nil && (sets[2]["state"] as? [String: Any])?["mirek"] == nil)
    #expect((sets[3]["state"] as? [String: Any])?["mirek"] as? Int == 500)
    #expect(store.error == nil)
}

@MainActor @Test func agentErrorsAndSkipsAreShown() async throws {
    let agent = try FakeLightsAgent { method, _ in
        switch method {
        case "lights": ["data": inventoryJSON()]
        case "lights_set": ["data": ["transition_ms": 0, "queued": [], "unreachable": [], "skipped": [
            ["target": "kasa:8006A1", "reason": "unsupported", "code": "needs_klap", "message": "Necesita KLAP: sólo lectura."],
            ["target": "hue:nada", "reason": "not_found"]]]]
        case "lights_pair": ["error": ["code": "link_button", "message": "Pulsa el botón del puente Hue."]]
        default: ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    await store.reload()
    // lights_looks failed: the scenes are still there.
    #expect(store.isVisible && store.presets.count == 3)
    await store.toggle("kasa:8006A1", on: true)
    // Skips are kept as the agent gave them, with their message; nothing is shown as changed.
    #expect(store.error == nil && store.skipped.count == 2)
    #expect(store.skipText(store.skipped[0]) == ("Letrero", "Necesita KLAP: sólo lectura."))
    #expect(store.skipText(store.skipped[1]) == ("hue:nada", nil))
    #expect(store.inventory?.fixture("kasa:8006A1")?.shown.on == nil)
    // The bridge's button is never pressed: nüün asks again, then says so.
    await store.pair("hue:bridge:001788fffe999999", attempts: 3, every: .milliseconds(10))
    #expect(store.error?.code == "link_button" && store.pairing == nil)
    #expect(agent.params(of: "lights_pair").count == 3)
    #expect(agent.params(of: "lights_pair").first?["bridge"] as? String == "hue:bridge:001788fffe999999")
}

@MainActor @Test func pairingRetriesUntilTheButtonIsPressed() async throws {
    final class Presses: @unchecked Sendable {
        let lock = NSLock(); var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }
    let presses = Presses()
    let agent = try FakeLightsAgent { method, _ in
        switch method {
        case "lights": ["data": inventoryJSON()]
        case "lights_pair": presses.next() < 3 ? ["error": ["code": "link_button", "message": ""]] : ["data": [:] as [String: Any]]
        default: ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    await store.reload()
    await store.pair("hue:bridge:001788fffe999999", attempts: 5, every: .milliseconds(10))
    #expect(store.error == nil && store.pairing == nil)
    #expect(agent.params(of: "lights_pair").count == 3)
    // Paired, it reads the inventory again.
    #expect(agent.params(of: "lights").count == 2)
}

@MainActor @Test func presetsAreSavedInTheSuiteLayer() async throws {
    final class Library: @unchecked Sendable {
        let lock = NSLock()
        var document: Any = NSNull()
        var problem: Any = NSNull()
    }
    let library = Library()
    library.document = ["contract": "nu9ve-lights/1", "layer": "suite",
                        "groups": [["id": "suite:group:desk", "title": "Escritorio", "members": ["hue:escritorio"]]],
                        "looks": [["id": "relax", "title": "Relax", "color": "#ff8800", "transition": "slow",
                                   "states": [["target": "hue:techo", "state": ["on": true, "brightness": 30]]]]]]
    let agent = try FakeLightsAgent { method, params in
        switch method {
        case "lights": return ["data": inventoryJSON()]
        case "lights_looks": return ["data": viewJSON()]
        case "lights_library": return library.lock.withLock { ["data": ["document": library.document, "problem": library.problem]] }
        case "lights_library_write":
            library.lock.withLock { library.document = params["document"] ?? NSNull() }
            return ["data": ["written": true, "revision": 8]]
        default: return ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    await store.reload()

    // A new preset starts with the lights that are on (not the KLAP one) and takes what they show now.
    var draft = try #require(await store.draft(editing: nil))
    #expect(draft.id == nil && draft.capture && draft.fixtures == ["hue:techo", "hue:buro", "hue:escritorio"])
    draft.title = "Relax"
    draft.fixtures = ["hue:techo", "hue:pie"]
    draft.transition = "fast"
    #expect(await store.save(draft))
    var written = try #require(agent.params(of: "lights_library_write").last)
    #expect(written["layer"] as? String == "suite")
    var doc = try #require(written["document"] as? [String: Any])
    #expect((doc["groups"] as? [Any])?.count == 1)
    let new = try #require(HomeLights.look("relax-2", in: doc))
    #expect(new["title"] as? String == "Relax" && new["transition"] as? String == "fast" && new["color"] == nil)
    #expect((new["states"] as? [[String: Any]])?.map { $0["target"] as? String } == ["hue:techo", "hue:pie"])

    // Editing keeps its states unless asked to take them again.
    var edit = try #require(await store.draft(editing: "relax"))
    #expect(edit.title == "Relax" && edit.color == "#ff8800" && edit.transition == "slow" && edit.fixtures == ["hue:techo"] && !edit.capture)
    edit.title = "Relax suave"
    edit.color = nil
    #expect(await store.save(edit))
    doc = try #require(agent.params(of: "lights_library_write").last?["document"] as? [String: Any])
    let relax = try #require(HomeLights.look("relax", in: doc))
    #expect(relax["title"] as? String == "Relax suave" && relax["color"] == nil)
    #expect(((relax["states"] as? [[String: Any]])?.first?["state"] as? [String: Any])?["brightness"] as? Double == 30)

    #expect(await store.delete(look: "relax-2"))
    written = try #require(agent.params(of: "lights_library_write").last)
    doc = try #require(written["document"] as? [String: Any])
    #expect((doc["looks"] as? [[String: Any]])?.map { $0["id"] as? String } == ["relax"])

    // An invalid file is never overwritten.
    library.lock.withLock { library.document = NSNull(); library.problem = "unknown_field" }
    let count = agent.params(of: "lights_library_write").count
    draft.title = "Otro"
    #expect(!(await store.save(draft)))
    #expect(store.error?.code == "invalid_library" && agent.params(of: "lights_library_write").count == count)
}

@MainActor @Test func followShowsTheInventoryAndItsEvents() async throws {
    final class Counter: @unchecked Sendable {
        let lock = NSLock(); var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }
    let counter = Counter()
    let agent = try FakeLightsAgent { method, params in
        switch method {
        case "lights": return ["data": inventoryJSON()]
        case "lights_looks": return ["data": viewJSON()]
        case "lights_events":
            let after = (params["after"] as? NSNumber)?.intValue ?? 0
            if counter.next() == 1 {
                return ["data": ["revision": after + 1, "reset": false, "events": [
                    ["seq": after + 1, "type": "state", "fixture": "hue:techo", "state": ["on": false], "expected": true]]]]
            }
            if counter.n == 3 {
                return ["data": ["revision": after + 1, "reset": false, "events": [
                    ["seq": after + 1, "type": "failed", "target": "hue:techo", "code": "rejected"]]]]
            }
            usleep(100_000)
            return ["data": ["revision": after, "reset": false, "events": [] as [Any]]]
        default: return ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    let task = Task { await store.follow() }
    defer { task.cancel() }
    let deadline = ContinuousClock.now + .seconds(5)
    while store.inventory?.fixture("hue:techo")?.expected == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(store.inventory?.fixture("hue:techo")?.shown.on == false)
    #expect(store.inventory?.fixture("hue:techo")?.state.on == true)
    #expect(store.presets.count == 6)
    // The device said no: the expected state goes and nüün warns.
    while store.error == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(store.error?.code == "rejected" && store.error?.message == "Techo")
    #expect(store.inventory?.fixture("hue:techo")?.expected == nil && store.inventory?.fixture("hue:techo")?.shown.on == true)
}

@MainActor @Test func controllerUsesCapabilitiesAndScopesPresetsToTheSelectedTarget() async throws {
    let agent = try FakeLightsAgent { method, params in
        switch method {
        case "lights":
            var data = inventoryJSON()
            var fixtures = data["fixtures"] as! [[String: Any]]
            fixtures[2]["reachable"] = true
            fixtures.append(["id": "kasa:plug", "brand": "kasa", "name": "Enchufe",
                             "capabilities": ["switch"], "reachable": true, "state": ["on": false]])
            data["fixtures"] = fixtures
            return ["data": data]
        case "lights_looks": return ["data": viewJSON()]
        case "lights_library":
            guard params["layer"] as? String == "suite" else { return ["data": [:] as [String: Any]] }
            return ["data": ["document": ["looks": [["id": "relax", "states": [
                ["target": "hue:room:sala", "state": ["on": true, "brightness": 25]],
                ["target": "hue:techo", "state": ["on": true, "mirek": 400]],
            ]]]]]]
        case "lights_set", "lights_look_set": return ["data": sent]
        default: return ["error": ["code": "not_found", "message": ""]]
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    await store.reload()
    let ceiling = try #require(store.controllerTargets.first { $0.id == "hue:techo" })
    let desk = try #require(store.controllerTargets.first { $0.id == "hue:buro" })
    let plug = try #require(store.controllerTargets.first { $0.id == "kasa:plug" })
    let room = try #require(store.controllerTargets.first { $0.id == "hue:room:sala" })
    #expect(!store.controllerTargets.contains { $0.id == "kasa:8006A1" })
    #expect(ceiling.choices.contains { $0.label == .color(.red) })
    #expect(ceiling.choices.contains { $0.label == .temperature(300) })
    #expect(!ceiling.choices.contains { $0.label == .named("Leer") })
    #expect(desk.choices.map(\.label) == [.on, .off, .brightness(25), .brightness(50), .brightness(75), .brightness(100)])
    #expect(plug.choices.map(\.label) == [.on, .off])
    let preset = try #require(ceiling.choices.first { $0.label == .named("Relax") })
    await store.applyController(preset.command, target: ceiling.id)
    await store.applyController(.scene("hue:scene:leer"), target: ceiling.id)
    await store.applyController(.state(LightState(on: true, brightness: 50)), target: plug.id)
    await store.applyController(.scene("hue:scene:leer"), target: room.id)
    let states = agent.params(of: "lights_set")
    let state = try #require(states.first)
    #expect(states.count == 1 && state["target"] as? String == ceiling.id)
    #expect((state["state"] as? [String: Any])?["mirek"] as? Int == 400)
    let scenes = agent.params(of: "lights_look_set")
    #expect(scenes.count == 1 && scenes.first?["scene"] as? String == "hue:scene:leer")
}

@MainActor @Test func globalLevelsAndRoomScenesUseCompatibleControlsAcrossBrands() async throws {
    let agent = try FakeLightsAgent { method, _ in
        switch method {
        case "lights":
            return ["data": [
                "revision": 1, "bridges": [], "groups": [], "scenes": [], "holds": [:], "protocols": [],
                "fixtures": [
                    ["id": "hue:light", "brand": "hue", "name": "Hue", "capabilities": ["on", "brightness", "temperature", "color"],
                     "reachable": true, "state": ["on": false]],
                    ["id": "kasa:light", "brand": "kasa", "name": "Kasa", "capabilities": ["on", "brightness", "temperature", "color"],
                     "reachable": true, "state": ["on": false]],
                    ["id": "kasa:plug", "brand": "kasa", "name": "Plug", "capabilities": ["switch"], "reachable": true,
                     "state": ["on": false]],
                    ["id": "kasa:offline", "brand": "kasa", "name": "Offline", "capabilities": ["switch"], "reachable": false,
                     "state": ["on": true]],
                ]]]
        case "lights_set": return ["data": sent]
        default: return ["data": [:] as [String: Any]]
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    await store.reload()
    await store.applyController(.all(75), target: nil)
    await store.applyController(.room(.warm), target: nil)
    await store.applyController(.all(0), target: nil)

    let calls = agent.params(of: "lights_set")
    let groups = stride(from: 0, to: calls.count, by: 2).map { Array(calls[$0..<min($0 + 2, calls.count)]) }
    #expect(groups.count == 3)
    for calls in groups {
        #expect(Set(calls.compactMap { $0["target"] as? String }) == ["hue:light", "kasa:light"])
    }
    let brightness = groups.first?.first { $0["target"] as? String == "kasa:light" }?["state"] as? [String: Any]
    #expect(brightness?["brightness"] as? Int == 75 && brightness?["on"] as? Bool == true)
    if groups.count > 1 {
        for write in groups[1] {
            let state = try #require(write["state"] as? [String: Any])
            #expect(state["mirek"] as? Int == 370 && state["brightness"] as? Int == 50)
        }
    }
    #expect(groups.last?.allSatisfy {
        ($0["state"] as? [String: Bool]) == ["on": false]
    } == true)
}

@MainActor @Test func favoritesAreAppScopedAndNativeScenesCanBePinned() async throws {
    final class Library: @unchecked Sendable {
        let lock = NSLock()
        var doc: [String: Any] = ["contract": "nu9ve-lights/1", "layer": "app", "app": "nuun",
                                  "selection": ["show": ["foco"], "favorites": ["relax"]]]
    }
    let library = Library()
    let agent = try FakeLightsAgent { method, params in
        library.lock.withLock {
            switch method {
            case "lights": return ["data": inventoryJSON()]
            case "lights_looks":
                var view = viewJSON()
                let favorites = (library.doc["selection"] as? [String: Any])?["favorites"] as? [String] ?? []
                view["favorites"] = favorites
                let wrappers = (library.doc["looks"] as? [[String: Any]] ?? []).map { look in
                    var copy = look
                    copy["layer"] = "app"
                    return copy
                }
                view["looks"] = (view["looks"] as? [[String: Any]] ?? []) + wrappers
                return ["data": view]
            case "lights_library":
                guard params["layer"] as? String == "app" else { return ["data": [:] as [String: Any]] }
                return ["data": ["document": library.doc]]
            case "lights_library_write":
                library.doc = params["document"] as? [String: Any] ?? [:]
                return ["data": ["written": true, "revision": 8]]
            default: return ["error": ["code": "not_found", "message": ""]]
            }
        }
    }
    defer { agent.stop() }
    let store = HomeLightsStore(client: LightsClient(engines: agent.engines))
    await store.reload()
    #expect(store.favoritePresets.map(\.id) == ["look:relax"])
    let native = try #require(store.sceneCatalog.first { $0.source == .scene("hue:scene:leer") })
    #expect(!store.isFavorite(native))
    await store.toggleFavorite(native)
    let write = try #require(agent.params(of: "lights_library_write").first)
    #expect(write["layer"] as? String == "app" && write["app"] as? String == "nuun")
    let document = try #require(write["document"] as? [String: Any])
    let selection = try #require(document["selection"] as? [String: Any])
    #expect(selection["show"] as? [String] == ["foco"])
    #expect(store.isFavorite(native))
    #expect(store.controllerRoomPresets.map(\.title) == ["Relax", "Leer"])
    #expect(store.sceneCatalog.filter { $0.title == "Leer" }.count == 1)
    await store.toggleFavorite(native)
    #expect(!store.isFavorite(native))
    #expect(store.favoritePresets.map(\.id) == ["look:relax"])
    #expect(agent.params(of: "lights_look_set").isEmpty)
}
