#if os(macOS)
import AppKit
import Nu9veCommands
import Nu9veTheme
import SwiftUI

/// Window snapshots for QA: a window or a view to PNG, its geometry for on-screen captures, the menu bar as text,
/// and a driver that captures each variant (skin × mode, supplied by the app) in turn.
///
/// The limit: `cacheDisplay` draws the view hierarchy, not the screen. Liquid Glass, vibrancy
/// (`NSVisualEffectView`) and Metal layers do not draw offscreen; they come out empty or flat. For those, a check
/// captures the window on screen with `screencapture -l <windowNumber> -o file.png`, which `reportLine` prints.
public enum ShellSnapshot {
    public enum Failure: Error, Equatable {
        /// The window has no content view.
        case noView
        /// AppKit gave no bitmap for the view (an empty size).
        case noBitmap
        /// The bitmap could not be encoded as PNG.
        case encoding
    }

    // MARK: Capture

    /// The window's frame view (its content plus the bar it draws) as a bitmap, at the backing scale.
    /// `compositeOnBackground` draws it over `window.backgroundColor` first: vibrant views cache with alpha.
    @MainActor
    public static func bitmap(of window: NSWindow, compositeOnBackground: Bool = false) throws -> NSBitmapImageRep {
        guard let view = window.contentView?.superview ?? window.contentView else { throw Failure.noView }
        guard let cached = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.noBitmap }
        view.cacheDisplay(in: view.bounds, to: cached)
        guard compositeOnBackground else { return cached }
        return try composite(cached, over: window.backgroundColor, appearance: window.effectiveAppearance)
    }

    /// `bitmap(of:compositeOnBackground:)` written as PNG to `url`.
    @MainActor
    public static func capture(_ window: NSWindow, to url: URL, compositeOnBackground: Bool = false) throws {
        try write(bitmap(of: window, compositeOnBackground: compositeOnBackground), to: url)
    }

    /// A SwiftUI view at `size` points, in a borderless offscreen window with `appearance` (nil: the app's).
    @MainActor
    public static func render(
        _ view: some View,
        size: CGSize,
        appearance: NSAppearance? = nil,
        to url: URL,
        layoutPasses: Int = 3
    ) throws {
        try render(NSHostingView(rootView: view), size: size, appearance: appearance, to: url, layoutPasses: layoutPasses)
    }

    /// An AppKit view at `size` points, in a borderless offscreen window with `appearance` (nil: the app's).
    /// Runs `layoutPasses` turns of layout and display, with a short turn of the main run loop between them, so
    /// SwiftUI content settles before the capture.
    @MainActor
    public static func render(
        _ view: NSView,
        size: CGSize,
        appearance: NSAppearance? = nil,
        to url: URL,
        layoutPasses: Int = 3
    ) throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        view.frame = NSRect(origin: .zero, size: size)
        window.contentView = view
        for _ in 0..<max(1, layoutPasses) {
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            view.display()
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        try capture(window, to: url)
        window.contentView = nil
    }

    // MARK: Report

    /// One line with the window's number, frame and scale, e.g.
    /// `main #4182 x=120 y=80 w=1000 h=700 scale=2 visible=true key=false`.
    /// The number is what `screencapture -l <n>` takes for the effects that do not draw offscreen.
    @MainActor
    public static func reportLine(_ name: String, _ window: NSWindow) -> String {
        let frame = window.frame
        func number(_ value: CGFloat) -> String {
            value == value.rounded() ? String(Int(value)) : String(format: "%.1f", Double(value))
        }
        return "\(name) #\(window.windowNumber) x=\(number(frame.minX)) y=\(number(frame.minY))"
            + " w=\(number(frame.width)) h=\(number(frame.height)) scale=\(number(window.backingScaleFactor))"
            + " visible=\(window.isVisible) key=\(window.isKeyWindow)"
    }

    // MARK: Menu

    /// The menu (usually `NSApp.mainMenu`) as text: one item per line, indented two spaces per level, its key
    /// equivalent after the title with the system's glyphs (`⌃⌥⇧⌘`), `---` for separators. Hidden items are left out.
    /// ```
    /// Edición
    ///   Deshacer  ⌘Z
    ///   Rehacer  ⇧⌘Z
    ///   ---
    /// ```
    @MainActor
    public static func menuText(_ menu: NSMenu) -> String {
        var lines: [String] = []
        appendMenu(menu, depth: 0, to: &lines)
        return lines.joined(separator: "\n")
    }

    /// The key equivalent of an item as the menu shows it, e.g. `⇧⌘Z`; empty when it has none. Written as
    /// `KeyShortcut` writes the catalog's keys (Nu9veCommands), so the menu and the catalog read alike.
    /// An uppercase letter implies Shift, as AppKit reads it.
    public static func shortcut(key: String, modifiers: NSEvent.ModifierFlags) -> String {
        KeyShortcut.menuText(keyEquivalent: key, modifiers: KeyModifiers(modifiers))
    }

    @MainActor
    private static func appendMenu(_ menu: NSMenu, depth: Int, to lines: inout [String]) {
        let indent = String(repeating: "  ", count: depth)
        for item in menu.items where !item.isHidden {
            if item.isSeparatorItem {
                lines.append(indent + "---")
                continue
            }
            let keys = shortcut(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask)
            lines.append(indent + item.title + (keys.isEmpty ? "" : "  " + keys))
            if let submenu = item.submenu { appendMenu(submenu, depth: depth + 1, to: &lines) }
        }
    }

    // MARK: Variants

    /// A window to capture in each variant. `window` is asked after the variant settles; nil skips it.
    public struct Shot {
        public let name: String
        public let window: @MainActor () -> NSWindow?

        public init(_ name: String, window: @escaping @MainActor () -> NSWindow?) {
            self.name = name
            self.window = window
        }
    }

    /// What a run wrote, and the shots without a window (`<variant>-<shot>`).
    public struct RunReport: Equatable, Sendable {
        public var written: [URL] = []
        public var missing: [String] = []
    }

    /// For each variant: `apply`, wait `settle`, then capture each shot as `<dir>/<name(variant)>-<shot>.png`.
    /// Creates `dir` if needed.
    ///
    /// The shell persists nothing; `apply` must not either. It changes the app's state in memory (skin, mode)
    /// without writing the person's preferences, so a QA run leaves their settings as they were.
    @MainActor
    @discardableResult
    public static func runVariants<V>(
        _ variants: [V],
        name: (V) -> String,
        apply: @MainActor (V) async -> Void,
        settle: Duration = .milliseconds(400),
        shots: [Shot],
        to dir: URL,
        compositeOnBackground: Bool = false
    ) async throws -> RunReport {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var report = RunReport()
        for variant in variants {
            await apply(variant)
            try await Task.sleep(for: settle)
            let prefix = name(variant)
            for shot in shots {
                let file = "\(prefix)-\(shot.name)"
                guard let window = shot.window() else {
                    report.missing.append(file)
                    continue
                }
                let url = dir.appendingPathComponent(file + ".png")
                try capture(window, to: url, compositeOnBackground: compositeOnBackground)
                report.written.append(url)
            }
        }
        return report
    }

    /// A skin in light or dark mode: the usual variant of a run. Its name is `<skin>-light` or `<skin>-dark`.
    public struct SkinVariant: Hashable, Sendable {
        public let skin: ThemeSkin
        public let dark: Bool

        public init(skin: ThemeSkin, dark: Bool) {
            self.skin = skin
            self.dark = dark
        }

        public var name: String { "\(skin.rawValue)-\(dark ? "dark" : "light")" }
        /// The window appearance of its mode.
        @MainActor
        public var appearance: NSAppearance? { NSAppearance(named: dark ? .darkAqua : .aqua) }
    }

    /// Each skin in light and then dark. A skin that fixes its mode (`forcedDark`) still yields both: what the
    /// app does with the mode it ignores is part of what the run checks.
    public static func skinVariants(_ skins: [ThemeSkin] = ThemeSkin.allCases) -> [SkinVariant] {
        skins.flatMap { [SkinVariant(skin: $0, dark: false), SkinVariant(skin: $0, dark: true)] }
    }

    // MARK: Private

    private static func write(_ bitmap: NSBitmapImageRep, to url: URL) throws {
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failure.encoding }
        try data.write(to: url, options: .atomic)
    }

    @MainActor
    private static func composite(
        _ cached: NSBitmapImageRep,
        over background: NSColor,
        appearance: NSAppearance
    ) throws -> NSBitmapImageRep {
        guard let output = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: cached.pixelsWide, pixelsHigh: cached.pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw Failure.noBitmap }
        output.size = cached.size
        let rect = NSRect(origin: .zero, size: cached.size)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        appearance.performAsCurrentDrawingAppearance {
            background.setFill()
            rect.fill()
        }
        cached.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        return output
    }
}
#endif
