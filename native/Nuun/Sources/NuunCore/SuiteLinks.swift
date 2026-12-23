import Foundation
import Nu9veAgentLink

// The Macs of the account as peers of this one (nu9ve-link-v1 §2.1, agent 0.17.0): approving a Mac in the account is
// enough, nobody pairs them. nüün reads which are connected, disconnects one or connects it again, and hears when what
// they offer may have changed.

public struct SuiteLinks: Equatable, Sendable {
    public struct Peer: Equatable, Sendable {
        public let deviceID: String
        /// The device in the account.
        public let keyThumbprint: String
        public init(deviceID: String, keyThumbprint: String) { self.deviceID = deviceID; self.keyThumbprint = keyThumbprint }
    }

    /// The person may turn it off for this whole Mac.
    public var enabled: Bool
    public var peers: [Peer]
    /// Disconnected here by the person, though still in the account.
    public var off: [Peer]

    public init(enabled: Bool, peers: [Peer], off: [Peer] = []) { self.enabled = enabled; self.peers = peers; self.off = off }

    init(_ data: JSONValue) {
        func list(_ key: String) -> [Peer] {
            data[key].array.map { Peer(deviceID: $0["device_id"].string, keyThumbprint: $0["key_thumbprint"].string) }
        }
        self.init(enabled: data["enabled"].bool, peers: list("peers"), off: list("off"))
    }

    /// The agent's notice, without data: what the peers offer, or which are here, may have changed.
    public static let changed = Notification.Name("app.nu9ve.link.changed")

    /// `link_account`: how it is, or with `device`, connecting or disconnecting that Mac. Nil without an agent that
    /// knows it (before 0.17.0): then nothing about connecting is shown.
    public static func read(_ link: AgentLink?) async -> SuiteLinks? { try? await call(link, [:]) }

    public static func set(_ link: AgentLink?, device: String, connected: Bool) async throws -> SuiteLinks {
        try await call(link, ["device": device, "enabled": connected])
    }

    private static func call(_ link: AgentLink?, _ params: [String: Any]) async throws -> SuiteLinks {
        guard let link else { throw AgentLinkError(code: "engine_unavailable", message: "") }
        return SuiteLinks(try JSONValue.parse(await link.call("link_account", params: params, capability: "link_v1", timeout: .seconds(10))))
    }

    /// The agent of the engine environment; none in a QA run without its own, as the account (`nuunClient`).
    public static func nuunLink(arguments: [String] = ProcessInfo.processInfo.arguments,
                                environment: [String: String] = EngineEnvironment.values) -> AgentLink? {
        if arguments.contains("--qa-screens") { return nil }
        if arguments.contains(where: { $0.hasPrefix("--qa-") }), environment["NU9VE_ENGINES_DIR"] == nil { return nil }
        return AgentLink.enginesFolder(environment: environment).map { AgentLink(engines: $0) }
    }
}
