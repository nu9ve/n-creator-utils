import Darwin
import Foundation
import Nu9veMIDI
import Nu9veSurface
import Testing
@testable import NuunCore

/// A fake agent: a Unix socket in `<folder>/runtime/surface` that records the frames it gets and sends what the
/// test asks. Copied from nu9ve/core `swift/Tests/Nu9veSurfaceTests/SurfaceClientTests.swift` (core 28c69f6):
/// test helpers are not part of the pinned library.
final class CatchupFakeAgent: @unchecked Sendable {
    let path: String
    private let listener: Int32
    private let lock = NSLock()
    private var client: Int32 = -1
    private var frames: [[String: Any]] = []
    private var stopped = false

    init(folder: URL) throws {
        let runtime = folder.appendingPathComponent("runtime")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        path = runtime.appendingPathComponent("surface").path
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        precondition(bound == 0 && listen(listener, 4) == 0)
        chmod(path, 0o600)
        Thread.detachNewThread { [self] in accept() }
    }

    private func accept() {
        while true {
            let fd = Darwin.accept(listener, nil, nil)
            if fd < 0 || lock.withLock({ stopped }) { if fd >= 0 { close(fd) }; return }
            lock.withLock { client = fd }
            var header = [UInt8](repeating: 0, count: 4)
            while recv(fd, &header, 4, MSG_WAITALL) == 4 {
                let size = header.reduce(0) { $0 << 8 | Int($1) }
                var payload = [UInt8](repeating: 0, count: size)
                guard recv(fd, &payload, size, MSG_WAITALL) == size else { break }
                if let m = try? JSONSerialization.jsonObject(with: Data(payload)) as? [String: Any] { lock.withLock { frames.append(m) } }
            }
        }
    }

    func send(_ message: [String: Any]) {
        let payload = try! JSONSerialization.data(withJSONObject: message)
        let n = payload.count
        let frame = [UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] + [UInt8](payload)
        let fd = lock.withLock { client }
        _ = frame.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    var received: [[String: Any]] { lock.withLock { frames } }
    func types() -> [String] { received.compactMap { $0["type"] as? String } }
    func clear() { lock.withLock { frames = [] } }

    /// The agent goes away: its socket closes and its file is removed. On macOS closing a listening socket does not
    /// wake a thread blocked in accept(), and a test process left that way never exits (2026-11-30): a connection of
    /// its own wakes it first, and the thread ends.
    func stop() {
        let fd = lock.withLock { stopped = true; return client }
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd) }
        let wake = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(wake, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(wake)
        shutdown(listener, SHUT_RDWR); close(listener)
        unlink(path)
    }

    // What nüün asked for, by kind of frame.
    func effects() -> [[String: Any]] { received.filter { $0["type"] as? String == "effect" } }
    func stops() -> [String] { received.filter { $0["type"] as? String == "effect_stop" }.compactMap { $0["id"] as? String } }
    /// The last state nüün sent for `action`, from `hello` or `states`.
    func lastState(_ action: String = CatchupCycle.action) -> [String: Any]? {
        for frame in received.reversed() where frame["type"] as? String == "states" || frame["type"] as? String == "hello" {
            if let state = (frame["states"] as? [[String: Any]])?.last(where: { $0["action"] as? String == action }) { return state }
        }
        return nil
    }
    func state(_ action: String = CatchupCycle.action) -> String? { lastState(action)?["state"] as? String }
}

private func shortFolder() -> URL {
    URL(fileURLWithPath: "/tmp/nuun-cs-\(UUID().uuidString.prefix(8))", isDirectory: true)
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

nonisolated(unsafe) private let welcome05: [String: Any] = [
    "type": "welcome", "contract": "nu9ve-surface/1", "agent": "0.5.0",
    "devices": [["device": "lp-1", "profile": "novation-launchpad-pro", "port": "Launchpad Pro Standalone Port", "mode_ok": true]],
    "effects": ["breathe", "particles", "converge", "glow", "burst", "finish"], "fps": 30,
]

private func press(_ agent: CatchupFakeAgent, _ action: String = CatchupCycle.action) {
    agent.send(["type": "action", "action": action, "device": "lp-1", "control": "pad", "via": "page", "host_ns": 1])
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1))) struct CatchupSurfaceTests {
    // MARK: pure

    @Test func cycleFollowsTheScreen() {
        var cycle = CatchupCycle()
        cycle.rgb = MIDILight.RGB(0x3f, 0xa9, 0xf5); cycle.color = .cyan
        let byAction = { (c: CatchupCycle) in Dictionary(uniqueKeysWithValues: c.states.map { ($0.action, $0) }) }
        // Away from Inicio: everything off, no effect.
        #expect(cycle.states.allSatisfy { $0.state == .off } && cycle.effects.isEmpty)
        cycle.screen = .home
        var states = byAction(cycle)
        #expect(states["catchup.start"]?.state == .available && states["catchup.start"]?.light?.motion == .solid)
        #expect(states["nuun.confirm"]?.state == .off && states["nuun.cancel"]?.state == .off && cycle.effects.isEmpty)
        cycle.pending = 50
        #expect(byAction(cycle)["catchup.start"]?.light?.motion == .pulse)
        let sparks = cycle.effects.first
        #expect(sparks?.kind == .particles && sparks?.region == .quadrant && sparks?.anchor == "pad-1-8" && sparks?.energy == 0.25)
        // The sheet: the button bright, sparks gather, green and red lit.
        cycle.screen = .sheet
        states = byAction(cycle)
        #expect(states["catchup.start"]?.state == .active && cycle.effects.first?.kind == .converge && cycle.effects.first?.id == sparks?.id)
        #expect(states["nuun.confirm"]?.light?.color == .green && states["nuun.cancel"]?.light?.color == .red)
        // Applying: glow; green waits, red pauses (pulse).
        cycle.phase = .running(0.5); cycle.busy = true
        states = byAction(cycle)
        #expect(cycle.effects.first?.kind == .glow && cycle.effects.first?.level == 0.35 && cycle.effects.first?.region == .all)
        #expect(states["nuun.confirm"]?.state == .off && states["nuun.cancel"]?.light?.motion == .pulse)
        // The ingest: green and red, no catch-up effect.
        cycle.phase = .idle; cycle.busy = false; cycle.screen = .panel
        states = byAction(cycle)
        #expect(states["catchup.start"]?.state == .off && states["nuun.confirm"]?.state == .available)
        // Only the sparks around green and red, in their colors.
        #expect(cycle.effects.map(\.id) == ["confirm.sparks", "cancel.sparks"])
        #expect(cycle.effects.map(\.anchor) == ["pad-8-8", "pad-8-1"] && cycle.effects.map(\.color) == [.green, .red])
        #expect(cycle.effects.allSatisfy { $0.kind == .particles && $0.region == .ring })
        cycle.screen = .home; cycle.phase = .failed
        #expect(byAction(cycle)["catchup.start"]?.state == .warning && cycle.effects.isEmpty)
        #expect(CatchupCycle.energy(0) == 0 && CatchupCycle.energy(400) == 1)
        #expect(CatchupCycle.glowLevel(0.51) == CatchupCycle.glowLevel(0.52))
    }

    @Test func nearestNamedColor() {
        #expect([.blue, .cyan].contains(CatchupCycle.nearest(MIDILight.RGB(0x3f, 0xa9, 0xf5))))
        #expect(CatchupCycle.nearest(MIDILight.RGB(255, 0, 0)) == .red)
        #expect(CatchupCycle.nearest(MIDILight.RGB(0, 255, 255)) == .cyan)
        #expect(CatchupCycle.nearest(MIDILight.RGB(200, 200, 200)) == .white)
        #expect(CatchupCycle.nearest(MIDILight.RGB(255, 140, 0)) == .orange)
    }

    // MARK: map

    @Test func factoryMapIsWrittenOnceAndOnlyGrows() throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let controllers = dir.appendingPathComponent("controllers")
        let surface = CatchupSurface(agentFolder: nil, controllers: controllers, opensMIDI: false)
        surface.start()
        defer { surface.stop() }
        let file = try MIDIMapFile.decode(Data(contentsOf: surface.mapFile!))
        #expect(surface.mapFile!.path.hasSuffix("controllers/_/nuun.json"))
        #expect(file.enabled && file.devices.first?.profile == "novation-launchpad-pro")
        #expect(file.devices.first?.mappings.map(\.control) == ["pad-1-8", "pad-8-8", "pad-8-1"])
        // A map from before green and red (the first E2 build) gets them; one the person moved keeps its place.
        var old = MIDIMapFile(enabled: true, devices: [MIDIDeviceMap(match: "Launchpad Pro", profile: "novation-launchpad-pro",
                                                                     mappings: [MIDIMapping(.control("pad-1-8"), action: "catchup.start"),
                                                                                MIDIMapping(.control("pad-8-8"), action: "nuun.cancel")])])
        #expect(!CatchupSurface.addMissing(&old))
        #expect(old.devices[0].mappings.map { "\($0.control!)=\($0.action)" } == ["pad-1-8=catchup.start", "pad-8-8=nuun.cancel"])
        var first = MIDIMapFile(enabled: true, devices: [MIDIDeviceMap(match: "Launchpad Pro", profile: "novation-launchpad-pro",
                                                                       mappings: [MIDIMapping(.control("pad-1-8"), action: "catchup.start")])])
        #expect(CatchupSurface.addMissing(&first))
        #expect(first.devices[0].mappings.map(\.control) == ["pad-1-8", "pad-8-8", "pad-8-1"])
        #expect(!CatchupSurface.addMissing(&first))
        // Off stays off.
        surface.setEnabled(false)
        let again = CatchupSurface(agentFolder: nil, controllers: controllers, opensMIDI: false)
        again.start()
        #expect(!again.enabled && again.mode == nil)
        // A map that does not read is kept as it is.
        try Data("{".utf8).write(to: surface.mapFile!)
        let broken = CatchupSurface(agentFolder: nil, controllers: controllers, opensMIDI: false)
        broken.start()
        #expect(broken.problem != nil && !broken.enabled)
        #expect(try String(contentsOf: surface.mapFile!, encoding: .utf8) == "{")
    }

    // MARK: with a fake agent

    private func connected(_ dir: URL) async throws -> (CatchupFakeAgent, CatchupSurface) {
        let agent = try CatchupFakeAgent(folder: dir)
        let surface = CatchupSurface(agentFolder: dir, controllers: dir.appendingPathComponent("controllers"),
                                     failureHold: .milliseconds(200), finishHold: .milliseconds(300), opensMIDI: false)
        surface.setColor(MIDILight.RGB(0x3f, 0xa9, 0xf5))
        surface.start()
        #expect(await eventually { agent.types().first == "hello" })
        return (agent, surface)
    }

    @Test func fullCycle() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        let hello = agent.received[0]
        #expect(hello["app"] as? String == "nuun")
        let ids = (hello["catalog"] as? [[String: Any]])?.compactMap { $0["id"] as? String }
        #expect(ids == ["catchup.start", "nuun.confirm", "nuun.cancel"])
        agent.send(welcome05)
        try await Task.sleep(for: .milliseconds(100))
        surface.focus()
        #expect(await eventually { agent.types().contains("focus") })

        var opened = 0, steps: [CatchupSurface.Step] = []
        surface.onOpen = { opened += 1 }
        surface.onStep = { steps.append($0) }

        // Inicio, 100 pending: the button pulses and the quadrant sparks at energy 0.5. Green and red do nothing.
        surface.update(screen: .home, pending: 100, busy: false)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "particles" })
        #expect(agent.effects().last?["energy"] as? Double == 0.5 && agent.effects().last?["rgb"] as? String == "#3fa9f5")
        #expect(agent.state() == "available" && (agent.lastState()?["light"] as? [String: Any])?["motion"] as? String == "pulse")
        press(agent, CatchupCycle.confirm)

        // The button opens «Poner al día» at once (no waiting for a second press).
        press(agent)
        #expect(await eventually { opened == 1 })
        #expect(steps.isEmpty)
        surface.update(screen: .sheet, pending: 100, busy: false)
        #expect(await eventually { agent.effects().contains { $0["kind"] as? String == "converge" } })
        #expect(agent.state() == "active" && agent.state(CatchupCycle.confirm) == "available" && agent.state(CatchupCycle.cancel) == "available")
        press(agent)                                   // the button again on the sheet: nothing
        press(agent, CatchupCycle.confirm); press(agent, CatchupCycle.cancel)
        #expect(await eventually { steps == [.primary, .secondary] })
        #expect(opened == 1)

        // The sheet applies: burst, glow that follows the progress; green waits, red pauses.
        surface.started()
        surface.update(screen: .sheet, pending: 100, busy: true)
        #expect(await eventually { agent.effects().contains { $0["kind"] as? String == "glow" } })
        #expect(await eventually { agent.effects().first { $0["kind"] as? String == "burst" }?["once"] as? Bool == true })
        #expect(await eventually { agent.stops().contains("catchup") && agent.state(CatchupCycle.confirm) == "off" })
        press(agent, CatchupCycle.confirm); press(agent, CatchupCycle.cancel)
        #expect(await eventually { steps == [.primary, .secondary, .secondary] })
        surface.progress(0.5)
        #expect(await eventually { agent.effects().last?["level"] as? Double == 0.35 })
        let sent = agent.effects().count
        surface.progress(0.51)
        try await Task.sleep(for: .milliseconds(80))
        #expect(agent.effects().count == sent)

        // Done: finish once, back to Inicio with the energy recomputed.
        surface.finished(success: true)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "finish" })
        #expect(agent.stops().contains("catchup.glow"))
        surface.update(screen: .home, pending: 20, busy: false)
        agent.send(["type": "effect_done", "id": CatchupCycle.done])
        #expect(await eventually { agent.effects().last?["kind"] as? String == "particles" })
        #expect(agent.effects().last?["energy"] as? Double == 0.1 && surface.cycle.phase == .idle)

        // Another screen: off and every effect stopped.
        surface.update(screen: .other, pending: 20, busy: false)
        #expect(await eventually { agent.state() == "off" && agent.stops().filter { $0 == "catchup" }.count == 2 })
    }

    @Test func failureDoesNotCelebrateAndBusyBlocksTheButton() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(welcome05)
        var opened = 0
        surface.onOpen = { opened += 1 }
        surface.update(screen: .home, pending: 10, busy: true)
        press(agent)
        try await Task.sleep(for: .milliseconds(100))
        #expect(opened == 0 && agent.state() == "off")

        surface.update(screen: .sheet, pending: 10, busy: false)
        surface.started()
        #expect(await eventually { agent.state() == "active" })
        agent.clear()
        surface.finished(success: false)
        #expect(await eventually { agent.state() == "warning" && agent.stops().contains("catchup.glow") })
        #expect(!agent.effects().contains { $0["kind"] as? String == "finish" })
        #expect(await eventually { surface.cycle.phase == .idle && agent.effects().contains { $0["kind"] as? String == "converge" } })
    }

    @Test func agentWithoutEffectsGetsOnlyTheLights() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(["type": "welcome", "contract": "nu9ve-surface/1", "agent": "0.4.1", "devices": []])
        try await Task.sleep(for: .milliseconds(100))
        surface.update(screen: .sheet, pending: 100, busy: false)
        surface.started(); surface.progress(0.8); surface.finished(success: true)
        #expect(await eventually { agent.state(CatchupCycle.confirm) == "available" })
        try await Task.sleep(for: .milliseconds(100))
        #expect(agent.effects().isEmpty && agent.stops().isEmpty)
    }

    @Test func agentRestartGetsStateAndEffectsAgain() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop() }
        agent.send(welcome05)
        surface.update(screen: .sheet, pending: 100, busy: true)
        surface.started(); surface.progress(0.4)
        #expect(await eventually { agent.effects().contains { $0["kind"] as? String == "glow" } })

        // The agent restarts: nüün connects again within the 2 s and sends its state and the glow, not the burst.
        agent.stop()
        let back = try CatchupFakeAgent(folder: dir)
        defer { back.stop() }
        #expect(await eventually { back.types().first == "hello" })
        #expect(back.state() == "active" && back.state(CatchupCycle.cancel) == "available")
        back.send(welcome05)
        #expect(await eventually { back.effects().contains { $0["kind"] as? String == "glow" } })
        #expect(!back.effects().contains { $0["kind"] as? String == "burst" })
        #expect(surface.mode == .agent)
        surface.finished(success: true)
        #expect(await eventually { back.effects().last?["kind"] as? String == "finish" })
    }

    @Test func noAgentIsDirectModeWithoutEffects() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let surface = CatchupSurface(agentFolder: dir, controllers: dir.appendingPathComponent("controllers"), opensMIDI: false)
        surface.start()
        defer { surface.stop() }
        #expect(surface.mode == .direct)
        surface.update(screen: .home, pending: 100, busy: false)
        // The agent shows up: the client connects by itself and gets the effects.
        let agent = try CatchupFakeAgent(folder: dir)
        defer { agent.stop() }
        #expect(await eventually { agent.types().first == "hello" })
        agent.send(welcome05)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "particles" })
        #expect(surface.mode == .agent)
    }

    // MARK: «Transferir» in the compact window

    @Test func compactIngestIsTransfer() {
        var cycle = CatchupCycle()
        cycle.color = .cyan; cycle.screen = .panel
        let start = { (c: CatchupCycle) in c.states.first { $0.action == CatchupCycle.action }! }
        // The full window's ingest: no «Transferir».
        #expect(start(cycle).state == .off && cycle.effects.allSatisfy { $0.anchor != CatchupCycle.anchor })
        cycle.compact = true
        #expect(start(cycle).state == .available && start(cycle).light?.color == .green && start(cycle).light?.motion == .solid)
        cycle.awaiting = true
        #expect(start(cycle).light?.motion == .pulse)
        #expect(cycle.effects.first?.kind == .converge && cycle.effects.first?.color == .green && cycle.effects.first?.rgb == nil)
        cycle.busy = true; cycle.transfer = 0.5
        #expect(start(cycle).state == .active && cycle.effects.first?.kind == .glow && cycle.effects.first?.level == 0.35)
        #expect(cycle.effects.first?.color == .green)
    }

    @Test func transferPressIsTheNextStep() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(welcome05)
        var opened = 0, steps: [CatchupSurface.Step] = []
        surface.onOpen = { opened += 1 }
        surface.onStep = { steps.append($0) }
        surface.update(screen: .panel, pending: 100, busy: false, compact: true, awaiting: true)
        #expect(await eventually { agent.effects().contains { $0["kind"] as? String == "converge" && $0["color"] as? String == "green" } })
        #expect(agent.effects().contains { $0["id"] as? String == "confirm.sparks" })
        press(agent)
        #expect(await eventually { steps == [.primary] })
        #expect(opened == 0)
        press(agent, CatchupCycle.confirm)
        #expect(await eventually { steps == [.primary, .primary] })
        #expect(await eventually { agent.effects().contains { $0["id"] as? String == "step.burst" && $0["anchor"] as? String == "pad-8-8" && $0["once"] as? Bool == true } })
        // Copying: glow with the progress; the button waits.
        surface.update(screen: .panel, pending: 100, busy: true, compact: true, awaiting: false, transfer: 0.2)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "glow" && agent.effects().last?["level"] as? Double == 0.2 })
        press(agent)
        try await Task.sleep(for: .milliseconds(100))
        #expect(steps == [.primary, .primary])
        // While it copies, green and red have no sparks.
        #expect(await eventually { agent.stops().contains("confirm.sparks") && agent.stops().contains("cancel.sparks") })
        // Done and back to Inicio: the glow goes, the catch-up sparks come back.
        surface.update(screen: .home, pending: 100, busy: false)
        #expect(await eventually { agent.stops().contains("catchup.glow") && agent.effects().last?["kind"] as? String == "particles" })
    }

    @Test func quittingTurnsEverythingOffBeforeBye() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { agent.stop() }
        agent.send(welcome05)
        surface.update(screen: .home, pending: 100, busy: false)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "particles" })
        var done = false
        surface.leave(after: .milliseconds(150)) { done = true }
        #expect(await eventually { done })
        #expect(await eventually { agent.types().last == "bye" })
        let types = agent.types()
        let bye = types.lastIndex(of: "bye")!, stop = types.lastIndex(of: "effect_stop")!
        #expect(stop < bye && agent.state() == "off" && agent.stops().contains("catchup"))
    }
}
