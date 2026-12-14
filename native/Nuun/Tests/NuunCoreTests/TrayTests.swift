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
}
