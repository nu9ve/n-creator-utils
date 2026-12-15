import Foundation
import Nu9veCommands

/// nüün's interaction catalog (nu9ve-commands-v1 §1): every command of the menu bar, once, with a stable id, its
/// title, its group (the menu), its keys and its level. The menu bar reads title and keys from here
/// (`AppDelegate.installMenus`) and asks `enabled(_:in:)` when it can run (`validateMenuItem`), so a key is written
/// once. None has `run` today: they are interface commands (§2, last point) and nothing serves the catalog outside
/// the process yet (MCP and the registry come apart).
///
/// Ids follow the suite's `<area>.<action>` and never change nor are reused. Titles are Spanish keys of the
/// localization table, so they read in the app's language (es/en). Levels: `show` for what only changes the view
/// or a preference the same command reverts (contract §1, minor version of 2026-12-07), `read` for what only
/// reads, `edit` for what the responder's undo reverts, `act` for work outward or what undo does not revert.
public enum NuunCommands {
    // MARK: Groups (the menus)

    public static let appGroup = "nüün"
    public static var fileGroup: String { String(localized: "Archivo") }
    public static var editGroup: String { String(localized: "Edición") }
    public static var viewGroup: String { String(localized: "Ver") }
    public static var ingestGroup: String { String(localized: "Ingreso") }
    public static var windowGroup: String { String(localized: "Ventana") }

    // MARK: Ids

    /// Ver's destinations in the order of their keys: ⌘4 and ⌘5 keep pointing where Actividad and Espacio always were.
    public static let routeIDs = ["view.home", "view.ingest", "view.files", "view.activity", "view.disks", "view.flows"]

    private static func command(_ id: String, _ title: String, _ group: String, _ level: CommandLevel,
                                keys: String? = nil) -> Command {
        Command(id: id, title: title, group: group, kind: .trigger, level: level, keys: keys)
    }

    /// In menu order. Built on each read, so the titles follow the language of the moment.
    public static var commands: [Command] {
        [
            command("app.about", String(localized: "Acerca de nüün"), appGroup, .show),
            command("app.settings", String(localized: "Ajustes…"), appGroup, .show, keys: "⌘,"),
            // nu9ve-sound-v1 §7: Silenciar a un paso; a preference the same command reverts.
            command("app.toggle_sounds", String(localized: "Silenciar sonidos"), appGroup, .show, keys: "⌥⌘S"),
            command("app.hide", String(localized: "Ocultar nüün"), appGroup, .show, keys: "⌘H"),
            command("app.quit", String(localized: "Salir de nüün"), appGroup, .act, keys: "⌘Q"),

            command("file.new_ingest", String(localized: "Nueva ingesta"), fileGroup, .act, keys: "⌘N"),
            command("file.choose_source", String(localized: "Elegir fuente…"), fileGroup, .show, keys: "⌘O"),
            command("file.quick_importer", String(localized: "Importador rápido…"), fileGroup, .show, keys: "⌘I"),
            command("file.eject_sd", String(localized: "Expulsar SD"), fileGroup, .act, keys: "⌘E"),
            command("file.close_window", String(localized: "Cerrar ventana"), fileGroup, .show, keys: "⌘W"),

            command("edit.undo", String(localized: "Deshacer"), editGroup, .edit, keys: "⌘Z"),
            command("edit.redo", String(localized: "Rehacer"), editGroup, .edit, keys: "⇧⌘Z"),
            command("edit.cut", String(localized: "Cortar"), editGroup, .edit, keys: "⌘X"),
            command("edit.copy", String(localized: "Copiar"), editGroup, .read, keys: "⌘C"),
            command("edit.paste", String(localized: "Pegar"), editGroup, .edit, keys: "⌘V"),
            command("edit.select_all", String(localized: "Seleccionar todo"), editGroup, .show, keys: "⌘A"),

            command("view.home", String(localized: "Inicio"), viewGroup, .show, keys: "⌘1"),
            command("view.ingest", String(localized: "Ingreso"), viewGroup, .show, keys: "⌘2"),
            command("view.files", String(localized: "Archivos"), viewGroup, .show, keys: "⌘3"),
            command("view.activity", String(localized: "Actividad"), viewGroup, .show, keys: "⌘4"),
            command("view.disks", String(localized: "Discos"), viewGroup, .show, keys: "⌘5"),
            command("view.flows", String(localized: "Flujos"), viewGroup, .show, keys: "⌘6"),
            command("view.toggle_compact", String(localized: "Vista compacta / completa"), viewGroup, .show, keys: "⌘\\"),
            command("view.fullscreen", String(localized: "Pantalla completa"), viewGroup, .show, keys: "⌃⌘F"),

            command("ingest.previous_step", String(localized: "Paso anterior"), ingestGroup, .show, keys: "⌘["),
            command("ingest.next_step", String(localized: "Siguiente paso"), ingestGroup, .show, keys: "⌘]"),
            // The plan is computed and shown; nothing is written until it runs.
            command("ingest.review_plan", String(localized: "Revisar plan"), ingestGroup, .read, keys: "⌘R"),
            // Copies and verifies outward; it deletes nothing (source cleanup is its own confirmed step).
            command("ingest.apply_plan", String(localized: "Ejecutar plan revisado…"), ingestGroup, .act, keys: "⌘↩"),
            command("ingest.cancel", String(localized: "Cancelar operación"), ingestGroup, .act, keys: "⌘."),

            command("window.minimize", String(localized: "Minimizar"), windowGroup, .show, keys: "⌘M"),
            command("window.reset_compact_frame", String(localized: "Restablecer posición de la ventana compacta"),
                    windowGroup, .show),
        ]
    }

    /// The catalog as a `commands` reply would carry it (§2), with a revision of its commands.
    public static var catalog: CommandCatalog { CommandCatalog(commands: commands) }

    /// The menu bar: each menu by its group, with the separators the menu always had.
    public static var menuLayout: MenuLayout {
        MenuLayout([
            .init(appGroup, ["app.about", "app.settings", "app.toggle_sounds", .separator, "app.hide", "app.quit"]),
            .init(fileGroup, ["file.new_ingest", "file.choose_source", "file.quick_importer", "file.eject_sd",
                              .separator, "file.close_window"]),
            .init(editGroup, ["edit.undo", "edit.redo", .separator, "edit.cut", "edit.copy", "edit.paste",
                              "edit.select_all"]),
            .init(viewGroup, routeIDs.map { MenuItem.command($0) }
                  + [.separator, "view.toggle_compact", "view.fullscreen"]),
            .init(ingestGroup, ["ingest.previous_step", "ingest.next_step", "ingest.review_plan",
                                "ingest.apply_plan", "ingest.cancel"]),
            .init(windowGroup, ["window.minimize", "window.reset_compact_frame"]),
        ])
    }

    // MARK: When it can run

    /// What the menu needs to know of the model to say whether a command can run now.
    public struct State: Sendable, Hashable {
        public var busy: Bool
        public var planBlocked: Bool
        public var hasPlan: Bool
        public var hasSelectedCard: Bool
        public var onIngest: Bool
        public var ingestLocked: Bool

        public init(busy: Bool = false, planBlocked: Bool = false, hasPlan: Bool = false,
                    hasSelectedCard: Bool = false, onIngest: Bool = false, ingestLocked: Bool = false) {
            self.busy = busy
            self.planBlocked = planBlocked
            self.hasPlan = hasPlan
            self.hasSelectedCard = hasSelectedCard
            self.onIngest = onIngest
            self.ingestLocked = ingestLocked
        }
    }

    /// Whether the command can run now. A command the catalog does not condition is always available (the responder
    /// chain still decides for the system's own: Deshacer, Copiar…).
    public static func enabled(_ id: String, in state: State) -> Bool {
        switch id {
        case "ingest.review_plan": return !state.busy && !state.planBlocked
        case "ingest.apply_plan": return !state.busy && state.hasPlan
        case "file.eject_sd": return !state.busy && state.hasSelectedCard
        case "ingest.cancel": return state.busy
        case "ingest.previous_step", "ingest.next_step": return state.onIngest && !state.ingestLocked
        case "file.choose_source", "file.new_ingest": return !state.ingestLocked
        default: return true
        }
    }
}
