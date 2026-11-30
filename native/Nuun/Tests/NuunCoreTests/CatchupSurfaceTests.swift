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
            if fd < 0 { return }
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

    /// The agent goes away: its socket closes and its file is removed.
    func stop() {
        let fd = lock.withLock { client }
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd) }
        shutdown(listener, SHUT_RDWR); close(listener)
        unlink(path)
    }

    // What nüün asked for, by kind of frame.
    func effects() -> [[String: Any]] { received.filter { $0["type"] as? String == "effect" } }
    func stops() -> [String] { received.filter { $0["type"] as? String == "effect_stop" }.compactMap { $0["id"] as? String } }
    func lastState() -> String? {
        for frame in received.reversed() {
            let states = frame["type"] as? String == "states" ? frame["states"] : frame["type"] as? String == "hello" ? frame["states"] : nil
            if let state = (states as? [[String: Any]])?.last(where: { $0["action"] as? String == CatchupCycle.action }) {
                return state["state"] as? String
            }
        }
        return nil
    }
    func lastState(motion: Bool) -> String? {
        for frame in received.reversed() where frame["type"] as? String == "states" || frame["type"] as? String == "hello" {
            if let state = (frame["states"] as? [[String: Any]])?.last { return (state["light"] as? [String: Any])?["motion"] as? String }
        }
        return nil
    }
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

private func press(_ agent: CatchupFakeAgent) {
    agent.send(["type": "action", "action": CatchupCycle.action, "device": "lp-1", "control": "pad-1-8", "via": "page", "host_ns": 1])
}

@MainActor
@Suite(.serialized) struct CatchupSurfaceTests {
    // MARK: pure

    @Test func cycleFollowsProposalSection5() {
        var cycle = CatchupCycle()
        cycle.rgb = MIDILight.RGB(0x3f, 0xa9, 0xf5); cycle.color = .cyan
        #expect(cycle.state.state == .off && cycle.effects.isEmpty)        // away from Inicio
        cycle.onHome = true
        #expect(cycle.state.state == .available && cycle.state.light?.dim == true && cycle.state.light?.motion == .solid)
        #expect(cycle.effects.isEmpty)                                       // nothing pending: dim, no effect
        cycle.pending = 50
        #expect(cycle.state.light?.motion == .pulse && cycle.state.light?.rgb?.hex == "#3fa9f5")
        let sparks = cycle.effects.first
        #expect(sparks?.kind == .particles && sparks?.region == .quadrant && sparks?.anchor == "pad-1-8" && sparks?.energy == 0.25)
        cycle.phase = .armed
        #expect(cycle.state.state == .warning && cycle.effects.first?.kind == .converge && cycle.effects.first?.id == sparks?.id)
        cycle.phase = .running(0.5)
        #expect(cycle.state.state == .active && cycle.effects.first?.kind == .glow && cycle.effects.first?.region == .all)
        #expect(cycle.effects.first?.level == 0.35)
        cycle.phase = .failed
        #expect(cycle.state.state == .warning && cycle.effects.isEmpty)
        cycle.phase = .idle; cycle.busy = true
        #expect(cycle.state.state == .off && cycle.effects.isEmpty)
        #expect(CatchupCycle.energy(0) == 0 && CatchupCycle.energy(400) == 1)
        #expect(CatchupCycle.glowLevel(0.51) == CatchupCycle.glowLevel(0.52))
    }

    @Test func nearestNamedColor() {
        #expect(CatchupCycle.nearest(MIDILight.RGB(0x3f, 0xa9, 0xf5)) == .blue || CatchupCycle.nearest(MIDILight.RGB(0x3f, 0xa9, 0xf5)) == .cyan)
        #expect(CatchupCycle.nearest(MIDILight.RGB(255, 0, 0)) == .red)
        #expect(CatchupCycle.nearest(MIDILight.RGB(0, 255, 255)) == .cyan)
        #expect(CatchupCycle.nearest(MIDILight.RGB(200, 200, 200)) == .white)
        #expect(CatchupCycle.nearest(MIDILight.RGB(255, 140, 0)) == .orange)
    }

    // MARK: map

    @Test func factoryMapIsWrittenOnceAndKept() throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let surface = CatchupSurface(agentFolder: nil, controllers: dir.appendingPathComponent("controllers"), opensMIDI: false)
        surface.start()
        defer { surface.stop() }
        let file = try MIDIMapFile.decode(Data(contentsOf: surface.mapFile!))
        #expect(surface.mapFile!.path.hasSuffix("controllers/_/nuun.json"))
        #expect(file.enabled && file.devices.first?.profile == "novation-launchpad-pro")
        #expect(file.devices.first?.mappings == [MIDIMapping(.control("pad-1-8"), action: "catchup.start")])
        // The person's map is never rewritten: off stays off.
        surface.setEnabled(false)
        let again = CatchupSurface(agentFolder: nil, controllers: dir.appendingPathComponent("controllers"), opensMIDI: false)
        again.start()
        #expect(!again.enabled && again.mode == nil)
        // A map that does not read is kept as it is.
        try Data("{".utf8).write(to: surface.mapFile!)
        let broken = CatchupSurface(agentFolder: nil, controllers: dir.appendingPathComponent("controllers"), opensMIDI: false)
        broken.start()
        #expect(broken.problem != nil && !broken.enabled)
        #expect(try String(contentsOf: surface.mapFile!, encoding: .utf8) == "{")
    }

    // MARK: with a fake agent

    private func connected(_ dir: URL, confirm: Duration = .seconds(4)) async throws -> (CatchupFakeAgent, CatchupSurface) {
        let agent = try CatchupFakeAgent(folder: dir)
        let surface = CatchupSurface(agentFolder: dir, controllers: dir.appendingPathComponent("controllers"),
                                     confirmWindow: confirm, failureHold: .milliseconds(200), finishHold: .milliseconds(300),
                                     opensMIDI: false)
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
        let item = (hello["catalog"] as? [[String: Any]])?.first
        #expect(item?["id"] as? String == "catchup.start" && item?["title"] as? String == "Poner al día")
        agent.send(welcome05)
        try await Task.sleep(for: .milliseconds(100))

        surface.focus()
        #expect(await eventually { agent.types().contains("focus") })

        // Inicio, 100 files pending: the button pulses and the quadrant sparks at energy 0.5.
        surface.update(onHome: true, pending: 100, busy: false)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "particles" })
        let sparks = agent.effects().last!
        #expect(sparks["region"] as? String == "quadrant" && sparks["anchor"] as? String == "pad-1-8")
        #expect(sparks["energy"] as? Double == 0.5 && sparks["rgb"] as? String == "#3fa9f5")
        #expect(agent.lastState() == "available" && agent.lastState(motion: true) == "pulse")

        // First press: warning and converge, same id (the agent keeps the phase).
        var confirmed = 0
        surface.onConfirm = { confirmed += 1; return true }
        press(agent)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "converge" })
        #expect(agent.effects().last?["id"] as? String == sparks["id"] as? String && agent.lastState() == "warning")
        #expect(confirmed == 0)

        // Second press: confirmed, burst once, then glow over everything that follows the progress.
        press(agent)
        #expect(await eventually { confirmed == 1 && agent.effects().contains { $0["kind"] as? String == "glow" } })
        #expect(agent.stops().contains("catchup") && agent.lastState() == "active")
        let burst = agent.effects().first { $0["kind"] as? String == "burst" }
        #expect(burst?["once"] as? Bool == true)
        surface.progress(0.5)
        #expect(await eventually { agent.effects().last?["level"] as? Double == 0.35 })
        let sent = agent.effects().count
        surface.progress(0.51)                       // same step: nothing new
        try await Task.sleep(for: .milliseconds(80))
        #expect(agent.effects().count == sent)

        // Done: finish once, back to Inicio with the energy recomputed.
        surface.finished(success: true)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "finish" })
        #expect(agent.stops().contains("catchup.glow"))
        surface.update(onHome: true, pending: 20, busy: false)
        agent.send(["type": "effect_done", "id": CatchupCycle.done])
        #expect(await eventually { agent.effects().last?["kind"] as? String == "particles" })
        #expect(agent.effects().last?["energy"] as? Double == 0.1 && surface.cycle.phase == .idle)

        // Away from Inicio: off and every effect stopped.
        surface.update(onHome: false, pending: 20, busy: false)
        #expect(await eventually { agent.lastState() == "off" && agent.stops().filter { $0 == "catchup" }.count == 2 })
    }

    @Test func confirmationTimesOutAndFailureDoesNotCelebrate() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir, confirm: .milliseconds(200))
        defer { surface.stop(); agent.stop() }
        agent.send(welcome05)
        surface.update(onHome: true, pending: 10, busy: false)
        surface.onConfirm = { true }
        press(agent)
        #expect(await eventually { agent.lastState() == "warning" })
        // No second press within the window: back to waiting, particles again.
        #expect(await eventually { agent.lastState() == "available" && agent.effects().last?["kind"] as? String == "particles" })

        press(agent)
        #expect(await eventually { agent.lastState() == "warning" })
        press(agent)
        #expect(await eventually { agent.lastState() == "active" })
        agent.clear()
        surface.finished(success: false)
        #expect(await eventually { agent.lastState() == "warning" && agent.stops().contains("catchup.glow") })
        #expect(!agent.effects().contains { $0["kind"] as? String == "finish" })
        #expect(await eventually { agent.lastState() == "available" && agent.effects().last?["kind"] as? String == "particles" })

        // A confirmation that does not start anything goes back to waiting.
        surface.onConfirm = { false }
        press(agent); press(agent)
        #expect(await eventually { surface.cycle.phase == .idle && agent.lastState() == "available" })
        // Nothing pending: a press does nothing.
        surface.update(onHome: true, pending: 0, busy: false)
        press(agent)
        try await Task.sleep(for: .milliseconds(100))
        #expect(surface.cycle.phase == .idle)
    }

    @Test func agentWithoutEffectsGetsOnlyTheLight() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(["type": "welcome", "contract": "nu9ve-surface/1", "agent": "0.4.1", "devices": []])
        try await Task.sleep(for: .milliseconds(100))
        surface.update(onHome: true, pending: 100, busy: false)
        surface.onConfirm = { true }
        press(agent); press(agent)
        #expect(await eventually { agent.lastState() == "active" })
        surface.progress(0.8); surface.finished(success: true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(agent.effects().isEmpty && agent.stops().isEmpty)
    }

    @Test func agentRestartGetsStateAndEffectsAgain() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop() }
        agent.send(welcome05)
        surface.update(onHome: true, pending: 100, busy: false)
        surface.onConfirm = { true }
        press(agent); press(agent)
        surface.progress(0.4)
        #expect(await eventually { agent.effects().contains { $0["kind"] as? String == "glow" } })

        // The agent restarts: nüün connects again within the 2 s and sends its state and the glow, not the burst.
        agent.stop()
        let back = try CatchupFakeAgent(folder: dir)
        defer { back.stop() }
        #expect(await eventually { back.types().first == "hello" })
        let states = back.received[0]["states"] as? [[String: Any]]
        #expect(states?.first?["state"] as? String == "active")
        back.send(welcome05)
        #expect(await eventually { back.effects().contains { $0["kind"] as? String == "glow" } })
        #expect(!back.effects().contains { $0["kind"] as? String == "burst" })
        #expect(surface.mode == .agent)
        // The cycle goes on with the new agent.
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
        surface.update(onHome: true, pending: 100, busy: false)
        #expect(surface.cycle.state.state == .available)
        // The agent shows up: the client connects by itself and gets the effects.
        let agent = try CatchupFakeAgent(folder: dir)
        defer { agent.stop() }
        #expect(await eventually { agent.types().first == "hello" })
        agent.send(welcome05)
        #expect(await eventually { agent.effects().last?["kind"] as? String == "particles" })
        #expect(surface.mode == .agent)
    }
}
