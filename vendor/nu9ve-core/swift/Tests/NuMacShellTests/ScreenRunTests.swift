#if os(macOS)
import AppKit
import Foundation
@testable import NuMacShell
import Testing

/// The parts of nu9ve-screens-v1 §3 that need no window; scripts/test-nu9ve-screens.py runs the sample app for the rest.
/// One at a time: each run sets the appearance of the whole app.
@Suite(.serialized)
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

    @Test func theModeIsThePlansWhateverTheMacIsIn() async throws {
        let folder = try folder(plan: """
        {"contract": "nu9ve-screens-plan/1", "shots": [{"screen": "a", "theme": "x", "mode": "light"},
                                                       {"screen": "a", "theme": "x", "mode": "dark"}]}
        """)
        let app = NSApplication.shared, before = app.appearance
        defer { app.appearance = before; try? FileManager.default.removeItem(at: folder) }
        var seen: [NSAppearance.Name?] = []
        func note() { seen.append(app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])) }
        _ = await ScreenRun.run([.init("a", show: { note(); return nil })], apply: { _ in note(); app.appearance = nil }, in: folder)
        // apply, then the screen and its second try, in each mode.
        #expect(seen == [.aqua, .aqua, .aqua, .darkAqua, .darkAqua, .darkAqua])
    }

    @Test func aSavedResultStillReads() throws {
        let saved = #"""
        {"contract": "nu9ve-screens-result/1", "version": "0.2.0", "registered": ["a", "b"], "shots": [
          {"screen": "a", "theme": "x", "mode": "light", "file": "a.png", "method": "window", "scale": 2, "clip": "a.mov"},
          {"screen": "b", "theme": "x", "mode": "light", "error": "the screen gave no window"}]}
        """#
        let result = try JSONDecoder().decode(ScreenResult.self, from: Data(saved.utf8))
        #expect(result.shots.map(\.file) == ["a.png", nil])
        #expect(result.shots[1].error == "the screen gave no window")
    }

    @Test func aShrunkPictureIsNotACapture() {
        let window = NSSize(width: 1100, height: 700)
        #expect(ScreenCheck.size(pixels: NSSize(width: 2200, height: 1400), points: window, scale: 2) == nil)
        #expect(ScreenCheck.size(pixels: NSSize(width: 2198, height: 1398), points: window, scale: 2) == nil)
        #expect(ScreenCheck.size(pixels: NSSize(width: 2400, height: 1400), points: window, scale: 2) == nil)
        #expect(ScreenCheck.size(pixels: NSSize(width: 1078, height: 1400), points: window, scale: 2) != nil)
        #expect(ScreenCheck.size(pixels: NSSize(width: 1100, height: 700), points: window, scale: 2) != nil)
    }

    @Test(arguments: [1.0, 2.0], [false, true])
    func anEmptyScreenWithItsLineIsNotBlank(scale: Double, dark: Bool) throws {
        func picture(_ draw: () -> Void) throws -> CGImage {
            let size = NSSize(width: 1180, height: 860)
            let bitmap = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(1180 * scale), pixelsHigh: Int(860 * scale), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = size
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            (dark ? NSColor.black : .white).setFill()
            NSRect(origin: .zero, size: size).fill()
            // The bar, which a blank window also has.
            NSColor.gray.setFill()
            NSRect(x: 0, y: 830, width: 1180, height: 30).fill()
            draw()
            return try #require(bitmap.cgImage)
        }
        let blank = try picture {}
        #expect(ScreenCheck.isBlank(blank, scale: scale, bar: 28))
        let line = try picture {
            ("Todavía no hay proyectos. Crea el primero." as NSString).draw(
                at: NSPoint(x: 440, y: 420), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: dark ? NSColor.white : .black])
        }
        #expect(!ScreenCheck.isBlank(line, scale: scale, bar: 28))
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
