#if os(macOS)
import AppKit
@testable import NuMacShell
import SwiftUI
import Testing

@Suite("Window without a title bar")
@MainActor
struct ShellWindowTests {
    private let start = NSRect(x: 100, y: 100, width: 1_000, height: 700)
    private let minimum = NSSize(width: 800, height: 500)
    private let visible = NSRect(x: 0, y: 40, width: 1_600, height: 960)

    @Test func theRightEdgeMovesOnlyTheWidth() {
        let frame = ShellWindowGeometry.resized(start: start, edges: .right, delta: NSPoint(x: 50, y: 30), minimum: minimum)
        #expect(frame == NSRect(x: 100, y: 100, width: 1_050, height: 700))
    }

    @Test func theLeftAndBottomEdgesKeepTheOppositeSideInPlace() {
        let frame = ShellWindowGeometry.resized(start: start, edges: [.left, .bottom], delta: NSPoint(x: -20, y: -30), minimum: minimum)
        #expect(frame == NSRect(x: 80, y: 70, width: 1_020, height: 730))
    }

    @Test func aWindowStopsAtItsMinimumWithoutSliding() {
        let frame = ShellWindowGeometry.resized(start: start, edges: .left, delta: NSPoint(x: 500, y: 0), minimum: minimum)
        #expect(frame.width == 800)
        #expect(frame.maxX == start.maxX)
    }

    @Test func zoomFillsTheScreenAndComesBack() {
        let zoomed = ShellWindowGeometry.zoom(current: start, visible: visible, previous: nil, minimum: minimum)
        #expect(zoomed.frame == visible)
        let back = ShellWindowGeometry.zoom(current: visible, visible: visible, previous: zoomed.previous, minimum: minimum)
        #expect(back.frame == start)
    }

    /// The frame is remembered across launches and the frame before zoom is not: a window
    /// saved full must still have somewhere to go.
    @Test func aWindowRememberedFullIsNotStuck() {
        let step = ShellWindowGeometry.zoom(current: visible, visible: visible, previous: nil, minimum: minimum)
        #expect(step.frame.width < visible.width)
        #expect(step.frame.height < visible.height)
        #expect(step.frame.width >= minimum.width)
    }

    /// A size kept from a larger screen comes back inside the current one.
    @Test func aRememberedSizeIsFittedToTheScreen() {
        let offScreen = NSRect(x: 2_400, y: 900, width: 1_000, height: 700)
        let back = ShellWindowGeometry.zoom(current: visible, visible: visible, previous: offScreen, minimum: minimum)
        #expect(back.frame.size == offScreen.size)
        #expect(visible.contains(back.frame))
    }

    /// A remembered size that is itself the whole screen would leave the window stuck.
    @Test func aRememberedFullSizeIsIgnored() {
        let back = ShellWindowGeometry.zoom(current: visible, visible: visible, previous: visible, minimum: minimum)
        #expect(back.frame.width < visible.width)
    }

    @Test func theSizeBeforeFillingSurvivesARelaunch() throws {
        // By path: a suite by name leaves its empty plist in ~/Library/Preferences.
        let suite = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nu9ve.shell.tests.\(suite)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.appendingPathComponent("suite").path))
        let saved = NSRect(x: 120, y: 140, width: 1_000, height: 700)

        let first = squareWindow()
        first.zoomDefaults = defaults
        first.setFrameAutosaveName("tests.zoom.\(suite)")
        first.frameBeforeZoom = saved

        let relaunched = squareWindow()
        relaunched.zoomDefaults = defaults
        relaunched.setFrameAutosaveName("tests.zoom.relaunched")
        #expect(relaunched.frameBeforeZoom == nil, "Each window keeps its own size")
        first.close()
        relaunched.setFrameAutosaveName("tests.zoom.\(suite)")
        #expect(relaunched.frameBeforeZoom == saved)

        relaunched.frameBeforeZoom = nil
        #expect(defaults.string(forKey: "NuShellWindow Frame Before Zoom tests.zoom.\(suite)") == nil)
    }

    @Test func doubleClickFollowsTheSystemSetting() throws {
        // By path: a suite by name leaves its empty plist in ~/Library/Preferences.
        let suite = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nu9ve.shell.tests.\(suite)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.appendingPathComponent("suite").path))

        // AppKit registers its own default for the key, so the legacy fallback cannot be
        // reached from a test process.
        #expect(TitleBarDoubleClick.fromSystem(defaults) == .zoom, "macOS zooms when nothing is set")
        for (value, action) in [("Fill", TitleBarDoubleClick.zoom), ("Maximize", .zoom), ("Minimize", .minimize), ("None", .none)] {
            defaults.set(value, forKey: "AppleActionOnDoubleClick")
            #expect(TitleBarDoubleClick.fromSystem(defaults) == action, "\(value)")
        }
    }

    private func squareWindow(resizable: Bool = true) -> ShellWindow {
        let window = ShellWindow(contentRect: start, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.isUserResizable = resizable
        window.contentView = NSView(frame: start)
        window.usesSquareCorners = true
        return window
    }

    /// With Reduce Motion the zoom jumps: the frame is already the new one when `zoom` returns, and the event
    /// says it took no time. Without it the frame animates, so it has not arrived yet.
    @Test func zoomRespectsReduceMotion() throws {
        for reduces in [true, false] {
            let window = squareWindow()
            window.zoomDefaults = nil
            window.reducesMotion = { reduces }
            window.orderFront(nil)
            defer { window.close() }
            let visible = try #require(window.screen?.visibleFrame, "Zoom needs a screen")
            var durations: [TimeInterval] = []
            window.onEvent = { if case let .zoomed(_, duration) = $0 { durations.append(duration) } }
            window.zoom(nil)
            #expect(durations.count == 1)
            if reduces {
                #expect(durations == [0])
                #expect(ShellWindowGeometry.fills(window.frame, visible: visible))
            } else {
                #expect(durations.allSatisfy { $0 > 0 })
            }
        }
    }

    /// `NSWindow.performClose` needs a title bar button: without this, ⌘W only beeps.
    @Test func closingWorksWithoutATitleBar() {
        let window = squareWindow()
        #expect(!window.styleMask.contains(.titled))
        window.orderFront(nil)
        window.performClose(nil)
        #expect(!window.isVisible)
    }

    @Test func squareWindowsResizeOnlyIfTheyMay() {
        let fixed = squareWindow(resizable: false)
        #expect(!fixed.styleMask.contains(.resizable))
        #expect(resizeOverlays(of: fixed).isEmpty)
        let free = squareWindow()
        #expect(free.styleMask.contains(.resizable))
        #expect(resizeOverlays(of: free).count == 1)
    }

    /// The overlays beside the content, where a click on the window finds them.
    private func resizeOverlays(of window: NSWindow) -> [ShellWindowResizeOverlay] {
        (window.contentView?.superview?.subviews ?? []).compactMap { $0 as? ShellWindowResizeOverlay }
    }

    /// AppKit changes the view around the content with `.titled`: the edges come back every time the window is
    /// square again, also after a full screen, and never go inside SwiftUI's view, which does not support it.
    @Test func theEdgesFollowTheWindowStyle() async throws {
        let window = squareWindow()
        let content = NSHostingView(rootView: Color.clear)
        window.usesSquareCorners = false
        window.contentView = content
        #expect(resizeOverlays(of: window).isEmpty)
        for turn in 0 ..< 2 {
            window.usesSquareCorners = true
            // What `toggleFullScreen` and AppKit do around a full screen.
            if turn == 1 {
                window.styleMask.insert(.titled)
                #expect(resizeOverlays(of: window).isEmpty)
                NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
                for _ in 0 ..< 100 where window.styleMask.contains(.titled) { try await Task.sleep(for: .milliseconds(10)) }
            }
            #expect(!window.styleMask.contains(.titled))
            let overlay = try #require(resizeOverlays(of: window).first)
            #expect(resizeOverlays(of: window).count == 1)
            #expect(!content.subviews.contains { $0 is ShellWindowResizeOverlay })
            window.setContentSize(NSSize(width: 900 + CGFloat(turn) * 40, height: 640))
            #expect(overlay.frame == content.frame)
            let frameView = try #require(content.superview)
            #expect(frameView.hitTest(NSPoint(x: 2, y: 320)) === overlay)
            #expect(frameView.hitTest(NSPoint(x: 450, y: 320)) !== overlay)
            window.usesSquareCorners = false
            #expect(resizeOverlays(of: window).isEmpty)
        }
    }

    /// Only the edges take clicks; the content keeps everything else.
    @Test func theOverlayLeavesTheContentAlone() throws {
        let overlay = ShellWindowResizeOverlay(frame: NSRect(x: 0, y: 0, width: 1_000, height: 700))
        let parent = NSView(frame: overlay.frame)
        parent.addSubview(overlay)
        #expect(overlay.hitTest(NSPoint(x: 500, y: 350)) == nil)
        #expect(overlay.hitTest(NSPoint(x: 500, y: 690)) == nil)
        #expect(overlay.hitTest(NSPoint(x: 998, y: 350)) === overlay)
        #expect(overlay.hitTest(NSPoint(x: 500, y: 2)) === overlay)
    }
}

@Suite("Haptics")
@MainActor
struct HapticPlayerTests {
    @MainActor
    private final class Recording {
        var now = 0.0
        var played: [HapticTouch] = []
        var count = 0
    }

    @Test func touchesTooCloseTogetherAreDropped() {
        let recording = Recording()
        let player = HapticPlayer(minimumGap: 0.05, clock: { recording.now }) { recording.played.append($0) }
        player.play([(0, .tick)])
        recording.now = 0.01
        player.play([(0, .tick)])
        recording.now = 0.07
        player.play([(0, .thud)])
        #expect(recording.played == [.tick, .thud])
    }

    @Test func aDeepPressFiresOncePerPress() {
        let monitor = PressureMonitor()
        let recording = Recording()
        monitor.onDeepPress = { recording.count += 1 }
        monitor.update(pressure: 0.4, stage: 1)
        monitor.update(pressure: 0.2, stage: 2)
        monitor.update(pressure: 0.6, stage: 2)
        monitor.update(pressure: 0.1, stage: 1)
        monitor.update(pressure: 0.3, stage: 2)
        #expect(recording.count == 2)
        #expect(monitor.pressure == 0.3)
    }
}
#endif
