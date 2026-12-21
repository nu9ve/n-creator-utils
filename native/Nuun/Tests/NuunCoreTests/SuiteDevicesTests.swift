import Foundation
import Testing
import Nu9veAccount
@testable import NuunCore

/// Inicio › Equipos (18 dic): rows and access lines from what the agent answers, with fixture devices only.
@Suite struct SuiteDevicesTests {
    let now = Date(timeIntervalSince1970: 1_766_016_000)  // 2025-12-18T00:00:00Z
    func iso(_ secondsAgo: TimeInterval) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(-secondsAgo)) }

    func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: Data(json.utf8))
    }

    var agent: SuiteAgentStatus { SuiteAgentStatus(state: "running", installedVersion: "0.12.1", bundledVersion: "0.12.1", action: "", problem: "") }

    @Test func thisMacFirstThenBySightWithKeyAndNotes() throws {
        let devices = [
            AccountDevice(name: "Mac A", platform: "macos", keyThumbprint: "a", createdAt: iso(9e6), lastSeenAt: iso(60), current: true),
            AccountDevice(name: "Mac B", platform: "macos", keyThumbprint: "b", createdAt: iso(9e6), lastSeenAt: iso(3 * 86_400)),
            AccountDevice(name: "Phone", platform: "ios", keyThumbprint: "p", createdAt: iso(9e6), lastSeenAt: iso(7200)),
        ]
        let space = SpaceState(spaceId: "s", epoch: 1, here: .ready, holders: [SpaceHolder.fixture("a"), SpaceHolder.fixture("b")])
        // The phone's notes arrived 2 minutes ago: newer than the account's sight, so it counts as online.
        let sync = try decode(SyncState.self, """
        {"enabled": true, "feeds": [
          {"device": {"device_id": "d-p", "name": "Phone", "platform": "ios", "key_thumbprint": "p", "active": true},
           "app": "navi", "state": "ok", "seq_applied": 4, "items": 4, "last_change_at": "\(iso(120))", "conflicts": 0},
          {"device": {"device_id": "d-w", "name": "PC", "platform": "windows", "key_thumbprint": "w", "active": true},
           "app": "nuun", "state": "gap", "seq_applied": 1, "items": 1, "last_change_at": "\(iso(40_000))", "conflicts": 0}]}
        """)
        let state = AccountState(loggedIn: true, principal: "u", device: devices[0])
        let summary = SuiteDevices.summary(available: true, state: state, devices: devices, space: space, sync: sync,
                                           agent: agent, now: now)
        #expect(summary.rows.map(\.name) == ["Mac A", "Phone", "PC", "Mac B"])
        #expect(summary.rows.map(\.presence) == [.online, .online, .today, .earlier])
        #expect(summary.rows[0].holdsKey && summary.rows[3].holdsKey && !summary.rows[1].holdsKey)
        #expect(summary.rows[2].problem && !summary.rows[1].problem)
        #expect(summary.online == 2)
        #expect(summary.access == [.holdsKey, .bringsNotes(devices: 2), .publishesNothing])
        #expect(summary.agentVersion == "0.12.1" && !summary.agentOutdated)
    }

    /// 21 dic: the iPhone signed in again with a new key. The old key's feed stays paused with its notes; it is not
    /// a second «iPhone» row, and its notes are said once.
    @Test func aReLinkedPhoneIsOneRowAndTheOldKeysNotesAreALine() throws {
        let devices = [
            AccountDevice(name: "Mac", platform: "macos", keyThumbprint: "m", createdAt: iso(9e6), lastSeenAt: iso(60), current: true),
            AccountDevice(name: "iPhone", platform: "ios", keyThumbprint: "new", createdAt: iso(30_000), lastSeenAt: iso(28_000)),
        ]
        let sync = try decode(SyncState.self, """
        {"enabled": true, "feeds": [
          {"device": {"device_id": "d-old", "name": "iPhone", "platform": "ios", "key_thumbprint": "old", "active": false},
           "app": "navi", "state": "paused", "seq_applied": 2, "items": 2, "last_change_at": "\(iso(4 * 86_400))", "conflicts": 0,
           "message": "the writer is not an active device"}]}
        """)
        let space = SpaceState(spaceId: "s", epoch: 2, here: .ready, holders: [SpaceHolder.fixture("m"), SpaceHolder.fixture("new")])
        let summary = SuiteDevices.summary(available: true, state: AccountState(loggedIn: true, principal: "u", device: devices[0]),
                                           devices: devices, space: space, sync: sync, agent: agent, now: now)
        #expect(summary.rows.map(\.id) == ["m", "new"])
        #expect(summary.access == [.holdsKey, .bringsNothing, .keepsRetired(devices: 1, notes: 2), .publishesNothing])
    }

    @Test func withoutSessionOrAgentNothingIsShared() {
        #expect(SuiteDevices.summary(available: false, state: nil, devices: [], space: nil, sync: nil, agent: .unavailable, now: now).access == [.noAgent])
        let out = SuiteDevices.summary(available: true, state: AccountState(loggedIn: false), devices: [], space: nil, sync: nil,
                                       agent: agent, now: now)
        #expect(out.access == [.signedOut] && out.rows.isEmpty)
    }

    @Test func pendingApprovalsAndAWaitingMacAreSaid() throws {
        let pending = PendingDevice(keyThumbprint: "n", name: "New", platform: "macos", createdAt: iso(60), words: [])
        let space = SpaceState(spaceId: "s", epoch: 1, here: .needsApproval, pending: [pending])
        let summary = SuiteDevices.summary(available: true, state: AccountState(loggedIn: true), devices: [], space: space,
                                           sync: nil, agent: agent, now: now)
        #expect(summary.access == [.waitsForApproval, .pending(1), .bringsNothing, .publishesNothing])
        #expect(summary.pending == 1)
    }
}

extension SpaceHolder {
    static func fixture(_ thumbprint: String) -> SpaceHolder {
        let json = #"{"keyThumbprint": "\#(thumbprint)", "name": "x", "platform": "macos"}"#
        return try! JSONDecoder().decode(SpaceHolder.self, from: Data(json.utf8))
    }
}
