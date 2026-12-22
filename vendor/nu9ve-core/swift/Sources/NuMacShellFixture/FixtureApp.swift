#if os(macOS)
import AppKit
import NuMacShell
import Nu9veTheme
import SwiftUI

@MainActor
@Observable
final class FixtureModel {
    enum Page { case library, detail, player }
    var page = Page.library
    var skin = ThemeSkin.glass
    var dark = false
    var playing = false

    var roles: ThemeRoles { ThemeRoles(skin: skin, dark: dark, base: ThemeColor(hex: "#2F6FDE") ?? .black) }
}

@MainActor
final class FixtureApp: NSObject, NSApplicationDelegate {
    let model = FixtureModel()
    private lazy var main = window(title: "Muestra", size: NSSize(width: 1100, height: 700), LibraryView(model: model))
    private lazy var settings = window(title: "Ajustes", size: NSSize(width: 560, height: 420), SettingsView(model: model))

    func applicationDidFinishLaunching(_ notification: Notification) {
        // As an app does on a normal launch; during a run neither may reach the person.
        main.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
        ScreenRun.start(stops, apply: { [model] look in
            model.skin = ThemeSkin(rawValue: look.theme) ?? .glass
            model.dark = look.dark
            for window in [self.main, self.settings] {
                window.appearance = NSAppearance(named: look.dark ? .darkAqua : .aqua)
            }
        })
    }

    private var stops: [ScreenRun.Stop] {
        var stops = [
            stop("library", .library),
            stop("library.detail", .detail),
            ScreenRun.Stop("player", show: { [self] in go(.player) }, play: { [model] in model.playing = true }),
            ScreenRun.Stop("settings", show: { [self] in
                settings.makeKeyAndOrderFront(nil)
                return settings
            })
        ]
        // For the test of a screen that the app no longer reaches.
        if let broken = ProcessInfo.processInfo.environment["SCREENS_FIXTURE_BROKEN"] {
            stops.removeAll { $0.id == broken }
            stops.append(ScreenRun.Stop(broken, show: { nil }))
        }
        return stops
    }

    private func stop(_ id: String, _ page: FixtureModel.Page) -> ScreenRun.Stop {
        ScreenRun.Stop(id, show: { [self] in go(page) })
    }

    private func go(_ page: FixtureModel.Page) -> NSWindow {
        model.page = page
        model.playing = false
        return main
    }

    private func window(title: String, size: NSSize, _ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.setContentSize(size)
        return window
    }
}
#endif
