import Foundation

/// `cloud_v1` 0.12 (nu9ve-agent-v1 §5.3): the key of the person's files (the space), approving another device with
/// its six words, and the notes that arrive from other devices (their sources and this Mac's replicas). Needs an
/// agent 0.12.0 or later; an earlier one answers `unknown_method`.
extension AccountClient {
    /// The notice the agent posts by `DistributedNotificationCenter` after a pass that wrote a replica, without
    /// object or data. It may repeat or be lost: reread also when the view opens.
    public static let itemsChanged = Notification.Name("app.nu9ve.items.changed")

    /// The space's key on this Mac, the devices waiting to be approved and who holds the key.
    public func spaceState() async throws -> SpaceState {
        try await call("cloud_space_state", [:], as: SpaceState.self)
    }

    /// Makes the space's key and gives its 24 words, once. Nothing is uploaded until ``confirmSpace(token:)``;
    /// without it in 10 minutes, it is dropped.
    public func createSpace() async throws -> SpaceCreation {
        try await call("cloud_space_create", [:], as: SpaceCreation.self)
    }

    /// The person said they kept the 24 words: uploads epoch 1 and the recovery. Answers the epoch.
    public func confirmSpace(token: String) async throws -> Int {
        try await call("cloud_space_create_confirm", ["token": token], as: Epoch.self).epoch
    }

    /// This Mac takes the space's key from the 24 words the person typed. Answers the epoch.
    public func recoverSpace(words: String) async throws -> Int {
        try await call("cloud_space_recover", ["words": words], as: Epoch.self).epoch
    }

    /// Approves a waiting device. `words` are the six this app showed for it: if they are not that key's, the agent
    /// answers `words_mismatch` and does nothing.
    public func approve(_ thumbprint: String, words: [String]) async throws -> Int {
        try Self.check(thumbprint)
        guard words.count == 6 else {
            throw AccountError(code: "invalid_params", message: "Son las seis palabras que la app mostró.")
        }
        return try await call("cloud_device_approve", ["key_thumbprint": thumbprint, "words": words], as: Epoch.self).epoch
    }

    /// Rejects a waiting device in the space: it gets no key. Revoking it from the account is ``revoke(_:)``.
    public func reject(_ thumbprint: String) async throws -> SpaceRejection {
        try Self.check(thumbprint)
        return try await call("cloud_device_reject", ["key_thumbprint": thumbprint], as: SpaceRejection.self)
    }

    /// Whether this Mac brings the sources of other devices, when it last looked and the state of each.
    public func syncState() async throws -> SyncState {
        try await call("cloud_sync_state", [:], as: SyncState.self)
    }

    /// Turns bringing the sources on or off on this Mac.
    @discardableResult
    public func setSync(enabled: Bool) async throws -> Bool {
        try await call("cloud_sync_set", ["enabled": enabled], as: SyncEnabled.self).enabled
    }

    /// A pass now, without waiting for it. `false` when one is already running.
    @discardableResult
    public func syncNow() async throws -> Bool {
        try await call("cloud_sync_now", [:], as: SyncStarted.self).started
    }

    /// Removes a source's replica and its cursor on this Mac (a revoked device, or after `conflict`).
    @discardableResult
    public func forget(deviceID: String, app: String) async throws -> Bool {
        try await call("cloud_sync_forget", ["device_id": deviceID, "app": app], as: SyncRemoved.self).removed
    }

    struct Epoch: Decodable, Sendable { let epoch: Int }
    struct SyncEnabled: Decodable, Sendable { let enabled: Bool }
    struct SyncStarted: Decodable, Sendable { let started: Bool }
    struct SyncRemoved: Decodable, Sendable { let removed: Bool }
}

/// `cloud_space_state`.
public struct SpaceState: Decodable, Sendable, Equatable {
    /// Where this Mac stands with the space's key.
    public enum Here: String, Decodable, Sendable {
        /// The space has no key yet: offer to make it (24 words) or to recover it.
        case noSpace = "no_space"
        /// The space has a key and this Mac waits for another one to approve it.
        case needsApproval = "needs_approval"
        case ready
    }

    public let spaceId: String?
    public let epoch: Int?
    public let here: Here
    /// A device was revoked: a Mac with the key makes a new epoch.
    public let rotate: Bool
    public let pending: [PendingDevice]
    public let holders: [SpaceHolder]
    /// Whether the recovery with the 24 words exists.
    public let recovery: Bool

    public init(spaceId: String? = nil, epoch: Int? = nil, here: Here, rotate: Bool = false,
                pending: [PendingDevice] = [], holders: [SpaceHolder] = [], recovery: Bool = false) {
        self.spaceId = spaceId; self.epoch = epoch; self.here = here; self.rotate = rotate
        self.pending = pending; self.holders = holders; self.recovery = recovery
    }

    enum CodingKeys: String, CodingKey { case spaceId, epoch, here, rotate, pending, holders, recovery }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spaceId = try c.decodeIfPresent(String.self, forKey: .spaceId)
        epoch = try c.decodeIfPresent(Int.self, forKey: .epoch)
        here = try c.decode(Here.self, forKey: .here)
        rotate = try c.decodeIfPresent(Bool.self, forKey: .rotate) ?? false
        pending = try c.decodeIfPresent([PendingDevice].self, forKey: .pending) ?? []
        holders = try c.decodeIfPresent([SpaceHolder].self, forKey: .holders) ?? []
        recovery = try c.decodeIfPresent(Bool.self, forKey: .recovery) ?? false
    }
}

/// A device waiting to be approved, with the six words of its key to compare (show them numbered, with accents,
/// and say they are not a key: nu9ve-words-v1 §3).
public struct PendingDevice: Decodable, Sendable, Equatable, Identifiable {
    public let keyThumbprint: String
    public let name: String
    public let platform: String
    /// UTC, ISO 8601.
    public let createdAt: String
    public let words: [String]
    public var id: String { keyThumbprint }

    public init(keyThumbprint: String, name: String, platform: String, createdAt: String, words: [String]) {
        self.keyThumbprint = keyThumbprint; self.name = name; self.platform = platform
        self.createdAt = createdAt; self.words = words
    }
}

/// A device that holds the space's key.
public struct SpaceHolder: Decodable, Sendable, Equatable, Identifiable {
    public let keyThumbprint: String
    public let name: String
    public let platform: String
    public var id: String { keyThumbprint }
}

/// `cloud_space_create`: the 24 words, shown once, and the token that confirms them.
public struct SpaceCreation: Decodable, Sendable, Equatable {
    public let words: [String]
    public let token: String
}

/// `cloud_device_reject`.
public struct SpaceRejection: Decodable, Sendable, Equatable {
    public let keyThumbprint: String
    public let state: String
}

/// `cloud_sync_state`.
public struct SyncState: Decodable, Sendable, Equatable {
    public let enabled: Bool
    /// UTC, ISO 8601; nil before the first pass.
    public let lastPollAt: String?
    public let nextPollAt: String?
    public let feeds: [SyncFeed]
    /// What the last pass published (agent 0.14.0, §5.4): one line per app turned on.
    public let published: [SyncPublished]
    /// The publishing of the last pass failed whole (its code and message), or nil.
    public let publishError: AccountError?

    enum CodingKeys: String, CodingKey { case enabled, lastPollAt, nextPollAt, feeds, published, publishError }
    struct Failure: Decodable { let code: String; let message: String? }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        lastPollAt = try c.decodeIfPresent(String.self, forKey: .lastPollAt)
        nextPollAt = try c.decodeIfPresent(String.self, forKey: .nextPollAt)
        feeds = try c.decodeIfPresent([SyncFeed].self, forKey: .feeds) ?? []
        published = try c.decodeIfPresent([SyncPublished].self, forKey: .published) ?? []
        publishError = try c.decodeIfPresent(Failure.self, forKey: .publishError)
            .map { AccountError(code: $0.code, message: $0.message ?? "") }
    }
}

/// One source of another device, as this Mac has it.
public struct SyncFeed: Decodable, Sendable, Equatable, Identifiable {
    /// `ok`; `gap` (something is missing, it retries); `conflict` (until the person forgets it); `paused` (the
    /// device was revoked); `error` (with `message`).
    public enum State: String, Decodable, Sendable { case ok, gap, conflict, paused, error }

    public struct Device: Decodable, Sendable, Equatable {
        public let deviceId: String
        public let name: String
        public let platform: String
        public let keyThumbprint: String
        public let active: Bool
    }

    public let device: Device
    public let app: String
    public let state: State
    public let seqApplied: Int
    public let items: Int
    public let lastChangeAt: String?
    public let conflicts: Int
    /// Text from the module, to show as is.
    public let message: String?
    public var id: String { "\(device.deviceId)/\(app)" }
}
