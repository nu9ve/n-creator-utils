#if os(macOS)
import AVFoundation
import Foundation
import Observation
import Synchronization

/// What is playing in the app right now, and whether the person chose a quiet interface over it (nu9ve-sound-v1 §6:
/// the interface sounds over playback and recording unless the person turns on «Callar al reproducir o grabar»; §8:
/// sound and touch are one event, so the touch follows the same choice). Every player, or every recording, takes a
/// token when it starts and ends it when it stops; the app is playing while any token is open.
///
/// Thread-safe: tokens begin and end on any thread (a player's callback, an audio thread) and `isPlaying` is read
/// right away. It is `Observable`; observers hear of a change on the main thread, when the app starts or stops
/// playing, not on every token.
public final class PlaybackRegistry: Sendable {
    /// The app's registry. `HapticPlayer()` asks this one.
    public static let shared = PlaybackRegistry()

    private let open = Mutex(0)
    private let quiet = Mutex(false)
    private let registrar = ObservationRegistrar()

    public init() {}

    /// How many tokens are open: one per player or recording that is running.
    public var activeCount: Int {
        registrar.access(self, keyPath: \.activeCount)
        return open.withLock { $0 }
    }

    /// Whether anything is playing or recording.
    public var isPlaying: Bool {
        registrar.access(self, keyPath: \.isPlaying)
        return open.withLock { $0 } > 0
    }

    /// The person's option, `SoundSettings.quietWhilePlaying`: the app sets it from its settings. Off by default, so
    /// the interface and the touch keep sounding over playback and recording.
    public var quietWhilePlaying: Bool {
        get {
            registrar.access(self, keyPath: \.quietWhilePlaying)
            return quiet.withLock { $0 }
        }
        set {
            let changed = quiet.withLock { old -> Bool in
                defer { old = newValue }
                return old != newValue
            }
            guard changed else { return }
            notify { registrar in
                registrar.withMutation(of: self, keyPath: \.quietWhilePlaying) {
                    registrar.withMutation(of: self, keyPath: \.keepsInterfaceQuiet) {}
                }
            }
        }
    }

    /// Whether the interface stays quiet now: something plays or records and the person chose quiet over it.
    /// `HapticPlayer` asks this before every touch.
    public var keepsInterfaceQuiet: Bool {
        registrar.access(self, keyPath: \.keepsInterfaceQuiet)
        return quiet.withLock { $0 } && open.withLock { $0 } > 0
    }

    /// Opens a token. Keep it while the player plays and call `end()` when it stops; a token that is dropped ends
    /// itself, so a player that goes away never leaves the app quiet.
    public func begin() -> PlaybackToken {
        let crossed = open.withLock { count -> Bool in
            count += 1
            return count == 1
        }
        announce(crossed)
        return PlaybackToken(registry: self)
    }

    /// Follows an `AVPlayer` for as long as it lives: it holds a token while the player is playing, and lets it go
    /// when it pauses, waits or goes away. Returns the same player: `let player = registry.tracked(AVPlayer())`.
    @discardableResult
    public func tracked(_ player: AVPlayer) -> AVPlayer {
        let follower = PlayerFollower(registry: self)
        follower.observation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak follower] player, _ in
            follower?.follow(isPlaying: player.timeControlStatus == .playing)
        }
        objc_setAssociatedObject(player, &PlayerFollower.key, follower, .OBJC_ASSOCIATION_RETAIN)
        return player
    }

    func end() {
        let crossed = open.withLock { count -> Bool in
            guard count > 0 else { return false }
            count -= 1
            return count == 0
        }
        announce(crossed)
    }

    /// Tells observers on the main thread, only when the app starts or stops playing.
    private func announce(_ crossed: Bool) {
        guard crossed else { return }
        notify { [self] registrar in
            registrar.withMutation(of: self, keyPath: \.isPlaying) {
                registrar.withMutation(of: self, keyPath: \.activeCount) {
                    registrar.withMutation(of: self, keyPath: \.keepsInterfaceQuiet) {}
                }
            }
        }
    }

    private func notify(_ change: @escaping @Sendable (ObservationRegistrar) -> Void) {
        let registrar = registrar
        if Thread.isMainThread { change(registrar) } else { DispatchQueue.main.async { change(registrar) } }
    }
}

extension PlaybackRegistry: Observable {}

/// One player's or recording's hold on the registry. `end()` lets it go once; later calls do nothing, and a token
/// that is dropped without `end()` lets it go then.
public final class PlaybackToken: Sendable {
    private let registry: PlaybackRegistry
    private let ended = Mutex(false)

    init(registry: PlaybackRegistry) {
        self.registry = registry
    }

    /// Whether this token still holds the registry.
    public var isActive: Bool { !ended.withLock { $0 } }

    public func end() {
        let first = ended.withLock { done -> Bool in
            defer { done = true }
            return !done
        }
        if first { registry.end() }
    }

    deinit { end() }
}

/// Holds a token while its player plays. It lives as long as the player, which keeps it.
final class PlayerFollower: Sendable {
    nonisolated(unsafe) static var key: UInt8 = 0
    private let registry: PlaybackRegistry
    private let token = Mutex<PlaybackToken?>(nil)
    nonisolated(unsafe) var observation: NSKeyValueObservation?

    init(registry: PlaybackRegistry) {
        self.registry = registry
    }

    func follow(isPlaying: Bool) {
        let previous = token.withLock { held -> PlaybackToken? in
            if isPlaying {
                if held == nil { held = registry.begin() }
                return nil
            }
            defer { held = nil }
            return held
        }
        previous?.end()
    }

    deinit { observation?.invalidate() }
}
#endif
