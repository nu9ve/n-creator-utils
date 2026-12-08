#if os(macOS)
import AppKit

extension KeyModifiers {
    /// From AppKit's flags: only ⌃⌥⇧⌘; Caps Lock, fn and the numeric pad are left out.
    public init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.command) { insert(.command) }
    }

    /// As AppKit's flags, for `NSMenuItem.keyEquivalentModifierMask`.
    public var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if contains(.control) { flags.insert(.control) }
        if contains(.option) { flags.insert(.option) }
        if contains(.shift) { flags.insert(.shift) }
        if contains(.command) { flags.insert(.command) }
        return flags
    }
}

extension KeyShortcut {
    /// The shortcut of a key press: the named keys by their key code (whatever the layout types), any other key
    /// by the character it types without modifiers, so ⇧3 is ⇧ and `3`. Nil for keys no shortcut holds.
    public init?(event: NSEvent) {
        let key: Key?
        switch event.keyCode {
        case 126: key = .up
        case 125: key = .down
        case 123: key = .left
        case 124: key = .right
        case 36, 76: key = .return
        case 53: key = .escape
        case 48: key = .tab
        case 49: key = .space
        case 51: key = .delete
        case 117: key = .forwardDelete
        case 115: key = .home
        case 119: key = .end
        case 116: key = .pageUp
        case 121: key = .pageDown
        default:
            let typed = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
            key = Key(menuKeyEquivalent: typed.lowercased())
                ?? event.charactersIgnoringModifiers.flatMap { Key(menuKeyEquivalent: $0.lowercased()) }
        }
        guard let key else { return nil }
        self.init(key, modifiers: KeyModifiers(event.modifierFlags))
    }

    /// What a menu item takes: `item.keyEquivalent = shortcut.menuKeyEquivalent`,
    /// `item.keyEquivalentModifierMask = shortcut.modifierFlags`.
    public var menuKeyEquivalent: String { key.menuKeyEquivalent }

    /// The modifiers as AppKit's flags.
    public var modifierFlags: NSEvent.ModifierFlags { modifiers.modifierFlags }

    /// The shortcut of a menu item's key equivalent, or nil when it has none.
    public init?(menuKeyEquivalent equivalent: String, modifierMask: NSEvent.ModifierFlags) {
        self.init(menuKeyEquivalent: equivalent, modifiers: KeyModifiers(modifierMask))
    }
}
#endif
