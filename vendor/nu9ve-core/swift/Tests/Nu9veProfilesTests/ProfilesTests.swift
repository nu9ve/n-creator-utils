import Darwin
import Foundation
import Nu9veEngine
import Testing
@testable import Nu9veProfiles

/// nu9ve-profile-v1 in Swift against data/profile-examples-v1.json (written by the Python reference), the
/// same cases as rust/nu9ve-profiles/tests/examples.rs, plus writers in Swift and in Rust on one file.
enum ProfileExamples {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/profile-examples-v1.json")
    static let root: EngineValue = { try! EngineValue(parsing: Data(contentsOf: url)) }()
    static func list(_ key: String) -> [EngineValue] { root[key]?.arrayValue ?? [] }
}

let device = "6f0c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f"
let now = "2026-11-25T20:00:00Z"

@Test func filesHaveTheSameProblems() {
    let cases = ProfileExamples.list("files")
    #expect(cases.count >= 40)
    for item in cases {
        let got = Nu9veProfiles.fileProblem(Data((item["text"]?.stringValue ?? "").utf8))
        #expect(got == item["problem"]?.stringValue, "\(item["name"]?.stringValue ?? "")")
    }
}

@Test func sequencesGiveTheSameDocumentsAndRefusals() throws {
    let cases = ProfileExamples.list("sequences")
    #expect(cases.count >= 5)
    for item in cases {
        let name = item["name"]?.stringValue ?? ""
        var doc = try item["start"]?.stringValue.map { try EngineValue(parsing: $0) }
            ?? Nu9veProfiles.newDocument(deviceID: item["device_id"]?.stringValue, now: now)
        for step in item["steps"]?.arrayValue ?? [] {
            switch Nu9veProfiles.apply(doc, change: step["change"] ?? .null, now: step["now"]?.stringValue ?? "") {
            case .success(let next):
                #expect(step["error"]?.isNull ?? true, "\(name): \(step.jsonText)")
                doc = next
            case .failure(let refusal):
                #expect(step["error"]?.stringValue == refusal.code, "\(name): \(step.jsonText)")
            }
        }
        #expect(doc == item["result"], "\(name)")
    }
}

@Test func listingsMatch() throws {
    for item in ProfileExamples.list("listings") {
        let doc = try EngineValue(parsing: item["text"]?.stringValue ?? "")
        let ids = Nu9veProfiles.forApp(doc, app: item["app"]?.stringValue ?? "").map(\.profileID)
        #expect(ids == (item["profiles"]?.arrayValue ?? []).compactMap(\.stringValue))
    }
}

@Test func locationsMatch() {
    for item in ProfileExamples.list("locations") {
        var env: [String: String] = [:]
        for (key, value) in item["env"]?.objectValue ?? [:] { env[key] = value.stringValue }
        let got = Nu9veProfiles.file(platform: item["platform"]?.stringValue ?? "", environment: env)
        #expect(got == item["file"]?.stringValue, "\(item.jsonText)")
    }
}

final class Folder {
    let url: URL
    var file: URL { url.appendingPathComponent("nu9ve/profiles.json") }
    init() { url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nu9ve-profiles-\(UUID().uuidString)") }
    deinit { try? FileManager.default.removeItem(at: url) }
}

@Test func theFileIsCreatedPrivateChangedAndNeverOverwrittenWhenInvalid() throws {
    let folder = Folder()
    #expect(try Nu9veProfiles.read(at: folder.file) == nil)
    try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.createProfileChange("e64", displayName: "Erik", kind: "person"),
                             deviceID: device, now: now)
    let doc = try Nu9veProfiles.change(
        at: folder.file, Nu9veProfiles.upsertAppChange("e64", app: "fake", library: "/qa/fake", isDefault: true), now: now)
    #expect(doc["device_id"] == .string(device))
    #expect(try Nu9veProfiles.read(at: folder.file) == doc)
    var info = stat()
    stat(folder.file.path, &info)
    #expect(info.st_mode & 0o777 == 0o600)
    stat(folder.file.deletingLastPathComponent().path, &info)
    #expect(info.st_mode & 0o777 == 0o700)
    // A refusal writes nothing.
    #expect(throws: ProfilesError.refused("profile_exists")) {
        try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.createProfileChange("e64", displayName: "Otra", kind: "person"))
    }
    #expect(throws: ProfilesError.refused("profile_in_use")) {
        try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.deleteProfileChange("e64"))
    }
    #expect(try Nu9veProfiles.read(at: folder.file) == doc)
    // An invalid file is left as it is, and the writer refuses.
    let broken = Data("{\"contract\":\"nu9ve-profile/2\"}".utf8)
    try broken.write(to: folder.file)
    chmod(folder.file.path, 0o600)
    #expect(throws: ProfilesError.invalid("missing_field")) { try Nu9veProfiles.read(at: folder.file) }
    #expect(throws: ProfilesError.invalid("missing_field")) {
        try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.createProfileChange("w", displayName: "W", kind: "team"))
    }
    #expect(try Data(contentsOf: folder.file) == broken)
}

@Test func aFileOthersCanReadIsNotTrusted() throws {
    let folder = Folder()
    let doc = try Nu9veProfiles.change(
        at: folder.file, Nu9veProfiles.createProfileChange("e64", displayName: "Erik", kind: "person"), now: now)
    chmod(folder.file.path, 0o644)
    #expect(throws: ProfilesError.invalid("unsafe_permissions")) { try Nu9veProfiles.read(at: folder.file) }
    chmod(folder.file.path, 0o600)
    #expect(try Nu9veProfiles.read(at: folder.file) == doc)
}

@Test func aHeldLockIsBusyAfterFiveSeconds() throws {
    let folder = Folder()
    try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.createProfileChange("e64", displayName: "Erik", kind: "person"))
    let fd = open(folder.file.path + ".lock", O_RDWR)
    #expect(flock(fd, LOCK_EX) == 0)
    defer { close(fd) }
    let started = ContinuousClock.now
    #expect(throws: ProfilesError.busy) {
        try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.createProfileChange("w", displayName: "W", kind: "team"))
    }
    #expect(ContinuousClock.now - started >= .seconds(5))
}

/// Swift writers, one thread per app, each with its own key and a profile of its own (the crate's test).
func swiftWriters(_ file: URL, prefix: String, count: Int) {
    DispatchQueue.concurrentPerform(iterations: count) { i in
        let app = "\(prefix)\(i)"
        _ = try? Nu9veProfiles.change(
            at: file, Nu9veProfiles.upsertAppChange("e64", app: app, library: "/qa/\(app)", isDefault: false), now: now)
        _ = try? Nu9veProfiles.change(at: file, Nu9veProfiles.createProfileChange("\(prefix)p\(i)", displayName: "P", kind: "team"),
                                      now: now)
    }
}

func expectNothingLost(_ file: URL, profiles: Int, apps: Int) throws {
    let doc = try #require(try Nu9veProfiles.read(at: file))
    #expect(doc["profiles"]?.arrayValue?.count == profiles)
    #expect(Nu9veProfiles.find(doc, profileID: "e64")?["apps"]?.objectValue?.count == apps)
    let leftovers = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        .filter { $0 != "profiles.json" && $0 != "profiles.json.lock" }
    #expect(leftovers.isEmpty, "\(leftovers)")
}

@Test func concurrentSwiftWritersLoseNothing() throws {
    let folder = Folder()
    try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.createProfileChange("e64", displayName: "Erik", kind: "person"),
                             deviceID: device, now: now)
    swiftWriters(folder.file, prefix: "app", count: 8)
    try expectNothingLost(folder.file, profiles: 9, apps: 8)
}

/// The writer of the crate (`cargo build -p nu9ve-profiles --example writer`), which scripts/check-swift.sh
/// builds and passes. Without it this test is skipped, and the gate fails.
let rustWriter = ProcessInfo.processInfo.environment["NU9VE_PROFILES_RUST_WRITER"]

@Test(.enabled(if: rustWriter != nil, "needs NU9VE_PROFILES_RUST_WRITER (scripts/check-swift.sh)"))
func swiftAndRustWritingAtOnceLoseNothing() throws {
    let folder = Folder()
    try Nu9veProfiles.change(at: folder.file, Nu9veProfiles.createProfileChange("e64", displayName: "Erik", kind: "person"),
                             deviceID: device, now: now)
    var rust: [Process] = []
    for prefix in ["rusta", "rustb"] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: rustWriter!)
        process.arguments = [folder.file.path, prefix, "6"]
        process.standardOutput = Pipe()
        try process.run()
        rust.append(process)
    }
    swiftWriters(folder.file, prefix: "swift", count: 12)
    for process in rust {
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
    // 1 + 12 Swift + 2 × 6 Rust profiles; 24 apps on e64.
    try expectNothingLost(folder.file, profiles: 25, apps: 24)
    // The crate reads back what Swift wrote, and Swift what the crate wrote: one document.
    let doc = try #require(try Nu9veProfiles.read(at: folder.file))
    #expect(Nu9veProfiles.documentProblem(doc) == nil)
}
