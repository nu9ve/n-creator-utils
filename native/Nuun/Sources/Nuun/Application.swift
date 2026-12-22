import AppKit
import SwiftUI
import NuMacShell
import NuunCore
import Nu9veTheme
import Nu9veRegistry
import Nu9veCommands
import Nu9veSound
import Nu9veSoundUI
import os

private extension NSToolbarItem.Identifier {
    static let shellBar = NSToolbarItem.Identifier("nuun.shell")
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let model = Model()
    var status: NSStatusItem!
    var window: NSWindow?
    var settingsWindow: NSWindow?
    var aboutWindow: NSWindow?
    var pendingMode: WindowMode?
    var observers: [NSObjectProtocol] = []
    /// Kept while a skin draws its own window, to put back for Cristal and Grano.
    var mainToolbar: NSToolbar?
    var appliedSkin: ThemeSkin?

    /// nu9ve-icon-v1 §6: the chosen icon before any window shows, so the change is never seen.
    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // nu9ve-screens-v1 §3: before any window. No notices either: they would register the app with the system.
        if QAScreens.isRunning { ScreenRun.prepare(); AppIcons.apply(); return }
        #endif
        // nu9ve-theme-v1 §4: the first launch with the record builds it from the old keys, before any window reads it.
        _ = NuunAppearance.load()
        AppIcons.apply()
        // nu9ve-notifications-v1 §4: a click opens the exact place; before launch ends, so it works with nüün closed.
        NuunNotices.install { [weak self] prefix, part in
            guard let self else { return }
            if prefix == NuunNotices.actionPrefix { model.open(.activity); present(.full) } else { showImporter() }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        connectModel()
        #if DEBUG
        // No menu bar item, disk observers, sounds or controller: only the windows of the catalog.
        if QAScreens.isRunning { QAScreens.start(self); return }
        #endif
        NSApp.setActivationPolicy(.accessory)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = AppIcons.menuBar
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "Abrir nüün…"), action: #selector(show), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Importador rápido…"), action: #selector(showImporter), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Cancelar operación"), action: #selector(cancel), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Ajustes…"), action: #selector(settings), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Silenciar sonidos"), action: #selector(toggleSounds), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Salir"), action: #selector(quit), keyEquivalent: "q")
        for item in menu.items { item.target = self }
        status.menu = menu
        model.statusChanged = { [weak self] in
            guard let self else { return }
            let attention = self.model.assets.contains { $0["work_delivery_status"].string == "pending" } || !self.model.pendingCaptures.isEmpty || !self.model.cardSuggestions.isEmpty || !self.model.attentionJobs.isEmpty
            self.status.button?.title = self.model.busy ? " …" : (attention ? " •" : "")
            self.status.button?.toolTip = self.model.message
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification, NSWorkspace.didWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let arrival = notification.name == NSWorkspace.didMountNotification ? (notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path : nil
                let woke = notification.name == NSWorkspace.didWakeNotification
                Task { @MainActor in
                    self?.model.mountChanged(arrival: arrival)
                    // C3: the daily pass over the repos, at most once a day, on wake as on launch.
                    if woke { await self?.model.codeDailyPass() }
                }
            })
        }
        // A skin with its own window changes the window itself; the content follows the record by @AppStorage.
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.applySkinChrome(); AppIcons.apply() }
        })
        #if DEBUG
        if QASnapshots.run(self) { return }
        #endif
        publishInstalled()
        // nu9ve-sound-v1: after QA (which returned above), so captures never open audio.
        AppSounds.nuun.attach()
        startController()
        if !CommandLine.arguments.contains("--background") { show() }
        model.mountChanged()
        Task { await model.codeDailyPass() }
        // The quick importer defaults on; an explicit Settings opt-out stays respected. No idle timer.
    }
    /// What the model asks of the windows.
    private func connectModel() {
        model.changeMode = { [weak self] mode in self?.present(mode) }
        model.openWindow = { [weak self] in self?.show() }
        model.openImporter = { [weak self] in self?.showImporter() }
        model.openCompact = { [weak self] in self?.present(.compact) }
        model.resizeProcessing = { [weak self] details in self?.resizeProcessing(details: details) }
        model.dismissCompact = { [weak self] in self?.window?.performClose(nil) }
        model.openSettings = { [weak self] section in self?.openSettings(section) }
    }
    /// To the front, with a Dock icon while a window is open. A catalog capture stays behind everything.
    private func comeForward() {
        #if DEBUG
        if QAScreens.isRunning { return }
        #endif
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    /// nu9ve-registry-v1 §10.2: each launch from the installed bundle says where nüün and its engine are, so other
    /// apps (Clipper, Kyū, Stalker) launch `nuun-engine serve` without a checkout. A build folder, `swift run` and
    /// the sandbox (its own `NU9VE_INSTALLED_DIR`, from EngineEnvironment) never take the installed app's place.
    private func publishInstalled() {
        let engine = "Contents/Resources/backend/nuun-engine"
        guard FileManager.default.isExecutableFile(atPath: Bundle.main.bundleURL.appendingPathComponent(engine).path) else { return }
        do {
            // Registry §10.1: nüün's own color, which the suite page paints it with (surface §12.4).
            let result = try InstalledApps.publish(app: "nuun", engine: engine, serve: .lines, profileArgument: false,
                                                   color: SuitePage.ownColor, environment: EngineEnvironment.values)
            Logger(subsystem: "app.nu9ve.media", category: "suite").info("installed record: \(String(describing: result), privacy: .public)")
        } catch {
            Logger(subsystem: "app.nu9ve.media", category: "suite").error("installed record not written: \(String(describing: error), privacy: .public)")
        }
    }
    /// `nuun://show?…` (ShowRequest.swift, docs/mcp.md): the MCP's `show_in_app` and any link take the app to a
    /// place. Anything that is not a valid request is logged and ignored.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let request = ShowRequest(url: url) else {
                Logger(subsystem: "app.nu9ve.media", category: "show").error("ignored url: \(url.absoluteString, privacy: .private)")
                continue
            }
            model.show(request)
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let window, window.isVisible { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
        else { present(model.presentation) }
        return true
    }
    func windowDidBecomeKey(_ notification: Notification) {
        let key = notification.object as? NSWindow
        model.settingsOwnsNotices = key === settingsWindow
        guard key === window, model.route == .home,
              model.presentation == .full else { return }
        Task { await model.checkConversationUpdates() }
    }
    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow { model.settingsOwnsNotices = false }
    }

    // MARK: Main window

    @objc func show() { present(.full) }
    @objc func showImporter() { model.route = .ingest; present(.compact) }
    func makeWindow(_ mode: WindowMode) -> NSWindow {
        let value = ShellWindow(contentRect: NSRect(x: 0, y: 0, width: mode.width, height: mode.height),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        value.title = "nüün"; value.titleVisibility = .hidden; value.delegate = self; value.isReleasedWhenClosed = false
        value.collectionBehavior.insert(.fullScreenPrimary)
        let host = NSHostingView(rootView: WindowRoot(model: model))
        // AppKit owns the three sizes; transient SwiftUI branch measurements must not resize the window.
        host.sizingOptions = []
        value.contentView = host
        // One native toolbar in the titlebar row, in a window and in fullscreen alike.
        let toolbar = NSToolbar(identifier: "nuun.main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        value.toolbar = toolbar
        value.toolbarStyle = .unifiedCompact
        value.titlebarSeparatorStyle = .none
        value.tabbingMode = .disallowed
        mainToolbar = toolbar
        value.center()
        return value
    }

    // MARK: Skins

    var currentSkin: ThemeSkin { NuunAppearance.load().catalogSkin ?? .glass }

    /// nu9ve-theme-v1 §5: Macintosh, Windows 9x and Gótico own their window (square, their own bar);
    /// Cristal and Grano keep the system's, with nüün's bar in the native toolbar row.
    /// Deferred one turn: changing the style mask during SwiftUI layout frees views AppKit still uses.
    func applySkinChrome(force: Bool = false) {
        let skin = currentSkin
        guard force || skin != appliedSkin else { return }
        appliedSkin = skin
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Changing the title bar keeps the content rect, which would shrink or grow the window:
            // the frame the user arranged stays put.
            for value in [self.window, self.settingsWindow, self.aboutWindow].compactMap({ $0 as? ShellWindow }) where !value.styleMask.contains(.fullScreen) {
                let frame = value.frame
                value.usesSquareCorners = skin.usesSquareWindow
                if value === self.window {
                    let wanted = skin.usesSquareWindow ? nil : self.mainToolbar
                    if value.toolbar !== wanted {
                        value.toolbar = wanted
                        if wanted != nil { value.toolbarStyle = .unifiedCompact }
                    }
                }
                if value.frame != frame { value.setFrame(frame, display: true) }
            }
            if let window = self.window as? ShellWindow, window.styleMask.contains(.fullScreen) {
                // In full screen only the flag changes; the shape follows on exit.
                window.usesSquareCorners = skin.usesSquareWindow
                window.toolbar = skin.usesSquareWindow ? nil : self.mainToolbar
            }
        }
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.shellBar] }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.shellBar] }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        let bar = NSHostingView(rootView: WindowTopBar(model: model).modifier(CreatorAppearance()))
        bar.sizingOptions = []
        bar.translatesAutoresizingMaskIntoConstraints = false
        // A flexible item: the toolbar sizes it between these bounds to fill the row.
        NSLayoutConstraint.activate([bar.heightAnchor.constraint(equalToConstant: 30),
                                     bar.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
                                     bar.widthAnchor.constraint(lessThanOrEqualToConstant: 10000)])
        item.view = bar
        item.visibilityPriority = .high
        // macOS 26 wraps custom view items in one large glass platter; the bar places its own glass.
        item.isBordered = false
        return item
    }
    func present(_ mode: WindowMode) {
        if mode == .processing, model.presentation != .processing {
            // Only a window left as a window shrinks; otherwise the large progress stays (flow-runner fase 2c).
            guard let window, window.isVisible else { return }
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
            guard WindowMode.entersProcessing(from: model.presentation, frame: window.frame, visible: visible,
                                              fullScreen: window.styleMask.contains(.fullScreen), zoomed: window.isZoomed) else { return }
        }
        if let window, window.styleMask.contains(.fullScreen), mode != .full {
            pendingMode = mode; window.toggleFullScreen(nil); return
        }
        if window == nil { window = makeWindow(mode); applySkinChrome(force: true) }
        guard let window else { return }
        applyWindowBehavior(mode)
        let sameMode = model.presentation == mode && window.isVisible
        if model.presentation != mode && window.isVisible && !window.styleMask.contains(.fullScreen) { saveFrame() }
        window.minSize = NSSize(width: mode.minWidth, height: mode.minHeight)
        // Into or out of `processing` the content swaps without a SwiftUI transition: the outgoing progress screen
        // keeps the skin's endless travel running and, animated, stayed on screen in Windows 9x and Gótico
        // (--qa-skins, 2026-12-01). The window frame still animates below.
        if mode == .processing || model.presentation == .processing {
            var transaction = Transaction(); transaction.disablesAnimations = true
            withTransaction(transaction) { model.presentation = mode }
            // The root did not always take the new mode while the frame changed with it (--qa-skins, every skin
            // but the first): a fresh root view makes the hosting view rebuild for it.
            (window.contentView as? NSHostingView<WindowRoot>)?.rootView = WindowRoot(model: model)
        } else {
            withAnimation(.easeInOut(duration: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.22)) { model.presentation = mode }
        }
        if !sameMode && !window.styleMask.contains(.fullScreen) {
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
            var frame = savedFrame(mode, in: visible) ?? {
                if mode == .compact { return WindowPlacement.compact(width: mode.width, height: mode.height, in: visible) }
                let width = min(mode.width, visible.width), height = min(mode.height, visible.height)
                return NSRect(x: min(max(visible.minX, window.frame.midX - width / 2), visible.maxX - width),
                              y: min(max(visible.minY, window.frame.maxY - height), visible.maxY - height), width: width, height: height)
            }()
            // `processing` always opens without its details, wherever the person left it.
            if mode == .processing { frame = WindowMode.processingFrame(from: frame, details: false, in: visible) }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !window.isVisible ? 0 : 0.24
                window.animator().setFrame(frame, display: true)
            }
        }
        // Surface §7.1: a window opens, so nüün takes the page back, before the activation's `focus()`.
        model.catchupSurface?.setHidden(false)
        comeForward(); window.makeKeyAndOrderFront(nil)
    }
    /// «Detalles» in `processing`: the window grows down from its top edge, or back, with the same animation.
    func resizeProcessing(details: Bool) {
        guard let window, model.presentation == .processing, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let frame = WindowMode.processingFrame(from: window.frame, details: details, in: visible)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.24
            window.animator().setFrame(frame, display: true)
        }
    }
    /// Compact is a persistent floating importer, while the larger editing surfaces are ordinary windows.
    func applyWindowBehavior(_ mode: WindowMode) {
        guard let window else { return }
        window.level = mode == .compact ? .floating : .normal
        window.hidesOnDeactivate = false
        window.collectionBehavior = mode == .compact
            ? [.moveToActiveSpace, .fullScreenAuxiliary]
            : mode == .processing ? [.fullScreenNone] : [.fullScreenPrimary]
    }
    /// Each mode remembers its own last frame, only while it still fits the screen.
    func savedFrame(_ mode: WindowMode, in visible: NSRect) -> NSRect? {
        guard let text = UserDefaults.standard.string(forKey: "frame." + mode.rawValue) else { return nil }
        let frame = NSRectFromString(text)
        return visible.contains(frame) && frame.width >= 300 ? frame : nil
    }
    /// U1.5: forget where the compact window was and put it back in its default place.
    @objc func resetCompactFrame() {
        UserDefaults.standard.removeObject(forKey: "frame." + WindowMode.compact.rawValue)
        guard let window, model.presentation == .compact, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
        let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        let frame = WindowPlacement.compact(width: WindowMode.compact.width, height: WindowMode.compact.height, in: visible)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.24
            window.animator().setFrame(frame, display: true)
        }
    }
    func saveFrame() {
        guard let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "frame." + model.presentation.rawValue)
    }
    func windowDidEndLiveResize(_ notification: Notification) { if notification.object as? NSWindow === window { saveFrame() } }
    func windowDidMove(_ notification: Notification) { if notification.object as? NSWindow === window { saveFrame() } }
    // Keep the toolbar (tabs) on screen in fullscreen; only the menu bar auto-hides.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
        proposedOptions.subtracting(.autoHideToolbar)
    }
    func windowWillEnterFullScreen(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        if model.presentation != .full { model.presentation = .full }
        applyWindowBehavior(.full)
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        flattenFullScreenToolbar()
        // AppKit can rebuild the overlay after the transition settles.
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); self.flattenFullScreenToolbar() }
    }
    /// In fullscreen the toolbar moves to a system window whose material and glass container sample
    /// the black fullscreen backdrop around the bar. Hide only that window's own material/glass
    /// layers; the window background is already the app canvas.
    func flattenFullScreenToolbar() {
        guard let window, window.styleMask.contains(.fullScreen),
              let barWindow = window.toolbar?.items.first?.view?.window, barWindow !== window,
              let root = barWindow.contentView?.superview else { return }
        func visit(_ view: NSView) {
            for child in view.subviews where !(String(describing: type(of: child)).hasPrefix("NSToolbarItemViewer")) {
                if child is NSVisualEffectView || ["NSTitlebarBackgroundView", "_NSTitlebarDecorationView", "NSGlassContainerView"].contains(String(describing: type(of: child))) { child.isHidden = true }
                else { visit(child) }
            }
        }
        visit(root)
        // An app-colored fill under the item and the window buttons, in case the system view draws its own backdrop.
        guard let toolbarView = window.toolbar?.items.first?.view?.superview?.superview else { return }
        let fillID = NSUserInterfaceItemIdentifier("nuun.fullscreen.fill")
        let fill = toolbarView.subviews.first { $0.identifier == fillID } ?? {
            let view = NSView(frame: toolbarView.bounds)
            view.identifier = fillID; view.autoresizingMask = [.width, .height]; view.wantsLayer = true
            toolbarView.addSubview(view, positioned: .below, relativeTo: nil)
            return view
        }()
        fill.layer?.backgroundColor = barWindow.backgroundColor.cgColor
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        window?.toolbar?.items.first?.view?.superview?.superview?.subviews
            .filter { $0.identifier == NSUserInterfaceItemIdentifier("nuun.fullscreen.fill") }.forEach { $0.removeFromSuperview() }
        if let mode = pendingMode { pendingMode = nil; present(mode) }
    }
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window {
            saveFrame(); window?.level = .normal; NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: Settings window

    @objc func settings() { openSettings("") }
    func openSettings(_ section: String) {
        AppSounds.nuun.play(SoundCue(.windowOpen))
        if !section.isEmpty { UserDefaults.standard.set(section, forKey: "settingsSection") }
        if settingsWindow == nil {
            let value = ShellWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            value.title = String(localized: "Ajustes de nüün"); value.isReleasedWhenClosed = false
            value.delegate = self
            value.minSize = NSSize(width: 620, height: 440)
            let title = String(localized: "Ajustes de nüün")
            let host = NSHostingView(rootView: SkinnedWindow(title: title, barRow: { $0.captionHeight == 0 }, bar: {
                BrandMark().frame(width: 14, height: 14).allowsHitTesting(false)
                Text(verbatim: title).font(.callout.weight(.semibold)).allowsHitTesting(false); Spacer()
            }) {
                SettingsView(model: model)
            }.windowMark { BrandMark() }.modifier(CreatorAppearance()))
            host.sizingOptions = []
            value.contentView = host
            value.setFrameAutosaveName("nuun.settings")
            if !value.setFrameUsingName("nuun.settings") { value.center() }
            value.tabbingMode = .disallowed
            settingsWindow = value
            applySkinChrome(force: true)
        }
        // Surface §7.1: a window opens, so nüün takes the page back, before the activation's `focus()`.
        model.catchupSurface?.setHidden(false)
        comeForward()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: About window

    /// macos-app-v1 §5: the app's own About, in its theme and skin, fixed size, never restored.
    @objc func showAbout() {
        AppSounds.nuun.play(SoundCue(.windowOpen))
        if aboutWindow == nil {
            let value = ShellWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 400), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            let title = String(localized: "Acerca de nüün")
            value.title = title; value.isReleasedWhenClosed = false; value.isRestorable = false
            value.titleVisibility = .hidden; value.tabbingMode = .disallowed
            value.isUserResizable = false
            let host = NSHostingView(rootView: SkinnedWindow(title: title, barRow: { $0.captionHeight == 0 }, resizable: false, bar: { Spacer() }) {
                NuunAboutView()
            }.windowMark { BrandMark() }.modifier(CreatorAppearance()))
            host.sizingOptions = [.preferredContentSize]
            value.contentView = host
            value.center()
            aboutWindow = value
            applySkinChrome(force: true)
        }
        // Surface §7.1: a window opens, so nüün takes the page back, before the activation's `focus()`.
        model.catchupSurface?.setHidden(false)
        comeForward()
        aboutWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: Menus and shortcuts

    /// The action of each catalog command (`NuunCommands`), and whether nüün is its target (nil: the responder chain).
    static let commandActions: [String: (action: Selector, own: Bool)] = [
        "app.about": (#selector(showAbout), true),
        "app.settings": (#selector(settings), true),
        "app.toggle_sounds": (#selector(toggleSounds), true),
        "app.hide": (#selector(NSApplication.hide(_:)), false),
        "app.quit": (#selector(quit), true),
        "file.new_ingest": (#selector(newIngest), true),
        "file.choose_source": (#selector(chooseSource), true),
        "file.quick_importer": (#selector(showImporter), true),
        "file.eject_sd": (#selector(eject), true),
        "file.close_window": (#selector(NSWindow.performClose(_:)), false),
        "edit.undo": (Selector(("undo:")), false),
        "edit.redo": (Selector(("redo:")), false),
        "edit.cut": (#selector(NSText.cut(_:)), false),
        "edit.copy": (#selector(NSText.copy(_:)), false),
        "edit.paste": (#selector(NSText.paste(_:)), false),
        "edit.select_all": (#selector(NSText.selectAll(_:)), false),
        "view.home": (#selector(goRoute(_:)), true),
        "view.ingest": (#selector(goRoute(_:)), true),
        "view.files": (#selector(goRoute(_:)), true),
        "view.activity": (#selector(goRoute(_:)), true),
        "view.disks": (#selector(goRoute(_:)), true),
        "view.flows": (#selector(goRoute(_:)), true),
        "view.toggle_compact": (#selector(toggleMode), true),
        "view.fullscreen": (#selector(NSWindow.toggleFullScreen(_:)), false),
        "ingest.previous_step": (#selector(previousStep), true),
        "ingest.next_step": (#selector(nextStep), true),
        "ingest.review_plan": (#selector(reviewPlan), true),
        "ingest.apply_plan": (#selector(applyPlan), true),
        "ingest.cancel": (#selector(cancel), true),
        "window.minimize": (#selector(NSWindow.performMiniaturize(_:)), false),
        "window.reset_compact_frame": (#selector(resetCompactFrame), true),
    ]

    /// nu9ve-commands-v1: the bar is `NuunCommands.menuLayout`, each item's title and keys from its catalog entry and
    /// its id as `representedObject`. An id without an action here is left out of the bar.
    func installMenus() {
        let bar = NSMenu()
        let catalog = NuunCommands.catalog
        var windowMenu: NSMenu?
        for layout in NuunCommands.menuLayout.menus {
            let parent = NSMenuItem(); bar.addItem(parent)
            let menu = NSMenu(title: layout.title); parent.submenu = menu
            for entry in layout.items {
                switch entry {
                case .separator: menu.addItem(.separator())
                case .command(let id):
                    guard let command = catalog.command(id), let action = Self.commandActions[id] else { continue }
                    let shortcut = command.shortcut
                    let item = menu.addItem(withTitle: command.title, action: action.action,
                                            keyEquivalent: shortcut?.menuKeyEquivalent ?? "")
                    item.keyEquivalentModifierMask = shortcut?.modifierFlags ?? []
                    item.representedObject = id
                    if action.own { item.target = self }
                default: continue
                }
            }
            if layout.title == NuunCommands.windowGroup { windowMenu = menu }
        }
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = bar
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let state = NuunCommands.State(busy: model.busy, planBlocked: !model.planBlockers.isEmpty, hasPlan: model.plan != nil,
                                       hasSelectedCard: model.selectedCard != nil, onIngest: model.route == .ingest,
                                       ingestLocked: model.ingestLocked)
        // nu9ve-sound-v1 §7: Silenciar says its state in the title, in the bar and in the status item's menu.
        if menuItem.action == #selector(toggleSounds) {
            menuItem.title = AppSounds.nuun.muted ? String(localized: "Activar sonidos") : String(localized: "Silenciar sonidos")
        }
        if let id = menuItem.representedObject as? String { return NuunCommands.enabled(id, in: state) }
        // The status item's menu has no ids: its «Cancelar operación» is the catalog's.
        if menuItem.action == #selector(cancel) { return NuunCommands.enabled("ingest.cancel", in: state) }
        return true
    }
    /// nu9ve-sound-v1 §7: durable, in the Appearance record.
    @objc func toggleSounds() { AppSounds.nuun.toggleMuted() }
    @objc func goRoute(_ sender: NSMenuItem) {
        switch sender.representedObject as? String {
        case "view.home": model.route = .home
        case "view.ingest": model.route = .ingest
        case "view.files": model.open(.files)
        case "view.activity": model.open(.activity)
        case "view.disks": model.open(.disks)
        default: model.route = .flows
        }
        if model.presentation != .full { present(.full) } else { show() }
    }
    @objc func toggleMode() { present(model.presentation == .full ? .compact : .full) }
    @objc func newIngest() { model.newIngest(); model.route = .ingest; show() }
    @objc func chooseSource() { model.chooseSource() }
    @objc func eject() { model.ejectSource() }
    @objc func previousStep() { model.previousStep() }
    @objc func nextStep() { model.nextStep() }
    @objc func reviewPlan() { model.route = .ingest; model.reviewPlan() }
    @objc func applyPlan() { model.route = .ingest; model.ingestStep = .review; model.apply() }
    @objc func cancel() { model.cancel() }
    @objc func quit() { NSApp.terminate(nil) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        saveFrame()
        model.cancelStorage()
        // Lights and effects off, then `bye` to the agent (or the buttons off in direct mode, surface §1).
        let surface = model.catchupSurface
        model.catchupSurface = nil
        if model.busy { model.cancel() }
        Task {
            if let surface { await withCheckedContinuation { done in surface.leave { done.resume() } } }
            while model.busy { try? await Task.sleep(for: .milliseconds(200)) }
            model.reader?.stop()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main enum MediaApplication {
    @MainActor static func main() {
        let app = NSApplication.shared, delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
