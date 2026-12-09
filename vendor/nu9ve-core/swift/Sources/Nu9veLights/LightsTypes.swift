import Foundation

/// §3: what a light shows or should show. Color (`xy`) and temperature (`mirek`) are one mode.
public struct LightState: Codable, Sendable, Equatable {
    public var on: Bool?
    public var brightness: Double?
    public var xy: [Double]?
    public var mirek: Int?
    public init(on: Bool? = nil, brightness: Double? = nil, xy: [Double]? = nil, mirek: Int? = nil) {
        self.on = on; self.brightness = brightness; self.xy = xy; self.mirek = mirek
    }
    var json: [String: Any] {
        var out: [String: Any] = [:]
        if let on { out["on"] = on }
        if let brightness { out["brightness"] = brightness }
        if let xy { out["xy"] = xy }
        if let mirek { out["mirek"] = mirek }
        return out
    }
}

/// §2: a bridge and whether the agent can talk to it (`paired`, `needs_pairing`, `unreachable`).
public struct LightsBridge: Codable, Sendable, Equatable {
    public var id: String, brand: String, state: String
    public var model: String?, name: String?, firmware: String?
}

public struct LightsFixture: Codable, Sendable, Equatable {
    public var id: String, brand: String, name: String
    public var model: String?, firmware: String?
    public var capabilities: [String]
    public var room: String?, bridge: String?
    public var reachable: Bool
    /// What the device said it shows: never only what was sent (§8).
    public var state: LightState
    /// What it should show once the commands on their way land, until a read confirms it (§8).
    public var expected: LightState?
    /// `#rrggbb`, what it shows now, for a pad's LED; `nil` when off.
    public var preview: String?
    /// Kasa (§10): a device that needs KLAP is read-only in v1.
    public var needsKlap: Bool?
    /// `false` when the agent cannot write it now; `readOnly` says why (§2).
    public var writable: Bool?
    public var readOnly: LightsProtocolState.Problem?
    enum CodingKeys: String, CodingKey {
        case id, brand, name, model, firmware, capabilities, room, bridge, reachable, state, expected, preview, writable
        case needsKlap = "needs_klap"
        case readOnly = "read_only"
    }
    /// What to show: the state read, with what is on its way.
    public var shown: LightState {
        guard let expected else { return state }
        var out = state
        if expected.xy != nil { out.mirek = nil }
        if expected.mirek != nil { out.xy = nil }
        out.on = expected.on ?? out.on
        out.brightness = expected.brightness ?? out.brightness
        out.xy = expected.xy ?? out.xy
        out.mirek = expected.mirek ?? out.mirek
        return out
    }
}

public struct LightsGroup: Codable, Sendable, Equatable {
    public var id: String, name: String, members: [String]
}

public struct LightsScene: Codable, Sendable, Equatable {
    public var id: String, name: String
    public var group: String?
    public var active: Bool
}

public struct LightsProtocolState: Codable, Sendable, Equatable {
    public struct Problem: Codable, Sendable, Equatable { public var code: String, message: String }
    public var name: String, state: String
    public var error: Problem?
}

/// The answer of `lights` (§2).
public struct LightsInventory: Codable, Sendable, Equatable {
    public var revision: UInt64
    public var bridges: [LightsBridge]
    public var fixtures: [LightsFixture]
    public var groups: [LightsGroup]
    public var scenes: [LightsScene]
    /// Active holds and the fixtures each one has (§6).
    public var holds: [String: [String]]
    public var protocols: [LightsProtocolState]

    public func fixture(_ id: String) -> LightsFixture? { fixtures.first { $0.id == id } }
    /// The local network is refused (§10.1): say so in Settings → Lights.
    public var localNetworkRefused: Bool { protocols.contains { $0.error?.code == "local_network" } }
}

public struct LightsTransitionInfo: Codable, Sendable, Equatable {
    public var id: String, title: String, ms: Int
}

/// A look as the app sees it (§4), with the layer it comes from (`suite` or `app`).
public struct LightsLook: Codable, Sendable, Equatable {
    public var id: String, title: String, layer: String
    public var color: String?, transition: String?, origin: String?
    /// Set when the look recalls a scene of a bridge.
    public var scene: String?
    /// Set when the look asks for states instead (§4): in order, a later one wins for the same fixture.
    public var states: [LightsLookState]?
}

/// One entry of a look's `states` (§4): a fixture, room, zone or suite group, and what it should show.
public struct LightsLookState: Codable, Sendable, Equatable {
    public var target: String
    public var state: LightState
    public init(target: String, state: LightState) { self.target = target; self.state = state }
}

/// `lights_looks` (§5): in the order the app shows them.
public struct LightsView: Codable, Sendable, Equatable {
    public var favorites: [String], own: [String], chosen: [String], suite: [String], missing: [String]
    public var looks: [LightsLook]
    public var transitions: [LightsTransitionInfo]
    public func look(_ id: String) -> LightsLook? { looks.first { $0.id == id } }
    /// Favorites, then the app's own, the chosen of the suite and «Todos los de la suite».
    public var ordered: [LightsLook] { (favorites + own + chosen + suite).compactMap(look) }
}

/// A target the agent did not touch (§8): `reason` is `not_found` or `unsupported`; for a fixture it cannot
/// write now, `code` is the protocol's (`needs_klap`, `unsupported`) and `message` says it in the person's
/// words. The app shows it as it is, never as changed.
public struct LightsSkip: Codable, Sendable, Equatable {
    public var target: String, reason: String
    public var code: String?, message: String?
}

/// What `lights_look_set` and `lights_set` sent (§8).
public struct LightsResult: Codable, Sendable, Equatable {
    public var transitionMS: Int
    public var queued: [String], unreachable: [String]
    public var skipped: [LightsSkip]
    public var look: String?, scene: String?
    enum CodingKeys: String, CodingKey {
        case transitionMS = "transition_ms"
        case queued, unreachable, skipped, look, scene
    }
}

/// What `lights_look_release` gave back, and what the person had changed by hand (§6).
public struct LightsRelease: Codable, Sendable, Equatable {
    public var hold: String
    public var transitionMS: Int
    public var restored: [String], kept: [String], queued: [String]
    enum CodingKeys: String, CodingKey {
        case hold, restored, kept, queued
        case transitionMS = "transition_ms"
    }
}

/// One event (§8): `state`, `bridge`, `inventory`, `library`, `look`, `released` or `failed`.
public struct LightsEvent: Codable, Sendable, Equatable {
    public var seq: UInt64
    public var type: String
    public var fixture: String?
    /// Only the fields that changed.
    public var state: LightState?
    public var reachable: Bool?
    /// The agent's expectation after sending, before the bridge confirms.
    public var expected: Bool?
    public var bridge: String?
    /// For `bridge`: `paired`, `needs_pairing` or `unreachable`, and the code when it failed.
    public var bridgeState: String?, error: String?
    public var look: String?, scene: String?, hold: String?, app: String?
    public var target: String?, code: String?
    public var transitionMS: Int?
    /// For `state`, from agent 0.6.4: `#rrggbb` of the whole light after the event, with what is still on its
    /// way; `nil` when it is left off. Before 0.6.4 the agent does not send it: `previewSent` says which.
    public var preview: String?
    /// The event brought `preview` (even `null`): `false` from an agent before 0.6.4, where the app works it out.
    public var previewSent = false
    enum CodingKeys: String, CodingKey {
        case seq, type, fixture, state, reachable, expected, bridge, look, scene, hold, app, target, code, error, preview
        case bridgeState = "bridge_state"
        case transitionMS = "transition_ms"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = try c.decode(UInt64.self, forKey: .seq)
        type = try c.decode(String.self, forKey: .type)
        fixture = try c.decodeIfPresent(String.self, forKey: .fixture)
        state = try c.decodeIfPresent(LightState.self, forKey: .state)
        reachable = try c.decodeIfPresent(Bool.self, forKey: .reachable)
        expected = try c.decodeIfPresent(Bool.self, forKey: .expected)
        bridge = try c.decodeIfPresent(String.self, forKey: .bridge)
        bridgeState = try c.decodeIfPresent(String.self, forKey: .bridgeState)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        look = try c.decodeIfPresent(String.self, forKey: .look)
        scene = try c.decodeIfPresent(String.self, forKey: .scene)
        hold = try c.decodeIfPresent(String.self, forKey: .hold)
        app = try c.decodeIfPresent(String.self, forKey: .app)
        target = try c.decodeIfPresent(String.self, forKey: .target)
        code = try c.decodeIfPresent(String.self, forKey: .code)
        transitionMS = try c.decodeIfPresent(Int.self, forKey: .transitionMS)
        preview = try c.decodeIfPresent(String.self, forKey: .preview)
        previewSent = c.contains(.preview)
    }
}

public struct LightsEvents: Codable, Sendable, Equatable {
    public var revision: UInt64
    public var reset: Bool
    public var events: [LightsEvent]
}
