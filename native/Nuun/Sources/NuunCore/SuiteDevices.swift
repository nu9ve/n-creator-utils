import Foundation
import Nu9veAccount

// Inicio › Equipos (fase 3 de la revisión del 18 dic, docs/features/ux-review-2026-12-17.md §7): the devices of the
// suite account, how recently each was seen, which hold the space's key and whose notes reach this Mac; and what
// this Mac gives access to. Pure, from what the agent already answers (`cloud_state`, `cloud_devices`,
// `cloud_space_state`, `cloud_sync_state`, `nu9ve agent state`), so it is tested without a window or an agent.

public enum SuiteDevices {
    /// How recently a device was seen: by the account or by the last note of it that reached this Mac.
    public enum Presence: Equatable, Sendable {
        /// Within `onlineWindow`.
        case online
        /// Within a day.
        case today
        case earlier
        case unknown
    }

    /// Seen this recently counts as «en línea».
    public static let onlineWindow: TimeInterval = 10 * 60

    public struct Feed: Equatable, Sendable {
        public var app: String
        public var lastChange: Date?
        /// `ok`, `gap`, `conflict`, `paused`, `error`.
        public var state: String
    }

    /// Another Mac as a peer of this one, on the local network.
    public enum Connection: Equatable, Sendable {
        /// It answers now, with this many recordings to bring.
        case here(pending: Int)
        /// It is a peer, but it is off or on another network: it connects by itself when it comes back.
        case away
        /// The person disconnected it here.
        case off
        /// In the account, but its agent has not given its key yet: not approved, or an older nüün there.
        case notYet
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var platform: String
        public var current: Bool
        /// The newest of the account's last sight and the device's notes here.
        public var lastSeen: Date?
        public var presence: Presence
        public var holdsKey: Bool
        /// Its apps whose notes this Mac brings.
        public var feeds: [Feed]
        /// Only for another Mac, and with an agent that connects them by the account; and its `device_id` as a peer.
        public var connection: Connection? = nil
        public var deviceID: String? = nil
        /// The recordings waiting there; 0 when it is not here.
        public var recordings: Int { if case .here(let n)? = connection { n } else { 0 } }
        /// Something to look at: a gap, a conflict or an error in one of its feeds.
        public var problem: Bool { feeds.contains { $0.state != "ok" } }
    }

    /// One thing this Mac gives (or does not give) access to, in a few words.
    public enum Access: Equatable, Sendable {
        case signedOut
        case noAgent
        case holdsKey
        case waitsForApproval
        case noSpace
        case pending(Int)
        case bringsNotes(devices: Int)
        case bringsNothing
        /// Notes kept here from devices no longer in the account (revoked, or an iPhone signed in again with a new
        /// key): they stay in the Bandeja, but the device is not a row (21 dic).
        case keepsRetired(devices: Int, notes: Int)
        /// An approved phone (it holds the key) that has never sent a note with its present key (21 dic).
        case waitsForNotes(device: String)
        /// The apps whose notes this Mac publishes, as the agent's last pass says. Without a pass, no line.
        case publishesNotes(apps: [String])

        /// Whether the panel says it: only what asks something of the person. The rest is in this Mac's details.
        public var asksSomething: Bool {
            switch self {
            case .signedOut, .noAgent, .waitsForApproval, .noSpace, .pending, .waitsForNotes: true
            case .holdsKey, .bringsNotes, .bringsNothing, .keepsRetired, .publishesNotes: false
            }
        }
    }

    public struct Summary: Equatable, Sendable {
        public var rows: [Row]
        public var access: [Access]
        /// The agent of this Mac and whether a newer one waits (`offer_update`).
        public var agentVersion: String
        public var agentOutdated: Bool
        public var online: Int { rows.filter { $0.presence == .online }.count }
        public var pending: Int {
            access.reduce(0) { if case .pending(let n) = $1 { return $0 + n } else { return $0 } }
        }
    }

    static func date(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return full.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    static func presence(_ seen: Date?, now: Date) -> Presence {
        guard let seen else { return .unknown }
        let age = now.timeIntervalSince(seen)
        if age <= onlineWindow { return .online }
        if age <= 86_400 { return .today }
        return .earlier
    }

    /// The names of the approved phones without a feed of their own: their notes never left them, so nothing on this
    /// Mac can bring them. The feed of an older key of the same phone does not count.
    public static func silentPhones(space: SpaceState?, sync: SyncState?) -> [String] {
        guard let space, space.here == .ready, let sync, sync.enabled else { return [] }
        let sending = Set(sync.feeds.filter(\.device.active).map(\.device.keyThumbprint))
        return space.holders.filter { ["ios", "iphone", "ipados"].contains($0.platform.lowercased())
            && !sending.contains($0.keyThumbprint) }.map(\.name)
    }

    /// The rows: this Mac first, then by how recently each was seen; devices that only appear through their notes
    /// (an agent that lists no devices) still get a row while they are active. A device the account no longer has
    /// (`active: false`, its feed paused) is not a row: re-linking an iPhone gives it a new key, and the old one
    /// would otherwise stay forever as a second «iPhone» (21 dic). Its notes are said in one access line.
    public static func summary(available: Bool, state: AccountState?, devices: [AccountDevice], space: SpaceState?,
                               sync: SyncState?, agent: SuiteAgentStatus, links: SuiteLinks? = nil,
                               captures: [RemoteCaptureDevice] = [], now: Date = Date()) -> Summary {
        let holders = Set(space?.holders.map(\.keyThumbprint) ?? [])
        let feeds = sync?.feeds ?? []
        var rows: [Row] = devices.map { device in
            let mine = feeds.filter { $0.device.keyThumbprint == device.keyThumbprint }
            let seen = ([date(device.lastSeenAt)] + mine.map { date($0.lastChangeAt) }).compactMap { $0 }.max()
            return Row(id: device.keyThumbprint, name: device.name, platform: device.platform, current: device.current,
                       lastSeen: device.current ? now : seen, presence: device.current ? .online : presence(seen, now: now),
                       holdsKey: holders.contains(device.keyThumbprint),
                       feeds: mine.map { Feed(app: $0.app, lastChange: date($0.lastChangeAt), state: $0.state.rawValue) })
        }
        let known = Set(rows.map(\.id))
        let retired = feeds.filter { !known.contains($0.device.keyThumbprint) && !$0.device.active }
        for (thumbprint, group) in Dictionary(grouping: feeds.filter(\.device.active), by: \.device.keyThumbprint)
            where !known.contains(thumbprint) {
            guard let first = group.first else { continue }
            let seen = group.compactMap { date($0.lastChangeAt) }.max()
            rows.append(Row(id: thumbprint, name: first.device.name, platform: first.device.platform, current: false,
                            lastSeen: seen, presence: presence(seen, now: now), holdsKey: holders.contains(thumbprint),
                            feeds: group.map { Feed(app: $0.app, lastChange: date($0.lastChangeAt), state: $0.state.rawValue) }))
        }
        for i in rows.indices where !rows[i].current && rows[i].platform.lowercased() == "macos" {
            (rows[i].connection, rows[i].deviceID) = connection(of: rows[i].id, links: links, captures: captures)
        }
        rows.sort { a, b in
            if a.current != b.current { return a.current }
            return (a.lastSeen ?? .distantPast, b.name) > (b.lastSeen ?? .distantPast, a.name)
        }

        var access: [Access] = []
        if !available { access.append(.noAgent) }
        else if let state, !state.loggedIn { access.append(.signedOut) }
        // Not read yet: nothing is known, so nothing is said.
        else if state != nil {
            switch space?.here {
            case .ready?: access.append(.holdsKey)
            case .needsApproval?: access.append(.waitsForApproval)
            case .noSpace?: access.append(.noSpace)
            case nil: break
            }
            if let pending = space?.pending.count, pending > 0 { access.append(.pending(pending)) }
            let bringing = Set(feeds.filter { $0.state != .paused && $0.device.active }.map(\.device.keyThumbprint)).count
            access.append(sync?.enabled == true && bringing > 0 ? .bringsNotes(devices: bringing) : .bringsNothing)
            if !retired.isEmpty {
                access.append(.keepsRetired(devices: Set(retired.map(\.device.keyThumbprint)).count,
                                            notes: retired.reduce(0) { $0 + $1.items }))
            }
            access += silentPhones(space: space, sync: sync).map { .waitsForNotes(device: $0) }
            let published = (sync?.published ?? []).filter { $0.error == nil }.map { Tray.appName($0.app) }
            if !published.isEmpty { access.append(.publishesNotes(apps: published)) }
        }
        return Summary(rows: rows, access: access, agentVersion: agent.installedVersion, agentOutdated: agent.offersUpdate)
    }
}

extension SuiteDevices {
    static func connection(of thumbprint: String, links: SuiteLinks?, captures: [RemoteCaptureDevice]) -> (Connection?, String?) {
        guard let links, links.enabled else { return (nil, nil) }
        if let off = links.off.first(where: { $0.keyThumbprint == thumbprint }) { return (.off, off.deviceID) }
        guard let peer = links.peers.first(where: { $0.keyThumbprint == thumbprint }) else { return (.notYet, nil) }
        guard let there = captures.first(where: { $0.deviceID == peer.deviceID }), there.online else { return (.away, peer.deviceID) }
        return (.here(pending: there.pending.count), peer.deviceID)
    }
}

#if DEBUG
public extension SuiteDevices {
    /// Catalog capture: an invented account with three devices.
    static func demo(now: Date = Date()) -> Summary {
        func row(_ id: String, _ name: String, _ platform: String, _ age: TimeInterval, key: Bool, current: Bool = false) -> Row {
            let seen = now.addingTimeInterval(-age)
            return Row(id: id, name: name, platform: platform, current: current, lastSeen: seen,
                       presence: presence(seen, now: now), holdsKey: key,
                       feeds: current ? [] : [Feed(app: "navi", lastChange: seen, state: "ok")])
        }
        var studio = row("d2", "Estudio", "macos", 40, key: true)
        studio.connection = .here(pending: 2)
        studio.deviceID = "estudio"
        return Summary(rows: [row("d1", "Portátil", "macos", 20, key: true, current: true), studio,
                              row("d3", "Teléfono", "ios", 120, key: false)],
                       access: [.holdsKey, .bringsNotes(devices: 2)], agentVersion: "0.15.1", agentOutdated: false)
    }
}
#endif
