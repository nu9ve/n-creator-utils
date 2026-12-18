import Foundation

/// `cloud_v1` 0.13 (nu9ve-agent-v1 §5.4): what this Mac publishes to its other devices. Nothing by default: the
/// person turns on each app's folder and each document (in Settings › Account). Needs an agent 0.14.0 or later; an
/// earlier one answers `unknown_method`.
///
/// A document (one per name and machine, replaced each time) goes out at most once a minute: one given sooner
/// waits and the agent publishes it by itself when the minute ends (``DocPublication/waiting``).
extension AccountClient {
    /// The snapshot of this machine's projects (nu9ve-projects-v1).
    public static let projectsSnapshot = "nu9ve-projects-snapshot/1"

    /// A document's name, `<name>/<version>` (`^[a-z][a-z0-9.-]{0,63}/[0-9]{1,6}$`).
    public static func isDoc(_ doc: String) -> Bool {
        let parts = doc.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let first = parts[0].utf8.first else { return false }
        let name = parts[0].utf8, version = parts[1].utf8
        let lower = { (c: UInt8) in c >= 0x61 && c <= 0x7A }
        let digit = { (c: UInt8) in c >= 0x30 && c <= 0x39 }
        return (1...64).contains(name.count) && lower(first)
            && name.allSatisfy { lower($0) || digit($0) || $0 == 0x2D || $0 == 0x2E }
            && (1...6).contains(version.count) && version.allSatisfy(digit)
    }

    /// The apps and documents this Mac publishes and how far, without the network.
    public func publishState() async throws -> PublishState {
        try await call("cloud_publish_state", [:], as: PublishState.self)
    }

    /// Turns publishing an app's folder on or off. `withHistory` also publishes what the folder already had;
    /// without it, from now on. Turning it off takes its source out of the cloud (other Macs keep their copy).
    @discardableResult
    public func setPublishing(app: String, enabled: Bool, withHistory: Bool = false) async throws -> Bool {
        var p: [String: Any] = ["app": app, "enabled": enabled]
        if enabled && withHistory { p["history"] = true }
        return try await call("cloud_publish_set", p, as: Enabled.self).enabled
    }

    /// Turns publishing a document on or off. Off takes it out of the cloud and drops the one waiting.
    @discardableResult
    public func setDocPublishing(_ doc: String, enabled: Bool) async throws -> Bool {
        try Self.checkDoc(doc)
        return try await call("cloud_doc_set", ["doc": doc, "enabled": enabled], as: Enabled.self).enabled
    }

    /// Publishes `json` (a JSON object, whole) as this Mac's `doc`, replacing the last one, now or when its minute
    /// ends. `not_enabled` if the person did not turn it on; `invalid_params` if the agent rejects it (a projects
    /// snapshot is checked with nu9ve-projects and must name this machine).
    public func publishDoc(_ doc: String, json: Data) async throws -> DocPublication {
        try Self.checkDoc(doc)
        guard let document = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw AccountError(code: "invalid_params", message: "El documento es un objeto JSON.")
        }
        return try await call("cloud_doc_publish", ["doc": doc, "document": document], as: DocPublication.self)
    }

    /// `doc` as each other device of the space published it. Validate each with its contract before showing it.
    public func readDocs(_ doc: String) async throws -> DocReading {
        try Self.checkDoc(doc)
        let bytes = try await data("cloud_doc_read", ["doc": doc])
        guard let v = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let list = v["docs"] as? [[String: Any]] else {
            throw AccountError(code: "invalid_response", message: "cloud_doc_read: no trae docs.")
        }
        let docs = try list.map { d -> ForeignDoc in
            guard let deviceID = d["device_id"] as? String, let version = d["version"] as? Int,
                  let document = d["document_untrusted"],
                  let json = try? JSONSerialization.data(withJSONObject: document, options: [.fragmentsAllowed, .sortedKeys])
            else { throw AccountError(code: "invalid_response", message: "cloud_doc_read: un documento sin forma.") }
            return ForeignDoc(deviceId: deviceID, writer: d["writer"] as? String ?? "", version: version,
                              writtenAt: d["written_at"] as? String, documentUntrusted: json)
        }
        return DocReading(doc: v["doc"] as? String ?? doc, docs: docs, refused: v["refused"] as? Int ?? 0)
    }

    static func checkDoc(_ doc: String) throws {
        guard isDoc(doc) else {
            throw AccountError(code: "invalid_params", message: "Un documento se llama <nombre>/<versión>.")
        }
    }

    struct Enabled: Decodable, Sendable { let enabled: Bool }
}

/// `cloud_publish_state`.
public struct PublishState: Decodable, Sendable, Equatable {
    public let apps: [PublishedApp]
    public let docs: [PublishedDoc]

    /// Nothing turned on.
    public static let empty = PublishState(apps: [], docs: [])

    public init(apps: [PublishedApp], docs: [PublishedDoc]) { self.apps = apps; self.docs = docs }

    enum CodingKeys: String, CodingKey { case apps, docs }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apps = try c.decodeIfPresent([PublishedApp].self, forKey: .apps) ?? []
        docs = try c.decodeIfPresent([PublishedDoc].self, forKey: .docs) ?? []
    }
}

/// An app whose folder this Mac publishes.
public struct PublishedApp: Decodable, Sendable, Equatable, Identifiable {
    /// `none`: from when it was turned on; `all`: with what the folder already had.
    public enum History: String, Decodable, Sendable { case none, all }
    /// `waiting`: nothing out yet; `ok`; `error` (with `message`).
    public enum State: String, Decodable, Sendable { case waiting, ok, error }

    public let app: String
    public let history: History
    /// The last `seq` that went out.
    public let seq: Int
    public let state: State
    /// UTC, ISO 8601; nil before the first.
    public let publishedAt: String?
    /// Text from the module, to show as is.
    public let message: String?
    public var id: String { app }
}

/// A document this Mac publishes.
public struct PublishedDoc: Decodable, Sendable, Equatable, Identifiable {
    public let doc: String
    public let version: Int
    public let publishedAt: String?
    /// One waits for its turn, and goes out at `dueAt` (UTC) by itself.
    public let waiting: Bool
    public let dueAt: String?
    public var id: String { doc }

    enum CodingKeys: String, CodingKey { case doc, version, publishedAt, waiting, dueAt }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doc = try c.decode(String.self, forKey: .doc)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        publishedAt = try c.decodeIfPresent(String.self, forKey: .publishedAt)
        waiting = try c.decodeIfPresent(Bool.self, forKey: .waiting) ?? false
        dueAt = try c.decodeIfPresent(String.self, forKey: .dueAt)
    }
}

/// `cloud_doc_publish`.
public struct DocPublication: Decodable, Sendable, Equatable {
    public let doc: String
    /// It went out now. `false` and not `waiting`: it was the same as the last one.
    public let published: Bool
    public let version: Int?
    /// It waits for its turn and goes out at `dueAt` (UTC) without another call.
    public let waiting: Bool
    public let dueAt: String?

    enum CodingKeys: String, CodingKey { case doc, published, version, waiting, dueAt }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        doc = try c.decode(String.self, forKey: .doc)
        published = try c.decode(Bool.self, forKey: .published)
        version = try c.decodeIfPresent(Int.self, forKey: .version)
        waiting = try c.decodeIfPresent(Bool.self, forKey: .waiting) ?? false
        dueAt = try c.decodeIfPresent(String.self, forKey: .dueAt)
    }
}

/// `cloud_doc_read`.
public struct DocReading: Sendable, Equatable {
    public let doc: String
    public let docs: [ForeignDoc]
    /// How many did not pass the checks (another space, an inactive writer, a bad hash…).
    public let refused: Int
}

/// A document of another device. It comes from that device: validate it with its contract before using it.
public struct ForeignDoc: Sendable, Equatable, Identifiable {
    public let deviceId: String
    public let writer: String
    public let version: Int
    public let writtenAt: String?
    /// The document, as JSON bytes.
    public let documentUntrusted: Data
    public var id: String { deviceId }
}

/// What the last pass published, in ``SyncState``.
public struct SyncPublished: Decodable, Sendable, Equatable, Identifiable {
    public let app: String
    public let published: Bool
    public let seq: Int?
    public let compacted: Bool?
    /// The error code of this app, if it failed.
    public let error: String?
    public var id: String { app }
}
