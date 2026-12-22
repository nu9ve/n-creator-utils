import Darwin
import Foundation
import Nu9veEngine
import Testing
@testable import Nu9veRegistry

/// Installed apps (registry §10) against data/registry-examples-v1.json and real folders, the same
/// cases as rust/nu9ve-ipc/tests/installed.rs.
enum RegistryExamples {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/registry-examples-v1.json")
    static let root: EngineValue = { try! EngineValue(parsing: Data(contentsOf: url)) }()
}

@Test func recordsMatchTheExamples() {
    let cases = RegistryExamples.root["installed"]?.arrayValue ?? []
    #expect(cases.count >= 20)
    for item in cases where item["stat"] == nil {
        let name = item["name"]?.stringValue ?? ""
        let result = InstalledApps.parse(fileName: item["file"]?.stringValue ?? "",
                                         data: Data((item["text"]?.stringValue ?? "").utf8))
        let got: String? = if case .failure(let problem) = result { problem.code } else { nil }
        #expect(got == item["problem"]?.stringValue, "\(name)")
    }
}

@Test func commandLinesMatchTheExamples() throws {
    for item in RegistryExamples.root["launch"]?.arrayValue ?? [] {
        let name = item["name"]?.stringValue ?? ""
        let text = item["text"]?.stringValue ?? ""
        let app = try EngineValue(parsing: text)["app"]?.stringValue ?? ""
        let record = try InstalledApps.parse(fileName: app + ".json", data: Data(text.utf8)).get()
        let want = item["want"]!
        switch record.arguments(profile: item["profile_id"]?.stringValue) {
        case .success(let arguments):
            let argv = (want["argv"]?.arrayValue ?? []).compactMap(\.stringValue)
            #expect(argv.first == record.bundle + "/" + record.engine, "\(name)")
            #expect(Array(argv.dropFirst()) == arguments, "\(name)")
            #expect(record.serve.rawValue == want["serve"]?.stringValue, "\(name)")
            #expect((record.teamID != nil) == want["signed"]?.boolValue, "\(name)")
        case .failure(let problem):
            #expect(problem.code == want["problem"]?.stringValue, "\(name)")
        }
    }
}

/// A private folder and a fake bundle with an executable engine, removed at the end.
final class Sandbox {
    let root: URL
    let apps: URL

    init() throws {
        let base = URL(fileURLWithPath: InstalledApps.realPath(NSTemporaryDirectory())!)
        root = base.appendingPathComponent("nu9ve-installed-\(UUID().uuidString)")
        apps = root.appendingPathComponent("installed")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func app(team: String? = nil, profileArgument: Bool = true) throws -> InstalledApp {
        let bundle = root.appendingPathComponent("Fake.app")
        let engine = bundle.appendingPathComponent("Contents/Resources/backend/fake-engine")
        try FileManager.default.createDirectory(at: engine.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: engine)
        chmod(engine.path, 0o755)
        return InstalledApp(app: "fake", appVersion: "1.0.0", bundle: bundle.path,
                            engine: "Contents/Resources/backend/fake-engine", serve: .lines,
                            profileArgument: profileArgument, teamID: team, writtenAt: "2026-11-28T18:00:00Z")
    }

    func find(_ profile: String? = nil) -> Result<InstalledLaunch, InstalledMissing> {
        InstalledApps.find(app: "fake", profile: profile, in: apps)
    }
}

@Test func anInstalledAdHocAppGivesItsFixedCommandLine() throws {
    let sandbox = try Sandbox()
    let record = try sandbox.app()
    #expect(try InstalledApps.publish(record, in: sandbox.apps) == .written)
    let launch = try sandbox.find("e64").get()
    #expect(launch.executable.path == record.bundle + "/" + record.engine)
    #expect(launch.arguments == ["serve", "--profile", "e64"])
    #expect(!launch.signed)
    #expect(launch.configuration()?.arguments == ["serve", "--profile", "e64"])
}

@Test func publishingTheSameRecordAgainDoesNotRewriteIt() throws {
    let sandbox = try Sandbox()
    var record = try sandbox.app()
    #expect(try InstalledApps.publish(record, in: sandbox.apps) == .written)
    record.writtenAt = "2026-11-29T08:00:00Z"
    #expect(try InstalledApps.publish(record, in: sandbox.apps) == .unchanged)
    record.appVersion = "1.0.1"
    #expect(try InstalledApps.publish(record, in: sandbox.apps) == .written)
    var info = stat()
    stat(sandbox.apps.appendingPathComponent("fake.json").path, &info)
    #expect(info.st_mode & 0o777 == 0o600)
}

@Test func aBuildOutsideTheApplicationsFoldersDoesNotPublish() throws {
    let sandbox = try Sandbox()
    let env = ["HOME": sandbox.root.path]
    // A test runner is not an installed app, and without an explicit folder nothing is written.
    #expect(try InstalledApps.publish(app: "fake", engine: "x", serve: .lines, profileArgument: false,
                                      environment: env) == .skipped)
    #expect(InstalledApps.isInstalledLocation("/Applications/Fake.app", home: "/Users/ana"))
    #expect(InstalledApps.isInstalledLocation("/Users/ana/Applications/Fake.app", home: "/Users/ana"))
    #expect(InstalledApps.isInstalledLocation("/Applications/nu9ve/Fake.app", home: "/Users/ana"))
    #expect(!InstalledApps.isInstalledLocation("/Users/ana/Library/Developer/Xcode/DerivedData/Fake.app", home: "/Users/ana"))
    #expect(!InstalledApps.isInstalledLocation("/Applications/Xcode.app/Contents/Developer/usr/bin", home: "/Users/ana"))
    #expect(!InstalledApps.isInstalledLocation("/Applications/Xcode.app/Contents/Helpers/Tool.app", home: "/Users/ana"))
}

@Test func noRecordOrARemovedAppIsNotInstalled() throws {
    let sandbox = try Sandbox()
    #expect(sandbox.find() == .failure(.notInstalled))
    let record = try sandbox.app()
    _ = try InstalledApps.publish(record, in: sandbox.apps)
    try FileManager.default.removeItem(atPath: record.bundle)
    #expect(sandbox.find() == .failure(.notInstalled))
    #expect(InstalledMissing.notInstalled.code == "not_installed")
}

@Test func anEngineThatEscapesTheBundleIsRejected() throws {
    let sandbox = try Sandbox()
    let record = try sandbox.app()
    let engine = record.bundle + "/" + record.engine
    let outside = sandbox.root.appendingPathComponent("outside").path
    try FileManager.default.copyItem(atPath: engine, toPath: outside)
    try FileManager.default.removeItem(atPath: engine)
    try FileManager.default.createSymbolicLink(atPath: engine, withDestinationPath: outside)
    _ = try InstalledApps.publish(record, in: sandbox.apps)
    #expect(sandbox.find() == .failure(.rejected("engine_outside_bundle")))
    #expect(InstalledMissing.rejected("engine_outside_bundle").code == "engine_rejected")
}

@Test func aMissingWritableOrPlainEngineIsRejected() throws {
    let sandbox = try Sandbox()
    let record = try sandbox.app()
    _ = try InstalledApps.publish(record, in: sandbox.apps)
    let engine = record.bundle + "/" + record.engine
    for mode: mode_t in [0o775, 0o757, 0o644] {
        chmod(engine, mode)
        #expect(sandbox.find() == .failure(.rejected("engine_unsafe")), "\(String(mode, radix: 8))")
    }
    try FileManager.default.removeItem(atPath: engine)
    #expect(sandbox.find() == .failure(.rejected("engine_missing")))
}

@Test func aProfileToAnEngineWithoutProfileArgIsNeverLaunched() throws {
    let sandbox = try Sandbox()
    _ = try InstalledApps.publish(try sandbox.app(profileArgument: false), in: sandbox.apps)
    #expect(sandbox.find("e64") == .failure(.rejected("profile_unsupported")))
    #expect((try? sandbox.find().get()) != nil)
}

@Test func anInvalidOrUnsafeRecordIsRejected() throws {
    let sandbox = try Sandbox()
    let path = sandbox.apps.appendingPathComponent("fake.json").path
    #expect(FileManager.default.createFile(atPath: path, contents: Data(#"{"contract":"nu9ve-installed/1"}"#.utf8),
                                           attributes: [.posixPermissions: 0o600]))
    #expect(sandbox.find() == .failure(.invalid("missing_field")))
    chmod(path, 0o644)
    #expect(sandbox.find() == .failure(.invalid("unsafe_permissions")))
}

@Test func aTeamIsCheckedAgainstTheSignature() throws {
    let sandbox = try Sandbox()
    let record = try sandbox.app(team: "AB12CD34EF")
    _ = try InstalledApps.publish(record, in: sandbox.apps)
    #expect(sandbox.find() == .failure(.rejected("signature_invalid")))
    // Signed ad hoc: valid, but of no team.
    let bundle = URL(fileURLWithPath: record.bundle)
    try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>test.nu9ve.fake</string>
        <key>CFBundleExecutable</key><string>fake</string>
        </dict></plist>
        """.utf8).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
    try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: bundle.appendingPathComponent("Contents/MacOS/fake").path)
    let sign = Process()
    sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
    sign.arguments = ["--force", "--sign", "-", record.bundle]
    sign.standardError = FileHandle.nullDevice
    try sign.run()
    sign.waitUntilExit()
    #expect(sign.terminationStatus == 0)
    #expect(InstalledApps.check(record) == .failure(.code("team_mismatch")))
    var honest = record
    honest.teamID = nil
    #expect((try? InstalledApps.check(honest).get()) != nil)
    // A signed bundle changed afterwards fails its resource seal.
    try Data("#!/bin/sh\necho changed\n".utf8).write(to: URL(fileURLWithPath: record.bundle + "/" + record.engine))
    #expect(InstalledApps.check(record) == .failure(.code("signature_invalid")))
}

@Test func theFolderFollowsTheEnvironment() {
    #expect(InstalledApps.directory(environment: ["HOME": "/Users/ana"])?.path
        == "/Users/ana/Library/Application Support/nu9ve/installed")
    #expect(InstalledApps.directory(environment: ["HOME": "/Users/ana", "NU9VE_INSTALLED_DIR": "/tmp/qa/installed"])?.path
        == "/tmp/qa/installed")
    #expect(InstalledApps.directory(environment: ["HOME": "/Users/ana", "NU9VE_INSTALLED_DIR": "qa"]) == nil)
    let qa = ["HOME": "/Users/ana", "NU9VE_AGENT_DIR": "/tmp/qa/agent"]
    #expect(InstalledApps.directory(environment: qa) == nil, "never the person's folder with a QA agent")
    #expect(InstalledApps.directory(environment: qa.merging(["NU9VE_INSTALLED_DIR": "/tmp/i"]) { $1 })?.path == "/tmp/i")
}

@Test func anAppColorIsWrittenReadAndAnUnknownOneIgnored() throws {
    let sandbox = try Sandbox()
    var record = try sandbox.app()
    record.color = "cyan"
    #expect(try InstalledApps.publish(record, in: sandbox.apps) == .written)
    #expect(try InstalledApps.read(app: "fake", in: sandbox.apps)?.get().color == "cyan")
    #expect(try InstalledApps.publish(record, in: sandbox.apps) == .unchanged)
    record.color = "pink"
    #expect(try InstalledApps.publish(record, in: sandbox.apps) == .written, "another color rewrites it")
    let teal = Data(#"{"contract":"nu9ve-installed/1","app":"fake","app_version":"1","bundle":"/Applications/Fake.app","engine":"e","serve":"lines","profile_arg":false,"team_id":null,"written_at":"2026-11-28T18:00:00Z","color":"teal"}"#.utf8)
    let parsed = try InstalledApps.parse(fileName: "fake.json", data: teal).get()
    #expect(parsed.color == nil, "an unknown color is ignored, not the record")
}
