// Output to a controller's lights: profile v2 `feedback` (contracts/nu9ve-controller-map-v1.md §1). The app asks for a light
// by meaning (a color, dim or bright, still or moving) and the profile says which bytes draw it.

import Foundation

/// Colors an app can ask for. A profile maps each to the closest value it has.
public enum MIDIColor: String, Codable, CaseIterable, Sendable {
    case red, orange, yellow, green, cyan, blue, purple, pink, white

    /// The named color closest to an exact one, by hue: what goes in `color` next to `rgb` (surface §4)
    /// for an agent or a controller that knows only the nine. A gray, or a color with less than a quarter
    /// of chroma, is `white`.
    public static func nearest(_ rgb: MIDILight.RGB) -> MIDIColor {
        let r = Double(rgb.red) / 255, g = Double(rgb.green) / 255, b = Double(rgb.blue) / 255
        let high = max(r, g, b), low = min(r, g, b), chroma = high - low
        guard high > 0, chroma / high >= 0.25 else { return .white }
        var hue: Double
        if high == r { hue = (g - b) / chroma } else if high == g { hue = (b - r) / chroma + 2 } else { hue = (r - g) / chroma + 4 }
        hue = (hue * 60).truncatingRemainder(dividingBy: 360)
        if hue < 0 { hue += 360 }
        let named: [(Double, MIDIColor)] = [(0, .red), (30, .orange), (60, .yellow), (120, .green), (180, .cyan),
                                            (230, .blue), (275, .purple), (320, .pink), (360, .red)]
        return named.min { abs($0.0 - hue) < abs($1.0 - hue) }!.1
    }
}

public struct MIDILight: Hashable, Sendable {
    public enum Motion: String, Codable, Sendable { case solid, flash, pulse }
    /// An exact color, `#rrggbb` on the wire (map §2). It refines `color`, which stays the closest of the nine.
    public struct RGB: Hashable, Sendable {
        public var red: UInt8, green: UInt8, blue: UInt8
        public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) { self.red = red; self.green = green; self.blue = blue }
        /// `#rrggbb`, either case; anything else is nil.
        public init?(hex: String) {
            let digits = Array(hex.utf8)
            guard digits.count == 7, digits[0] == UInt8(ascii: "#"),
                  let value = UInt32(String(hex.dropFirst()), radix: 16), hex.dropFirst().allSatisfy(\.isHexDigit) else { return nil }
            self.init(UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff))
        }
        public var hex: String { String(format: "#%02x%02x%02x", red, green, blue) }
    }
    /// nil is off.
    public var color: MIDIColor?
    public var dim: Bool
    public var motion: Motion
    /// Only with a color: an off light has no RGB.
    public var rgb: RGB?

    public init(_ color: MIDIColor?, dim: Bool = false, motion: Motion = .solid, rgb: RGB? = nil) {
        self.color = color; self.dim = dim; self.motion = color == nil ? .solid : motion
        self.rgb = color == nil ? nil : rgb
    }
    public static let off = MIDILight(nil)
    public var isOff: Bool { color == nil }

    /// The default light of an action's state (nu9ve-surface-v1 §3): off dark, available dim, active
    /// bright and warning flashing orange. `color` is the action's or the mapping's.
    public static func forState(_ state: MIDIActionState, color: MIDIColor) -> MIDILight {
        switch state {
        case .off: .off
        case .available: MIDILight(color, dim: true)
        case .active: MIDILight(color)
        case .warning: MIDILight(.orange, motion: .flash)
        }
    }
}

/// The state of an action of an app's catalog (nu9ve-surface-v1 §3).
public enum MIDIActionState: String, Codable, CaseIterable, Sendable {
    case off, available, active, warning
}

public struct MIDIFeedback: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The value is a color from `palette` (Launchpad, APC).
        case palette
        /// One color: any light is `on`, off is 0 (DJ controllers).
        case onOff
    }
    public var kind: Kind
    /// Every control lights unless it says `"lit": false`; otherwise only those with `"lit": true`.
    public var allControls: Bool
    /// Hex messages sent when the device connects, for example the layout that the addresses assume.
    public var initialize: [String]?
    /// `"red"` and `"red.dim"`; a missing dim falls back to the bright one.
    public var palette: [String: UInt8]?
    public var on: UInt8?
    /// Templates in hex with `{number}` and `{value}`. Without them the app blinks in software.
    public var flash: String?
    public var pulse: String?
    /// How a still light takes an exact color (map §1). Without it, the palette's closest.
    public var rgb: RGBMessage?
    /// Several still lights in one message (map §1). Read and checked here; `MIDILightBoard` does not pack.
    public var rgbBatch: Batch?
    public var paletteBatch: Batch?
    /// How the owner tells that the device is still in the mode its addresses assume (surface §4.2).
    public var mode: ModeCheck?
    public var evidence: String?

    /// `prefix`, then `item` per light, then `suffix`; `max` lights per message.
    public struct Batch: Codable, Equatable, Sendable {
        public var prefix: String, item: String, suffix: String
        public var max: Int
    }

    /// What the device says about its mode (templates with one `{value}`, and the expected value), and how to ask.
    public struct ModeCheck: Codable, Equatable, Sendable {
        public struct Status: Codable, Equatable, Sendable {
            public var message: String
            public var expect: UInt8
        }
        public var status: [Status]
        public var query: [String]?
    }

    /// A template in hex with `{number}`, `{r}`, `{g}` and `{b}`, each channel from 0 to `max`.
    public struct RGBMessage: Codable, Equatable, Sendable {
        public var message: String
        public var max: UInt8
        public init(message: String, max: UInt8) { self.message = message; self.max = max }
    }

    private enum CodingKeys: String, CodingKey {
        case kind, allControls, initialize = "init", palette, on, flash, pulse, rgb, rgbBatch, paletteBatch, mode, evidence
    }

    public func validate(profile: String) throws {
        if kind == .palette, palette?.isEmpty != false {
            throw MIDIProfile.Invalid(description: "\(profile): a palette feedback needs colors")
        }
        for text in (initialize ?? []) + [flash, pulse].compactMap({ $0 }) {
            let filled = text.replacingOccurrences(of: "{number}", with: "00").replacingOccurrences(of: "{value}", with: "00")
            guard Self.bytes(filled) != nil else { throw MIDIProfile.Invalid(description: "\(profile): not hex bytes: \(text)") }
        }
        if palette?.values.contains(where: { $0 > 0x7f }) == true || (on ?? 0) > 0x7f {
            throw MIDIProfile.Invalid(description: "\(profile): light values end at 0x7F")
        }
        if let rgb {
            let placeholders = ["{number}", "{r}", "{g}", "{b}"]
            let filled = placeholders.reduce(rgb.message) { $0.replacingOccurrences(of: $1, with: "00") }
            guard placeholders.allSatisfy(rgb.message.contains), Self.bytes(filled) != nil, (1...0x7f).contains(rgb.max) else {
                throw MIDIProfile.Invalid(description: "\(profile): rgb needs a hex message with {number}, {r}, {g} and {b}, and a max from 1 to 0x7F")
            }
        }
        for (batch, places, name) in [(rgbBatch, ["{number}", "{r}", "{g}", "{b}"], "rgbBatch"), (paletteBatch, ["{number}", "{value}"], "paletteBatch")] {
            guard let batch else { continue }
            let item = places.reduce(batch.item) { $0.replacingOccurrences(of: $1, with: "00") }
            guard places.allSatisfy(batch.item.contains), Self.bytes(batch.prefix) != nil, Self.bytes(batch.suffix) != nil,
                  Self.bytes(item) != nil, (1...1000).contains(batch.max) else {
                throw MIDIProfile.Invalid(description: "\(profile): \(name) needs hex prefix, item and suffix, the item's placeholders and a max from 1 to 1000")
            }
        }
        if rgbBatch != nil, rgb == nil { throw MIDIProfile.Invalid(description: "\(profile): rgbBatch needs rgb") }
        if let mode {
            let ok = !mode.status.isEmpty && mode.status.allSatisfy {
                $0.message.components(separatedBy: "{value}").count == 2
                    && Self.bytes($0.message.replacingOccurrences(of: "{value}", with: "00")) != nil && $0.expect <= 0x7f
            }
            guard ok, (mode.query ?? []).allSatisfy({ Self.bytes($0) != nil }) else {
                throw MIDIProfile.Invalid(description: "\(profile): mode needs statuses in hex with one {value} and an expected value, and queries in hex")
            }
        }
    }

    /// A channel from 0–255 to 0–`max`, a quarter when dim, rounding up so a lit channel never goes dark.
    static func scaled(_ channel: UInt8, max: UInt8, dim: Bool) -> UInt8 {
        let numerator = Int(channel) * Int(max), denominator = 255 * (dim ? 4 : 1)
        return UInt8((numerator + denominator - 1) / denominator)
    }

    public var initMessages: [[UInt8]] { (initialize ?? []).compactMap(Self.bytes) }

    /// Whether this light needs the app to switch it on and off over time.
    public func blinksInSoftware(_ light: MIDILight) -> Bool {
        switch light.motion {
        case .solid: false
        case .flash: flash == nil
        case .pulse: pulse == nil
        }
    }

    /// The value that draws a still light.
    public func value(_ light: MIDILight) -> UInt8 {
        guard let color = light.color else { return 0 }
        switch kind {
        case .onOff: return on ?? 0x7f
        case .palette:
            let palette = palette ?? [:]
            return (light.dim ? palette["\(color.rawValue).dim"] : nil) ?? palette[color.rawValue] ?? palette["white"] ?? 0x7f
        }
    }

    /// The messages that draw `light` on `control`. `phase` is the software blink: on or off.
    public func messages(_ control: MIDIControl, _ light: MIDILight, phase: Bool = true) -> [[UInt8]] {
        let key = control.key
        let status = (key.kind == .cc ? 0xb0 : 0x90) | key.channel
        let still = [status, key.number, value(light)]
        switch light.motion {
        case .solid:
            guard let exact = light.rgb, let rgb else { return [still] }
            let filled = [("{number}", key.number), ("{r}", exact.red), ("{g}", exact.green), ("{b}", exact.blue)]
                .reduce(rgb.message) { text, part in
                    let byte = part.0 == "{number}" ? part.1 : Self.scaled(part.1, max: rgb.max, dim: light.dim)
                    return text.replacingOccurrences(of: part.0, with: String(format: "%02X", byte))
                }
            return Self.bytes(filled).map { [$0] } ?? [still]
        case .flash, .pulse:
            let template = light.motion == .flash ? flash : pulse
            guard let template else { return [phase ? still : [status, key.number, 0]] }
            let filled = template.replacingOccurrences(of: "{number}", with: String(format: "%02X", key.number))
                .replacingOccurrences(of: "{value}", with: String(format: "%02X", value(light)))
            return Self.bytes(filled).map { [still, $0] } ?? [still]
        }
    }

    static func bytes(_ text: String) -> [UInt8]? {
        var out: [UInt8] = []
        for part in text.split(whereSeparator: \.isWhitespace) {
            guard part.count <= 2, let byte = UInt8(part, radix: 16) else { return nil }
            out.append(byte)
        }
        return out.isEmpty ? nil : out
    }
}

/// What the controller shows now. It sends only what changed, everything after a reconnect, and
/// the software blink for profiles that cannot blink by themselves.
public struct MIDILightBoard: Sendable {
    public let profile: MIDIProfile
    private var sent: [String: MIDILight] = [:]
    private var wanted: [String: MIDILight] = [:]

    public init(profile: MIDIProfile) { self.profile = profile }

    /// Messages that take the controller from what was sent to `lights` (control id → light).
    /// Lit controls missing from `lights` are switched off.
    public mutating func update(_ lights: [String: MIDILight]) -> [[UInt8]] {
        guard let feedback = profile.feedback else { return [] }
        var out: [[UInt8]] = []
        for control in profile.controls where profile.isLit(control) {
            let light = lights[control.id] ?? .off
            wanted[control.id] = light
            let before = sent[control.id]
            guard before != light else { continue }
            // Off never needs to be sent to a light that was never lit.
            if light.isOff && before == nil { sent[control.id] = light; continue }
            out += feedback.messages(control, light)
            sent[control.id] = light
        }
        return out
    }

    /// After a (re)connect: the device may show anything, from another app or from before. Every
    /// light goes off, then what is wanted is drawn.
    public mutating func forget() -> [[UInt8]] {
        guard let feedback = profile.feedback else { return [] }
        var out = feedback.initMessages
        sent = [:]
        for control in profile.controls where profile.isLit(control) {
            out += feedback.messages(control, .off)
            sent[control.id] = .off
        }
        let lights = wanted
        return out + update(lights)
    }

    /// The next software blink step, only for lights that need it.
    public func blink(phase: Bool) -> [[UInt8]] {
        guard let feedback = profile.feedback else { return [] }
        return profile.controls.compactMap { control -> [[UInt8]]? in
            guard let light = sent[control.id], feedback.blinksInSoftware(light) else { return nil }
            return feedback.messages(control, light, phase: phase)
        }.flatMap { $0 }
    }

    public var needsBlink: Bool {
        guard let feedback = profile.feedback else { return false }
        return sent.values.contains(where: feedback.blinksInSoftware)
    }

    /// Everything off, when the app lets go of the controller.
    public mutating func darken() -> [[UInt8]] {
        guard let feedback = profile.feedback else { return [] }
        let out = profile.controls.filter { sent[$0.id].map { !$0.isOff } ?? false }.flatMap { feedback.messages($0, .off) }
        sent = [:]; wanted = [:]
        return out
    }
}
