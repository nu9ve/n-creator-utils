#if os(macOS)
import AppKit
import Foundation
@testable import NuMacShell
import Testing

/// The parts of nu9ve-screens-v1 §3 that need no window; scripts/test-nu9ve-screens.py runs the sample app for the rest.
@MainActor
struct ScreenRunTests {
    private func folder(plan: String?) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nu9ve-screens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try plan?.write(to: url.appendingPathComponent("plan.json"), atomically: true, encoding: .utf8)
        return url
    }

    private func result(in folder: URL) throws -> ScreenResult {
        try JSONDecoder().decode(ScreenResult.self, from: Data(contentsOf: folder.appendingPathComponent("result.json")))
    }

    @Test func theFolderIsTheArgumentsValue() {
        #expect(ScreenRun.folder(in: ["app", "--demo", "--qa-screens", "/tmp/x"])?.path == "/tmp/x")
        #expect(ScreenRun.folder(in: ["app", "--qa-screens"]) == nil)
        #expect(!ScreenRun.isRequested)
        let started = ScreenRun.start([], apply: { _ in })
        #expect(!started)
    }

    @Test func failedScreensAreSaidAndEachThemeIsAppliedOnce() async throws {
        let folder = try folder(plan: """
        {"contract": "nu9ve-screens-plan/1", "shots": [
          {"screen": "gone", "theme": "glass", "mode": "light"},
          {"screen": "empty", "theme": "glass", "mode": "light", "real_window": true, "width": 900, "height": 600},
          {"screen": "empty", "theme": "terminal", "mode": "dark"}]}
        """)
        defer { try? FileManager.default.removeItem(at: folder) }
        var applied: [String] = []
        let complete = await ScreenRun.run([.init("empty", show: { nil })], apply: { applied.append($0.name) }, in: folder)
        let result = try result(in: folder)
        #expect(!complete)
        #expect(applied == ["glass-light", "terminal-dark"])
        #expect(result.registered == ["empty"])
        #expect(result.shots.map(\.error) == ["the app does not register this screen", "the screen gave no window",
                                              "the screen gave no window"])
    }

    @Test func withoutAPlanItSaysSo() async throws {
        for plan in [nil, #"{"contract": "nu9ve-screens-plan/2", "shots": []}"#] {
            let folder = try folder(plan: plan)
            defer { try? FileManager.default.removeItem(at: folder) }
            let complete = await ScreenRun.run([], apply: { _ in }, in: folder)
            #expect(!complete)
            #expect(try result(in: folder).error?.hasPrefix("plan.json") == true)
        }
    }
}
#endif
