// Port of nu9ve-midi src/class.rs: device classes, roles and the default map (contracts/nu9ve-controller-map-v1.md
// §7). Any controller works in any app without a hand-made map: the app's entry for the device, its entry for the
// device's class (by role), then the default logic. Both pass data/midi/class-vectors-v1.json.

import Foundation

public enum MIDIDeviceClass: String, Codable, CaseIterable, Sendable {
    /// A grid of pads with buttons around it (Launchpad, APC mini).
    case grid
    /// A DJ controller with its own mixer.
    case dj
    /// A keyboard: notes, and often pitch bend, a wheel, knobs and pads.
    case keys
    /// A bank of faders, knobs and buttons.
    case mixer
    /// Anything else, and the class that stands for any device in a map.
    case generic

    private enum Use { case continuous, relative, trigger }

    private static func use(_ control: MIDIControl) -> Use {
        switch control.mode {
        case .absolute: .continuous
        case .relative: .relative
        case .button: .trigger
        case .auto: control.kind == .note ? .trigger : .continuous
        }
    }

    /// The class a profile without `class` suggests (§7.1): a deck or a crossfader is `dj`; 16 buttons on the face
    /// are `grid`; pitch bend, or notes over two octaves on one channel, are `keys`; eight continuous controls, or
    /// four and no fewer than buttons, are `mixer`; anything else is `generic`.
    public static func detect(_ profile: MIDIProfile) -> MIDIDeviceClass {
        let primary = profile.controls.filter { $0.mirrorOf == nil && $0.identified }
        if primary.contains(where: { $0.role.map { $0.hasPrefix("deck-") || $0 == "crossfader" } ?? false }) { return .dj }
        let buttons = primary.filter { use($0) == .trigger }.count
        if primary.filter({ use($0) == .trigger && $0.grid != nil }).count >= 16 { return .grid }
        let span = (0..<16).compactMap { (channel: Int) -> Int? in
            let notes = primary.filter { $0.kind == .note && Int($0.key.channel) == channel }.map { Int($0.number) }
            guard let lo = notes.min(), let hi = notes.max() else { return nil }
            return hi - lo
        }.max() ?? 0
        if primary.contains(where: { $0.kind == .pitchBend }) || span >= 24 { return .keys }
        let continuous = primary.count - buttons
        if continuous >= 8 || (continuous >= 4 && continuous >= buttons) { return .mixer }
        return .generic
    }

    static func isShift(_ c: MIDIControl) -> Bool { c.role.map { $0 == "shift" || $0.hasSuffix("-shift") } ?? false }
    static func isContinuous(_ c: MIDIControl) -> Bool { use(c) == .continuous }
    static func isRelative(_ c: MIDIControl) -> Bool { use(c) == .relative }
}

/// Builds a profile from what a device without one sends (§7.1), in the order its controls are first touched:
/// `note-1-60`, `cc-1-7`, `pitch-bend-1`. A note is a button; a CC is a button while it only sends 0 and 127, a
/// relative encoder once it repeats a value near 0 and 127 or near 64, and absolute otherwise.
public struct MIDIDiscovery: Sendable {
    public static let profileID = "discovered"

    private struct Found: Sendable {
        var key: MIDIKey
        var binary: Bool, twos: Bool, offset: Bool, repeated = false
        var last: UInt16

        init(_ key: MIDIKey, _ value: UInt16) {
            self.key = key; last = value
            binary = value == 0 || value == 127
            twos = Found.twos(value); offset = Found.offset(value)
        }
        static func twos(_ v: UInt16) -> Bool { (1...15).contains(v) || (113...127).contains(v) }
        static func offset(_ v: UInt16) -> Bool { (49...79).contains(v) && v != 64 }

        var mode: MIDIMode {
            switch key.kind {
            case .note: .button
            case .pitchBend: .absolute
            case .cc where repeated && twos: .relative(.twosComplement)
            case .cc where repeated && offset: .relative(.offset64)
            case .cc where binary: .button
            case .cc: .absolute
            }
        }
    }

    private var found: [Found] = []
    private static let maxFound = 16 * 128 * 2 + 16

    public init() {}

    public var isEmpty: Bool { found.isEmpty }
    public mutating func clear() { found.removeAll() }

    /// Feeds one message. True when the profile changed: a new control, or one whose mode changed.
    @discardableResult
    public mutating func feed(_ message: MIDIMessage) -> Bool {
        let value = message.value
        if let i = found.firstIndex(where: { $0.key == message.key }) {
            let before = found[i].mode
            found[i].repeated = found[i].repeated || value == found[i].last
            found[i].last = value
            found[i].binary = found[i].binary && (value == 0 || value == 127)
            found[i].twos = found[i].twos && Found.twos(value)
            found[i].offset = found[i].offset && Found.offset(value)
            return found[i].mode != before
        }
        guard found.count < Self.maxFound else { return false }
        found.append(Found(message.key, value))
        return true
    }

    /// The profile so far: id `discovered`, its class deduced, its controls in the order they were touched.
    public var profile: MIDIProfile {
        let controls = found.map { f -> MIDIControl in
            let channel = f.key.channel + 1
            let id = switch f.key.kind {
            case .note: "note-\(channel)-\(f.key.number)"
            case .cc: "cc-\(channel)-\(f.key.number)"
            case .pitchBend: "pitch-bend-\(channel)"
            }
            return MIDIControl(id: id, label: f.key.label, kind: f.key.kind, channel: channel, number: f.key.number, mode: f.mode, verified: true)
        }
        var profile = MIDIProfile(schemaVersion: 1, id: Self.profileID, name: "", vendor: "", ports: [],
                                  evidence: "Discovered from what the device sent.", notes: nil, controls: controls)
        profile.class = MIDIDeviceClass.detect(profile)
        return profile
    }
}

/// What the default logic needs of a catalog action (surface §4 `catalog`, in the app's order).
public struct MIDICatalogItem: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case trigger, continuous }
    public struct Argument: Codable, Hashable, Sendable {
        public var value: String
        public var title: String?
        public init(_ value: String, title: String? = nil) { self.value = value; self.title = title }
    }
    public var id: String
    public var kind: Kind
    public var arguments: [Argument]

    public init(_ id: String, kind: Kind = .trigger, arguments: [Argument] = []) {
        self.id = id; self.kind = kind; self.arguments = arguments
    }

    private enum Keys: String, CodingKey { case id, kind, arguments }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .trigger
        arguments = try c.decodeIfPresent([Argument].self, forKey: .arguments) ?? []
    }
}

/// A mapping by role, for every device of a class.
public struct MIDIClassMapping: Codable, Hashable, Sendable {
    public var role: String
    public var action: String
    public var argument: String?
    public var argumentObject: [String: MIDIArgumentValue]?
    public var color: MIDIColor?

    public init(role: String, action: String, argument: String? = nil, color: MIDIColor? = nil) {
        self.role = role; self.action = action; self.argument = argument; self.color = color
    }

    private enum Keys: String, CodingKey { case role, action, argument, color }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        role = try c.decode(String.self, forKey: .role)
        action = try c.decode(String.self, forKey: .action)
        color = try c.decodeIfPresent(MIDIColor.self, forKey: .color)
        if let text = try? c.decodeIfPresent(String.self, forKey: .argument) { argument = text } else {
            argumentObject = try c.decodeIfPresent([String: MIDIArgumentValue].self, forKey: .argument)
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(role, forKey: .role); try c.encode(action, forKey: .action)
        if let argument { try c.encode(argument, forKey: .argument) } else { try c.encodeIfPresent(argumentObject, forKey: .argument) }
        try c.encodeIfPresent(color, forKey: .color)
    }
}

/// An app's map for a class of device (§7.3). `generic` stands for any device without an entry of its own.
public struct MIDIClassEntry: Codable, Hashable, Sendable {
    public var `class`: MIDIDeviceClass
    public var mappings: [MIDIClassMapping]
    /// The default logic fills what is left. On unless `false`.
    public var auto: Bool

    public init(_ deviceClass: MIDIDeviceClass, mappings: [MIDIClassMapping] = [], auto: Bool = true) {
        self.class = deviceClass; self.mappings = mappings; self.auto = auto
    }

    private enum Keys: String, CodingKey { case `class`, mappings, auto }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.class = try c.decode(MIDIDeviceClass.self, forKey: .class)
        mappings = try c.decodeIfPresent([MIDIClassMapping].self, forKey: .mappings) ?? []
        auto = try c.decodeIfPresent(Bool.self, forKey: .auto) ?? true
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(self.class, forKey: .class)
        if !mappings.isEmpty { try c.encode(mappings, forKey: .mappings) }
        if !auto { try c.encode(false, forKey: .auto) }
    }
}

/// An app's map for one port, every layer resolved (§7.3).
public struct MIDIResolution: Equatable, Sendable {
    /// The action that leaves a control with nothing and hides it from the layers below.
    public static let none = "surface.none"

    /// Which layer a control's action came from: «aprendido», «de la clase» or «por omisión».
    public enum Layer: String, Codable, Sendable { case device, `class`, auto }

    public struct Resolved: Equatable, Sendable {
        public var mapping: MIDIMapping
        public var layer: Layer
    }

    public var deviceClass: MIDIDeviceClass
    /// The profile used: the device entry's, the first known one whose `ports` match, or `discovered`.
    public var profile: String?
    /// Every control with an action, `surface.none` included, in layer order.
    public var mappings: [Resolved]
    /// The device entry, for its zones and modes.
    public var entry: MIDIDeviceMap?

    /// The plain map of surface §6 for this port. A discovered profile's controls go by address.
    public func deviceMap(port: String) -> MIDIDeviceMap {
        var map = entry ?? MIDIDeviceMap(match: port, profile: nil)
        map.profile = profile == MIDIDiscovery.profileID ? nil : profile
        map.mappings = mappings.map(\.mapping).filter { $0.action != Self.none }
        return map
    }

    /// Resolves an app's map for a port (§7.3). `profiles` are the known ones (the bundled ones); `discovered`,
    /// what `MIDIDiscovery` built for this port; `catalog`, the app's, in its order. Nil when the app does not
    /// map this port. Without `classes`, only the device entry counts, exactly as before §7.
    public static func resolve(_ file: MIDIMapFile, port: String, profiles: [MIDIProfile], discovered: MIDIProfile? = nil,
                               catalog: [MIDICatalogItem]) -> MIDIResolution? {
        guard file.enabled else { return nil }
        func known(_ id: String) -> MIDIProfile? { profiles.first { $0.id == id } }
        let entry = file.devices.first { d in
            d.matches(port: port) && (d.profile.map { id in known(id).map { $0.matches(port: port) } ?? true } ?? true)
        }
        let profile: MIDIProfile? = if let entry {
            entry.profile.map(known) ?? discovered
        } else {
            profiles.first { $0.matches(port: port) } ?? discovered
        }
        let deviceClass = profile?.deviceClass ?? .generic
        let classes = file.classes ?? []
        let classEntry = classes.first { $0.class == deviceClass } ?? classes.first { $0.class == .generic }
        if entry == nil && classEntry == nil { return nil }
        let byKey = profile?.id == MIDIDiscovery.profileID
        func target(_ c: MIDIControl) -> MIDITarget { byKey ? .address(MIDIAddress(c.key)) : .control(c.id) }
        func argumentText(_ m: MIDIMapping) -> String? {
            if let a = m.argument { return a }
            guard let o = m.argumentObject, let data = try? JSONEncoder.sorted.encode(o) else { return nil }
            return "\u{1F}" + String(decoding: data, as: UTF8.self)
        }
        struct Used: Hashable { let action: String, argument: String? }
        var out: [Resolved] = [], takenControls = Set<String>(), takenKeys = Set<MIDIKey>(), used = Set<Used>()
        // Layer 1: the device entry. A repeated control keeps the first (map §3).
        for m in entry?.mappings ?? [] {
            let fresh: Bool
            if let c = m.control {
                if let control = profile?.control(c) { takenKeys.insert(control.key) }
                fresh = takenControls.insert(c).inserted
            } else if let k = m.key {
                if let control = profile?.control(key: k.key) { takenControls.insert(control.id) }
                fresh = takenKeys.insert(k.key).inserted
            } else { fresh = false }
            guard fresh else { continue }
            used.insert(Used(action: m.action, argument: argumentText(m)))
            out.append(Resolved(mapping: m, layer: .device))
        }
        guard let classEntry, let profile else {
            return MIDIResolution(deviceClass: deviceClass, profile: profile?.id, mappings: out, entry: entry)
        }
        func free(_ c: MIDIControl) -> Bool { !takenControls.contains(c.id) && !takenKeys.contains(c.key) }
        // Layer 2: the class entry, by role.
        for cm in classEntry.mappings {
            guard let control = profile.control(role: cm.role), free(control) else { continue }
            takenControls.insert(control.id); takenKeys.insert(control.key)
            var m = MIDIMapping(target(control), action: cm.action, argument: cm.argument, color: cm.color)
            m.argumentObject = cm.argumentObject
            used.insert(Used(action: m.action, argument: argumentText(m)))
            out.append(Resolved(mapping: m, layer: .class))
        }
        // Layer 3: the default logic.
        if classEntry.auto {
            var order = profile.controls.filter {
                $0.mirrorOf == nil && $0.identified && !MIDIDeviceClass.isShift($0) && profile.pageControl != $0.id && free($0)
            }
            if deviceClass == .grid {
                // The pads first, in the profile's order; then the buttons around them (a stable partition).
                order = order.filter { $0.role?.hasPrefix("pad-") ?? false } + order.filter { !($0.role?.hasPrefix("pad-") ?? false) }
            }
            let continuous = catalog.filter { $0.kind == .continuous && !$0.id.hasPrefix("surface.") && !used.contains(Used(action: $0.id, argument: nil)) }
            let triggers = catalog.filter { $0.kind == .trigger && !$0.id.hasPrefix("surface.") }.flatMap { item -> [Used] in
                item.arguments.isEmpty ? [Used(action: item.id, argument: nil)] : item.arguments.map { Used(action: item.id, argument: $0.value) }
            }.filter { !used.contains($0) }
            var nextContinuous = 0, nextRelative = 0, nextTrigger = 0
            for control in order {
                let action: String, argument: String?
                if MIDIDeviceClass.isContinuous(control) {
                    guard nextContinuous < continuous.count else { continue }
                    (action, argument) = (continuous[nextContinuous].id, nil); nextContinuous += 1
                } else if MIDIDeviceClass.isRelative(control) {
                    guard nextRelative < continuous.count else { continue }
                    (action, argument) = (continuous[nextRelative].id, nil); nextRelative += 1
                } else {
                    guard nextTrigger < triggers.count else { continue }
                    (action, argument) = (triggers[nextTrigger].action, triggers[nextTrigger].argument); nextTrigger += 1
                }
                out.append(Resolved(mapping: MIDIMapping(target(control), action: action, argument: argument), layer: .auto))
            }
        }
        return MIDIResolution(deviceClass: deviceClass, profile: profile.id, mappings: out, entry: entry)
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e
    }
}
