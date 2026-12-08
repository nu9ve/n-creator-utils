#if canImport(SwiftUI)
import SwiftUI

extension KeyModifiers {
    /// From SwiftUI's modifiers; Caps Lock, the numeric pad and fn are not a shortcut's and are left out.
    public init(_ modifiers: EventModifiers) {
        self = []
        if modifiers.contains(.control) { insert(.control) }
        if modifiers.contains(.option) { insert(.option) }
        if modifiers.contains(.shift) { insert(.shift) }
        if modifiers.contains(.command) { insert(.command) }
    }

    /// As SwiftUI's modifiers.
    public var eventModifiers: EventModifiers {
        var modifiers: EventModifiers = []
        if contains(.control) { modifiers.insert(.control) }
        if contains(.option) { modifiers.insert(.option) }
        if contains(.shift) { modifiers.insert(.shift) }
        if contains(.command) { modifiers.insert(.command) }
        return modifiers
    }
}

extension KeyShortcut.Key {
    /// As SwiftUI's key: its constants for the named keys (`.upArrow`, `.return`, `.space`…), the character for the
    /// rest, and AppKit's function-key character for F1–F35.
    public var keyEquivalent: KeyEquivalent {
        switch self {
        case .character(let character): return KeyEquivalent(character)
        case .up: return .upArrow
        case .down: return .downArrow
        case .left: return .leftArrow
        case .right: return .rightArrow
        case .return: return .return
        case .escape: return .escape
        case .tab: return .tab
        case .space: return .space
        case .delete: return .delete
        case .forwardDelete: return .deleteForward
        case .home: return .home
        case .end: return .end
        case .pageUp: return .pageUp
        case .pageDown: return .pageDown
        case .function: return KeyEquivalent(Character(menuKeyEquivalent))
        }
    }

    /// The key of SwiftUI's key, or nil for one no shortcut holds (`.clear`).
    public init?(_ keyEquivalent: KeyEquivalent) {
        self.init(menuKeyEquivalent: String(keyEquivalent.character))
    }
}

extension KeyShortcut {
    /// As SwiftUI's shortcut, for `.keyboardShortcut(_:)`.
    public var keyboardShortcut: KeyboardShortcut {
        KeyboardShortcut(key.keyEquivalent, modifiers: modifiers.eventModifiers)
    }

    /// The shortcut of SwiftUI's shortcut, or nil for a key no shortcut holds. An upper-case letter means ⇧ too.
    public init?(_ shortcut: KeyboardShortcut) {
        self.init(menuKeyEquivalent: String(shortcut.key.character), modifiers: KeyModifiers(shortcut.modifiers))
    }
}
#endif
