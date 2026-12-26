#if os(macOS)
import AppKit
import Combine
@testable import NuMacShell
import SwiftUI
import Testing

@Suite("Window chrome bridge")
@MainActor
struct WindowChromeTests {
    private static let barItem = NSToolbarItem.Identifier("xyz.nu9ve.shell.bar")

    private func chrome(isDark: Bool?) -> WindowChromeView<EmptyView>.Chrome {
        .init(title: "QA", background: .gray, isDark: isDark, usesSystemTitleBar: true,
              usesSquareCorners: false, showsToolbar: true)
    }

    /// The chrome is applied on the next turn of the main queue, after SwiftUI's layout.
    private func settle() async {
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    private func window(with view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return window
    }

    private func minimumWidth(of item: NSToolbarItem?) -> CGFloat? {
        item?.view?.constraints.first {
            $0.firstAttribute == .width && $0.relation == .greaterThanOrEqual
        }?.constant
    }

    @Test func darkAndLightSetTheWindowAppearance() async {
        let view = WindowChromeView(bar: EmptyView(), barHeight: 30, shell: WindowShellState())
        let window = window(with: view)
        view.chrome = chrome(isDark: true)
        await settle()
        #expect(window.appearance?.name == .darkAqua)
        view.chrome = chrome(isDark: false)
        await settle()
        #expect(window.appearance?.name == .aqua)
    }

    /// `nil` leaves the window without its own appearance, so it follows `NSApp.appearance`
    /// or the system's, also after it had one.
    @Test func nilInheritsTheAppAppearance() async {
        let view = WindowChromeView(bar: EmptyView(), barHeight: 30, shell: WindowShellState())
        let window = window(with: view)
        view.chrome = chrome(isDark: true)
        await settle()
        view.chrome = chrome(isDark: nil)
        await settle()
        #expect(window.appearance == nil)
    }

    /// An app that creates its own window gives it to the state: the controls act on it and `isFullScreen`
    /// follows it, without a `WindowChromeBridge`.
    @Test func anAppCanGiveTheStateItsWindow() {
        let window = window(with: NSView())
        let shell = WindowShellState(window: window)
        #expect(shell.window === window)
        #expect(!shell.isFullScreen)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        #expect(shell.isFullScreen)
        NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: window)
        #expect(!shell.isFullScreen)

        // Another window replaces the first: the first one's notifications no longer count.
        let other = self.window(with: NSView())
        shell.window = other
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        #expect(!shell.isFullScreen)

        other.orderFront(nil)
        shell.close()
        #expect(!other.isVisible)
    }

    /// The bridge gives the state its window during a SwiftUI update, where publishing is an error: a window
    /// whose fullscreen state is the one already known publishes nothing.
    @Test func aWindowThatChangesNothingPublishesNothing() {
        let shell = WindowShellState()
        var published = 0
        let watch = shell.objectWillChange.sink { published += 1 }
        defer { watch.cancel() }
        let window = window(with: NSView())
        shell.window = window
        #expect(published == 0)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        #expect(published == 1)
        #expect(shell.isFullScreen)
        // The next window is not in fullscreen: that one is a change.
        shell.window = self.window(with: NSView())
        #expect(published == 2)
        #expect(!shell.isFullScreen)
    }

    /// The tabs of a `Settings` window are a toolbar SwiftUI installs: with `keepsWindowToolbar` the bridge leaves
    /// it, its style and the window's title alone, and still applies the theme. Without it, a window with no
    /// toolbar of its own loses whatever toolbar it had, as before.
    @Test func aSettingsWindowKeepsItsTabs() async {
        for keeps in [true, false] {
            let view = WindowChromeView(bar: EmptyView(), barHeight: 30, shell: WindowShellState())
            view.chrome = .init(title: "QA", background: .gray, isDark: true, usesSystemTitleBar: true,
                                usesSquareCorners: false, showsToolbar: false, keepsWindowToolbar: keeps)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let tabs = NSToolbar(identifier: "qa.settings.tabs")
            window.toolbar = tabs
            window.toolbarStyle = .preference
            window.title = "General"
            window.contentView = view
            await settle()
            #expect(window.appearance?.name == .darkAqua, "The theme applies either way")
            if keeps {
                #expect(window.toolbar === tabs)
                #expect(window.toolbarStyle == .preference)
                #expect(window.title == "General")
                #expect(window.titleVisibility == .visible)
            } else {
                #expect(window.toolbar == nil)
                #expect(window.title == "QA")
            }
        }
    }

    /// A document window shows its file and its edited state; without them the window has neither, as before.
    @Test func aDocumentWindowCarriesItsFileAndEditedState() async {
        let view = WindowChromeView(bar: EmptyView(), barHeight: 30, shell: WindowShellState())
        let window = window(with: view)
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("qa-document.txt")
        view.chrome = .init(title: "QA", background: .gray, isDark: true, usesSystemTitleBar: true,
                            usesSquareCorners: false, showsToolbar: true, document: file, isEdited: true)
        await settle()
        #expect(window.representedURL == file)
        #expect(window.isDocumentEdited)
        view.chrome = chrome(isDark: true)
        await settle()
        #expect(window.representedURL == nil)
        #expect(!window.isDocumentEdited)
    }

    /// With `closingQuitsApp` closing the window ends the app on the next turn of the loop; without it, nothing.
    @Test func closingTheWindowQuitsOnlyWhenAsked() async {
        for quits in [true, false] {
            let view = WindowChromeView(bar: EmptyView(), barHeight: 30, shell: WindowShellState())
            var terminated = false
            view.terminate = { terminated = true }
            let window = window(with: view)
            view.chrome = .init(title: "QA", background: .gray, isDark: true, usesSystemTitleBar: true,
                                usesSquareCorners: false, showsToolbar: true, closingQuitsApp: quits)
            await settle()
            window.orderFront(nil)
            window.close()
            await settle()
            #expect(terminated == quits)
        }
    }

    /// AppKit takes the view out of its window and puts it back when it rebuilds the frame view
    /// (full screen, title bar changes); the bridge keeps listening to that window.
    @Test func comingBackToTheSameWindowKeepsListening() async {
        let shell = WindowShellState()
        let view = WindowChromeView(bar: EmptyView(), barHeight: 30, shell: shell)
        var terminated = false
        view.terminate = { terminated = true }
        let window = window(with: view)
        view.chrome = .init(title: "QA", background: .gray, isDark: true, usesSystemTitleBar: true,
                            usesSquareCorners: false, showsToolbar: true, closingQuitsApp: true)
        await settle()
        window.contentView = NSView()
        window.contentView = view
        await settle()
        #expect(window.toolbar?.isVisible == true)

        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        #expect(window.toolbar?.isVisible == false)
        #expect(shell.isFullScreen)
        NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: window)
        #expect(window.toolbar?.isVisible == true)
        #expect(!shell.isFullScreen)

        window.orderFront(nil)
        window.close()
        await settle()
        #expect(terminated)
    }

    @Test func theBarKeepsItsDefaultMinimumWidth() {
        let view = WindowChromeView(bar: EmptyView(), barHeight: 30, shell: WindowShellState())
        let item = view.toolbar(NSToolbar(identifier: "qa"), itemForItemIdentifier: Self.barItem,
                                willBeInsertedIntoToolbar: true)
        #expect(minimumWidth(of: item) == 260)
    }

    @Test func theMinimumWidthIsAParameterAndCanChange() {
        let view = WindowChromeView(bar: EmptyView(), barHeight: 30, minimumBarWidth: 540, shell: WindowShellState())
        let item = view.toolbar(NSToolbar(identifier: "qa"), itemForItemIdentifier: Self.barItem,
                                willBeInsertedIntoToolbar: true)
        #expect(minimumWidth(of: item) == 540)
        view.minimumBarWidth = 320
        #expect(minimumWidth(of: item) == 320)
    }
}
#endif
