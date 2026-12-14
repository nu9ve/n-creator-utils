import Foundation
import Nu9veJSON
import Testing
@testable import Nu9veSettings

/// nu9ve-settings-v1, against `data/settings-examples-v1.json`: the same cases as the crate `nu9ve-settings`.
private let examples: JSONValue = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("data/settings-examples-v1.json")
    return try! JSONValue(parsing: Data(contentsOf: url))
}()

private func cases(_ key: String) -> [JSONValue] { examples[key]!.arrayValue! }

@Test func theCatalogIsTheOneOfTheExamples() {
    var got = JSONObject()
    for spec in Settings.catalog {
        var entry: JSONObject
        switch spec.kind {
        case .language: entry = ["type": "language"]
        case .text(let max): entry = ["type": "string", "max": .int(max)]
        }
        if let value = spec.defaultValue { entry["default"] = .string(value) }
        got[spec.key] = .object(entry)
    }
    #expect(JSONValue.object(got) == examples["catalog"]!)
}

@Test func foldersFollowTheExamplesOnBothSystems() {
    for c in cases("folders") {
        var env: [String: String] = [:]
        for (key, value) in c["env"]!.objectValue! { env[key] = value.stringValue }
        let dir = Settings.directory(windows: c["platform"]?.stringValue == "windows", environment: env,
                                     qaRoot: c["qa_root"]?.stringValue)
        #expect(dir == c["dir"]?.stringValue, "\(c.canonicalText)")
    }
}

@Test func layerFilesFollowTheExamples() {
    for c in cases("files") {
        let got: [JSONValue] = Settings.layerFiles(app: c["app"]!.stringValue!, profileID: c["profile_id"]?.stringValue)
            .map { ["layer": .string($0.layer.rawValue), "path": .string($0.path)] }
        #expect(JSONValue.array(got) == c["files"]!)
    }
}

@Test func keysSplitAsTheExamplesSay() {
    for c in cases("keys") {
        let key = c["key"]!.stringValue!
        let got = Settings.splitKey(key)
        #expect(got?.base == c["base"]?.stringValue, "\(key)")
        #expect(got?.qualifier == c["qualifier"]?.stringValue, "\(key)")
    }
}

@Test func filesReadAsTheExamplesSay() {
    for c in cases("records") {
        let pad = String(repeating: "x", count: c["pad"]!.numberValue!.int!)
        let text = c["text"]!.stringValue!.replacingOccurrences(of: "@PAD@", with: pad)
        let read = Settings.readLayer(Data(text.utf8))
        let name = c["name"]!.stringValue!
        #expect(read.problem == c["problem"]?.stringValue, "\(name)")
        #expect(JSONValue.object(JSONObject(read.entries.map { ($0.key, $0.value) })) == c["entries"]!, "\(name)")
        let problems: [JSONValue] = read.problems.map { ["key": .string($0.key), "problem": .string($0.problem)] }
        #expect(JSONValue.array(problems) == c["problems"]!, "\(name)")
    }
}

private func layers(_ c: JSONValue) -> [(layer: Settings.Layer, entries: [String: JSONValue])] {
    c["layers"]!.arrayValue!.map {
        (Settings.Layer(rawValue: $0["layer"]!.stringValue!)!, Settings.layer($0["values"]!.objectValue!).entries)
    }
}

@Test func keysResolveAsTheExamplesSay() {
    for c in cases("resolves") {
        let got = Settings.resolve(layers(c), key: c["key"]!.stringValue!,
                                   qualifiers: c["qualifiers"]!.arrayValue!.map { $0.stringValue! })
        let value: JSONValue = got.map { ["layer": .string($0.layer.rawValue), "key": .string($0.key), "value": $0.value] } ?? .null
        #expect(value == c["result"]!, "\(c["name"]!.stringValue!)")
    }
}

@Test func keysUnderAPrefixAsTheExamplesSay() {
    for c in cases("prefixes") {
        let got = Settings.keys(under: c["prefix"]!.stringValue!, in: layers(c))
        #expect(JSONValue.array(got.map(JSONValue.string)) == c["keys"]!, "\(c["name"]!.stringValue!)")
    }
}

private func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(uid())", isDirectory: true)
}

@Test func theWriterSetsKeepsAndRemoves() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let machine = Settings.layerFile(.machine, app: "example-app", profileID: nil)!
    let profile = Settings.layerFile(.profile, app: "example-app", profileID: "e64")!
    try Settings.write(root: root, path: machine, changes: ["speech.language": "en", "models.asr": "a"])
    try Settings.write(root: root, path: profile, changes: ["speech.language": "fr"])
    try Settings.write(root: root, path: machine, changes: ["models.asr": nil, "example_app.grid": ["cols": 3]])

    let read = Settings.readLayers(root: root, app: "example-app", profileID: "e64")
    #expect(read.map(\.layer) == [.profileApp, .profile, .app, .machine])
    let layers = Settings.entries(read)
    #expect(Settings.resolve(layers, key: "speech.language") == .init(layer: .profile, key: "speech.language", value: "fr"))
    #expect(Settings.resolve(layers, key: "models.asr") == nil, "null removed it")
    let file = try JSONValue(parsing: Data(contentsOf: root.appendingPathComponent(machine)))
    #expect(file["values"]?["models.asr"] == nil, "the key left the file")
    #expect(Settings.resolve(layers, key: "example_app.grid")?.value == ["cols": 3])

    let withoutProfile = Settings.entries(Settings.readLayers(root: root, app: "example-app", profileID: nil))
    #expect(Settings.resolve(withoutProfile, key: "speech.language")?.value == "en")
}

@Test func theWriterRefusesBadEntriesAndBadFiles() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(throws: SettingsWriteError.entry(key: "speech.language", problem: "bad_value")) {
        try Settings.write(root: root, path: "machine.json", changes: ["speech.language": "Spanish"])
    }
    #expect(throws: SettingsWriteError.entry(key: "Speech", problem: "bad_key")) {
        try Settings.write(root: root, path: "machine.json", changes: ["Speech": 1])
    }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("{ a mano".utf8).write(to: root.appendingPathComponent("machine.json"))
    #expect(throws: SettingsWriteError.file("not_json")) {
        try Settings.write(root: root, path: "machine.json", changes: ["models.asr": "a"])
    }
    #expect(try String(contentsOf: root.appendingPathComponent("machine.json"), encoding: .utf8) == "{ a mano")
    #expect(Settings.readLayers(root: root, app: "example-app", profileID: nil).last?.read.problem == "not_json")
}

@Test func theWriterKeepsFieldsItDoesNotKnow() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("machine.json")
    try Data(#"{"contract": "nu9ve-settings/1", "note": "a mano", "values": {"z.z": [1]}}"#.utf8).write(to: url)
    try Settings.write(root: root, path: "machine.json", changes: ["models.llm": "b"])
    let doc = try JSONValue(parsing: Data(contentsOf: url))
    #expect(doc["note"] == "a mano")
    #expect(doc["values"] == ["z.z": [1], "models.llm": "b"])
}

@Test func foldersAndFilesArePrivate() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let path = Settings.layerFile(.profileApp, app: "example-app", profileID: "e64")!
    try Settings.write(root: root, path: path, changes: ["models.asr": "a"])
    func mode(_ url: URL) -> Int {
        (try! FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue & 0o777
    }
    #expect(mode(root) == 0o700)
    #expect(mode(root.appendingPathComponent("profiles/e64")) == 0o700)
    #expect(mode(root.appendingPathComponent(path)) == 0o600)
    #expect(mode(root.appendingPathComponent("settings.lock")) == 0o600)
}
