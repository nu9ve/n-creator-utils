import Darwin
import Foundation
import Nu9veMIDI
import Testing
@testable import Nu9veSurface
import Nu9veSurfaceTesting

/// A short folder: Unix socket paths end at 104 bytes.
private func folder() -> URL {
    URL(fileURLWithPath: "/tmp/nu9ve-surface-\(UUID().uuidString.prefix(8))", isDirectory: true)
}

@MainActor
private func eventually(_ seconds: Double = 5, _ check: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if check() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return check()
}

@MainActor
private func client(_ dir: URL) -> SurfaceClient {
    SurfaceClient(app: "player", profileID: nil,
                  catalog: [.init(id: "record.toggle", title: "Grabar", group: "Grabación", color: .red),
                            .init(id: "mix.level", title: "Nivel", group: "Mezcla", kind: .continuous)],
                  states: [.init("record.toggle", .available)], agentFolder: dir)
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1))) struct SurfaceClientTests {
    @Test func hiddenIsSentOnceAndSaidAgainInHello() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let agent = try FakeAgent(folder: dir)
        defer { agent.stop() }
        let surface = client(dir)
        // Hidden before it connects (opened by the suite page for an action): said in hello.
        surface.setHidden(true)
        surface.start()
        #expect(await eventually { agent.types() == ["hello"] })
        #expect(agent.received[0]["hidden"] as? Bool == true)
        // A window opens, then closes twice: each change once; focus ends it.
        surface.setHidden(false)
        surface.setHidden(true)
        surface.setHidden(true)
        surface.focus()
        #expect(!surface.hidden)
        surface.stop()
        #expect(await eventually { agent.types() == ["hello", "hidden", "hidden", "focus", "bye"] })
        #expect(agent.received[1]["hidden"] as? Bool == false && agent.received[2]["hidden"] as? Bool == true)
    }

    @Test func helloStatesFocusActionsAndBye() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let agent = try FakeAgent(folder: dir)
        defer { agent.stop() }
        let surface = client(dir)
        var modes: [SurfaceClient.Mode] = []
        var actions: [SurfaceClient.Action] = []
        var pages: [(String, Bool)] = []
        surface.onMode = { modes.append($0) }
        surface.onAction = { actions.append($0) }
        surface.onPage = { pages.append(($0, $1)) }
        surface.start()
        #expect(surface.mode == .agent && modes == [.agent])

        #expect(await eventually { agent.types() == ["hello"] })
        let hello = agent.received[0]
        #expect(hello["contract"] as? String == "nu9ve-surface/1" && hello["app"] as? String == "player")
        #expect(hello["profile_id"] is NSNull && (hello["pid"] as? Int) == Int(getpid()))
        #expect((hello["catalog"] as? [[String: Any]])?.first?["color"] as? String == "red")
        #expect((hello["states"] as? [[String: Any]])?.first?["state"] as? String == "available")

        agent.send(["type": "welcome", "contract": "nu9ve-surface/1", "agent": "0.3.0",
                    "devices": [["device": "pad-1", "profile": "novation-launchpad-pro", "port": "Launchpad Pro Standalone Port"]]])
        agent.send(["type": "page", "page": true, "pinned": true, "device": "pad-1"])
        agent.send(["type": "action", "action": "record.toggle", "device": "pad-1", "control": "pad-1-1", "via": "page", "host_ns": 123_000_000])
        agent.send(["type": "action", "action": "mix.level", "value": 0.42, "device": "pad-1", "control": "pad-2-1", "via": "zone", "host_ns": 124_000_000])
        agent.send(["type": "something-later"])
        #expect(await eventually { actions.count == 2 })
        #expect(surface.devices.first?.port == "Launchpad Pro Standalone Port")
        #expect(surface.pages == ["pad-1"] && pages.first! == ("pad-1", true) && surface.pinned == ["pad-1"])
        #expect(actions[0].action == "record.toggle" && actions[0].hostNS == 123_000_000 && actions[0].via == "page")
        #expect(actions[1].value == 0.42 && actions[1].via == "zone")

        // Only what changed: the same state twice is sent once, with its light.
        let exact = MIDILight.RGB(hex: "#E0301A")
        surface.update([.init("record.toggle", .active, light: MIDILight(.red, motion: .pulse, rgb: exact))])
        surface.update([.init("record.toggle", .active, light: MIDILight(.red, motion: .pulse, rgb: exact))])
        surface.focus()
        surface.stop()
        #expect(await eventually { agent.types() == ["hello", "states", "focus", "bye"] })
        let states = agent.received[1]["states"] as? [[String: Any]]
        let light = states?.first?["light"] as? [String: Any]
        #expect(states?.count == 1 && light?["motion"] as? String == "pulse" && light?["color"] as? String == "red")
        #expect(light?["rgb"] as? String == "#e0301a", "surface §4: the exact color, next to the closest of the nine")
        #expect(MIDILight.RGB(hex: "e0301a") == nil && MIDILight.RGB(hex: "#e0301") == nil && MIDILight.RGB(hex: "#+0301a") == nil)
        #expect(MIDILight(nil, rgb: exact).rgb == nil, "an off light has no RGB")
    }

    @Test func withoutAnAgentTheAppIsDirectAndTheAgentIsTakenWhenItComes() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("runtime"), withIntermediateDirectories: true)
        let surface = client(dir)
        var modes: [SurfaceClient.Mode] = []
        surface.onMode = { modes.append($0) }
        surface.start()
        #expect(surface.mode == .direct && modes == [.direct])

        // The agent starts: the folder changes, the app lets go and the client connects.
        let agent = try FakeAgent(folder: dir)
        defer { agent.stop() }
        #expect(await eventually { surface.mode == .agent && agent.types() == ["hello"] })
        #expect(modes == [.direct, .agent])
        surface.stop()
    }

    @Test func aFallenAgentGetsTwoSecondsThenTheAppGoesDirect() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        var agent: FakeAgent? = try FakeAgent(folder: dir)
        let surface = client(dir)
        var modes: [SurfaceClient.Mode] = []
        surface.onMode = { modes.append($0) }
        surface.start()
        #expect(await eventually { agent!.types() == ["hello"] })

        // It comes back within the gap (an update): connected again, with a new hello.
        agent!.send(["type": "released"])
        #expect(await eventually { surface.mode == .waiting })
        agent!.stop()
        agent = try FakeAgent(folder: dir)
        #expect(await eventually { surface.mode == .agent && agent!.types() == ["hello"] })

        // It does not come back: after 2 s, direct.
        let lost = Date()
        agent!.stop()
        #expect(await eventually(4) { surface.mode == .direct })
        #expect(Date().timeIntervalSince(lost) >= 1.9)
        #expect(Array(modes.suffix(2)) == [.waiting, .direct])
        surface.stop()
    }

    @Test func aSocketOthersCanReachIsNotTrusted() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let agent = try FakeAgent(folder: dir, mode: 0o666)
        defer { agent.stop() }
        #expect(!SurfaceClient.trusted(agent.path))
        let surface = client(dir)
        surface.start()
        #expect(surface.mode == .direct)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(agent.received.isEmpty)
        surface.stop()
    }

    @Test func theAgentFolderFollowsTheContract() {
        let home = URL(fileURLWithPath: "/Users/ana", isDirectory: true)
        #expect(SurfaceClient.agentFolder(environment: [:], home: home)?.path == "/Users/ana/Library/Application Support/nu9ve/agent")
        #expect(SurfaceClient.agentFolder(environment: ["NU9VE_AGENT_DIR": "/tmp/qa/agent"], home: home)?.path == "/tmp/qa/agent")
        #expect(SurfaceClient.agentFolder(environment: ["NU9VE_AGENT_DIR": "qa/agent"], home: home) == nil)
    }
}

extension SurfaceClientTests {
    /// An older agent creates its socket and makes it 0600 a moment later: the client still connects.
    @Test func aSocketThatBecomesPrivateJustAfterItAppearsIsTaken() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("runtime"), withIntermediateDirectories: true)
        let surface = client(dir)
        surface.start()
        #expect(surface.mode == .direct)
        let agent = try FakeAgent(folder: dir, mode: 0o755)
        defer { agent.stop() }
        try? await Task.sleep(for: .milliseconds(150))
        chmod(agent.path, 0o600)
        #expect(await eventually { surface.mode == .agent && agent.types() == ["hello"] })
        surface.stop()
    }
}

extension SurfaceClientTests {
    /// Surface §4.1 against a fake agent: nothing to an old agent, everything live again on a new connection.
    @Test func effectsGoOnlyToAnAgentThatDrawsThemAndAgainAfterARestart() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        var agent = try FakeAgent(folder: dir)
        let surface = client(dir)
        var done: [String] = [], unknown: [String] = []
        surface.onEffectDone = { done.append($0) }
        surface.onEffectUnknown = { unknown.append($0) }
        surface.start()
        #expect(await eventually { agent.types() == ["hello"] })

        // An agent before 0.5.0: no `effects` in its welcome, so the effect is kept but not sent.
        agent.send(["type": "welcome", "contract": "nu9ve-surface/1", "agent": "0.4.1", "devices": []])
        #expect(await eventually { surface.devices.isEmpty && surface.fps == nil })
        let catchup = SurfaceClient.Effect(id: "catchup", kind: .particles, anchor: "pad-1-8", region: .quadrant,
                                           color: .cyan, rgb: MIDILight.RGB(hex: "#3FA9F5"), energy: 0.7)
        surface.effect(catchup)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(agent.types() == ["hello"] && surface.effects == [catchup])

        // The agent restarts as 0.5.0: the live effect goes after its welcome, a `once` one too while live.
        agent.stop()
        agent = try FakeAgent(folder: dir)
        #expect(await eventually { agent.types() == ["hello"] })
        agent.send(["type": "welcome", "contract": "nu9ve-surface/1", "agent": "0.5.0", "fps": 30,
                    "effects": ["breathe", "particles", "converge", "glow", "burst", "finish"],
                    "devices": [["device": "pad-1", "profile": "novation-launchpad-pro", "port": "Launchpad Pro Standalone Port", "mode_ok": false]]])
        #expect(await eventually { agent.types() == ["hello", "effect"] })
        #expect(surface.fps == 30 && surface.effectKinds.count == 6 && surface.devices.first?.modeOK == false)
        let sent = agent.received[1]
        #expect(sent["id"] as? String == "catchup" && sent["kind"] as? String == "particles" && sent["region"] as? String == "quadrant")
        #expect(sent["anchor"] as? String == "pad-1-8" && sent["rgb"] as? String == "#3fa9f5" && sent["energy"] as? Double == 0.7)
        #expect(sent["color"] as? String == "cyan" && sent["once"] == nil)

        // The same effect again is not sent; a change replaces it by id; a list region goes as a list.
        surface.effect(catchup)
        var converge = catchup
        converge.kind = .converge
        converge.energy = nil
        surface.effect(converge)
        surface.effect(.init(id: "done", kind: .finish, anchor: "pad-1-8", region: .controls(["pad-1-7", "pad-2-8"]), once: true))
        surface.stopEffect("nothing")
        surface.stopEffect("catchup")
        #expect(await eventually { agent.types() == ["hello", "effect", "effect", "effect", "effect_stop"] })
        #expect(agent.received[2]["kind"] as? String == "converge" && agent.received[2]["energy"] == nil)
        #expect(agent.received[3]["region"] as? [String] == ["pad-1-7", "pad-2-8"] && agent.received[3]["once"] as? Bool == true)
        #expect(surface.effects.map(\.id) == ["done"])

        agent.send(["type": "effect_done", "id": "done"])
        agent.send(["type": "effect_unknown", "id": "beat"])
        agent.send(["type": "devices", "devices": [["device": "pad-1", "profile": "novation-launchpad-pro", "port": "Launchpad Pro Standalone Port", "mode_ok": true]]])
        #expect(await eventually { done == ["done"] && unknown == ["beat"] && surface.devices.first?.modeOK == true })
        #expect(surface.effects.isEmpty)
        surface.stop()
        agent.stop()
    }
}

extension SurfaceClientTests {
    /// Leaving: every action off and every effect stopped, then `bye` after the moment, then `then`.
    @Test func leaveSwitchesOffWaitsAndSaysBye() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let agent = try FakeAgent(folder: dir)
        defer { agent.stop() }
        let surface = client(dir)
        surface.start()
        #expect(await eventually { agent.types() == ["hello"] })
        agent.send(["type": "welcome", "contract": "nu9ve-surface/1", "agent": "0.5.1", "fps": 30,
                    "effects": ["breathe", "particles", "converge", "glow", "burst", "finish"], "devices": []])
        #expect(await eventually { surface.effectKinds.count == 6 })
        surface.update([.init("record.toggle", .active, light: MIDILight(.red, motion: .pulse))])
        surface.effect(.init(id: "glow", kind: .glow))
        #expect(await eventually { agent.types() == ["hello", "states", "effect"] })

        let asked = ContinuousClock.now
        var left: Duration?
        surface.leave(after: .milliseconds(300)) { left = ContinuousClock.now - asked }
        #expect(await eventually { left != nil })
        #expect(left! >= .milliseconds(300))
        #expect(await eventually { agent.types().last == "bye" })
        let types = agent.types()
        // Contains, not «the last effect»: the order of the frames is not the test's business.
        #expect(types.contains("effect_stop") && types.filter { $0 == "states" }.count == 2)
        let off = agent.received.last { $0["type"] as? String == "states" }?["states"] as? [[String: Any]] ?? []
        #expect(Set(off.compactMap { $0["action"] as? String }) == ["record.toggle", "mix.level"])
        #expect(off.allSatisfy { $0["state"] as? String == "off" && $0["light"] == nil })
        #expect(surface.effects.isEmpty)

        // Not connected: at once.
        var now = false
        surface.leave { now = true }
        #expect(now)
    }
}

extension SurfaceClientTests {
    /// `stop` wakes the accepting thread: a test process never stays alive on it.
    @Test func theFakeAgentStopsItsThread() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let idle = try FakeAgent(folder: dir)
        idle.stop()
        #expect(await eventually { idle.finished }, "no client ever came: accept() was blocked")
        let busy = try FakeAgent(folder: dir)
        let surface = client(dir)
        surface.start()
        #expect(await eventually { busy.types() == ["hello"] })
        busy.stop()
        #expect(await eventually { busy.finished })
        surface.stop()
    }
}
