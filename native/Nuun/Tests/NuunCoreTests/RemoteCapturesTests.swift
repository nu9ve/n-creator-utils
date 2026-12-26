import Foundation
import Testing
@testable import NuunCore

/// «Capturas en la M4» (stalker-other-mac §4.2): the answer of `remote_captures` as Inicio shows it.
struct RemoteCapturesTests {
    static let answer = try! JSONValue.parse(Data("""
    {"devices": [
      {"device_id": "m4", "name_untrusted": "M4", "online": true, "pending": 1, "sessions": [
        {"offer_id": "a", "bundle": "clase.stalker", "session_id": "s1", "title_untrusted": "Clase",
         "project_hint_untrusted": {"name": "intro"}, "created_at_local": "2026-12-17T10:00-07:00",
         "duration_seconds": 60, "bytes": 3000000, "files": 3, "imported": false,
         "preview_path": "clase.stalker/screen.mov", "preview_bytes": 2900000},
        {"offer_id": "b", "bundle": "vieja.stalker", "session_id": "s2", "title_untrusted": null,
         "project_hint_untrusted": {}, "created_at_local": "2026-12-01T10:00-07:00",
         "duration_seconds": 10, "bytes": 5, "files": 2, "imported": true}]},
      {"device_id": "pc", "online": false, "reason": "no_address", "sessions": []},
      {"device_id": "m2", "name_untrusted": "M2", "online": true, "sessions": []}
    ]}
    """.utf8))

    @Test func pendingSessionsSizeAndSince() {
        let devices = RemoteCaptures.devices(Self.answer)
        #expect(devices.count == 3)
        let m4 = devices[0]
        #expect(m4.heading.contains("M4"))
        #expect(m4.pending.map(\.offerID) == ["a"])
        #expect(m4.pendingBytes == 3_000_000)
        #expect(m4.pendingSince == "2026-12-17T10:00-07:00")
        #expect(m4.summary.contains("1 sesión") && m4.summary.contains("2026-12-17"))
        #expect(m4.sessions[0].projectHint == "intro")
        #expect(m4.sessions[1].shownTitle == "vieja")
        #expect(devices[1].summary.contains("sin dirección"))
        #expect(m4.sessions[0].video(on: "m4") == LinkFile(device: "m4", offerID: "a", path: "clase.stalker/screen.mov", bytes: 2_900_000))
        #expect(m4.sessions[1].video(on: "m4") == nil)
    }

    /// Stalker's button is only for a Mac that is here with something to bring; one that is away is said in Equipos.
    @Test func stalkerOffersOnlyAMacThatIsHereWithSomething() {
        #expect(RemoteCaptures.shown(RemoteCaptures.devices(Self.answer)).map(\.deviceID) == ["m4"])
    }

    /// «Mover N» takes the pending ones with a project: suggested by that Mac or chosen here; cleared is none.
    @Test func theGroupMovesOnlyWhatHasAProject() {
        let m4 = RemoteCaptures.devices(Self.answer)[0]
        #expect(m4.assigned([:]).map(\.offerID) == ["a"])
        #expect(m4.assigned(["m4/s1": "  "]).isEmpty)
        // One already here never counts, even with a project.
        #expect(m4.assigned(["m4/s1": "otro", "m4/s2": "otro"]).map(\.offerID) == ["a"])
        #expect(RemoteCaptures.project(of: m4.sessions[0], on: "m4", chosen: ["m4/s1": " otro "]) == "otro")
        // Another Mac's choice for the same session is not this one's.
        #expect(RemoteCaptures.project(of: m4.sessions[0], on: "m4", chosen: ["pc/s1": "otro"]) == "intro")
    }

    @Test func moveIsTheDefaultAndCopyIsAsked() {
        let session = RemoteCaptures.devices(Self.answer)[0].sessions[0]
        let move = RemoteCaptures.planParameters(device: "m4", session: session, move: true, project: "intro",
            profile: "canal-a", country: "mx", city: "oaxaca", archive: "MEDIA", policy: ["work": .string("EDICION")])
        #expect(move["mode"] == .string("move"))
        #expect(move["offer_id"] == .string("a"))
        #expect(move["work"] == .string("EDICION"))
        let copy = RemoteCaptures.planParameters(device: "m4", session: session, move: false, project: "intro",
            profile: "canal-a", country: "mx", city: "oaxaca", archive: "MEDIA", policy: [:])
        #expect(copy["mode"] == .string("copy"))
        #expect(RemoteCaptures.problem("peer_unreachable") != nil)
        #expect(RemoteCaptures.problem("disk_full") == nil)
    }

    /// What `discover` gets to suggest a card's project: only the sessions that say one.
    @Test func nearbyCarriesOnlySessionsWithAProject() {
        let nearby = RemoteCaptures.nearby(RemoteCaptures.devices(Self.answer)).array
        #expect(nearby.count == 1)
        #expect(nearby[0]["session_id"].string == "s1" && nearby[0]["name"].string == "intro")
        #expect(nearby[0]["created_at_local"].string == "2026-12-17T10:00-07:00" && nearby[0]["duration_seconds"].double == 60)
    }
}
