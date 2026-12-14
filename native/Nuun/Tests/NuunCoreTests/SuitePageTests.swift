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
        let record = saved["suitePage"]["devices"].array[0]["mappings"].array.first { $0["control"] == .string("pad-8-7") }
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
        page.set("pad-1-1", SuitePage.Mapping(control: "", action: .look, app: "nuun", look: "relax"))
        let cells = page.preview(installed: ["stalker", "nuun", "curado", "atlas"])
        #expect(cells["left-1"]?.app == "nuun" && cells["left-2"]?.app == "stalker")
        // Apps no mapping opens, alphabetically, on the free controls of the fill.
        #expect(cells["left-3"]?.app == "atlas" && cells["left-4"]?.app == "curado" && cells["left-5"] == nil)
        #expect(cells["pad-1-1"]?.kind == .look && cells["pad-1-2"]?.kind == .fillLook)
        #expect(cells["pad-8-7"]?.detail == "notes.capture · toggle")
        page.set("left-1", nil)
        #expect(page.mapping("left-1") == nil && page.preview(installed: ["nuun"])["left-3"]?.app == "nuun")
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
