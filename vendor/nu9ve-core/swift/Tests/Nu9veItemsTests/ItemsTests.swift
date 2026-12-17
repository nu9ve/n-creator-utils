import Foundation
import Nu9veJSON
import Testing
@testable import Nu9veItems

/// nu9ve-items-v1, against `data/items-examples-v1.json`: the same cases as the crate `nu9ve-items`.
private let examples: JSONValue = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("data/items-examples-v1.json")
    return try! JSONValue(parsing: Data(contentsOf: url))
}()

private func cases(_ key: String) -> [JSONValue] { examples[key]!.arrayValue! }

@Test func foldersFollowTheExamplesOnBothSystems() {
    for c in cases("folders") {
        var env: [String: String] = [:]
        for (key, value) in c["env"]!.objectValue! { env[key] = value.stringValue }
        let dir = Items.directory(windows: c["platform"]?.stringValue == "windows", environment: env,
                                  qaRoot: c["qa_root"]?.stringValue)
        #expect(dir == c["dir"]?.stringValue, "\(c.canonicalText)")
    }
}

@Test func onlyAppFoldersAndMonthFilesAreListed() {
    for c in cases("names") {
        let name = c["name"]!.stringValue!
        let got = c["kind"]?.stringValue == "app" ? Items.isApp(name) : Items.isMonthFile(name)
        #expect(got == c["listed"]?.boolValue, "\(name)")
    }
}

@Test func everyVersionGetsItsProblem() {
    for c in cases("records") {
        let pad = String(repeating: "a", count: c["pad"]!.numberValue!.int!)
        let text = c["text"]!.stringValue!.replacingOccurrences(of: "@PAD@", with: pad)
        #expect(Items.problem(of: Array(text.utf8)) == c["problem"]?.stringValue, "\(c["name"]!.stringValue!)")
    }
}

@Test func theWriterAcceptsTheNextVersionAsTheExamplesSay() {
    for c in cases("next") {
        let last = c["last"]!.isNull ? nil : c["last"]
        let got = Items.nextProblem(last: last, lastSeq: c["last_seq"]!.numberValue!.int64!, new: c["new"]!)
        #expect(got == c["problem"]?.stringValue, "\(c["name"]!.stringValue!)")
    }
}

@Test func aFolderReadsAsTheExamplesSay() {
    for c in cases("reads") {
        var logs: [String: Data] = [:]
        for (name, text) in c["logs"]!.objectValue! { logs[name] = Data(text.stringValue!.utf8) }
        let index = c["index"]?.stringValue.map { Data($0.utf8) }
        let folder = Items.readFolder(app: c["app"]!.stringValue!, index: index, logs: logs)
        let got: [JSONValue] = folder.versions.map {
            ["id": $0["id"]!, "rev": $0["rev"]!, "seq": $0["seq"]!, "deleted": $0["deleted"]!]
        }
        let name = c["name"]!.stringValue!
        #expect(JSONValue.array(got) == c["items"]!, "\(name)")
        #expect(folder.invalid == c["invalid"]!.numberValue!.int!, "\(name)")
        #expect(folder.conflicts == c["conflicts"]!.numberValue!.int!, "\(name)")
    }
}

@Test func viewsWithAnnotationsMatchTheExamples() {
    for c in cases("resolves") {
        let versions = c["folders"]!.objectValue!.flatMap { $0.value.arrayValue! }
        let got: [JSONValue] = Items.resolve(versions).map { v in
            ["app": .string(v.app), "id": .string(v.id), "kind": .string(v.kind),
             "title": v.title.map(JSONValue.string) ?? .null, "tags": .array(v.tags.map(JSONValue.string)),
             "done": .bool(v.done), "pinned": .bool(v.pinned), "project": v.project.map(JSONValue.string) ?? .null,
             "annotated_by": .array(v.annotatedBy.map { ["app": .string($0.app), "id": .string($0.id)] })]
        }
        #expect(JSONValue.array(got) == c["views"]!, "\(c["name"]!.stringValue!)")
    }
}

private func temporaryRoot() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("items-\(uid())", isDirectory: true)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test func theWriterCreatesUpdatesDeletesAndPurges() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = try ItemsWriter(root: root, app: "example-app")
    let note = try writer.create(kind: "note", fields: ["privacy": "personal", "text": "secreto", "body": ["input": "typed"]])
    let id = note["id"]!.stringValue!
    #expect(note["rev"] == 1 && note["seq"] == 1)
    #expect(note["created_at"] == note["updated_at"])

    let second = try writer.update(id: id, changes: ["tags": ["voz"]])
    #expect(second["rev"] == 2 && second["seq"] == 2)
    #expect(second["text"] == "secreto")

    let other = try writer.create(kind: "idea", fields: ["privacy": "personal", "title": "otra", "body": [:]])
    #expect(other["seq"] == 3)

    // A reader that only sees the log gets the same as one that uses the index.
    try FileManager.default.removeItem(at: writer.directory.appendingPathComponent("index.json"))
    let folder = Items.readApp(root: root, app: "example-app")
    #expect(folder.items.count == 2)
    #expect(folder.items[id]?["rev"] == 2)

    let gone = try writer.delete(id: id)
    #expect(gone["deleted"] == true)
    let log = writer.directory.appendingPathComponent("log")
    let text = try FileManager.default.contentsOfDirectory(atPath: log.path)
        .map { try String(contentsOf: log.appendingPathComponent($0), encoding: .utf8) }.joined()
    #expect(!text.contains("secreto"), "the purge leaves no text behind")
    #expect(text.split(separator: "\n").count == 2, "the tombstone and the idea")

    #expect(throws: ItemsWriterError.refused("deleted_item")) { try writer.update(id: id, changes: ["text": "vuelve"]) }
    #expect(throws: ItemsWriterError.unknown("6f0c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f")) {
        try writer.update(id: "6f0c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f", changes: [:])
    }
    #expect(throws: ItemsWriterError.invalid("bad_body")) {
        try writer.create(kind: "note", fields: ["privacy": "personal", "body": [:]])
    }

    let views = Items.resolve(Items.readRoot(root).values.flatMap(\.versions))
    #expect(views.count == 1, "the deleted note is not shown")
    #expect(views.first?.title == "otra")
}

@Test func anAnnotationFromAnotherAppShowsInTheView() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let note = try ItemsWriter(root: root, app: "example-app")
        .create(kind: "note", fields: ["privacy": "personal", "text": "hola", "body": ["input": "typed"]])
    try ItemsWriter(root: root, app: "organizer").create(kind: "annotation", fields: [
        "privacy": "personal",
        "refs": [["rel": "annotates", "target": ["app": "example-app", "kind": "note", "id": note["id"]!]]],
        "body": ["set": ["done": true, "tags_add": ["revisar"]]],
    ])
    let views = Items.resolve(Items.readRoot(root).values.flatMap(\.versions))
    #expect(views.count == 1)
    #expect(views.first?.done == true)
    #expect(views.first?.tags == ["revisar"])
}

@Test func foldersAndFilesArePrivate() throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let writer = try ItemsWriter(root: root, app: "example-app")
    try writer.create(kind: "idea", fields: ["privacy": "personal", "body": [:]])
    func mode(_ url: URL) -> Int {
        (try! FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue & 0o777
    }
    #expect(mode(writer.directory) == 0o700)
    #expect(mode(writer.directory.appendingPathComponent("index.json")) == 0o600)
    let log = writer.directory.appendingPathComponent("log")
    let month = try FileManager.default.contentsOfDirectory(atPath: log.path).first!
    #expect(mode(log.appendingPathComponent(month)) == 0o600)
}

@Test func nowIsAnInstantOfTheContract() {
    #expect(Items.instant(Items.now()) != nil)
}

// MARK: 1.1, replicas

@Test func onlyWellNamedReplicasAreRead() {
    for c in cases("replica_paths") {
        let got = Items.isReplica(spaceID: c["space_id"]!.stringValue!, deviceID: c["device_id"]!.stringValue!,
                                  app: c["app"]!.stringValue!)
        #expect(got == c["listed"]?.boolValue, "\(c.canonicalText)")
    }
}

@Test func replicasJoinTheLocalFoldersByAppAndID() {
    for c in cases("joins") {
        let folders = c["folders"]!.arrayValue!.map { (path: $0["path"]!.stringValue!, versions: $0["items"]!.arrayValue!) }
        let (winners, conflicts) = Items.join(folders)
        let got: [JSONValue] = winners.keys.sorted().map { key in
            let w = winners[key]!
            return .object(["app": w.version["app"]!, "id": w.version["id"]!, "rev": w.version["rev"]!,
                            "deleted": w.version["deleted"]!, "from": .string(w.from)])
        }
        #expect(JSONValue.array(got) == c["items"]!, "\(c["name"]!.stringValue!)")
        #expect(conflicts == c["conflicts"]!.numberValue!.int!, "\(c["name"]!.stringValue!)")
    }
}

@Test func aReplicaOnDiskIsReadAndJoinedAndNeverAnApp() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("items-replica-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let local = try ItemsWriter(root: root, app: "example-app")
    let mine = try local.create(kind: "note", fields: ["privacy": .string("personal"), "text": .string("mía"),
                                                       "body": .object(["input": .string("typed")])])
    // A replica as the Rust writer leaves it: a folder of §1 and its replica.json.
    let space = "k7q2m9x4b8c1d5f6g0h3j7n2p4", phone = "8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607"
    let replica = root.appendingPathComponent("_remote/\(space)/\(phone)/example-app", isDirectory: true)
    try FileManager.default.createDirectory(at: replica.appendingPathComponent("log"), withIntermediateDirectories: true)
    let joins = cases("joins").first { $0["name"]?.stringValue == "a local folder and a replica of the same app" }!
    let phoneNote = joins["folders"]!.arrayValue![1]["items"]!.arrayValue![0]
    try (phoneNote.canonicalText + "\n").write(to: replica.appendingPathComponent("log/2026-12.ndjson"),
                                                atomically: true, encoding: .utf8)
    let state: JSONValue = .object(["contract": .string("nu9ve-items-replica/1"), "space_id": .string(space),
                                    "device_id": .string(phone), "app": .string("example-app"), "seq_applied": .int(1),
                                    "writer": .object(["name": .string("iPhone"), "platform": .string("ios")])])
    try state.canonicalText.write(to: replica.appendingPathComponent("replica.json"), atomically: true, encoding: .utf8)
    // Ignored: a bad space id, and a folder that is not a replica's.
    try FileManager.default.createDirectory(at: root.appendingPathComponent("_remote/BAD/\(phone)/example-app/log"),
                                            withIntermediateDirectories: true)

    let folders = Items.readRoot(root)
    #expect(Array(folders.keys) == ["example-app"])
    let folder = folders["example-app"]!
    #expect(folder.items.count == 2)
    #expect(folder.items[mine["id"]!.stringValue!]?["text"]?.stringValue == "mía")
    #expect(folder.items[phoneNote["id"]!.stringValue!]?["text"]?.stringValue == "Comprar cuerdas")
    #expect(folder.seq == 1)
    #expect(Items.resolve(folder.versions).count == 2)
    let sources = Items.readSources(root)
    #expect(sources.count == 2)
    #expect(sources[1].replica?["writer"]?["name"]?.stringValue == "iPhone")
}
