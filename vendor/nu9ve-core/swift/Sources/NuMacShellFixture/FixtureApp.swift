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
        NSApplication.shared.setActivationPolicy(.regular)
        main.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
        ScreenRun.start(stops, apply: { [model] look in
            model.skin = ThemeSkin(rawValue: look.theme) ?? .glass
            model.dark = look.dark
            // As an app that follows the system: the mode of the run must hold.
            NSApplication.shared.appearance = nil
        })
    }

    private lazy var blank = window(title: "Vacía", size: NSSize(width: 1100, height: 700), Color.white)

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
        // For the tests: SCREENS_FIXTURE=<how>:<screen>, a screen that goes wrong.
        let fault = (ProcessInfo.processInfo.environment["SCREENS_FIXTURE"] ?? "").split(separator: ":").map(String.init)
        if fault.count == 2, let index = stops.firstIndex(where: { $0.id == fault[1] }) {
            let show = stops[index].show
            var visits = 0
            stops[index] = ScreenRun.Stop(fault[1], show: { [self] in
                visits += 1
                switch fault[0] {
                case "none": return nil
                case "blank": return blank
                case "blank-once": return visits == 1 ? blank : try await show()
                case "shrink":
                    let window = try await show()
                    Task { try await Task.sleep(for: .milliseconds(150)); window?.setContentSize(NSSize(width: 700, height: 400)) }
                    return window
                default: exit(9)
                }
            })
        }
        return stops
    }

    private func stop(_ id: String, _ page: FixtureModel.Page) -> ScreenRun.Stop {
        ScreenRun.Stop(id, show: { [self] in go(page) })
    }

    private func go(_ page: FixtureModel.Page) -> NSWindow {
        // Said by the first screen: nothing the app does may bring it back to the Dock during a run.
        precondition(!ScreenRun.isRequested || NSApplication.shared.activationPolicy() == .prohibited)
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
