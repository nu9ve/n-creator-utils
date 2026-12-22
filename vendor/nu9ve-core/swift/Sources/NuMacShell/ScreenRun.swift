#if os(macOS)
import AppKit
import ObjectiveC

/// The app's side of a catalog capture (nu9ve-screens-v1 §3). The app says how to reach each screen of its catalog and
/// how to show a theme in memory; this walks the plan, sizes, waits, captures, records and quits.
///
/// ```swift
/// // First thing in main or applicationWillFinishLaunching, before any window:
/// ScreenRun.prepare()
/// // In applicationDidFinishLaunching, with the QA data loaded:
/// if ScreenRun.isRequested {
///     ScreenRun.start(stops, apply: { look in theme.preview(skin: look.theme, dark: look.dark) })
/// }
/// ```
///
/// Nothing reaches the person: the app is never activated, has no Dock icon during the run and its windows stay
/// behind every other one.
@MainActor
public enum ScreenRun {
    /// The argument that asks for a run, followed by the folder with `plan.json`. The same on Windows.
    public nonisolated static let argument = "--qa-screens"

    /// A theme of the catalog in one mode.
    public struct Look: Hashable, Sendable {
        /// The theme id as the catalog writes it.
        public let theme: String
        public let dark: Bool

        public init(theme: String, dark: Bool) {
            self.theme = theme
            self.dark = dark
        }

        public var name: String { "\(theme)-\(dark ? "dark" : "light")" }
    }

    /// How to reach one screen.
    public struct Stop {
        public let id: String
        public let settle: Duration
        public let show: @MainActor () async throws -> NSWindow?
        public let play: (@MainActor () async throws -> Void)?

        /// - Parameters:
        ///   - id: the screen's id in the catalog.
        ///   - settle: the wait between showing it and the capture.
        ///   - show: takes the app there and returns the window to capture; nil or an error is a failed screen.
        ///   - play: what the clip shows, once recording; nil records the screen as it is.
        public init(
            _ id: String,
            settle: Duration = .milliseconds(400),
            show: @escaping @MainActor () async throws -> NSWindow?,
            play: (@MainActor () async throws -> Void)? = nil
        ) {
            self.id = id
            self.settle = settle
            self.show = show
            self.play = play
        }
    }

    /// The folder of the run, or nil when nobody asked for one.
    public nonisolated static func folder(in arguments: [String] = CommandLine.arguments) -> URL? {
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    public nonisolated static var isRequested: Bool { folder() != nil }

    /// Keeps the app out of the person's way. Call it before the first window; does nothing without a run.
    public static func prepare() {
        guard isRequested, !prepared else { return }
        prepared = true
        // `.prohibited` also turns the app's own calls to activate() into nothing.
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSWindow.keepAllBehind()
    }

    /// Walks the plan and quits. Returns at once; false when there is no run to do.
    @discardableResult
    public static func start(_ stops: [Stop], apply: @escaping @MainActor (Look) async -> Void) -> Bool {
        guard let folder = folder() else { return false }
        prepare()
        Task { @MainActor in
            let complete = await run(stops, apply: apply, in: folder)
            fflush(stdout)
            // Not NSApp.terminate: a document with changes would ask the person whether to save it.
            exit(complete ? 0 : 1)
        }
        return true
    }

    /// Walks the plan in `folder` and writes `result.json` after each shot, so a crash keeps what was done. True when
    /// every shot of the plan came out.
    static func run(_ stops: [Stop], apply: @MainActor (Look) async -> Void, in folder: URL) async -> Bool {
        var result = ScreenResult(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
                                  registered: stops.map(\.id))
        let plan: ScreenPlan
        do {
            plan = try JSONDecoder().decode(ScreenPlan.self, from: Data(contentsOf: folder.appendingPathComponent("plan.json")))
            guard plan.contract == ScreenPlan.contract else { throw ScreenFailure("plan.json is \(plan.contract)") }
        } catch {
            result.error = "plan.json: \(error)"
            try? result.write(in: folder)
            return false
        }
        let byID = Dictionary(stops.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var current: Look?
        for shot in plan.shots {
            let look = Look(theme: shot.theme, dark: shot.mode == "dark")
            if look != current {
                await apply(look)
                current = look
            }
            var done = ScreenResult.Shot(screen: shot.screen, theme: shot.theme, mode: shot.mode)
            do {
                guard let stop = byID[shot.screen] else { throw ScreenFailure("the app does not register this screen") }
                try await take(shot, stop, named: "\(shot.screen)--\(look.name)", in: folder, into: &done)
            } catch {
                done.error = (error as? ScreenFailure)?.reason ?? String(describing: error)
            }
            result.shots.append(done)
            do { try result.write(in: folder) } catch {
                print("QA screens: result.json: \(error)")
                return false
            }
        }
        return result.shots.allSatisfy { $0.error == nil && $0.clipError == nil }
    }

    private static func take(
        _ shot: ScreenPlan.Shot, _ stop: Stop, named name: String, in folder: URL, into done: inout ScreenResult.Shot
    ) async throws {
        guard let window = try await stop.show() else { throw ScreenFailure("the screen gave no window") }
        place(window, width: shot.width, height: shot.height)
        try await Task.sleep(for: stop.settle)
        let file = name + ".png"
        let url = folder.appendingPathComponent(file)
        do {
            let bitmap = try await ShellSnapshot.liveBitmap(of: window)
            guard let data = bitmap.representation(using: .png, properties: [:]) else { throw ShellSnapshot.Failure.encoding }
            try data.write(to: url, options: .atomic)
            done.method = "window"
        } catch {
            // The view hierarchy alone would show glass, vibrancy and Metal empty: not a capture of such a screen.
            if shot.realWindow { throw ScreenFailure("the real window was not captured: \(error)") }
            try ShellSnapshot.capture(window, to: url, compositeOnBackground: true)
            done.method = "view"
        }
        done.file = file
        done.scale = Double(window.backingScaleFactor)
        print(ShellSnapshot.reportLine("QA \(name)", window))
        guard let seconds = shot.clip else { return }
        let clip = name + ".mp4"
        do {
            try await ShellSnapshot.recordLive(window, seconds: seconds, to: folder.appendingPathComponent(clip), play: stop.play)
            done.clip = clip
        } catch {
            done.clipError = String(describing: error)
        }
    }

    /// On the display with the most pixels per point, at the plan's size, ordered in behind everything.
    private static func place(_ window: NSWindow, width: Double?, height: Double?) {
        if let width, let height { window.setContentSize(NSSize(width: width, height: height)) }
        if let screen = NSScreen.screens.max(by: { $0.backingScaleFactor < $1.backingScaleFactor }),
           window.screen?.backingScaleFactor != screen.backingScaleFactor {
            window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.minX, y: screen.visibleFrame.maxY))
        }
        if !window.isVisible { window.orderBack(nil) }
    }

    private static var prepared = false
}

struct ScreenFailure: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

/// `plan.json`: what the command asks for (nu9ve-screens-v1 §3).
struct ScreenPlan: Codable {
    static let contract = "nu9ve-screens-plan/1"
    struct Shot: Codable {
        var screen: String
        var theme: String
        var mode: String
        var width: Double?
        var height: Double?
        var realWindow = false
        var clip: Double?

        enum CodingKeys: String, CodingKey {
            case screen, theme, mode, width, height, clip
            case realWindow = "real_window"
        }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            screen = try values.decode(String.self, forKey: .screen)
            theme = try values.decode(String.self, forKey: .theme)
            mode = try values.decode(String.self, forKey: .mode)
            width = try values.decodeIfPresent(Double.self, forKey: .width)
            height = try values.decodeIfPresent(Double.self, forKey: .height)
            realWindow = try values.decodeIfPresent(Bool.self, forKey: .realWindow) ?? false
            clip = try values.decodeIfPresent(Double.self, forKey: .clip)
        }
    }
    var contract: String
    var shots: [Shot]
}

/// `result.json`: what the app did, one entry per shot reached.
struct ScreenResult: Codable {
    struct Shot: Codable {
        var screen: String
        var theme: String
        var mode: String
        var file: String?
        var method: String?
        var scale: Double?
        var clip: String?
        var clipError: String?
        var error: String?

        enum CodingKeys: String, CodingKey {
            case screen, theme, mode, file, method, scale, clip, error
            case clipError = "clip_error"
        }
    }
    var contract = "nu9ve-screens-result/1"
    var version: String
    var registered: [String]
    var shots: [Shot] = []
    var error: String?

    init(version: String, registered: [String]) {
        self.version = version
        self.registered = registered
    }

    func write(in folder: URL) throws {
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent("result.json"), options: .atomic)
    }
}

extension NSWindow {
    /// Above the desktop's icons and below every normal window, of any app.
    static let behindLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    /// For the rest of the process, every window goes to `behindLevel` before it is ordered in, and stays there. A
    /// window of an app that is not active still opens above the other apps' windows, so lowering it afterwards
    /// would flicker. Only for a run.
    fileprivate static func keepAllBehind() {
        exchange(#selector(setter: NSWindow.level), #selector(nu9ve_setLevel(_:)))
        exchange(#selector(makeKeyAndOrderFront(_:)), #selector(nu9ve_makeKeyAndOrderFront(_:)))
        exchange(#selector(orderFront(_:)), #selector(nu9ve_orderFront(_:)))
        exchange(#selector(orderFrontRegardless), #selector(nu9ve_orderFrontRegardless))
        exchange(#selector(order(_:relativeTo:)), #selector(nu9ve_order(_:relativeTo:)))
        for window in NSApplication.shared.windows { window.level = behindLevel }
    }

    private static func exchange(_ original: Selector, _ replacement: Selector) {
        guard let first = class_getInstanceMethod(NSWindow.self, original),
              let second = class_getInstanceMethod(NSWindow.self, replacement) else { return }
        method_exchangeImplementations(first, second)
    }

    // Exchanged: the call to its own name inside each runs AppKit's.
    @objc private func nu9ve_setLevel(_ level: NSWindow.Level) {
        nu9ve_setLevel(NSWindow.behindLevel)
    }

    @objc private func nu9ve_makeKeyAndOrderFront(_ sender: Any?) {
        level = NSWindow.behindLevel
        nu9ve_makeKeyAndOrderFront(sender)
    }

    @objc private func nu9ve_orderFront(_ sender: Any?) {
        level = NSWindow.behindLevel
        nu9ve_orderFront(sender)
    }

    @objc private func nu9ve_orderFrontRegardless() {
        level = NSWindow.behindLevel
        nu9ve_orderFrontRegardless()
    }

    @objc private func nu9ve_order(_ place: NSWindow.OrderingMode, relativeTo other: Int) {
        level = NSWindow.behindLevel
        nu9ve_order(place, relativeTo: other)
    }
}
#endif
