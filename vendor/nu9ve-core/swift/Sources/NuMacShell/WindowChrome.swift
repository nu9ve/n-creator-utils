#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// Window state the content reacts to. In fullscreen a toolbar moves to a system
/// window that ignores the theme, so the content draws the bar itself while this
/// is true.
///
/// `WindowChromeBridge` gives it its window. An app that creates its own `NSWindow` (a `ShellWindowHost`, its own
/// bar) assigns it here; `isFullScreen` then follows that window too.
@MainActor
public final class WindowShellState: ObservableObject {
    @Published public internal(set) var isFullScreen = false
    /// The window its controls act on.
    public weak var window: NSWindow? {
        didSet {
            if window !== oldValue { follow(window) }
        }
    }
    private var fullScreenWatch: Set<AnyCancellable> = []

    public init() {}

    /// The same as assigning `window` after `init()`.
    public convenience init(window: NSWindow?) {
        self.init()
        self.window = window
        // Observers do not run while an initializer of the class itself assigns.
        follow(window)
    }

    private func follow(_ window: NSWindow?) {
        fullScreenWatch = []
        guard let window else { return }
        // A window arrives while SwiftUI lays out the bridge: publishing the value it already had
        // would warn «Publishing changes from within view updates».
        let full = window.styleMask.contains(.fullScreen)
        if isFullScreen != full { isFullScreen = full }
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.willEnterFullScreenNotification, object: window)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.isFullScreen = true } }
            .store(in: &fullScreenWatch)
        center.publisher(for: NSWindow.willExitFullScreenNotification, object: window)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.isFullScreen = false } }
            .store(in: &fullScreenWatch)
    }

    // For apps that draw their own window controls.
    public func close() { window?.performClose(nil) }
    public func minimize() { window?.miniaturize(nil) }
    public func zoom() { window?.zoom(nil) }
    public func toggleFullScreen() { window?.toggleFullScreen(nil) }
}

/// Installs one flexible bar beside the window controls, following section 1 of
/// the nu9ve macOS app contract, and applies the theme to the window itself.
///
/// The bar lives in its own hosting view and does not inherit the SwiftUI
/// environment: theme, stores and actions must arrive through its initializer.
///
/// Changing `usesSystemTitleBar` or `usesSquareCorners`, like entering fullscreen, makes
/// AppKit rebuild the window's frame view and SwiftUI moves the content into it: the root
/// view appears again and its `.task` and `.onAppear` run again, cancelling the running
/// ones. Work that must happen once per launch starts outside the view, guarded by a flag.
public struct WindowChromeBridge<Bar: View>: NSViewRepresentable {
    private let bar: Bar
    private let barHeight: CGFloat
    private let minimumBarWidth: CGFloat
    private let title: String
    private let background: Color
    private let isDark: Bool?
    private let usesSystemTitleBar: Bool
    private let usesSquareCorners: Bool
    private let showsToolbar: Bool
    private let keepsWindowToolbar: Bool
    private let document: URL?
    private let isEdited: Bool
    private let closingQuitsApp: Bool
    private let shell: WindowShellState

    /// With `usesSystemTitleBar` false the toolbar and the system window buttons are
    /// hidden: the content draws its own bar, using `WindowShellState` for its window
    /// controls. Square corners need a `ShellWindow`. Windows without global actions
    /// pass `showsToolbar` false and keep the system buttons over their content.
    ///
    /// `isDark` sets the window's appearance to Dark Aqua or Aqua; `nil` leaves it unset, so the
    /// window inherits the app's (`NSApp.appearance`) or the system's. `minimumBarWidth` is the
    /// narrowest the toolbar may make the bar before it moves the bar to its overflow menu.
    ///
    /// `keepsWindowToolbar` is for a window whose toolbar belongs to SwiftUI, like the tabs of a `Settings`
    /// scene: the bridge leaves that toolbar, its style, the window's title and its title bar as SwiftUI made
    /// them, and applies only the background, the appearance, the corners and the window buttons. Its own bar
    /// is not installed, so such a window passes `EmptyView()`.
    ///
    /// A document window passes its file as `document` (the window's `representedURL`, for the Window menu and
    /// Mission Control; `nil` while unsaved) and `isEdited` (`isDocumentEdited`: the dot in the close button and the
    /// confirmation when the system closes or quits). The title is hidden, so there is no proxy icon: the app's bar
    /// offers rename, save and reveal itself. `closingQuitsApp` is for an app with one window and one session:
    /// closing it ends the app, even with About or Help open. The window itself is `WindowShellState.window`.
    public init(
        title: String,
        background: Color,
        isDark: Bool?,
        usesSystemTitleBar: Bool = true,
        usesSquareCorners: Bool = false,
        showsToolbar: Bool = true,
        keepsWindowToolbar: Bool = false,
        document: URL? = nil,
        isEdited: Bool = false,
        closingQuitsApp: Bool = false,
        shell: WindowShellState,
        barHeight: CGFloat = 30,
        minimumBarWidth: CGFloat = 260,
        @ViewBuilder bar: () -> Bar
    ) {
        self.title = title
        self.background = background
        self.isDark = isDark
        self.usesSystemTitleBar = usesSystemTitleBar
        self.usesSquareCorners = usesSquareCorners
        self.showsToolbar = showsToolbar
        self.keepsWindowToolbar = keepsWindowToolbar
        self.document = document
        self.isEdited = isEdited
        self.closingQuitsApp = closingQuitsApp
        self.shell = shell
        self.barHeight = barHeight
        self.minimumBarWidth = minimumBarWidth
        self.bar = bar()
    }

    public func makeNSView(context: Context) -> WindowChromeView<Bar> {
        let view = WindowChromeView(bar: bar, barHeight: barHeight, minimumBarWidth: minimumBarWidth, shell: shell)
        // Known before the view reaches its window, so a window that keeps its toolbar is never touched.
        view.chrome = chrome
        return view
    }

    public func updateNSView(_ view: WindowChromeView<Bar>, context: Context) {
        view.update(bar: bar)
        view.minimumBarWidth = minimumBarWidth
        view.chrome = chrome
    }

    private var chrome: WindowChromeView<Bar>.Chrome {
        WindowChromeView<Bar>.Chrome(
            title: title,
            background: background,
            isDark: isDark,
            usesSystemTitleBar: usesSystemTitleBar,
            usesSquareCorners: usesSquareCorners,
            showsToolbar: showsToolbar,
            keepsWindowToolbar: keepsWindowToolbar,
            document: document,
            isEdited: isEdited,
            closingQuitsApp: closingQuitsApp
        )
    }
}

public final class WindowChromeView<Bar: View>: NSView, NSToolbarDelegate {
    struct Chrome: Equatable {
        var title: String
        var background: Color
        var isDark: Bool?
        var usesSystemTitleBar: Bool
        var usesSquareCorners: Bool
        var showsToolbar: Bool
        var keepsWindowToolbar = false
        var document: URL?
        var isEdited = false
        var closingQuitsApp = false
    }

    private static var barItem: NSToolbarItem.Identifier { NSToolbarItem.Identifier("xyz.nu9ve.shell.bar") }

    var chrome: Chrome? {
        didSet {
            if chrome != oldValue { scheduleChrome() }
        }
    }
    private var isChromeScheduled = false

    private lazy var toolbar: NSToolbar = {
        let toolbar = NSToolbar(identifier: "xyz.nu9ve.shell.main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        return toolbar
    }()
    private let host: NSHostingView<Bar>
    private let barHeight: CGFloat
    private let shell: WindowShellState
    private var observers: [any NSObjectProtocol] = []
    private weak var installed: NSWindow?
    private var minimumWidthConstraint: NSLayoutConstraint?
    /// What `closingQuitsApp` does when the window closes; tests replace it.
    var terminate: @MainActor () -> Void = { NSApp.terminate(nil) }

    /// The narrowest the toolbar may make the bar. Changing it updates the live constraint.
    public internal(set) var minimumBarWidth: CGFloat {
        didSet {
            if minimumBarWidth != oldValue { minimumWidthConstraint?.constant = minimumBarWidth }
        }
    }

    init(bar: Bar, barHeight: CGFloat, minimumBarWidth: CGFloat = 260, shell: WindowShellState) {
        host = NSHostingView(rootView: bar)
        self.barHeight = barHeight
        self.minimumBarWidth = minimumBarWidth
        self.shell = shell
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(bar: Bar) {
        host.rootView = bar
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        // Entering full screen or changing the title bar rebuilds the frame view: the view leaves
        // and comes back to the same window, and must listen to it again.
        guard window !== installed else {
            if observers.isEmpty {
                observeFullScreen(of: window)
                scheduleChrome()
            }
            return
        }
        installed = window
        shell.window = window
        window.tabbingMode = .disallowed
        // The chrome arrives with the first update, after this; until then the window is a main one.
        if chrome?.keepsWindowToolbar != true { prepareTitleBar(of: window) }

        observeFullScreen(of: window)
        scheduleChrome()
    }

    /// A main window: its title is drawn by the bar, and it may fill the screen.
    private func prepareTitleBar(of window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.collectionBehavior.insert(.fullScreenPrimary)
    }

    /// `window.delegate` belongs to SwiftUI here, so this listens to notifications.
    private func observeFullScreen(of window: NSWindow) {
        removeObservers()
        let center = NotificationCenter.default
        let shell = shell
        observers = [
            center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak window] _ in
                MainActor.assumeIsolated {
                    window?.toolbar?.isVisible = false
                    shell.isFullScreen = true
                }
            },
            // The toolbar comes back the moment the exit starts: waiting for the next turn of
            // the loop leaves the row empty while the window shrinks.
            center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    shell.isFullScreen = false
                    if let toolbar = window?.toolbar, self?.wantsToolbar == true { toolbar.isVisible = true }
                    self?.scheduleChrome()
                }
            },
            // AppKit restores the state it saved on entry, so the bar comes back
            // once more when the transition settles.
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleChrome()
                }
            },
            // Read when the window closes, so a chrome that changes later still decides. The app ends on the next
            // turn of the loop, once the window has finished closing.
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.chrome?.closingQuitsApp == true else { return }
                    let terminate = self.terminate
                    DispatchQueue.main.async { terminate() }
                }
            }
        ]
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { removeObservers() }
        super.viewWillMove(toWindow: newWindow)
    }

    /// SwiftUI updates this view during layout. Changing the style mask rebuilds the
    /// window's frame view, which would free views AppKit is still laying out.
    private func scheduleChrome() {
        guard !isChromeScheduled else { return }
        isChromeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isChromeScheduled = false
            applyChrome()
        }
    }

    private func applyChrome() {
        guard let window, let chrome else { return }
        if !chrome.keepsWindowToolbar { window.title = chrome.title }
        // Setting the same URL again would make AppKit look the file up again.
        if window.representedURL != chrome.document { window.representedURL = chrome.document }
        window.isDocumentEdited = chrome.isEdited
        window.backgroundColor = NSColor(chrome.background)
        // nil inherits NSApp.appearance or the system's, and follows it when it changes.
        window.appearance = chrome.isDark.flatMap { NSAppearance(named: $0 ? .darkAqua : .aqua) }
        guard !window.styleMask.contains(.fullScreen) else { return }
        // Changing the title bar or the toolbar keeps the content rect, which would move and
        // resize the window: the frame people left is the one that stays.
        let frame = window.frame
        // A hidden toolbar would still take the clicks of the row, so it comes out. A toolbar
        // only sticks on a titled window: it leaves before the title bar and comes back after it.
        let toolbarForChrome = wantsToolbar ? toolbar : nil
        // A toolbar SwiftUI owns (the tabs of Settings) stays where it is.
        let ownsToolbar = !chrome.keepsWindowToolbar
        if ownsToolbar, toolbarForChrome == nil, window.toolbar != nil { window.toolbar = nil }
        (window as? ShellWindow)?.usesSquareCorners = chrome.usesSquareCorners
        if ownsToolbar, window.toolbar !== toolbarForChrome { window.toolbar = toolbarForChrome }
        if wantsToolbar {
            window.toolbarStyle = .unifiedCompact
            toolbar.isVisible = true
        }
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = !chrome.usesSystemTitleBar
        }
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    private var wantsToolbar: Bool {
        guard let chrome else { return false }
        return chrome.usesSystemTitleBar && chrome.showsToolbar && !chrome.keepsWindowToolbar
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.barItem]
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.barItem]
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        // A flexible item: the toolbar sizes it between these bounds to fill the row.
        minimumWidthConstraint?.isActive = false
        let minimum = host.widthAnchor.constraint(greaterThanOrEqualToConstant: minimumBarWidth)
        minimumWidthConstraint = minimum
        NSLayoutConstraint.activate([
            host.heightAnchor.constraint(equalToConstant: barHeight),
            minimum,
            host.widthAnchor.constraint(lessThanOrEqualToConstant: 10_000)
        ])
        item.view = host
        item.visibilityPriority = .high
        // macOS 26 wraps custom view items in one large glass platter; the bar
        // draws its own surfaces.
        item.isBordered = false
        return item
    }
}

/// What a double click on a title bar does, as System Settings › Desktop & Dock sets it.
public enum TitleBarDoubleClick: Equatable, Sendable {
    /// Between the window's size and filling the screen: "Fill" and "Zoom" alike, since a
    /// `ShellWindow` zooms by filling.
    case zoom
    case minimize
    case none

    /// `AppleActionOnDoubleClick` wins; older systems only wrote
    /// `AppleMiniaturizeOnDoubleClick`. With neither, macOS zooms.
    public static func fromSystem(_ defaults: UserDefaults = .standard) -> TitleBarDoubleClick {
        switch defaults.string(forKey: "AppleActionOnDoubleClick") {
        case "None": return .none
        case "Minimize": return .minimize
        case "Maximize", "Fill", "Zoom": return .zoom
        default: return defaults.bool(forKey: "AppleMiniaturizeOnDoubleClick") ? .minimize : .zoom
        }
    }

    @MainActor
    public func perform(on window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        switch self {
        case .zoom: window.zoom(nil)
        case .minimize: window.miniaturize(nil)
        case .none: break
        }
    }
}

/// The bar fills the toolbar row, so AppKit's titlebar never sees clicks there.
/// Its empty space behaves like one again: drag moves the window, and a double
/// click follows the system setting.
///
/// Put it behind the bar, and keep the bar's decoration out of hit testing
/// (`allowsHitTesting(false)`): an opaque color or gradient above this view takes the
/// click first and the window never moves.
public struct TitleBarDragArea: NSViewRepresentable {
    public final class Area: NSView {
        override public var mouseDownCanMoveWindow: Bool { false }
        override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override public func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                TitleBarDoubleClick.fromSystem().perform(on: window)
            } else {
                window.performDrag(with: event)
            }
        }
    }

    public init() {}

    public func makeNSView(context: Context) -> Area { Area() }
    public func updateNSView(_ view: Area, context: Context) {}
}
#endif
