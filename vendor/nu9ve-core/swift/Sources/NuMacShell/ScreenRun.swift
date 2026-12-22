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
        public let allowsBlank: Bool
        public let show: @MainActor () async throws -> NSWindow?
        public let play: (@MainActor () async throws -> Void)?

        /// - Parameters:
        ///   - id: the screen's id in the catalog.
        ///   - settle: the wait between showing it and the capture.
        ///   - allowsBlank: true for a screen that really is a single color under its bar; otherwise that is a failure.
        ///   - show: takes the app there and returns the window to capture; nil or an error is a failed screen. A bad
        ///     capture calls it once more. A new window each time is best: a reused one keeps what the last screen left.
        ///   - play: what the clip shows, once recording; nil records the screen as it is.
        public init(
            _ id: String,
            settle: Duration = .milliseconds(400),
            allowsBlank: Bool = false,
            show: @escaping @MainActor () async throws -> NSWindow?,
            play: (@MainActor () async throws -> Void)? = nil
        ) {
            self.id = id
            self.settle = settle
            self.allowsBlank = allowsBlank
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
        NSApplication.keepActivationPolicy()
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
                keepMode(of: look, always: true)
                await apply(look)
                current = look
            }
            keepMode(of: look)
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
        let file = name + ".png"
        let taken: Taken
        do {
            taken = try await photograph(shot, stop)
        } catch {
            // Once more, from the start and with more time: a window caught while it was still changing.
            print("QA \(name): again, \((error as? ScreenFailure)?.reason ?? String(describing: error))")
            taken = try await photograph(shot, stop, again: true)
        }
        let window = taken.window
        guard let data = taken.bitmap.representation(using: .png, properties: [:]) else { throw ShellSnapshot.Failure.encoding }
        try data.write(to: folder.appendingPathComponent(file), options: .atomic)
        done.method = taken.method
        done.methodError = taken.methodError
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

    private struct Taken {
        let window: NSWindow
        let bitmap: NSBitmapImageRep
        let method: String
        /// Why it is not the real window.
        let methodError: String?
    }

    /// Shows the screen and captures it, or says what is wrong with the picture. The view hierarchy stands in for the
    /// real window only the second time: the system sometimes fails to give a window once.
    private static func photograph(_ shot: ScreenPlan.Shot, _ stop: Stop, again: Bool = false) async throws -> Taken {
        guard let window = try await stop.show() else { throw ScreenFailure("the screen gave no window") }
        place(window, width: shot.width, height: shot.height)
        let placed = window.frame.size
        try await Task.sleep(for: stop.settle + (again ? .milliseconds(600) : .zero))
        let bitmap: NSBitmapImageRep
        var method = "window", methodError: String?
        do {
            bitmap = try await ShellSnapshot.liveBitmap(of: window)
        } catch {
            // The view hierarchy alone would show glass, vibrancy and Metal empty: not a capture of such a screen.
            if shot.realWindow || !again { throw ScreenFailure("the real window was not captured: \(error)") }
            bitmap = try ShellSnapshot.bitmap(of: window, compositeOnBackground: true)
            method = "view"
            methodError = String(describing: error)
        }
        // Without a size in the plan, a window may still be fitting its content.
        var expected = window.frame.size
        if let width = shot.width, let height = shot.height {
            // The plan's too: a window that never took it would only be compared with itself.
            expected = NSSize(width: max(placed.width, width), height: max(placed.height, height))
        }
        if let problem = ScreenCheck.size(pixels: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh),
                                          points: expected, scale: window.backingScaleFactor) {
            throw ScreenFailure(problem)
        }
        if !stop.allowsBlank, let image = bitmap.cgImage {
            let bar = window.frame.height - window.contentLayoutRect.height
            if ScreenCheck.isBlank(image, scale: window.backingScaleFactor, bar: bar) {
                throw ScreenFailure("the capture is a single color")
            }
        }
        return Taken(window: window, bitmap: bitmap, method: method, methodError: methodError)
    }

    /// The app in the plan's mode, whatever the Mac is in: a new window and some AppKit controls take their color from it.
    /// An app that follows the system by setting nil gets the plan's back; one that sets its own keeps it.
    private static func keepMode(of look: Look, always: Bool = false) {
        let app = NSApplication.shared
        if always || app.appearance == nil { app.appearance = NSAppearance(named: look.dark ? .darkAqua : .aqua) }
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

/// What makes a picture not a capture of its screen.
enum ScreenCheck {
    /// A sheet or a popover may make the picture larger than its window; smaller, the window shrank under it.
    static func size(pixels: NSSize, points: NSSize, scale: CGFloat) -> String? {
        let width = points.width * scale, height = points.height * scale
        guard pixels.width < width - 2 || pixels.height < height - 2 else { return nil }
        return "the capture is \(Int(pixels.width))×\(Int(pixels.height)) px and the window should give \(Int(width))×\(Int(height))"
    }

    /// Whether what is under the bar is one color but for one pixel in 2,000. An empty screen of a flat theme with its
    /// line of text is far from it: the emptiest real ones have about 50 in 2,000.
    static func isBlank(_ image: CGImage, scale: CGFloat, bar: CGFloat) -> Bool {
        // A bar the app draws itself is content for AppKit. The margin leaves the border and the round corners out.
        let top = max(bar, 52) * scale, margin = 14 * scale
        let area = CGRect(x: margin, y: top, width: CGFloat(image.width) - 2 * margin,
                          height: CGFloat(image.height) - top - margin)
        guard area.width >= 40, area.height >= 40, let content = image.cropping(to: area) else { return false }
        let shrink = min(1, 900 / area.width)
        let width = Int(area.width * shrink), height = Int(area.height * shrink)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        // Sampled, not averaged: thin text keeps its share.
        context.interpolationQuality = .none
        context.draw(content, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        var counts = [Int](repeating: 0, count: 1 << 15)
        counts.withUnsafeMutableBufferPointer { counts in
            for at in stride(from: 0, to: width * height * 4, by: 4) {
                counts[Int(pixels[at] >> 3) << 10 | Int(pixels[at + 1] >> 3) << 5 | Int(pixels[at + 2] >> 3)] += 1
            }
        }
        return Double(counts.max() ?? 0) > 0.9995 * Double(width * height)
    }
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
        var methodError: String?
        var scale: Double?
        var clip: String?
        var clipError: String?
        var error: String?

        enum CodingKeys: String, CodingKey {
            case screen, theme, mode, file, method, scale, clip, error
            case clipError = "clip_error"
            case methodError = "method_error"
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

extension NSApplication {
    /// For the rest of the process, asking for another policy does nothing: an app that sets its own when it opens would
    /// bring its Dock icon and its activation back. Only for a run.
    fileprivate static func keepActivationPolicy() {
        guard let first = class_getInstanceMethod(NSApplication.self, #selector(setActivationPolicy(_:))),
              let second = class_getInstanceMethod(NSApplication.self, #selector(nu9ve_setActivationPolicy(_:))) else { return }
        method_exchangeImplementations(first, second)
    }

    @objc private func nu9ve_setActivationPolicy(_ policy: NSApplication.ActivationPolicy) -> Bool { true }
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
