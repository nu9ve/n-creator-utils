import Foundation

/// The menu bar as ids of the catalog, in order (interaction §1: menus read the catalog). Titles and keys come from
/// the catalog when the app builds the menu, so `problems(in:)` can check that every item has its entry.
///
/// ```swift
/// let layout = MenuLayout([
///     .init("Edición", ["edit.undo", "edit.redo", .separator, "edit.copy"]),
///     .init("Archivo", ["file.open", .commandMenu("file.open_recent", ["file.clear_recent"])]),
/// ])
/// ```
public struct MenuLayout: Sendable, Hashable {
    /// A menu of the bar: its title and its items.
    public struct Menu: Sendable, Hashable {
        public var title: String
        public var items: [MenuItem]

        public init(_ title: String, _ items: [MenuItem]) {
            self.title = title
            self.items = items
        }
    }

    public var menus: [Menu]

    public init(_ menus: [Menu]) { self.menus = menus }

    /// One menu per group of the catalog, in the order the catalog first names each group, with its commands in
    /// catalog order. A separator goes where the first part of the id changes (`edit.copy` after `edit.redo` stays
    /// together; `view.zoom_in` after `tool.pen` is set apart).
    public init(groupsOf catalog: CommandCatalog) {
        menus = catalog.groups.map { group in
            var items: [MenuItem] = []
            var prefix: Substring?
            for command in group.commands {
                let first = command.id.split(separator: ".").first
                if let prefix, prefix != first { items.append(.separator) }
                prefix = first
                items.append(.command(command.id))
            }
            return Menu(group.name, items)
        }
    }

    /// Every command id the bar shows, submenus included, in order; system items are left out.
    public var commandIDs: [String] { menus.flatMap { MenuItem.commandIDs($0.items) } }

    /// What is wrong with this layout against a catalog, in order: each id the catalog does not have or the bar
    /// repeats, then with `everyCommand` each command of the catalog the bar does not show, and with `sameGroup`
    /// each command in a menu whose title is not its group. Empty when it is right.
    public func problems(in catalog: CommandCatalog, everyCommand: Bool = true, sameGroup: Bool = false)
        -> [MenuProblem] {
        var problems: [MenuProblem] = []
        let byID = Dictionary(catalog.commands.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        for id in commandIDs {
            if byID[id] == nil { problems.append(.unknown(id)) }
            if !seen.insert(id).inserted { problems.append(.repeated(id)) }
        }
        if everyCommand {
            for command in catalog.commands where !seen.contains(command.id) { problems.append(.missing(command.id)) }
        }
        if sameGroup {
            for menu in menus {
                for id in MenuItem.commandIDs(menu.items) {
                    if let command = byID[id], command.group != menu.title {
                        problems.append(.outsideGroup(id, menu: menu.title))
                    }
                }
            }
        }
        return problems
    }
}

/// An item of a menu. A string literal is a command: `["edit.undo", .separator]`.
public indirect enum MenuItem: Sendable, Hashable, ExpressibleByStringLiteral {
    /// A command of the catalog, by id.
    case command(String)
    case separator
    /// A submenu with a title of its own («Calificación») and its items.
    case submenu(String, [MenuItem])
    /// A command of the catalog whose item opens a submenu (recent documents and their «Borrar menú»).
    case commandMenu(String, [MenuItem])
    /// An item the system fills, which is not a command (Servicios), by a name of the app's choosing.
    case system(String)

    public init(stringLiteral id: String) { self = .command(id) }

    static func commandIDs(_ items: [MenuItem]) -> [String] {
        items.flatMap { item -> [String] in
            switch item {
            case .command(let id): return [id]
            case .separator, .system: return []
            case .submenu(_, let items): return commandIDs(items)
            case .commandMenu(let id, let items): return [id] + commandIDs(items)
            }
        }
    }
}

/// A problem of a `MenuLayout` against its catalog.
public enum MenuProblem: Sendable, Hashable, CustomStringConvertible {
    /// The bar has an id the catalog does not.
    case unknown(String)
    /// The bar shows an id twice.
    case repeated(String)
    /// The catalog has a command the bar does not show.
    case missing(String)
    /// A command sits in a menu that is not its group.
    case outsideGroup(String, menu: String)

    public var description: String {
        switch self {
        case .unknown(let id): return "\(id) is in the menu but not in the catalog"
        case .repeated(let id): return "\(id) is twice in the menu"
        case .missing(let id): return "\(id) is in the catalog but not in the menu"
        case .outsideGroup(let id, let menu): return "\(id) is in \(menu), not in its group"
        }
    }
}

extension CommandCatalog {
    /// The groups in the order the catalog first names them, each with its commands in catalog order: the panel's
    /// «por tarea» (interaction §5) and `MenuLayout(groupsOf:)`.
    public var groups: [(name: String, commands: [Command])] {
        var order: [String] = []
        var byGroup: [String: [Command]] = [:]
        for command in commands {
            if byGroup[command.group] == nil { order.append(command.group) }
            byGroup[command.group, default: []].append(command)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }

    /// The command with this id, or nil.
    public func command(_ id: String) -> Command? { commands.first { $0.id == id } }
}
