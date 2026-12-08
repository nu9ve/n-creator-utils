import Foundation

/// A search over commands, for a palette or the shortcuts panel (interaction §5: by name or by key).
///
/// The text is folded without case, accents or width, in Spanish (`edicion` finds «Edición», `ano` finds «Año»).
/// Each word must appear in the title, `short`, the id, the group, the keys or the extra texts the app gives (a help
/// line); results go best first, and in catalog order within a rank. A query that is a shortcut with modifiers
/// (`⌘Q`, `⇧⌘z`) finds only the commands with exactly those keys; a plain key (`P`, `Espacio`) puts the commands
/// with that key first and still searches the words. An empty query finds every command, in order.
public struct CommandSearch: Sendable {
    /// Ranks of a match, best first.
    public enum Rank: Int, Comparable, Sendable {
        /// The command's keys are the query.
        case keys
        /// The title is the word.
        case title
        /// The title, or a word of it, starts with the word.
        case titlePrefix
        /// `short` starts with the word, or a part of the id does.
        case shortOrID
        /// The title or `short` contains the word.
        case contains
        /// The id, the group, the keys or an extra text contains the word.
        case elsewhere

        public static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }
    }

    public let query: String
    let words: [String]
    let shortcut: KeyShortcut?

    static let locale = Locale(identifier: "es")

    public init(_ query: String) {
        self.query = query
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        shortcut = KeyShortcut(trimmed)
        words = CommandSearch.fold(trimmed).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Whether the query finds everything.
    public var isEmpty: Bool { words.isEmpty }

    /// Text without case, accents or width, as the search compares it.
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
    }

    /// The rank of a command for this query, or nil if it does not match. `also` are more texts of the command to
    /// search (its help line), ranked as `elsewhere`.
    public func rank(_ command: Command, also: [String] = []) -> Rank? {
        if let shortcut {
            if command.shortcut == shortcut { return .keys }
            if !shortcut.modifiers.isEmpty { return nil }
        }
        guard !words.isEmpty else { return .title }
        let title = CommandSearch.fold(command.title)
        let titleWords = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let short = command.short.map(CommandSearch.fold) ?? ""
        let id = command.id
        let idParts = id.split(whereSeparator: { $0 == "." || $0 == "_" }).map(String.init)
        let others = ([command.group, command.keys ?? ""] + also).map(CommandSearch.fold)
        var worst = Rank.keys
        for word in words {
            let rank: Rank
            if title == word {
                rank = .title
            } else if title.hasPrefix(word) || titleWords.contains(where: { $0.hasPrefix(word) }) {
                rank = .titlePrefix
            } else if (!short.isEmpty && short.hasPrefix(word)) || idParts.contains(where: { $0.hasPrefix(word) }) {
                rank = .shortOrID
            } else if title.contains(word) || short.contains(word) {
                rank = .contains
            } else if id.contains(word) || others.contains(where: { $0.contains(word) }) {
                rank = .elsewhere
            } else {
                return nil
            }
            worst = max(worst, rank)
        }
        return worst
    }

    /// The commands that match, best first and in their order within a rank.
    public func matching(_ commands: [Command], also: (Command) -> [String] = { _ in [] }) -> [Command] {
        if isEmpty && shortcut == nil { return commands }
        return commands.enumerated()
            .compactMap { index, command in rank(command, also: also(command)).map { (rank: $0, index: index) } }
            .sorted { ($0.rank, $0.index) < ($1.rank, $1.index) }
            .map { commands[$0.index] }
    }
}

extension CommandCatalog {
    /// The commands that match `query`, best first (`CommandSearch`).
    public func matching(_ query: String, also: (Command) -> [String] = { _ in [] }) -> [Command] {
        CommandSearch(query).matching(commands, also: also)
    }
}
