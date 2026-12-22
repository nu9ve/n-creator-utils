import Foundation
import Testing
@testable import NuunCore

/// The Bandeja (nu9ve-items-v1 through `items_inbox`, 2026-12-13): reading the engine's answer and building its filter.
struct TrayTests {
    private func answer() throws -> JSONValue {
        try JSONValue.parse(Data(#"""
        {"items": [
          {"app": "stalker", "id": "a1", "kind": "note", "own": false, "title": null, "text": "Revisar la escena\nsegunda línea",
           "tags": ["voz"], "done": true, "pinned": false, "project": "Terra", "profile_id": "e64",
           "created_at": "2026-12-13T18:02:11.204Z", "updated_at": "2026-12-13T18:02:40.880Z",
           "source": {"trigger": "midi", "command": "notes.capture"}, "urls": [], "url": null, "favorite": false,
           "voice": true, "duration_s": 6.4, "audio": {"role": "audio", "path": "/tmp/a.m4a"},
           "transcript": {"model": "apple-speech", "final": false}, "annotated_by": [{"app": "nuun", "id": "n1"}]},
          {"app": "nuun", "id": "a1", "kind": "link", "own": true, "title": "", "text": null, "tags": [],
           "done": false, "pinned": true, "project": null, "profile_id": null,
           "created_at": "2026-12-13T10:00:00Z", "updated_at": "2026-12-13T10:00:00Z", "source": {"trigger": "import"},
           "urls": ["https://example.com/x"], "url": "https://example.com/x", "favorite": true, "browser_profile": "Profile 2",
           "voice": false, "transcript": {"model": null, "final": null}, "annotated_by": []}],
         "note_links": [{"url": "https://example.com/clip", "saved": null,
           "from": {"app": "stalker", "id": "a1", "kind": "note", "title": null, "excerpt": "Mira https://example.com/clip",
                    "created_at": "2026-12-13T18:02:11Z", "source": {"trigger": "midi"}}}],
         "facets": {"kinds": {"note": 1, "link": 1, "idea": 0, "sound": 0}, "profiles": ["e64"], "projects": ["Terra"],
                    "apps": ["nuun", "stalker"]},
         "migration": {"state": "done"}}
        """#.utf8))
    }

    @Test func readsItemsKeyedByAppAndID() throws {
        let page = TrayPage(try answer())
        #expect(page.items.map(\.id) == ["stalker/a1", "nuun/a1"])
        let note = page.items[0]
        #expect(note.label == "Revisar la escena")
        #expect(note.voice && note.audioPath == "/tmp/a.m4a" && note.duration == 6.4)
        #expect(note.transcriptModel == "apple-speech" && note.transcriptFinal == false)
        #expect(note.trigger == "midi" && note.command == "notes.capture")
        #expect(note.done && note.project == "Terra" && note.profileID == "e64" && !note.own)
        #expect(note.annotatedBy == ["nuun"])
        #expect(note.symbol == "waveform")
        let link = page.items[1]
        #expect(link.label == "https://example.com/x")
        #expect(link.own && link.favorite && link.pinned && link.browserProfile == "Profile 2")
        #expect(link.transcriptFinal == nil)
        #expect(page.kinds["note"] == 1 && page.profiles == ["e64"] && page.migration == "done")
        let found = try #require(page.noteLinks.first)
        #expect(found.url == "https://example.com/clip" && found.saved.isEmpty && found.fromApp == "stalker")
        #expect(found.trigger == "midi")
    }

    @Test func filterAsksOnlyWhatIsSet() {
        #expect(TrayFilter().params.isEmpty)
        var filter = TrayFilter(kind: "link", profile: "", project: "Terra", query: "  clip ", showDone: false)
        #expect(filter.params == ["kind": .string("link"), "profile": .string(""), "project": .string("Terra"),
                                  "q": .string("clip"), "done": .bool(false)])
        filter.kind = ""
        #expect(filter.params["kind"] == nil)
    }

    @Test func typedTagsAreSplitTrimmedAndNew() {
        #expect(Tray.tagsToAdd(" voz, revisar ,voz,, ", existing: ["revisar"]) == ["voz"])
        #expect(Tray.tagsToAdd(" , ", existing: []) == nil)
    }

    @Test func quickLinksPutFavoritesFirst() throws {
        let page = TrayPage(try answer())
        #expect(Tray.quickLinks(page.items).map(\.id) == ["nuun/a1"])
        #expect(Tray.appName("nuun") == "nüün" && Tray.appName("other") == "other")
    }

    @Test func quickEntrySplitsAPastedListAndLeavesTheRestToTheEngine() {
        #expect(Tray.quickEntry("  \n ") == nil)
        #expect(Tray.quickEntry(" https://a.example/1\nhttps://b.example/2 ") ==
                .links(["https://a.example/1", "https://b.example/2"]))
        // One URL alone goes to items_save, which keeps it as a link.
        #expect(Tray.quickEntry("https://a.example/1") == .text("https://a.example/1"))
        #expect(Tray.quickEntry("mira https://a.example/1") == .text("mira https://a.example/1"))
        #expect(Tray.quickEntry("ftp://a.example/1 https://b.example") == .text("ftp://a.example/1 https://b.example"))
        #expect(!Tray.isWebURL("https://") && Tray.isWebURL("HTTP://example.com"))
    }

    @Test func quickItemsHideDonePinFirstThenFavoriteLinks() throws {
        let page = TrayPage(try answer())
        // The Stalker note is done: only the pinned link is left.
        #expect(Tray.quickItems(page.items).map(\.id) == ["nuun/a1"])
        #expect(Tray.quickItems(page.items, limit: 0).isEmpty)
    }

    private func item(_ app: String, _ id: String, _ text: String, created: String, updated: String? = nil,
                      captured: String? = nil, pinned: Bool = false) throws -> TrayItem {
        let body = captured.map { "{\"captured_at\": \"\($0)\"}" } ?? "{}"
        return TrayItem(try JSONValue.parse(Data("""
        {"app": "\(app)", "id": "\(id)", "kind": "note", "text": "\(text)", "pinned": \(pinned),
         "created_at": "\(created)", "updated_at": "\(updated ?? created)", "body": \(body)}
        """.utf8)))
    }

    /// 21 dic: the lists follow when a note was said, not when its file last changed, whatever app wrote it.
    @Test func arrangesByTimeSourceAndNameWithPinnedFirst() throws {
        let items = [
            try item("stalker", "old", "beta", created: "2026-12-14T10:00:00Z", updated: "2026-12-20T10:00:00Z"),
            try item("navi", "late", "alfa", created: "2026-12-19T09:00:00.500Z"),
            try item("navi", "sent-later", "delta", created: "2026-12-20T09:00:00Z", captured: "2026-12-18T09:00:00Z"),
            try item("stalker", "same-second", "gama", created: "2026-12-19T09:00:00Z"),
            try item("nuun", "pin", "zeta", created: "2026-12-01T09:00:00Z", pinned: true),
        ]
        func ids(_ order: Tray.Order, app: String? = nil) -> [String] { Tray.arranged(items, by: order, app: app).map(\.itemID) }
        #expect(ids(.recent) == ["pin", "late", "same-second", "sent-later", "old"])
        #expect(ids(.edited) == ["pin", "old", "sent-later", "late", "same-second"])
        #expect(ids(.source) == ["pin", "late", "sent-later", "same-second", "old"])
        #expect(ids(.name) == ["pin", "late", "old", "sent-later", "same-second"])
        #expect(ids(.recent, app: "navi") == ["late", "sent-later"])
    }

    // MARK: Navi's mobile notes (inner-core «Notas móviles», 2026-12-16)

    /// The two versions Navi's receiver leaves for one recording: the audio first, then the same id with its text.
    private func naviNote(text: String?) throws -> TrayItem {
        let words = text.map { "\"\($0)\"" } ?? "null"
        return TrayItem(try JSONValue.parse(Data("""
        {"app": "navi", "id": "m7", "kind": "note", "own": false, "title": null, "text": \(words),
         "tags": ["source:mobile"], "done": false, "pinned": false, "project": null, "profile_id": null,
         "created_at": "2026-12-16T18:00:05Z", "updated_at": "2026-12-16T18:00:09Z",
         "source": {"trigger": "ui", "command": "notes.capture"}, "urls": [], "url": null, "favorite": false,
         "voice": true, "duration_s": 3.2, "audio": {"role": "audio", "path": "/tmp/navi/Notes/m7/audio.m4a"},
         "transcript": {"model": null, "final": null}, "annotated_by": [],
         "body": {"input": "voice", "mobile_id": "6F0E", "captured_at": "2026-12-16T17:58:00Z"}}
        """.utf8)))
    }

    @Test func aPhonesNoteIsMobileAndShowsWhenItWasCaptured() throws {
        let note = try naviNote(text: nil)
        #expect(note.shownTags.isEmpty)
        #expect(note.mobile && Tray.appName("navi") == "Navi")
        #expect(note.capturedAt == "2026-12-16T17:58:00Z" && note.shownAt == note.capturedAt)
        // Before its text arrives it still shows, by its audio, and never by its id.
        #expect(note.untranscribedVoice && note.audioPath == "/tmp/navi/Notes/m7/audio.m4a")
        let heard = try naviNote(text: "Comprar cinta")
        #expect(!heard.untranscribedVoice && heard.label == "Comprar cinta" && heard.id == note.id)
        // A note of this Mac keeps its own time and is not mobile.
        let page = TrayPage(try answer())
        #expect(page.items.allSatisfy { !$0.mobile && $0.shownAt == $0.createdAt })
    }

    // MARK: Notes from other devices through the account (inner-core N2, items §1.1)

    @Test func anotherDevicesNoteIsRemoteAndReadOnly() throws {
        let item = TrayItem(try JSONValue.parse(Data("""
        {"app": "nuun", "id": "b1", "kind": "note", "own": false, "title": null, "text": "Desde la M1",
         "tags": [], "done": false, "pinned": false, "project": null, "profile_id": null,
         "created_at": "2026-12-16T18:02:11Z", "updated_at": "2026-12-16T18:11:11Z", "source": null,
         "urls": [], "url": null, "favorite": false, "voice": false, "annotated_by": [], "body": {"input": "typed"},
         "remote": {"space_id": "k7q2m9x4b8c1d5f6g0h3j7n2p4", "device_id": "1b2c3d4e-5f60-4a71-8b82-c3d4e5f60718",
                    "name": "M1", "platform": "macos"}}
        """.utf8)))
        #expect(item.remote && !item.own && !item.mobile)
        #expect(item.remoteName == "M1" && item.remotePlatform == "macos")
        // This Mac's elements carry no `remote`.
        let page = TrayPage(try answer())
        #expect(page.items.allSatisfy { !$0.remote && $0.remoteName.isEmpty })
        #expect(Tray.itemsChanged.rawValue == "app.nu9ve.items.changed")
    }

    @Test func aBurstOfNoticesIsOneReadAndStopEndsIt() async {
        let center = NotificationCenter()
        let other = Notification.Name("app.example.unrelated")
        let signal = TrayChangeSignal([(center, Tray.naviChanged)])
        for _ in 0..<3 { center.post(name: Tray.naviChanged, object: nil) }
        center.post(name: other, object: nil)
        signal.stop()
        // Posted after stop: not heard.
        center.post(name: Tray.naviChanged, object: nil)
        var reads = 0
        for await _ in signal.changes { reads += 1 }
        #expect(reads == 1)
    }

    @Test func aNoticeDuringAReadLeavesExactlyOneMore() async {
        let center = NotificationCenter()
        let signal = TrayChangeSignal([(center, Tray.naviChanged)])
        center.post(name: Tray.naviChanged, object: nil)
        var iterator = signal.changes.makeAsyncIterator()
        _ = await iterator.next()
        // While that read runs, the audio and then the text arrive.
        center.post(name: Tray.naviChanged, object: nil)
        center.post(name: Tray.naviChanged, object: nil)
        signal.stop()
        var more = 0
        while await iterator.next() != nil { more += 1 }
        #expect(more == 1)
    }

    @Test func onlyTheNewestReadLands() {
        var reads = LatestRead()
        let first = reads.begin()
        let second = reads.begin()
        // The first answers last: it no longer counts.
        #expect(!reads.isCurrent(first) && reads.isCurrent(second))
    }
}

