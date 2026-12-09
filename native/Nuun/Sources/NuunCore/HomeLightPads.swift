import Foundation
import Nu9veLights
import Nu9veMIDI
import Nu9veSurface

/// The bottom row selects a target. The selected target temporarily takes the main grid.
public struct HomeLightPads: Equatable, Sendable {
    public static let slots = (1...6).map { "nuun.lights.slot.\($0)" }
    public static let previous = "nuun.lights.previous"
    public static let next = "nuun.lights.next"
    static let levels = [0, 50, 75, 100]
    static let levelActions = levels.map { "nuun.lights.all.\($0)" }
    static var rowActions: [String] { slots + [previous, next] }
    static var actions: [String] { rowActions + levelActions }

    public enum RoomScene: CaseIterable, Equatable, Sendable {
        case warm, neutral, cool

        var mirek: Int { switch self { case .warm: 370; case .neutral: 285; case .cool: 180 } }
        var level: Double { switch self { case .warm: 50; case .neutral: 75; case .cool: 100 } }
        var light: MIDILight { switch self { case .warm: MIDILight(.orange); case .neutral: MIDILight(.white); case .cool: MIDILight(.cyan) } }
    }

    public enum Command: Equatable, Sendable {
        case state(LightState, transition: String? = nil)
        case scene(String)
        case look(String)
        case all(Int)
        case room(RoomScene)
    }

    public struct Choice: Equatable, Sendable {
        public enum Label: Equatable, Sendable {
            case on, off, brightness(Int), temperature(Int), color(MIDIColor, pale: Bool = false), named(String)
        }
        public let label: Label
        public let command: Command
        fileprivate let light: MIDILight
    }

    public struct Target: Equatable, Sendable {
        public let id: String
        public let name: String
        public let group: Bool
        public let choices: [Choice]
        fileprivate let light: MIDILight
        fileprivate var switchOn: Bool? = nil
    }

    public struct Button: Identifiable, Equatable, Sendable {
        public enum Label: Equatable, Sendable {
            case target(String, group: Bool), choice(Choice.Label), room(RoomScene), all(Int), previous, next, moreLights, scenes
        }
        public let id: String
        public let control: String
        public let label: Label
        public let light: MIDILight
        public var targetID: String? = nil
    }

    public struct Panel: Equatable, Sendable {
        public var title: String?
        public var buttons: [Button] = []
        public var back: Bool = false
        public var cancelControl: String?
        public var scenes: Bool = false
        public init() {}
    }

    struct Look: Decodable, Equatable, Sendable {
        struct Assignment: Decodable, Equatable, Sendable {
            let target: String
            let state: LightState
        }
        let id: String
        let states: [Assignment]?
    }

    private(set) var targets: [Target] = []
    private var selected: String?
    private var selectedAction: String?
    private var listPage = 0
    private var scenePage: Int?
    private var presets: [HomeLights.Preset] = []
    private var levelsAvailable = false
    private var choicePage = 0
    private var controls: [String: String] = [:]
    private var grid: [(action: String, control: String)] {
        CatchupCycle.pendingControls.compactMap { control in
            guard let action = controls.first(where: { $0.value == control })?.key,
                  CatchupCycle.pendingSlot(action) != nil else { return nil }
            return (action, control)
        }
    }
    private var selection: Target? { targets.first { $0.id == selected } }
    private var listSlots: [String] { Self.slots.filter { controls[$0] != nil } }
    private var pageSize: Int { max(1, listSlots.count) }
    private var paged: Bool { controls[Self.previous] != nil && controls[Self.next] != nil }
    private var choices: [(action: String, control: String, choice: Choice)] {
        guard let selection else { return [] }
        return zip(grid, selection.choices.dropFirst(choicePage * grid.count)).map { slot, choice in
            (slot.action, slot.control, choice)
        }
    }

    mutating func update(_ targets: [Target], controls: [String: String],
                         presets: [HomeLights.Preset] = [], levelsAvailable: Bool = false) {
        let updated = targets.first(where: { $0.id == selected })
        if self.controls != controls || selection?.choices != updated?.choices || selection?.switchOn != updated?.switchOn {
            back()
        }
        self.targets = targets
        self.controls = controls
        self.presets = presets
        self.levelsAvailable = levelsAvailable
        scenePage = paged && !sceneItems.isEmpty ? scenePage.map { min($0, (sceneItems.count - 1) / pageSize) } : nil
        listPage = paged ? min(listPage, max(0, targets.count - 1) / pageSize) : 0
    }

    mutating func back() { selected = nil; selectedAction = nil; choicePage = 0 }

    private var sceneItems: [(label: Button.Label, light: MIDILight, command: Command)] {
        (levelsAvailable ? RoomScene.allCases : []).map { (.room($0), $0.light, .room($0)) }
            + presets.compactMap { preset in
                guard case .look(let id) = preset.source else { return nil }
                return (.choice(.named(preset.title)), Self.padColor(preset.color, fallback: .purple, dim: !preset.active), .look(id))
            }
    }

    var panel: Panel {
        guard !targets.isEmpty, !listSlots.isEmpty else { return Panel() }
        var output = Panel()
        output.cancelControl = controls[CatchupCycle.cancel]
        let page: Int
        let hasNext: Bool
        if let selection {
            output.title = selection.name
            output.back = true
            if let isOn = selection.switchOn, let action = selectedAction, let control = controls[action] {
                output.buttons = [Button(id: action, control: control, label: .choice(isOn ? .off : .on),
                                         light: MIDILight(isOn ? .red : .green), targetID: selection.id)]
                return output
            }
            output.buttons = choices.map { Button(id: $0.action, control: $0.control, label: .choice($0.choice.label), light: $0.choice.light) }
            page = choicePage
            hasNext = !grid.isEmpty && (choicePage + 1) * grid.count < selection.choices.count
        } else if let scenePage {
            output.scenes = true
            output.buttons = zip(listSlots, sceneItems.dropFirst(scenePage * pageSize)).compactMap { action, scene in
                controls[action].map { Button(id: action, control: $0, label: scene.label, light: scene.light) }
            }
            page = scenePage + 1
            hasNext = (scenePage + 1) * pageSize < sceneItems.count
        } else {
            output.buttons = zip(listSlots, targets.dropFirst(listPage * pageSize)).compactMap { action, target in
                controls[action].map { Button(id: action, control: $0, label: .target(target.name, group: target.group), light: target.light, targetID: target.id) }
            }
            page = listPage
            hasNext = (listPage + 1) * pageSize < targets.count || !sceneItems.isEmpty
        }
        if selection == nil && levelsAvailable {
            output.buttons += zip(Self.levelActions, Self.levels).compactMap { action, level in
                controls[action].map { Button(id: action, control: $0, label: .all(level),
                                              light: MIDILight(level == 0 ? .red : .white, dim: level == 50)) }
            }
        }
        let opensScenes = selection == nil && scenePage == nil && !sceneItems.isEmpty
        let moreLights = opensScenes && targets.count > pageSize
        if paged && (page > 0 || moreLights), let control = controls[Self.previous] {
            output.buttons.append(Button(id: Self.previous, control: control, label: moreLights ? .moreLights : .previous,
                                         light: MIDILight(.cyan)))
        }
        if paged && hasNext, let control = controls[Self.next] {
            output.buttons.append(Button(id: Self.next, control: control, label: opensScenes ? .scenes : .next,
                                         light: MIDILight(.cyan)))
        }
        return output
    }

    mutating func press(_ action: String) -> (target: String?, command: Command)? {
        guard panel.buttons.contains(where: { $0.id == action }) else { return nil }
        if action == Self.previous || action == Self.next {
            let direction = action == Self.previous ? -1 : 1
            if selection != nil {
                choicePage += direction
            } else if let scenePage {
                self.scenePage = scenePage + direction >= 0 ? scenePage + direction : nil
            } else if !sceneItems.isEmpty {
                if direction > 0 { scenePage = 0 }
                else { listPage = (listPage + 1) % ((targets.count + pageSize - 1) / pageSize) }
            } else {
                listPage += direction
            }
            return nil
        }
        if let level = Self.levelActions.firstIndex(of: action) {
            return (nil, .all(Self.levels[level]))
        }
        if let selection, let isOn = selection.switchOn, action == selectedAction {
            back()
            return (selection.id, .state(LightState(on: !isOn)))
        }
        if let selection, let choice = choices.first(where: { $0.action == action })?.choice {
            back()
            return (selection.id, choice.command)
        }
        guard let index = listSlots.firstIndex(of: action) else { return nil }
        if let scenePage {
            let scene = sceneItems[scenePage * pageSize + index]
            self.scenePage = nil
            return (nil, scene.command)
        }
        let target = targets[listPage * pageSize + index]
        guard target.switchOn != nil || !grid.isEmpty else { return nil }
        selected = target.id
        selectedAction = action
        return nil
    }

    var states: [SurfaceClient.State] {
        let lit = Dictionary(uniqueKeysWithValues: panel.buttons.map { ($0.id, $0.light) })
        return Self.actions.map { action in
            lit[action].map { .init(action, .available, light: $0) } ?? .init(action, .off)
        }
    }

    static func targets(_ inventory: LightsInventory, view: LightsView?, suite: [Look], app: [Look]) -> [Target] {
        let fixtures = inventory.fixtures.filter { HomeLights.isWritable($0) }
        let lights = fixtures.compactMap { fixture -> Target? in
            let choices = choices(fixture, inventory: inventory, view: view, suite: suite, app: app)
            guard !choices.isEmpty else { return nil }
            let powerOnly = fixture.capabilities.contains("switch") || (
                fixture.capabilities.contains("on")
                    && Set(fixture.capabilities).isDisjoint(with: ["brightness", "color", "temperature"])
            )
            return Target(id: fixture.id, name: fixture.name, group: false, choices: choices,
                          light: padColor(HomeLights.shownPreview(fixture), fallback: .white, dim: fixture.shown.on != true),
                          switchOn: powerOnly ? fixture.shown.on : nil)
        }
        guard !lights.isEmpty else { return [] }
        let writable = Set(fixtures.map(\.id))
        let groups = inventory.groups.compactMap { group -> Target? in
            guard group.members.contains(where: writable.contains) else { return nil }
            let choices = inventory.scenes.filter { $0.group == group.id }.map { scene in
                Choice(label: .named(scene.name), command: .scene(scene.id), light: MIDILight(.purple, dim: !scene.active))
            }
            guard !choices.isEmpty else { return nil }
            return Target(id: group.id, name: group.name, group: true, choices: choices, light: MIDILight(.purple))
        }
        return lights + groups
    }

    private static func choices(_ fixture: LightsFixture, inventory: LightsInventory, view: LightsView?,
                                suite: [Look], app: [Look]) -> [Choice] {
        let capabilities = Set(fixture.capabilities)
        var choices: [Choice] = []
        if capabilities.contains("on") || capabilities.contains("switch") {
            choices += [
                Choice(label: .on, command: .state(LightState(on: true)), light: MIDILight(.green)),
                Choice(label: .off, command: .state(LightState(on: false)), light: MIDILight(.red)),
            ]
        }
        if !capabilities.contains("switch") {
            if capabilities.contains("brightness") {
                choices += [25, 50, 75, 100].map {
                    Choice(label: .brightness($0), command: .state(LightState(on: true, brightness: Double($0))),
                           light: MIDILight(.white, dim: $0 < 75))
                }
            }
            if capabilities.contains("temperature") {
                choices += [200, 300, 450].map {
                    Choice(label: .temperature($0), command: .state(LightState(mirek: $0)),
                           light: padColor(HomeLights.preview(LightState(on: true, mirek: $0), capabilities: fixture.capabilities)))
                }
            }

        }
        let targets = Set([fixture.id] + inventory.groups.filter { $0.members.contains(fixture.id) }.map(\.id))
        let presets = (view?.ordered ?? []).compactMap { look -> Choice? in
            guard look.scene == nil, look.layer == "suite" || look.layer == "app",
                  let document = (look.layer == "suite" ? suite : app).first(where: { $0.id == look.id }),
                  let assignment = document.states?.last(where: { targets.contains($0.target) }),
                  let state = supported(assignment.state, capabilities: capabilities) else { return nil }
            return Choice(label: .named(look.title), command: .state(state, transition: look.transition),
                          light: padColor(look.color, fallback: .purple))
        }
        let colors = !capabilities.contains("switch") && capabilities.contains("color") ? colorChoices : []
        return colors + choices + presets
    }

    /// Saturated and light variants occupy separate rows; RGB also specifies the exact LED color.
    private static let colorChoices: [Choice] = [false, true].flatMap { pale in
        let palette: [(MIDIColor, MIDILight.RGB)] = [
            (.red, .init(255, 0, 0)), (.orange, .init(255, 96, 0)), (.yellow, .init(255, 215, 0)), (.green, .init(0, 255, 0)),
            (.cyan, .init(0, 255, 255)), (.blue, .init(0, 50, 255)), (.purple, .init(150, 0, 255)), (.pink, .init(255, 15, 120)),
        ]
        return palette.map { hue, color in
            func channel(_ value: UInt8) -> UInt8 { pale ? UInt8((Int(value) + 255) / 2) : value }
            let rgb = MIDILight.RGB(channel(color.red), channel(color.green), channel(color.blue))
            let xy = HomeLights.xy(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
            return Choice(label: .color(hue, pale: pale), command: .state(LightState(xy: xy)), light: MIDILight(hue, rgb: rgb))
        }
    }

    private static func supported(_ state: LightState, capabilities: Set<String>) -> LightState? {
        let power = capabilities.contains("on") || capabilities.contains("switch")
        if state.on == false { return power ? LightState(on: false) : nil }
        let dimmer = !capabilities.contains("switch")
        let value = LightState(on: power ? state.on : nil,
                               brightness: dimmer && capabilities.contains("brightness") ? state.brightness : nil,
                               xy: dimmer && capabilities.contains("color") ? state.xy : nil,
                               mirek: dimmer && capabilities.contains("temperature") && state.xy == nil ? state.mirek : nil)
        return value == LightState() ? nil : value
    }

    private static func padColor(_ hex: String?, fallback: MIDIColor = .white, dim: Bool = false) -> MIDILight {
        guard let hex, let rgb = MIDILight.RGB(hex: hex) else { return MIDILight(fallback, dim: dim) }
        return MIDILight(MIDIColor.nearest(rgb), dim: dim, rgb: rgb)
    }
}
