// The controller map of contracts/nu9ve-controller-map-v1.md: control → an action id of the app's
// catalog. Its shape keeps the first preset format of the suite (`{profile, mappings: [{control,
// action}]}`), with the action as a catalog id and an argument instead of an app's own slots.

import Foundation

/// A raw address, with the channel from 1 as in profiles and manuals.
public struct MIDIAddress: Codable, Hashable, Sendable {
    public var kind: MIDIKind
    public var channel: UInt8
    public var number: UInt8

    public init(_ key: MIDIKey) { kind = key.kind; channel = key.channel + 1; number = key.number }
    public var key: MIDIKey { MIDIKey(kind: kind, channel: channel > 0 ? channel - 1 : 0, number: number) }

    private enum Keys: String, CodingKey { case kind, channel, number }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = try c.decode(MIDIKind.self, forKey: .kind)
        channel = try c.decode(UInt8.self, forKey: .channel)
        if let n = try? c.decode(UInt8.self, forKey: .number) { number = n } else {
            let text = try c.decode(String.self, forKey: .number)
            guard let n = UInt8(text.replacingOccurrences(of: "0x", with: ""), radix: 16), n <= 0x7f else {
                throw DecodingError.dataCorruptedError(forKey: .number, in: c, debugDescription: "not a MIDI number: \(text)")
            }
            number = n
        }
        guard (1...16).contains(channel), number <= 0x7f else {
            throw DecodingError.dataCorruptedError(forKey: .channel, in: c, debugDescription: "invalid MIDI address")
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(kind, forKey: .kind); try c.encode(channel, forKey: .channel)
        try c.encode(String(format: "0x%02X", number), forKey: .number)
    }
}

/// Where a mapping points: a profile control, or a raw address when there is no profile.
public enum MIDITarget: Hashable, Sendable {
    case control(String)
    case address(MIDIAddress)
}

/// A JSON value inside an object argument (map §3): the command's input as its schema describes it.
public indirect enum MIDIArgumentValue: Codable, Hashable, Sendable {
    case string(String), number(Double), bool(Bool), null, array([MIDIArgumentValue]), object([String: MIDIArgumentValue])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([MIDIArgumentValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: MIDIArgumentValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

public struct MIDIMapping: Codable, Hashable, Sendable {
    public var control: String?
    public var key: MIDIAddress?
    public var action: String
    /// A text argument (a preset's UUID). The surface page routes only these.
    public var argument: String?
    /// An object argument instead (map §3): the command's input, for the app's own reader. `argument` is nil then.
    public var argumentObject: [String: MIDIArgumentValue]?
    /// The light's color for this mapping; the app chooses one when nil.
    public var color: MIDIColor?

    public init(_ target: MIDITarget, action: String, argument: String? = nil, color: MIDIColor? = nil) {
        switch target {
        case .control(let id): control = id; key = nil
        case .address(let address): control = nil; key = address
        }
        self.action = action; self.argument = argument; self.color = color
    }

    public var target: MIDITarget? {
        if let control { return .control(control) }
        return key.map(MIDITarget.address)
    }

    private enum Keys: String, CodingKey { case control, key, action, argument, color }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        control = try c.decodeIfPresent(String.self, forKey: .control)
        key = try c.decodeIfPresent(MIDIAddress.self, forKey: .key)
        action = try c.decode(String.self, forKey: .action)
        color = try c.decodeIfPresent(MIDIColor.self, forKey: .color)
        if let text = try? c.decodeIfPresent(String.self, forKey: .argument) {
            argument = text
        } else {
            argumentObject = try c.decodeIfPresent([String: MIDIArgumentValue].self, forKey: .argument)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encodeIfPresent(control, forKey: .control)
        try c.encodeIfPresent(key, forKey: .key)
        try c.encode(action, forKey: .action)
        if let argument { try c.encode(argument, forKey: .argument) } else { try c.encodeIfPresent(argumentObject, forKey: .argument) }
        try c.encodeIfPresent(color, forKey: .color)
    }
}

/// Controls that belong to an app even without the page (nu9ve-surface-v1 §5 and §6).
public struct MIDIZone: Codable, Hashable, Sendable {
    public enum When: String, Codable, Sendable { case always, recording }
    public var when: When
    public var controls: [String]
    public init(when: When, controls: [String]) { self.when = when; self.controls = controls }
}

/// `modes.recording.mappings` replaces the mappings of those controls while the suite records (surface §6).
public struct MIDIModes: Codable, Hashable, Sendable {
    public struct Mappings: Codable, Hashable, Sendable { public var mappings: [MIDIMapping] }
    public var recording: Mappings?
}

public struct MIDIDeviceMap: Codable, Hashable, Sendable {
    /// Substring of the port name, ignoring case.
    public var match: String
    public var profile: String?
    public var mappings: [MIDIMapping]
    /// Surface §6, optional.
    public var zones: [MIDIZone]?
    public var modes: MIDIModes?

    public init(match: String, profile: String?, mappings: [MIDIMapping] = []) {
        self.match = match; self.profile = profile; self.mappings = mappings
    }

    public func matches(port: String) -> Bool { port.lowercased().contains(match.lowercased()) }

    /// The mapping a message belongs to: by the profile's control at that address, then by address.
    public func mapping(for key: MIDIKey, profile: MIDIProfile?) -> MIDIMapping? {
        if let control = profile?.control(key: key).map({ profile!.primary($0) }),
           let found = mappings.first(where: { $0.control == control.id }) { return found }
        return mappings.first { $0.key?.key == key }
    }

    public func mappings(action: String, argument: String? = nil) -> [MIDIMapping] {
        mappings.filter { $0.action == action && $0.argument == argument }
    }

    /// Gives `target` this action; one target holds one action. Returns the mapping it displaced.
    @discardableResult
    public mutating func assign(_ target: MIDITarget, action: String, argument: String? = nil, color: MIDIColor? = nil) -> MIDIMapping? {
        let displaced = mappings.first { $0.target == target }
        mappings.removeAll { $0.target == target }
        mappings.append(MIDIMapping(target, action: action, argument: argument, color: color ?? displaced?.color))
        return displaced.flatMap { $0.action == action && $0.argument == argument ? nil : $0 }
    }

    public mutating func remove(action: String, argument: String? = nil) {
        mappings.removeAll { $0.action == action && $0.argument == argument }
    }

    /// Targets used more than once: only a hand-edited file has them. The first one wins.
    public var conflicts: [MIDITarget] {
        var seen = Set<MIDITarget>(), twice: [MIDITarget] = []
        for target in mappings.compactMap(\.target) where !seen.insert(target).inserted && !twice.contains(target) { twice.append(target) }
        return twice
    }
}

public struct MIDIMapFile: Codable, Equatable, Sendable {
    public static let version = 1
    public var schemaVersion: Int
    /// Off: the app does not open CoreMIDI at all.
    public var enabled: Bool
    public var devices: [MIDIDeviceMap]
    /// By class of device instead of by device (controller-map §7.3), under `devices`. Without it, a device with
    /// no entry in `devices` is not mapped.
    public var classes: [MIDIClassEntry]?

    public init(enabled: Bool = false, devices: [MIDIDeviceMap] = []) {
        schemaVersion = Self.version; self.enabled = enabled; self.devices = devices
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, enabled, devices, classes }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        devices = try c.decodeIfPresent([MIDIDeviceMap].self, forKey: .devices) ?? []
        classes = try c.decodeIfPresent([MIDIClassEntry].self, forKey: .classes)
    }

    public static func decode(_ data: Data) throws -> MIDIMapFile {
        let file = try JSONDecoder().decode(MIDIMapFile.self, from: data)
        guard file.schemaVersion == version else { throw MIDIProfile.Invalid(description: "unsupported controller map version \(file.schemaVersion)") }
        return file
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self) + Data("\n".utf8)
    }

    public func device(port: String) -> MIDIDeviceMap? { devices.first { $0.matches(port: port) } }
}
