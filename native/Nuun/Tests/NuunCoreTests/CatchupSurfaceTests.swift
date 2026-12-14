import Darwin
import Foundation
import Nu9veLights
import Nu9veMIDI
import Nu9veSurface
import Nu9veSurfaceTesting
import Testing
@testable import NuunCore

/// The core's fake agent (Nu9veSurfaceTesting, core 946bd30), with what nüün asked for, by kind of frame.
typealias CatchupFakeAgent = FakeAgent

extension FakeAgent {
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
        // At Inicio red waits, dim, to close the window (2026-12-04).
        #expect(states["nuun.confirm"]?.state == .off && cycle.effects.isEmpty)
        #expect(states["nuun.cancel"]?.state == .available && states["nuun.cancel"]?.light?.dim == true)
        cycle.pending = 50
        #expect(byAction(cycle)["catchup.start"]?.light?.motion == .pulse)
        let sparks = cycle.effects.first
        #expect(sparks?.kind == .particles && sparks?.region == .quadrant && sparks?.anchor == "pad-1-8" && sparks?.energy == 0.25)
        // The sheet lights only the controls for the current step.
        cycle.screen = .sheet
        states = byAction(cycle)
        #expect(states["catchup.start"]?.state == .off && cycle.effects.allSatisfy { $0.anchor != CatchupCycle.anchor })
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
        #expect([.blue, .cyan].contains(MIDIColor.nearest(MIDILight.RGB(0x3f, 0xa9, 0xf5))))
        #expect(MIDIColor.nearest(MIDILight.RGB(255, 0, 0)) == .red)
        #expect(MIDIColor.nearest(MIDILight.RGB(0, 255, 255)) == .cyan)
        #expect(MIDIColor.nearest(MIDILight.RGB(200, 200, 200)) == .white)
        #expect(MIDIColor.nearest(MIDILight.RGB(255, 140, 0)) == .orange)
    }


    @Test func homeLightPadsRequireThePageAndYieldToTheFlow() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(welcome05)
        let inventory = try JSONDecoder().decode(LightsInventory.self, from: Data("""
            {"revision":1,"bridges":[],"fixtures":[{"id":"plug","brand":"kasa","name":"Plug","capabilities":["switch"],
            "reachable":true,"state":{"on":true}}],"groups":[],"scenes":[],"holds":{},"protocols":[]}
            """.utf8))
        let targets = HomeLightPads.targets(inventory, view: nil, suite: [], app: [])
        let choose = HomeLightPads.slots[0]
        var sent: [String] = []
        surface.onLight = { id, command in
            if let id, command == .state(LightState(on: false)) { sent.append(id) }
        }
        surface.update(screen: .home, pending: 1, busy: false, lightTargets: targets, lightsAvailable: true)
        #expect(await eventually { surface.mode == .agent && surface.hasDevice })
        #expect(surface.lightPanel.buttons.isEmpty)
        agent.send(["type": "page", "device": "lp-1", "page": true])
        #expect(await eventually { agent.state(choose) == "available" })
        press(agent, choose)
        #expect(await eventually { surface.lightPanel.title == "Plug" })
        #expect(surface.lightPanel.buttons.count == 1)
        #expect(surface.lightPanel.buttons.first?.id == choose)
        #expect(surface.lightPanel.buttons.first?.light.color == .red)
        press(agent, CatchupCycle.cancel)
        #expect(await eventually { surface.lightPanel.title == nil })
        #expect(sent.isEmpty)
        press(agent, choose)
        #expect(await eventually { surface.lightPanel.back })
        surface.update(screen: .home, pending: 1, busy: false, lightTargets: targets, lightsAvailable: false)
        #expect(await eventually { agent.state(choose) == "off" })
        surface.pressLightPad(choose)
        #expect(!surface.lightPanel.back)
        surface.update(screen: .home, pending: 1, busy: false, lightTargets: targets, lightsAvailable: true)
        press(agent, choose)
        #expect(await eventually { surface.lightPanel.back })
        agent.send(["type": "page", "device": "lp-1", "page": false])
        #expect(await eventually { surface.lightPanel.buttons.isEmpty })
        surface.pressLightPad(choose)
        agent.send(["type": "page", "device": "lp-1", "page": true])
        #expect(await eventually { surface.lightPanel.buttons.first?.label == .target("Plug", group: false) })
        press(agent, choose)
        #expect(await eventually { surface.lightPanel.back })
        press(agent, choose)
        #expect(await eventually { sent == ["plug"] && !surface.lightPanel.back })
        surface.update(screen: .panel, pending: 1, busy: true)
        #expect(await eventually { agent.state(choose) == "off" })
    }

    @Test func lightMapKeepsCustomPadsAndTheLightListPaginates() throws {
        var file = CatchupSurface.factoryMap()
        let custom = MIDIMapping(.control("pad-7-1"), action: CatchupCycle.confirm)
        file.devices[0].assign(.control("pad-7-1"), action: custom.action)
        _ = CatchupSurface.addMissing(&file)
        #expect(file.devices[0].mappings.contains(custom))
        #expect(file.devices[0].mappings.allSatisfy { $0.action != HomeLightPads.slots[0] })

        let fixture = """
            {"id":"plug","brand":"kasa","name":"Plug","capabilities":["switch"],"reachable":true,"state":{"on":false}}
            """
        let fixtures = (1...7).map { fixture.replacingOccurrences(of: "plug", with: "plug\($0)") }.joined(separator: ",")
        let inventory = try JSONDecoder().decode(LightsInventory.self, from: Data("""
            {"revision":1,"bridges":[],"fixtures":[\(fixtures)],"groups":[],"scenes":[],"holds":{},"protocols":[]}
            """.utf8))
        var pads = HomeLightPads()
        let controls = Dictionary(uniqueKeysWithValues: CatchupSurface.factoryMappings.map { ($0.action, $0.control) })
        pads.update(HomeLightPads.targets(inventory, view: nil, suite: [], app: []), controls: controls, levelsAvailable: true)
        #expect(pads.panel.buttons.filter { $0.control.hasPrefix("pad-7-") }.count == 8)
        #expect(pads.press(HomeLightPads.previous) == nil)
        let first = try #require(HomeLightPads.slots.first)
        #expect(pads.press(first) == nil && pads.panel.title == "Plug")
        #expect(pads.panel.buttons.first?.light.color == .green)
        let pressed = pads.press(first)
        let action = try #require(pressed)
        #expect(action.target == "plug7" && action.command == .state(LightState(on: true)))
        #expect(pads.panel.buttons.filter { $0.control.hasPrefix("pad-7-") }.map(\.label) == [.target("Plug", group: false), .moreLights, .scenes])
        _ = pads.press(HomeLightPads.next)
        #expect(pads.panel.scenes)
        #expect(pads.panel.buttons.map(\.label).prefix(3) == [.room(.warm), .room(.neutral), .room(.cool)])
        #expect(pads.press(first)?.command == .room(.warm) && !pads.panel.scenes)
    }


    @Test func aColorLightGetsSixteenSwatchesInTwoTapsAndSuspendsInicio() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(welcome05)
        let inventory = try JSONDecoder().decode(LightsInventory.self, from: Data("""
            {"revision":1,"bridges":[],"fixtures":[{"id":"hue:lamp","brand":"hue","name":"Lamp",
            "capabilities":["on","brightness","color","temperature"],"reachable":true,"state":{"on":false}}],
            "groups":[],"scenes":[],"holds":{},"protocols":[]}
            """.utf8))
        let targets = HomeLightPads.targets(inventory, view: nil, suite: [], app: [])
        let pending = [CatchupCycle.PendingPad(id: "a", color: .blue, checked: true)]
        var opened = 0, toggled: [String] = [], commands: [HomeLightPads.Command] = []
        surface.onOpen = { opened += 1 }
        surface.onPending = { toggled.append($0) }
        surface.onLight = { id, command in if id == "hue:lamp" { commands.append(command) } }
        surface.update(screen: .home, pending: 1, busy: false, pendingPads: pending, lightTargets: targets, lightLevelsAvailable: true, lightsAvailable: true)
        agent.send(["type": "page", "device": "lp-1", "page": true])
        let lamp = HomeLightPads.slots[0]
        let all75 = HomeLightPads.levelActions[2]
        #expect(await eventually { agent.state(lamp) == "available" && agent.state(all75) == "available" })
        #expect(surface.lightPanel.buttons.first { $0.id == all75 }?.control == "pad-8-5")
        press(agent, lamp)
        #expect(await eventually { surface.lightPanel.back && agent.state(CatchupCycle.action) == "off" && agent.state(all75) == "off" })
        let colors = surface.lightPanel.buttons.filter { if case .choice(.color) = $0.label { return true }; return false }
        #expect(colors.map(\.control) == Array(CatchupCycle.pendingControls.prefix(16)))
        #expect(Set(colors.compactMap(\.light.rgb)).count == 16)
        #expect(surface.lightPanel.buttons.contains { $0.label == .choice(.on) })
        #expect(surface.lightPanel.buttons.contains { $0.label == .choice(.brightness(100)) })
        #expect(surface.lightPanel.buttons.contains { $0.label == .choice(.temperature(450)) })
        #expect(!surface.lightPanel.buttons.contains { $0.id == HomeLightPads.next })
        press(agent, CatchupCycle.action)
        let chosen = try #require(colors.first)
        press(agent, chosen.id)
        #expect(await eventually { commands.count == 1 && agent.state(CatchupCycle.action) == "available" })
        #expect(opened == 0 && toggled.isEmpty && !surface.lightPanel.back)
        if case .state(let state, _) = commands.first {
            #expect(state.on == nil && state.brightness == nil && state.xy != nil)
        } else { Issue.record("Expected a color-only command") }
        press(agent, chosen.id)
        #expect(await eventually { toggled == ["a"] })
    }


    @Test func expandedLightsKeepsTheLightMapAndRedReturnsToInicio() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(welcome05)
        let inventory = try JSONDecoder().decode(LightsInventory.self, from: Data("""
            {"revision":1,"bridges":[],"fixtures":[{"id":"hue:lamp","brand":"hue","name":"Lamp",
            "capabilities":["on","brightness","color"],"reachable":true,"state":{"on":false}}],
            "groups":[],"scenes":[],"holds":{},"protocols":[]}
            """.utf8))
        let targets = HomeLightPads.targets(inventory, view: nil, suite: [], app: [])
        let pending = [CatchupCycle.PendingPad(id: "one", color: .blue, checked: true)]
        var exits = 0, opened = 0
        surface.onOpen = { opened += 1 }
        surface.onDismiss = {
            exits += 1
            surface.update(screen: .home, pending: 1, busy: false, pendingPads: pending,
                           lightTargets: targets, lightLevelsAvailable: true, lightsAvailable: true)
        }
        surface.update(screen: .lights, pending: 1, busy: false, pendingPads: pending,
                       lightTargets: targets, lightLevelsAvailable: true, lightsAvailable: true)
        agent.send(["type": "page", "device": "lp-1", "page": true])
        let lamp = HomeLightPads.slots[0]
        #expect(await eventually { agent.state(lamp) == "available" && agent.state(CatchupCycle.action) == "off" })
        #expect(agent.state(CatchupCycle.ResultAction.eject.rawValue) == "off")
        press(agent, CatchupCycle.action)
        press(agent, lamp)
        #expect(await eventually { surface.lightPanel.back })
        press(agent, CatchupCycle.cancel)
        #expect(await eventually { !surface.lightPanel.back })
        #expect(exits == 0 && opened == 0)
        press(agent, CatchupCycle.cancel)
        #expect(await eventually { exits == 1 && agent.state(CatchupCycle.action) == "available" })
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
        #expect(file.devices.first?.mappings.compactMap(\.control) == CatchupSurface.factoryMappings.map(\.control))
        // A map from before green and red (the first E2 build) gets them; one the person moved keeps its place.
        var old = MIDIMapFile(enabled: true, devices: [MIDIDeviceMap(match: "Launchpad Pro", profile: "novation-launchpad-pro",
                                                                     mappings: [MIDIMapping(.control("pad-1-8"), action: "catchup.start"),
                                                                                MIDIMapping(.control("pad-8-8"), action: "nuun.cancel")])])
        #expect(CatchupSurface.addMissing(&old))
        #expect(!CatchupSurface.addMissing(&old))
        #expect(old.devices[0].mappings.prefix(2).map { "\($0.control!)=\($0.action)" } == ["pad-1-8=catchup.start", "pad-8-8=nuun.cancel"])
        var first = MIDIMapFile(enabled: true, devices: [MIDIDeviceMap(match: "Launchpad Pro", profile: "novation-launchpad-pro",
                                                                       mappings: [MIDIMapping(.control("pad-1-8"), action: "catchup.start")])])
        #expect(CatchupSurface.addMissing(&first))
        #expect(first.devices[0].mappings.compactMap(\.control) == CatchupSurface.factoryMappings.map(\.control))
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

    @Test func sourceRowMigratesOnlyAnUnmodifiedFactoryMap() {
        let old = [("pad-2-1", CatchupCycle.previousSources), ("pad-2-8", CatchupCycle.nextSources)]
            + CatchupCycle.sourceSlots.enumerated().map { ("pad-2-\($0.offset + 2)", $0.element) }
        var previous = CatchupSurface.factoryMap()
        previous.devices[0].mappings.removeAll { $0.control?.hasPrefix("pad-2-") == true }
        previous.devices[0].mappings += old.map { MIDIMapping(.control($0.0), action: $0.1) }
        var customized = previous
        customized.devices[0].mappings[customized.devices[0].mappings.count - 1].color = .red
        #expect(!CatchupSurface.moveFactorySourceRow(&customized))
        #expect(CatchupSurface.moveFactorySourceRow(&previous))
        #expect(CatchupSurface.addMissing(&previous))
        #expect(Set(previous.devices[0].mappings) == Set(CatchupSurface.factoryMap().devices[0].mappings))
    }

    @Test func redAtInicioClosesTheWindowOnlyWhenNothingRuns() {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        var dismissed = 0, steps = 0
        surface.onDismiss = { dismissed += 1 }
        surface.onStep = { _ in steps += 1 }
        surface.update(screen: .home, pending: 3, busy: false)
        surface.press(CatchupCycle.cancel)
        #expect(dismissed == 1 && steps == 0)
        surface.update(screen: .home, pending: 3, busy: true)
        surface.press(CatchupCycle.cancel)
        #expect(dismissed == 1)
        #expect(surface.cycle.states.first { $0.action == CatchupCycle.cancel }?.state == .off)
        // On a screen with steps, red still goes back.
        surface.update(screen: .panel, pending: 3, busy: false)
        surface.press(CatchupCycle.cancel)
        #expect(dismissed == 1 && steps == 1)
    }

    @Test func pendingRowsAreThePadsOfTheReview() {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        var toggled: [String] = []
        surface.onPending = { toggled.append($0) }
        var result: [CatchupCycle.ResultAction] = []
        surface.onResult = { result.append($0) }
        let pads = (0..<35).map { i in
            CatchupCycle.PendingPad(id: "row\(i)", color: i == 0 ? .blue : .orange, checked: i % 2 == 0, blocked: i == 1)
        }
        surface.update(screen: .panel, pending: 0, busy: false, pendingPads: pads)
        let states = Dictionary(uniqueKeysWithValues: surface.cycle.states.map { ($0.action, $0) })
        // Slot 1 is pad-3-1, which the factory map gives to «Expulsar SD»: on the review it is the first row.
        #expect(CatchupCycle.pendingControls[0] == "pad-3-1" && CatchupCycle.pendingControls[31] == "pad-6-8")
        #expect(CatchupCycle.sharedPendingActions[CatchupCycle.ResultAction.eject.rawValue] == 0)
        #expect(states[CatchupCycle.ResultAction.eject.rawValue]?.light?.color == .blue
                && states[CatchupCycle.ResultAction.eject.rawValue]?.light?.dim == false)
        #expect(states[CatchupCycle.ResultAction.library.rawValue]?.light == MIDILight(.red, dim: true))
        #expect(states[CatchupCycle.pendingSlots[3]]?.light?.dim == true && states[CatchupCycle.pendingSlots[4]]?.light?.dim == false)
        #expect(states[CatchupCycle.nextSources]?.light?.dim == false && states[CatchupCycle.previousSources]?.light?.dim == true)
        // A press checks or unchecks; the shared pad never runs its other action; a blocked row only warns.
        surface.press(CatchupCycle.ResultAction.eject.rawValue)
        surface.press(CatchupCycle.pendingSlots[3])
        surface.press(CatchupCycle.ResultAction.library.rawValue)
        #expect(toggled == ["row0", "row3"] && result.isEmpty)
        #expect(surface.cycle.warnedPad == "row1")
        // Past 32: the next page shows the rest from the first pad.
        surface.press(CatchupCycle.nextSources)
        surface.press(CatchupCycle.ResultAction.eject.rawValue)
        #expect(toggled.last == "row32" && surface.cycle.shownPads.count == 3)
        let paged = Dictionary(uniqueKeysWithValues: surface.cycle.states.map { ($0.action, $0) })
        #expect(paged[CatchupCycle.pendingSlots[5]]?.state == .off)
        // Away from the review the pads go dark and the shared ones are theirs again.
        surface.update(screen: .home, pending: 0, busy: false)
        #expect(surface.cycle.states.filter { CatchupCycle.pendingSlots.contains($0.action) }.allSatisfy { $0.state == .off })
        #expect(surface.cycle.pendingPage == 0)
    }

    @Test func inicioShowsItsListOnThePadsAndRingsTheSparks() {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        var toggled: [String] = [], opened = 0
        surface.onPending = { toggled.append($0) }
        surface.onOpen = { opened += 1 }
        surface.update(screen: .home, pending: 5, busy: false)
        #expect(surface.cycle.effects.first { $0.id == CatchupCycle.sparks }?.region == .quadrant)
        let pads = [CatchupCycle.PendingPad(id: "sd", color: .blue, checked: true),
                    CatchupCycle.PendingPad(id: "finales", color: .orange, checked: false)]
        surface.update(screen: .home, pending: 5, busy: false, pendingPads: pads)
        #expect(surface.cycle.padsVisible)
        #expect(surface.cycle.effects.first { $0.id == CatchupCycle.sparks }?.region == .ring)
        let states = Dictionary(uniqueKeysWithValues: surface.cycle.states.map { ($0.action, $0) })
        #expect(states[CatchupCycle.ResultAction.eject.rawValue]?.light == MIDILight(.blue, dim: false))
        #expect(states[CatchupCycle.ResultAction.library.rawValue]?.light == MIDILight(.orange, dim: true))
        #expect(states[CatchupCycle.action]?.state == .available && states[CatchupCycle.cancel]?.state == .available)
        surface.press(CatchupCycle.ResultAction.library.rawValue)
        surface.press(CatchupCycle.action)
        #expect(toggled == ["finales"] && opened == 1)
        // While something runs, the pads wait dark.
        surface.update(screen: .home, pending: 5, busy: true, pendingPads: pads)
        surface.press(CatchupCycle.ResultAction.eject.rawValue)
        #expect(toggled == ["finales"])
        #expect(surface.cycle.states.filter { CatchupCycle.pendingSlots.contains($0.action) }.allSatisfy { $0.state == .off })
    }

    @Test func factoryMapPutsPendingSlotsOnlyOnFreePads() {
        let controls = CatchupSurface.factoryMappings.map(\.control)
        #expect(Set(controls).count == controls.count)
        let slots = CatchupSurface.factoryMappings.filter { CatchupCycle.pendingSlots.contains($0.action) }
        #expect(slots.count == 32 - CatchupCycle.sharedPendingActions.count)
        #expect(slots.allSatisfy { CatchupCycle.pendingControls.firstIndex(of: $0.control) == CatchupCycle.pendingSlots.firstIndex(of: $0.action) })
    }

    @Test func visibleStripScrollsAtItsEdgesAndStalkerHasItsOwnPad() {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        var scroll: [Int] = []
        var selected: [String] = []
        surface.onScrollSources = { scroll.append($0) }
        surface.onSource = { selected.append($0) }
        surface.update(screen: .panel, pending: 0, busy: false, compact: true,
                       sources: ["first", "second", "stalker"], canResize: true, scrollEdges: [1])
        let states = Dictionary(uniqueKeysWithValues: surface.cycle.states.map { ($0.action, $0) })
        #expect(states[CatchupCycle.resize]?.light?.dim == true)
        #expect(states[CatchupCycle.previousSources]?.light?.dim == true)
        #expect(states[CatchupCycle.nextSources]?.light?.dim == false)
        surface.press(CatchupCycle.previousSources)
        surface.press(CatchupCycle.nextSources)
        surface.press(CatchupCycle.sourceSlots[2])
        #expect(scroll == [1] && selected == ["stalker"])
    }

    @Test func relocatesFactoryPreviewScrollWithoutTakingCustomControls() {
        var previous = CatchupSurface.factoryMap()
        previous.devices[0].mappings.removeAll { [CatchupCycle.previewUp, CatchupCycle.previewDown].contains($0.action) }
        previous.devices[0].mappings += [
            MIDIMapping(.control("pad-6-1"), action: CatchupCycle.previewUp),
            MIDIMapping(.control("pad-7-1"), action: CatchupCycle.previewDown)
        ]
        var customized = previous
        customized.devices[0].mappings.append(MIDIMapping(.control("pad-3-8"), action: "custom"))
        #expect(!CatchupSurface.moveFactoryPreviewScroll(&customized))
        #expect(CatchupSurface.moveFactoryPreviewScroll(&previous))
        #expect(CatchupSurface.addMissing(&previous))
        #expect(previous.devices[0].mappings(action: CatchupCycle.previewUp).first?.control == "pad-3-8")
        #expect(previous.devices[0].mappings(action: CatchupCycle.previewDown).first?.control == "pad-4-8")
    }

    @Test func previewPadsRespectVerticalEdgesAndDoNotScrollSources() {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        var scrolled: [Int] = []
        surface.onScrollPreviews = { scrolled.append($0) }
        surface.update(screen: .panel, pending: 0, busy: false, compact: true,
                       previewsVisible: true, previewEdges: [1])
        let lights = Dictionary(uniqueKeysWithValues: surface.cycle.states.map { ($0.action, $0) })
        #expect(lights[CatchupCycle.previewUp]?.light?.dim == true)
        #expect(lights[CatchupCycle.previewDown]?.light?.dim == false)
        surface.press(CatchupCycle.previewUp)
        surface.press(CatchupCycle.previewDown)
        surface.press(CatchupCycle.nextSources)
        surface.update(screen: .sheet, pending: 0, busy: false)
        surface.press(CatchupCycle.previewDown)
        #expect(scrolled == [1])
        #expect(surface.cycle.states.first { $0.action == CatchupCycle.previewDown }?.state == .off)
    }

    @Test func holdingScrollRepeatsUntilReleaseOrEdge() async throws {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        var previewSteps = 0, sourceSteps = 0
        surface.onScrollPreviews = { _ in previewSteps += 1 }
        surface.onScrollSources = { _ in sourceSteps += 1 }
        surface.update(screen: .panel, pending: 0, busy: false, compact: true, sources: ["card"], scrollEdges: [1],
                       previewsVisible: true, previewEdges: [1])
        surface.control(CatchupCycle.previewDown, value: 1, device: "lp-1", control: "pad-4-8")
        #expect(previewSteps == 1)
        #expect(await eventually { previewSteps >= 2 })
        surface.control(CatchupCycle.previewDown, value: 0, device: "lp-1", control: "pad-4-8")
        let released = previewSteps
        surface.control(CatchupCycle.nextSources, value: 1, device: "lp-1", control: "pad-2-8")
        #expect(await eventually { sourceSteps >= 2 })
        surface.update(screen: .panel, pending: 0, busy: false, compact: true, sources: ["card"])
        let atEdge = sourceSteps
        try await Task.sleep(for: .milliseconds(340))
        #expect(previewSteps == released && sourceSteps == atEdge)
        surface.stop()
    }

    @Test func resultLightsAndRoutesOnlyAvailableActions() {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        var actions: [CatchupCycle.ResultAction] = []
        var steps: [CatchupSurface.Step] = []
        surface.onResult = { actions.append($0) }
        surface.onStep = { steps.append($0) }
        let resultActions: [CatchupCycle.ResultAction] = [.eject, .library, .activity, .home]
        let light = { (action: String) in surface.cycle.states.first { $0.action == action } }
        surface.update(screen: .panel, pending: 0, busy: true, compact: true, advance: .off, transfer: 0.5)
        #expect(resultActions.allSatisfy { light($0.rawValue)?.state == .off && light($0.rawValue)?.light == nil })
        for action in resultActions { surface.press(action.rawValue) }
        surface.press(CatchupCycle.action)
        #expect(actions.isEmpty)
        surface.update(screen: .panel, pending: 0, busy: false, compact: true, resultVisible: true, canEject: true)
        #expect(resultActions.map { light($0.rawValue)?.light?.color } == [.red, .blue, .blue, .green])
        #expect(light(CatchupCycle.action)?.light?.color == .green)
        for action in resultActions { surface.press(action.rawValue) }
        surface.press(CatchupCycle.action)
        surface.press(CatchupCycle.confirm)
        surface.press(CatchupCycle.cancel)
        #expect(actions == resultActions + [.newIngest] && steps == [.primary, .secondary])
        surface.update(screen: .panel, pending: 0, busy: false, compact: true, resultVisible: true)
        #expect(light(CatchupCycle.ResultAction.eject.rawValue)?.state == .off)
        #expect(light(CatchupCycle.ResultAction.eject.rawValue)?.light == nil)
        surface.press(CatchupCycle.ResultAction.eject.rawValue)
        #expect(actions.count == 5)
        var opened = false
        surface.onOpen = { opened = true }
        surface.update(screen: .home, pending: 1, busy: false, canResize: true, resultVisible: true, canEject: true)
        #expect(resultActions.allSatisfy { light($0.rawValue)?.state == .off && light($0.rawValue)?.light == nil })
        #expect(light(CatchupCycle.action)?.state == .available)
        #expect(light(CatchupCycle.resize)?.state == .available)
        for action in resultActions { surface.press(action.rawValue) }
        surface.press(CatchupCycle.action)
        #expect(actions.count == 5 && opened)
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

    /// Surface §7.1 (agent 0.9.0): closing the last window sends `hidden: true` and keeps the connection; opening one
    /// sends `hidden: false`, then the activation's `focus`. Started hidden (at login), the `hello` already says it.
    @Test func closingTheLastWindowLetsThePageGo() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        #expect(agent.received[0]["hidden"] == nil)
        agent.send(welcome05)
        surface.setHidden(true)
        surface.setHidden(true)
        #expect(await eventually { agent.types().contains("hidden") })
        let hiddenFrames = { agent.received.filter { $0["type"] as? String == "hidden" }.compactMap { $0["hidden"] as? Bool } }
        #expect(hiddenFrames() == [true])
        #expect(!agent.types().contains("bye") && surface.mode == .agent && surface.hidden)
        surface.setHidden(false)
        surface.focus()
        #expect(await eventually { agent.types().last == "focus" })
        #expect(hiddenFrames() == [true, false] && !surface.hidden)

        let dir2 = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir2) }
        let agent2 = try CatchupFakeAgent(folder: dir2)
        let background = CatchupSurface(agentFolder: dir2, controllers: dir2.appendingPathComponent("controllers"), opensMIDI: false)
        defer { background.stop(); agent2.stop() }
        background.setHidden(true)
        background.start()
        #expect(await eventually { agent2.types().first == "hello" })
        #expect(agent2.received[0]["hidden"] as? Bool == true)
    }

    @Test func fullCycle() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        let hello = agent.received[0]
        #expect(hello["app"] as? String == "nuun")
        let ids = (hello["catalog"] as? [[String: Any]])?.compactMap { $0["id"] as? String }
        #expect(ids == CatchupSurface.catalog(.cyan).map(\.id))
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
        #expect(await eventually { agent.stops().contains("catchup") && agent.state(CatchupCycle.confirm) == "available" })
        #expect(agent.state() == "off" && agent.state(CatchupCycle.confirm) == "available" && agent.state(CatchupCycle.cancel) == "available")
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
        #expect(await eventually { agent.state() == "off" && agent.state(CatchupCycle.confirm) == "off" })
        agent.clear()
        surface.finished(success: false)
        #expect(await eventually { agent.state(CatchupCycle.confirm) == "warning" && agent.stops().contains("catchup.glow") })
        #expect(!agent.effects().contains { $0["kind"] as? String == "finish" })
        #expect(await eventually { surface.cycle.phase == .idle && agent.state(CatchupCycle.confirm) == "available" })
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
        #expect(back.state() == "off" && back.state(CatchupCycle.cancel) == "available")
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
        #expect(start(cycle).state == .off)
        let confirm = { (c: CatchupCycle) in c.states.first { $0.action == CatchupCycle.confirm }! }
        #expect(confirm(cycle).light == MIDILight(.green))
        cycle.advance = .blocked
        #expect(confirm(cycle).light == MIDILight(.green, dim: true))
        #expect(cycle.effects.allSatisfy { $0.color != .green })
        cycle.busy = true; cycle.transfer = 0.5
        #expect(start(cycle).state == .active && cycle.effects.first?.kind == .glow && cycle.effects.first?.level == 0.35)
        #expect(cycle.effects.first?.color == .green)
        // An agent with `sweep` (0.5.1): bars across the rows, never dimmer than 0.35.
        cycle.lines = true
        #expect(cycle.effects.first?.kind == .sweep && cycle.effects.first?.level == 0.35 && cycle.effects.first?.color == .green)
        #expect(cycle.effects.first?.anchor == CatchupCycle.anchor)
        cycle.transferUpward = true
        cycle.transfer = 1
        #expect(cycle.effects.first?.level == 0.6 && cycle.effects.first?.anchor == CatchupCycle.confirmControl)
    }

    @Test func sweepOnlyWithAnAgentThatDrawsIt() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        var welcome = welcome05
        welcome["agent"] = "0.5.1"
        welcome["effects"] = ["breathe", "particles", "converge", "glow", "burst", "finish", "sweep"]
        agent.send(welcome)
        surface.update(screen: .panel, pending: 0, busy: true, compact: true, transfer: 0.5)
        // The welcome resends what the client keeps; nüün then replaces it with the bars, under the same id.
        #expect(await eventually { agent.effects().last { $0["id"] as? String == CatchupCycle.glow }?["kind"] as? String == "sweep" })
        #expect(agent.effects().last?["color"] as? String == "green")
    }

    @Test func onlyTheLowerGreenStepsInCompactIngest() async throws {
        let dir = shortFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (agent, surface) = try await connected(dir)
        defer { surface.stop(); agent.stop() }
        agent.send(welcome05)
        var opened = 0, steps: [CatchupSurface.Step] = []
        surface.onOpen = { opened += 1 }
        surface.onStep = { steps.append($0) }
        surface.update(screen: .panel, pending: 100, busy: false, compact: true, advance: .blocked)
        #expect(await eventually { agent.effects().contains { $0["id"] as? String == "cancel.sparks" } })
        press(agent)
        press(agent, CatchupCycle.confirm)
        #expect(await eventually { steps == [.primary] })
        #expect(opened == 0)
        #expect(agent.effects().allSatisfy { $0["id"] as? String != "step.burst" })
        surface.update(screen: .panel, pending: 100, busy: false, compact: true, advance: .ready)
        #expect(await eventually { agent.effects().contains { $0["id"] as? String == "confirm.sparks" } })
        press(agent, CatchupCycle.confirm)
        #expect(await eventually { steps == [.primary, .primary] })
        #expect(await eventually { agent.effects().contains { $0["id"] as? String == "step.burst" && $0["anchor"] as? String == "pad-8-8" && $0["once"] as? Bool == true } })
        // Copying: glow with the progress; the button waits.
        surface.update(screen: .panel, pending: 100, busy: true, compact: true, advance: .off, transfer: 0.2)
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

    @Test func cardPadsPageAndSelectOnlyInCompactInput() {
        let surface = CatchupSurface(agentFolder: nil, controllers: nil, opensMIDI: false)
        let cards = (1...8).map { "card-\($0)" }
        var selected: [String] = []
        var resized = 0
        surface.onSource = { selected.append($0) }
        surface.onResize = { resized += 1 }
        surface.update(screen: .panel, pending: 0, busy: false, compact: true, sources: cards, canResize: true)
        #expect(surface.cycle.shownSources == Array(cards.prefix(6)))
        surface.press(CatchupCycle.sourceSlots[0])
        surface.press(CatchupCycle.nextSources)
        #expect(surface.cycle.shownSources == Array(cards.suffix(2)))
        surface.press(CatchupCycle.sourceSlots[2])
        surface.press(CatchupCycle.sourceSlots[1])
        surface.press(CatchupCycle.resize)
        #expect(selected == ["card-1", "card-8"] && resized == 1)
        surface.update(screen: .sheet, pending: 0, busy: false, compact: true, sources: cards)
        #expect(surface.cycle.shownSources.isEmpty && surface.cycle.sourcePage == 0)
        surface.press(CatchupCycle.sourceSlots[0])
        surface.press(CatchupCycle.resize)
        #expect(selected.count == 2 && resized == 1)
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
