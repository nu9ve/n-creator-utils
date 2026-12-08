import Foundation
import Nu9veLights
import Nu9veMIDI
import Nu9veSurface

/// The bottom row in Inicio. Each press selects a target first, then one of its supported commands.
public struct HomeLightPads: Equatable, Sendable {
    public static let slots = (1...6).map { "nuun.lights.slot.\($0)" }
    public static let previous = "nuun.lights.previous"
    public static let next = "nuun.lights.next"

    public enum Command: Equatable, Sendable {
        case state(LightState, transition: String? = nil)
        case scene(String)
    }

    public struct Choice: Equatable, Sendable {
        public enum Label: Equatable, Sendable {
            case on, off, brightness(Int), temperature(Int), color(MIDIColor), named(String)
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
    }

    public struct Button: Identifiable, Equatable, Sendable {
        public enum Label: Equatable, Sendable {
            case target(String, group: Bool), choice(Choice.Label), previous, next
        }
        public let id: String
        public let control: String
        public let label: Label
        public let light: MIDILight
    }

    public struct Panel: Equatable, Sendable {
        public var title: String?
        public var buttons: [Button] = []
        public var back: Bool = false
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
    private var listPage = 0
    private var choicePage = 0
    private var controls: [String: String] = [:]
    private var selection: Target? { targets.first { $0.id == selected } }
    private var slots: [String] { Self.slots.filter { controls[$0] != nil } }
    private var pageSize: Int { max(1, slots.count) }
    private var paged: Bool { controls[Self.previous] != nil && controls[Self.next] != nil }

    mutating func update(_ targets: [Target], controls: [String: String]) {
        if self.controls != controls || selection?.choices != targets.first(where: { $0.id == selected })?.choices {
            back()
        }
        self.targets = targets
        self.controls = controls
        listPage = paged ? min(listPage, max(0, targets.count - 1) / pageSize) : 0
    }

    mutating func back() { selected = nil; choicePage = 0 }

    var panel: Panel {
        guard !targets.isEmpty, !slots.isEmpty else { return Panel() }
        var output = Panel()
        output.title = selection?.name
        output.back = selection != nil
        let page = selection == nil ? listPage : choicePage
        let offset = page * pageSize
        for (index, action) in slots.enumerated() {
            guard let control = controls[action] else { continue }
            if let selection, selection.choices.indices.contains(offset + index) {
                let choice = selection.choices[offset + index]
                output.buttons.append(Button(id: action, control: control, label: .choice(choice.label), light: choice.light))
            } else if selection == nil, targets.indices.contains(offset + index) {
                let target = targets[offset + index]
                output.buttons.append(Button(id: action, control: control, label: .target(target.name, group: target.group), light: target.light))
            }
        }
        if paged && page > 0, let control = controls[Self.previous] {
            output.buttons.append(Button(id: Self.previous, control: control, label: .previous, light: MIDILight(.cyan)))
        }
        if paged && offset + pageSize < (selection?.choices.count ?? targets.count), let control = controls[Self.next] {
            output.buttons.append(Button(id: Self.next, control: control, label: .next, light: MIDILight(.cyan)))
        }
        return output
    }

    mutating func press(_ action: String) -> (target: String, command: Command)? {
        guard panel.buttons.contains(where: { $0.id == action }) else { return nil }
        if action == Self.previous || action == Self.next {
            let direction = action == Self.previous ? -1 : 1
            if selection == nil { listPage += direction } else { choicePage += direction }
            return nil
        }
        guard let index = slots.firstIndex(of: action) else { return nil }
        if let selection {
            let command = selection.choices[choicePage * pageSize + index].command
            back()
            return (selection.id, command)
        }
        selected = targets[listPage * pageSize + index].id
        return nil
    }

    var states: [SurfaceClient.State] {
        let lit = Dictionary(uniqueKeysWithValues: panel.buttons.map { ($0.id, $0.light) })
        return (Self.slots + [Self.previous, Self.next]).map { action in
            lit[action].map { .init(action, .available, light: $0) } ?? .init(action, .off)
        }
    }

    static func targets(_ inventory: LightsInventory, view: LightsView?, suite: [Look], app: [Look]) -> [Target] {
        let fixtures = inventory.fixtures.filter { HomeLights.isWritable($0) }
        let lights = fixtures.compactMap { fixture -> Target? in
            let choices = choices(fixture, inventory: inventory, view: view, suite: suite, app: app)
            guard !choices.isEmpty else { return nil }
            return Target(id: fixture.id, name: fixture.name, group: false, choices: choices,
                          light: padColor(HomeLights.shownPreview(fixture), fallback: .white, dim: fixture.shown.on != true))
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
                    Choice(label: .temperature($0), command: .state(LightState(on: true, mirek: $0)),
                           light: padColor(HomeLights.preview(LightState(on: true, mirek: $0), capabilities: fixture.capabilities)))
                }
            }
            if capabilities.contains("color") {
                let palette: [(MIDIColor, Double, Double, Double)] = [
                    (.red, 1, 0, 0), (.orange, 1, 0.4, 0), (.yellow, 1, 1, 0), (.green, 0, 1, 0),
                    (.cyan, 0, 1, 1), (.blue, 0, 0, 1), (.purple, 0.6, 0, 1), (.pink, 1, 0.15, 0.5),
                ]
                choices += palette.map { color, red, green, blue in
                    Choice(label: .color(color), command: .state(LightState(on: true, xy: HomeLights.xy(red: red, green: green, blue: blue))),
                           light: MIDILight(color))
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
        // The first page keeps power (when supported) and at least one scene/preset close at hand.
        choices.insert(contentsOf: presets, at: choices.first?.label == .on ? 2 : 0)
        return choices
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
