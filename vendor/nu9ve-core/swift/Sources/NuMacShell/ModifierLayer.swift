#if os(macOS)
import AppKit
import Nu9veCommands
import Observation

/// The modifiers held long enough to show what each control does with them (nu9ve-interaction-v1 §3): about 300 ms,
/// so a shortcut typed in one go never flashes the badges. One per app; only the badges and the help line read it.
///
/// It says what is held, and not which badges light up: that depends on the app's catalog.
@MainActor @Observable
public final class ModifierLayer {
    /// Empty: the base layer.
    public private(set) var held: KeyModifiers = []
    /// After `held` changes, for what is not a SwiftUI view.
    @ObservationIgnored public var onChange: (@MainActor (KeyModifiers) -> Void)?

    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private var down: KeyModifiers = []
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resign: (any NSObjectProtocol)?

    public init(delay: Duration = .milliseconds(300)) { self.delay = delay }

    /// Listens to the app's own events, which pass through untouched. Later calls do nothing.
    public func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            let typed = event.type == .keyDown, flags = event.modifierFlags
            MainActor.assumeIsolated {
                if typed { self?.typed() } else { self?.changed(KeyModifiers(flags)) }
            }
            return event
        }
        // A modifier released in another app never arrives here.
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed([]) }
        }
    }

    public func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resign { NotificationCenter.default.removeObserver(resign) }
        monitor = nil
        resign = nil
        changed([])
    }

    /// The modifiers now down: none goes back to the base layer at once; others show after the pause. For an app with
    /// an event monitor of its own, instead of `start()`.
    public func changed(_ modifiers: KeyModifiers) {
        // Caps Lock and Fn also arrive as a change.
        guard modifiers != down else { return }
        down = modifiers
        pending?.cancel()
        pending = nil
        guard !modifiers.isEmpty else { return show([]) }
        pending = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.show(modifiers) }
        }
    }

    /// A key typed with them held is a shortcut in use: the layer does not appear.
    public func typed() {
        pending?.cancel()
        pending = nil
    }

    private func show(_ modifiers: KeyModifiers) {
        guard held != modifiers else { return }
        held = modifiers
        onChange?(modifiers)
    }
}
#endif
