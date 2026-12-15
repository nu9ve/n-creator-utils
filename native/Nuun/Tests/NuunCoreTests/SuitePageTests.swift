import Foundation
import Testing
@testable import NuunCore

/// The suite page (surface §12): nüün's editor reads and writes `suitePage` in `controllers/suite.json` of a
/// temporary folder, never the person's.
struct SuitePageTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("suite-page-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func proposalRoundTripsAndKeepsTheRestOfTheSuiteFile() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"{"schemaVersion":1,"devices":[{"match":"Launchpad Pro","pageControl":"top-5"}],"other":{"x":1}}"#.utf8)
            .write(to: SuitePage.suiteFile(in: dir))
        try SuitePage.write(.proposal, folder: dir)
        #expect(try SuitePage.read(folder: dir) == .proposal)
        let saved = try JSONValue.parse(Data(contentsOf: SuitePage.suiteFile(in: dir)))
        #expect(saved["devices"].array.first?["pageControl"] == .string("top-5"))
        #expect(saved["other"]["x"] == .integer(1))
        let record = saved["suitePage"]["devices"].array[0]["mappings"].array.first { $0["control"] == .string("pad-1-7") }
        #expect(record?["argument"] == .object(["app": .string("stalker"), "action": .string("notes.capture"),
                                               "argument": .string("toggle")]))
        #expect(saved["suitePage"]["devices"].array[0]["fill"].array[1]["from"] == .array([.string("nuun"), .string("stalker")]))
        // Removing the page leaves the rest.
        try SuitePage.write(nil, folder: dir)
        #expect(try SuitePage.read(folder: dir) == nil)
        #expect(try JSONValue.parse(Data(contentsOf: SuitePage.suiteFile(in: dir)))["other"]["x"] == .integer(1))
    }

    @Test func aNewFileGetsTheSchemaAndAnInvalidOneIsNeverOverwritten() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try SuitePage.read(folder: dir) == nil)
        try SuitePage.write(SuitePage(), folder: dir)
        #expect(try JSONValue.parse(Data(contentsOf: SuitePage.suiteFile(in: dir)))["schemaVersion"] == .integer(1))
        try Data("not json".utf8).write(to: SuitePage.suiteFile(in: dir))
        #expect(throws: SuitePage.Problem.invalidSuiteFile) { try SuitePage.write(.proposal, folder: dir) }
        #expect(throws: SuitePage.Problem.invalidSuiteFile) { try SuitePage.read(folder: dir) }
        #expect(try String(contentsOf: SuitePage.suiteFile(in: dir), encoding: .utf8) == "not json")
    }

    @Test func unknownArgumentFieldsAndOtherDevicesSurvive() throws {
        let raw = try JSONValue.parse(Data(#"""
        {"enabled": false, "devices": [
          {"match": "Launchpad Pro", "mappings": [
            {"control": "pad-1-1", "action": "suite.lights.look", "argument": {"app": "nuun", "look": "relax", "transition": "slow"}},
            {"control": "pad-1-2", "action": "suite.unknown", "argument": {}}]},
          {"match": "APC mini", "mappings": []}]}
        """#.utf8))
        let page = try #require(SuitePage.parse(raw))
        #expect(!page.enabled && page.profile == nil && page.mappings.count == 1 && page.otherDevices.count == 1)
        #expect(page.mappings[0].extra == ["transition": .string("slow")])
        let again = try #require(SuitePage.parse(page.json))
        #expect(again == page)
    }

    @Test func previewPutsMappingsFirstThenFillsInOrder() {
        var page = SuitePage.proposal
        page.set("pad-8-1", SuitePage.Mapping(control: "", action: .look, app: "nuun", look: "relax"))
        let cells = page.preview(installed: ["stalker", "nuun", "curado", "atlas", "fractos"])
        // Stalker is mapped by hand on left-8; the fill puts the apps of `order` first, then the rest alphabetically.
        #expect(cells["left-8"]?.kind == .open && cells["left-8"]?.app == "stalker")
        #expect(cells["left-1"]?.app == "curado" && cells["left-2"]?.app == "nuun" && cells["left-3"]?.app == "fractos")
        #expect(cells["left-4"]?.app == "atlas" && cells["left-5"] == nil && cells["bottom-1"] == nil)
        #expect(cells["pad-8-1"]?.kind == .look && cells["pad-8-2"]?.kind == .fillLook)
        #expect(cells["pad-1-7"]?.detail == "notes.capture · toggle")
        page.set("left-8", nil)
        #expect(page.mapping("left-8") == nil && page.preview(installed: ["nuun", "stalker"])["left-2"]?.app == "stalker")
    }

    /// The nine of the suite installed: alphabetically down the left column, Fractos on bottom-1 (decision of
    /// 2026-12-14), as the agent 0.10.1 lays them out (surface §12.2).
    @Test func theNineGoDownTheLeftColumnWithFractosAtTheBottom() {
        let cells = SuitePage.proposal.preview(installed: SuitePage.suiteOrder.shuffled())
        let column = (1...8).map { cells["left-\($0)"]?.app } + [cells["bottom-1"]?.app]
        #expect(column == SuitePage.suiteOrder)
        #expect(cells["left-8"]?.kind == .open && cells["bottom-1"]?.kind == .fillApp)
        // An order with repeats and unknown names still puts each installed app once.
        var page = SuitePage.proposal
        page.fills[0].order = ["nove", "x", "nove", "curado"]
        let again = page.preview(installed: ["curado", "nove", "kyu"])
        #expect(again["left-1"]?.app == "nove" && again["left-2"]?.app == "curado" && again["left-3"]?.app == "kyu")
    }

    /// The default with the ids of the Launchpad Pro profile the agent reads (pinned core, data/midi): record and the
    /// note on the top row (`pad-1-x`), right side; the looks on the two bottom rows, left side; the apps down the left
    /// column and `bottom-1` in the suite's order, Stalker on `left-8` opening its Controles; no `color` on the
    /// `suite.app.open`.
    @Test func theDefaultUsesTheLaunchpadProControls() throws {
        let profileURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../vendor/nu9ve-core/data/midi/novation-launchpad-pro-v2.json").standardized
        let profile = try JSONValue.parse(Data(contentsOf: profileURL))
        let ids = Set(profile["controls"].array.map { $0["id"].string })
        let page = SuitePage.proposal
        #expect(page.profile == profile["id"].string && page.match == "Launchpad Pro")
        let used = page.mappings.map(\.control) + page.fills.flatMap(\.controls)
        #expect(used.allSatisfy(ids.contains), "\(used.filter { !ids.contains($0) })")
        // pad-<row>-<column>: row 1 is the top.
        let pad = { (id: String) -> (Int, Int) in let p = id.split(separator: "-"); return (Int(p[1])!, Int(p[2])!) }
        #expect(page.mapping("pad-1-8")?.appAction == "recording.toggle" && page.mapping("pad-1-8")?.color == "red")
        #expect(page.mapping("pad-1-7")?.appAction == "notes.capture" && page.mapping("pad-1-7")?.argument == "toggle"
                && page.mapping("pad-1-7")?.color == "orange" && page.mapping("pad-1-7")?.app == "stalker")
        let looks = try #require(page.fills.first { $0.with == "looks" })
        #expect(looks.from == ["nuun", "stalker"] && looks.controls == ["pad-8-1", "pad-8-2", "pad-8-3", "pad-7-1", "pad-7-2", "pad-7-3"])
        #expect(looks.controls.map(pad).allSatisfy { $0.0 >= 7 && $0.1 <= 3 })
        #expect(page.mapping("left-8")?.app == "stalker" && page.mapping("left-8")?.url == "stalker://controls")
        let apps = try #require(page.fills.first { $0.with == "apps" })
        #expect(apps.controls == (1...8).map { "left-\($0)" } + ["bottom-1"])
        #expect(apps.order == ["curado", "jiu", "kyu", "neuf", "nove", "nuun", "soundbender", "stalker", "fractos"])
        #expect(page.json["devices"].array[0]["fill"].array[0]["order"].array.count == 9)
        #expect(page.json["devices"].array[0]["fill"].array[1]["order"] == .null)
        let opens = page.mappings.filter { $0.action == .open }
        #expect(opens.count == 1 && opens.allSatisfy { $0.color.isEmpty })
        let json = page.json["devices"].array[0]["mappings"].array.filter { $0["action"] == .string("suite.app.open") }
        #expect(json.allSatisfy { $0["color"] == .null })
        #expect(json.first { $0["control"] == .string("left-8") }?["argument"]
                == .object(["app": .string("stalker"), "url": .string("stalker://controls")]))
    }

    /// The default only applies to someone without `suitePage`: a `suite.json` with the person's own page (here the
    /// shape the person has had since 2026-12-13, with colors and no Stalker URL) stays byte for byte.
    @Test func theDefaultNeverReplacesAPageThePersonHas() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = Data(#"""
        {"schemaVersion": 1, "suitePage": {"enabled": true, "devices": [{"match": "Launchpad Pro", "profile": "novation-launchpad-pro",
          "mappings": [{"control": "left-1", "action": "suite.app.open", "argument": {"app": "nuun"}, "color": "cyan"},
                       {"control": "left-2", "action": "suite.app.open", "argument": {"app": "stalker"}, "color": "pink"},
                       {"control": "pad-1-8", "action": "suite.app.action", "argument": {"app": "stalker", "action": "recording.toggle"}, "color": "red"}],
          "fill": [{"with": "apps", "controls": ["left-3"]}]}]}}
        """#.utf8)
        try own.write(to: SuitePage.suiteFile(in: dir))
        #expect(try SuitePage.writeDefault(folder: dir) == false)
        #expect(try Data(contentsOf: SuitePage.suiteFile(in: dir)) == own)
        // A switched off or removed-to-empty page is still the person's.
        let off = Data(#"{"schemaVersion":1,"suitePage":{"enabled":false,"devices":[]}}"#.utf8)
        try off.write(to: SuitePage.suiteFile(in: dir))
        #expect(try SuitePage.writeDefault(folder: dir) == false)
        #expect(try Data(contentsOf: SuitePage.suiteFile(in: dir)) == off)
        // Without suitePage (other keys kept) or without the file, the default is written.
        try Data(#"{"schemaVersion":1,"pageControl":"top-5"}"#.utf8).write(to: SuitePage.suiteFile(in: dir))
        #expect(try SuitePage.writeDefault(folder: dir))
        #expect(try SuitePage.read(folder: dir) == .proposal)
        #expect(try JSONValue.parse(Data(contentsOf: SuitePage.suiteFile(in: dir)))["pageControl"] == .string("top-5"))
        let empty = try folder()
        defer { try? FileManager.default.removeItem(at: empty) }
        #expect(try SuitePage.writeDefault(folder: empty))
        #expect(try SuitePage.read(folder: empty) == .proposal)
        try Data("not json".utf8).write(to: SuitePage.suiteFile(in: empty))
        #expect(throws: SuitePage.Problem.invalidSuiteFile) { try SuitePage.writeDefault(folder: empty) }
    }

    @Test func eachAppShowsItsOwnColorWhenTheMappingHasNone() throws {
        let home = try folder()
        defer { try? FileManager.default.removeItem(at: home) }
        let installed = home.appendingPathComponent("Library/Application Support/nu9ve/installed")
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try Data(#"{"app":"nuun","color":"cyan"}"#.utf8).write(to: installed.appendingPathComponent("nuun.json"))
        try Data(#"{"app":"stalker","color":"pink"}"#.utf8).write(to: installed.appendingPathComponent("stalker.json"))
        try Data(#"{"app":"curado","color":"magenta"}"#.utf8).write(to: installed.appendingPathComponent("curado.json"))
        let colors = SuitePage.installedColors(home: home)
        #expect(colors == ["nuun": "cyan", "stalker": "pink"])
        var page = SuitePage.proposal
        page.set("left-8", SuitePage.Mapping(control: "", action: .open, app: "stalker", color: "white"))
        let cells = page.preview(installed: SuitePage.installedApps(home: home), colors: colors)
        #expect(cells["left-8"]?.color == "white")
        #expect(cells["left-2"]?.app == "nuun" && cells["left-2"]?.color == "cyan" && cells["left-2"]?.kind == .fillApp)
        #expect(cells["left-1"]?.app == "curado" && cells["left-1"]?.color == "")
        #expect(SuitePage.ownColor == "yellow")
        #expect(cells["pad-1-8"]?.color == "red")
    }

    @Test func installedAppsReadsOnlyValidRecords() throws {
        let home = try folder()
        defer { try? FileManager.default.removeItem(at: home) }
        let installed = home.appendingPathComponent("Library/Application Support/nu9ve/installed")
        try FileManager.default.createDirectory(at: installed, withIntermediateDirectories: true)
        try Data(#"{"app":"nuun"}"#.utf8).write(to: installed.appendingPathComponent("nuun.json"))
        try Data(#"{"app":"other"}"#.utf8).write(to: installed.appendingPathComponent("stalker.json"))
        try Data("x".utf8).write(to: installed.appendingPathComponent("broken.json"))
        #expect(SuitePage.installedApps(home: home) == ["nuun"])
    }
}
