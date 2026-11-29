import Foundation
import Nu9veMIDI
import Nu9veSurface
import Testing
@testable import NuunCore

// A fake controllers/ folder in a temporary directory: never this Mac's maps. The conflict rules themselves are the
// core's (swift/Tests/Nu9veSurfaceTests/SurfaceMapsTests.swift); these check what the view makes of them.

private func write(_ text: String, _ path: String, in root: URL) throws {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

private func map(_ device: String, enabled: Bool = true) -> String {
    #"{"schemaVersion":1,"enabled":\#(enabled),"devices":[\#(device)]}"#
}

private func fakeFolder() throws -> URL {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nuun-controllers-\(UUID().uuidString)")
    try write(map(#"{"match":"Launchpad Pro","profile":"novation-launchpad-pro","mappings":[{"control":"left-8","action":"record.toggle"}],"zones":[{"when":"recording","controls":["left-8"]}]}"#),
              "_/stalker.json", in: root)
    try write(map(#"{"match":"launchpad pro standalone","profile":"novation-launchpad-pro","mappings":[{"control":"top-5","action":"page"},{"control":"pad-1-1","action":"play","argument":"a"}],"modes":{"recording":{"mappings":[{"control":"pad-1-2","action":"mark"}]}},"zones":[{"when":"always","controls":["left-8"]}]}"#, enabled: false),
              "_/soundbender.json", in: root)
    try write(map(#"{"match":"Launchpad Pro","profile":"novation-launchpad-pro","mappings":[{"control":"pad-1-1","action":"cut"}]}"#),
              "e64/clipper.json", in: root)
    try write("{", "_/broken.json", in: root)
    return root
}

@Test func controllersByPersonAndDevice() throws {
    let root = try fakeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let overview = ControllerOverview.build(SurfaceMaps.read(root))
    #expect(overview.mapCount == 4)
    #expect(overview.people.map(\.id) == ["_", "e64"])
    let device = try #require(overview.people[0].devices.first)
    // Two maps whose matches name the same port are one device.
    #expect(overview.people[0].devices.count == 1)
    #expect(device.apps == ["soundbender", "stalker"] || device.apps == ["stalker", "soundbender"])
    #expect(device.model != nil && device.hasFace)
    let profile = try #require(MIDIProfile.bundled().first { $0.id == "novation-launchpad-pro" })
    #expect(device.pageControl == profile.pageControl)
    let pad = try #require(device.controls.first { $0.id == "pad-1-1" })
    #expect(pad.assignments == [.init(app: "soundbender", action: "play", argument: "a", whileRecording: false, disabled: true)])
    #expect(pad.grid == profile.control("pad-1-1")?.grid)
    #expect(device.controls.first { $0.id == "pad-1-2" }?.assignments.first?.whileRecording == true)
    #expect(device.controls.first { $0.id == "left-8" }?.zones.sorted() == ["soundbender", "stalker"])
    #expect(device.controls.contains { $0.isPage && $0.id == profile.pageControl })
    // Another person's profile keeps its own device.
    #expect(overview.people[1].devices.first?.controls.first { $0.id == "pad-1-1" }?.assignments.first?.app == "clipper")
}

@Test func whoWinsEachConflict() throws {
    let root = try fakeFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let maps = SurfaceMaps.read(root)
    let idle = ControllerOverview.build(maps)
    #expect(idle.conflicts.first { $0.kind == .zone }?.winner == .firstConnected)
    #expect(idle.conflicts.first { $0.kind == .unreadable }?.winner == .skipped)
    #expect(idle.conflicts.first { $0.kind == .reserved }?.winner == .pageChange)
    // Different profiles are never active together: clipper's pad-1-1 is not a clash with soundbender's.
    #expect(!idle.conflicts.contains { $0.apps.contains("clipper") })
    let recording = ControllerOverview.build(maps, recording: ["stalker"])
    #expect(recording.conflicts.first { $0.kind == .zone }?.winner == .recording("stalker"))
}

@Test func aMissingFolderIsEmpty() {
    let overview = ControllerOverview.build(SurfaceMaps.read(URL(fileURLWithPath: "/tmp/nuun-no-such-\(UUID().uuidString)")))
    #expect(overview == .empty)
}

@Test func controllerFoldersAreQAOnesInTheSandbox() {
    let env = EngineEnvironment.values(for: ["NU9VE_SANDBOX": "/tmp/qa", "NU9VE_MEDIA_HOME": "/tmp/qa/state"])
    #expect(SurfaceMaps.folder(environment: env)?.path == "/tmp/qa/home/Library/Application Support/nu9ve/controllers")
    #expect(env["NU9VE_RECORDING_DIR"] == "/tmp/qa/home/Library/Application Support/nu9ve/recording")
}

/// Events, not a timer: a map written into a profile folder that did not exist yet is noticed.
@Test func theWatcherSeesNewFoldersAndMaps() async throws {
    let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nuun-watch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    let root = base.appendingPathComponent("controllers")
    let changes = Counter()
    let watcher = ControllerFolderWatcher(root: root) { changes.add() }
    watcher.start()
    #expect(await eventually { watcher.watched == [base.standardizedFileURL.path] })
    try FileManager.default.createDirectory(at: root.appendingPathComponent("_"), withIntermediateDirectories: true)
    #expect(await eventually { changes.value >= 1 && watcher.watched.contains(root.appendingPathComponent("_").standardizedFileURL.path) })
    let before = changes.value
    try write(map(#"{"match":"X","mappings":[]}"#), "_/app.json", in: root)
    #expect(await eventually { changes.value > before })
    let edited = changes.value
    // An edit in place (no rename) of a map already watched.
    let handle = try FileHandle(forWritingTo: root.appendingPathComponent("_/app.json"))
    try handle.seekToEnd(); try handle.write(contentsOf: Data(" ".utf8)); try handle.close()
    #expect(await eventually { changes.value > edited })
    watcher.stop()
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<60 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}
