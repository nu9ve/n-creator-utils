import Foundation

/// The modifiers of a shortcut, written in the Mac's order: ⌃⌥⇧⌘.
public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 1)
    public static let option = KeyModifiers(rawValue: 2)
    public static let shift = KeyModifiers(rawValue: 4)
    public static let command = KeyModifiers(rawValue: 8)

    /// Each modifier with its glyph and its name, in the order they are written.
    public static let ordered: [(modifier: KeyModifiers, glyph: Character, name: String)] = [
        (.control, "⌃", "control"), (.option, "⌥", "option"), (.shift, "⇧", "shift"), (.command, "⌘", "command")
    ]

    /// The modifier a glyph names, or nil.
    public init?(glyph: Character) {
        guard let found = KeyModifiers.ordered.first(where: { $0.glyph == glyph }) else { return nil }
        self = found.modifier
    }

    /// From names (`control`, `option`, `shift`, `command`); a name it does not know is skipped.
    public init(names: [String]) {
        self = names.reduce(into: KeyModifiers()) { modifiers, name in
            if let found = KeyModifiers.ordered.first(where: { $0.name == name }) { modifiers.insert(found.modifier) }
        }
    }

    /// The glyphs in order: `⇧⌘` for shift and command.
    public var text: String { String(KeyModifiers.ordered.filter { contains($0.modifier) }.map(\.glyph)) }

    /// The names in order: `["shift", "command"]`.
    public var names: [String] { KeyModifiers.ordered.filter { contains($0.modifier) }.map(\.name) }
}

/// A shortcut: one key and its modifiers, as the catalog's `keys` writes it (`⇧⌘Z`, `⌥⌘←`, `Espacio`).
///
/// `init?(_:)` reads the text and `text` writes it back canonically: the modifiers in the order ⌃⌥⇧⌘, then the key,
/// a letter in upper case and a named key by its glyph. Two texts of the same shortcut (`⌘⇧z`, `⇧⌘Z`) give
/// equal values. One shortcut per text: no chords, no lists.
public struct KeyShortcut: Hashable, Sendable, CustomStringConvertible {
    /// A key: a character it types, or a named key.
    public enum Key: Hashable, Sendable {
        /// A printable character, in lower case for a letter (`q`, `,`, `[`, `1`).
        case character(Character)
        case up, down, left, right
        case `return`, escape, tab, space, delete, forwardDelete
        case home, end, pageUp, pageDown
        /// F1 to F35.
        case function(Int)
    }

    public var key: Key
    public var modifiers: KeyModifiers

    /// A shortcut from its parts. A character that is a named key (` `, `↑`) becomes that key, and a letter goes to
    /// lower case, so equal shortcuts compare equal. Nil for a character no shortcut can hold (a control
    /// character, a modifier's glyph, more than one character once lowered) or a function key outside F1–F35.
    public init?(_ key: Key, modifiers: KeyModifiers = []) {
        guard let key = key.normalized else { return nil }
        self.key = key
        self.modifiers = modifiers
    }

    /// Reads a shortcut written as the catalog writes it: each modifier's glyph at most once, in any order, then
    /// one key. Nil for anything else (`⌘`, `⌘QQ`, `Cmd+Q`, `⌘ Q`).
    public init?(_ text: String) {
        var modifiers: KeyModifiers = []
        var rest = Substring(text)
        while let first = rest.first, let modifier = KeyModifiers(glyph: first) {
            if modifiers.contains(modifier) { return nil }
            modifiers.insert(modifier)
            rest = rest.dropFirst()
        }
        guard let key = Key(text: String(rest)) else { return nil }
        self.init(key, modifiers: modifiers)
    }

    /// The canonical text: `⇧⌘Z`, `⌥⌘←`, `Espacio`, `⌃F5`.
    public var text: String { modifiers.text + key.text }

    public var description: String { text }

    /// The canonical text of a shortcut's text, or nil when it is not one: `⌘⇧z` gives `⇧⌘Z`.
    public static func canonical(_ text: String) -> String? { KeyShortcut(text)?.text }
}

extension KeyShortcut.Key {
    /// Every named key with its glyph (what `text` writes), its name and the other spellings `init(text:)` reads,
    /// and the character a menu item's key equivalent takes for it (AppKit's function-key characters).
    struct Named {
        let key: KeyShortcut.Key
        let glyph: String
        let name: String
        let aliases: [String]
        let menu: UInt32
    }

    static let named: [Named] = [
        Named(key: .up, glyph: "↑", name: "up", aliases: [], menu: 0xF700),
        Named(key: .down, glyph: "↓", name: "down", aliases: [], menu: 0xF701),
        Named(key: .left, glyph: "←", name: "left", aliases: [], menu: 0xF702),
        Named(key: .right, glyph: "→", name: "right", aliases: [], menu: 0xF703),
        Named(key: .return, glyph: "↩", name: "return", aliases: ["⏎", "Intro", "Enter"], menu: 0x0D),
        Named(key: .escape, glyph: "⎋", name: "escape", aliases: ["Esc"], menu: 0x1B),
        Named(key: .tab, glyph: "⇥", name: "tab", aliases: [], menu: 0x09),
        Named(key: .space, glyph: "Espacio", name: "space", aliases: ["␣"], menu: 0x20),
        Named(key: .delete, glyph: "⌫", name: "delete", aliases: ["Backspace"], menu: 0x08),
        Named(key: .forwardDelete, glyph: "⌦", name: "forward_delete", aliases: [], menu: 0xF728),
        Named(key: .home, glyph: "↖", name: "home", aliases: ["Inicio"], menu: 0xF729),
        Named(key: .end, glyph: "↘", name: "end", aliases: ["Fin"], menu: 0xF72B),
        Named(key: .pageUp, glyph: "⇞", name: "page_up", aliases: [], menu: 0xF72C),
        Named(key: .pageDown, glyph: "⇟", name: "page_down", aliases: [], menu: 0xF72D)
    ]

    /// The function keys there are.
    public static let functionKeys = 1...35
    /// AppKit's character for F1; F2 and on follow it.
    static let functionMenuBase: UInt32 = 0xF704

    /// Every named key, function keys included: what a keyboard map draws besides the characters.
    public static var allNamed: [KeyShortcut.Key] { named.map(\.key) + functionKeys.map { .function($0) } }

    /// The same key in the form `KeyShortcut` keeps, or nil if no shortcut can hold it.
    var normalized: KeyShortcut.Key? {
        switch self {
        case .character(let character):
            if let named = KeyShortcut.Key.named.first(where: { $0.glyph == String(character) }) { return named.key }
            if character == " " { return .space }
            let lowered = character.lowercased()
            guard lowered.count == 1, let lower = lowered.first, KeyShortcut.Key.printable(lower) else { return nil }
            return .character(lower)
        case .function(let number):
            return KeyShortcut.Key.functionKeys.contains(number) ? self : nil
        default:
            return self
        }
    }

    static func printable(_ character: Character) -> Bool {
        !character.isWhitespace && KeyModifiers(glyph: character) == nil
            && !character.unicodeScalars.contains { $0.value < 0x20 || (0x7F..<0xA0).contains($0.value) }
            && !character.unicodeScalars.contains { (0xF700...0xF8FF).contains($0.value) }
    }

    /// Reads a key as text: one printable character, a named key's glyph, name or another spelling of it
    /// (`Espacio`, `Space`, `Esc`; words in any case), or `F1`…`F35`. Nil for anything else,
    /// a bare space and a modifier's glyph included.
    public init?(text: String) {
        if text.count == 1, let character = text.first {
            if let named = KeyShortcut.Key.named.first(where: { $0.glyph == text || $0.aliases.contains(text) }) {
                self = named.key
                return
            }
            guard KeyShortcut.Key.printable(character), let key = KeyShortcut.Key.character(character).normalized
            else { return nil }
            self = key
            return
        }
        let folded = text.lowercased()
        if let named = KeyShortcut.Key.named.first(where: { named in
            ([named.glyph, named.name] + named.aliases).contains { $0.lowercased() == folded }
                || named.name.replacingOccurrences(of: "_", with: " ") == folded
        }) {
            self = named.key
            return
        }
        if folded.hasPrefix("f"), let number = Int(folded.dropFirst()), KeyShortcut.Key.functionKeys.contains(number),
           String(number) == folded.dropFirst() {
            self = .function(number)
            return
        }
        return nil
    }

    /// How `text` writes it: a letter in upper case, a named key by its glyph (`↑`, `↩`, `⎋`, `Espacio`), `F5`.
    public var text: String {
        switch self {
        case .character(let character):
            let upper = character.uppercased()
            return upper.count == 1 ? upper : String(character)
        case .function(let number):
            return "F\(number)"
        default:
            return KeyShortcut.Key.named.first { $0.key == self }?.glyph ?? ""
        }
    }

    /// A plain name for a key, for data that names keys in words: `left`, `space`, `page_up`, `f5`, or the
    /// character itself (`q`, `,`).
    public var name: String {
        switch self {
        case .character(let character): return String(character)
        case .function(let number): return "f\(number)"
        default: return KeyShortcut.Key.named.first { $0.key == self }?.name ?? ""
        }
    }

    /// The key a plain name names (`name`), or nil.
    public init?(name: String) {
        if let named = KeyShortcut.Key.named.first(where: { $0.name == name }) {
            self = named.key
        } else if name.count >= 2, name.hasPrefix("f"), let number = Int(name.dropFirst()),
                  KeyShortcut.Key.functionKeys.contains(number), String(number) == name.dropFirst() {
            self = .function(number)
        } else if name.count == 1, let character = name.first, KeyShortcut.Key.printable(character),
                  let key = KeyShortcut.Key.character(character).normalized {
            self = key
        } else {
            return nil
        }
    }

    /// Whether it is one of the four arrows.
    public var isArrow: Bool { [.up, .down, .left, .right].contains(self) }

    /// What a menu item's key equivalent (`NSMenuItem.keyEquivalent`) takes for this key: the character in lower
    /// case, or AppKit's character for a named key (`\r`, `\u{1B}`, `\u{F700}` for ↑).
    public var menuKeyEquivalent: String {
        switch self {
        case .character(let character):
            return String(character)
        case .function(let number):
            return String(Character(Unicode.Scalar(KeyShortcut.Key.functionMenuBase + UInt32(number - 1))!))
        default:
            let scalar = KeyShortcut.Key.named.first { $0.key == self }.map(\.menu) ?? 0x20
            return String(Character(Unicode.Scalar(scalar)!))
        }
    }

    /// The key a menu item's key equivalent names, or nil (an empty one, or more than one character). `\u{7F}`
    /// and `\u{3}` are also ⌫ and ↩, as AppKit reads them. An upper-case letter gives the letter; whether it adds
    /// ⇧ is for `KeyShortcut(menuKeyEquivalent:modifiers:)`.
    public init?(menuKeyEquivalent equivalent: String) {
        guard equivalent.unicodeScalars.count == 1, let scalar = equivalent.unicodeScalars.first else { return nil }
        switch scalar.value {
        case 0x7F: self = .delete
        case 0x03: self = .return
        case KeyShortcut.Key.functionMenuBase..<(KeyShortcut.Key.functionMenuBase + UInt32(KeyShortcut.Key.functionKeys.count)):
            self = .function(Int(scalar.value - KeyShortcut.Key.functionMenuBase) + 1)
        default:
            if let named = KeyShortcut.Key.named.first(where: { $0.menu == scalar.value }) {
                self = named.key
            } else if let key = KeyShortcut.Key.character(Character(scalar)).normalized {
                self = key
            } else {
                return nil
            }
        }
    }
}

extension KeyShortcut {
    /// A shortcut from a menu item's key equivalent and modifiers. As AppKit reads it, an upper-case letter means
    /// ⇧ too. Nil for an empty key equivalent or one no shortcut can hold.
    public init?(menuKeyEquivalent equivalent: String, modifiers: KeyModifiers) {
        guard let key = Key(menuKeyEquivalent: equivalent) else { return nil }
        var modifiers = modifiers
        if equivalent.count == 1, equivalent != equivalent.lowercased() { modifiers.insert(.shift) }
        self.init(key, modifiers: modifiers)
    }

    /// The text of a menu item's key equivalent as `KeyShortcut` writes it (`⇧⌘Z`, `⌘↩`, `⌃F5`); empty for none.
    /// A key equivalent no shortcut holds is written with the modifiers and itself in upper case.
    public static func menuText(keyEquivalent equivalent: String, modifiers: KeyModifiers) -> String {
        guard !equivalent.isEmpty else { return "" }
        if let shortcut = KeyShortcut(menuKeyEquivalent: equivalent, modifiers: modifiers) { return shortcut.text }
        return modifiers.text + equivalent.uppercased()
    }
}

extension Command {
    /// The default keys (`keys`) as a shortcut; nil without keys or when they are not one.
    public var shortcut: KeyShortcut? { keys.flatMap { KeyShortcut($0) } }
}
