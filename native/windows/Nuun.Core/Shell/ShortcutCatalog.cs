using Nu9ve.Shell;
using Nuun.Core.Localization;

namespace Nuun.Core.Shell;

// El catálogo de la Mac (native/Nuun/Sources/NuunCore/Commands.swift), traducido con windows-app-v1 §4
// (⌘ → Ctrl, ⌘? → F1, ⌃⌘F → F11). Mismos ids y mismo orden que en Mac donde existen (`view.*`, `file.*`,
// `ingest.*`); `app.*` son los de la suite. Menús, tooltips, ayuda contextual y el panel Ctrl+/ leen esta tabla:
// ninguna vista escribe una tecla a mano.
public static class ShortcutCatalog
{
    static KeyChord Ctrl(string key) => new(Modifiers.Ctrl, key);

    /// <summary>Ver's destinations in the order of their keys, as on Mac (`NuunCommands.routeIDs`).</summary>
    public static readonly IReadOnlyList<string> RouteIds = ["view.home", "view.ingest", "view.files", "view.activity", "view.disks", "view.flows"];

    public static readonly IReadOnlyList<Shortcut> All =
    [
        new("app.settings", "Ajustes…", "Settings…", "nüün", Ctrl("Comma"), ShortcutScope.Global, ",", "Abre Ajustes en su ventana, en la última sección."),
        new("app.shortcuts", "Atajos de teclado", "Keyboard shortcuts", "nüün", Ctrl("Slash"), ShortcutScope.Global, "/", "Todos los atajos, por tarea."),
        new("app.help", "Ayuda", "Help", "nüün", new KeyChord(Modifiers.None, "F1"), ShortcutScope.Global, "F1", "Guía de uso y almacenamiento."),
        // nu9ve-sound-v1 §7: Silenciar a un paso. Mismo id que la Mac (`app.toggle_sounds`, ⌥⌘S); el mismo atajo lo revierte.
        new("app.toggle_sounds", "Silenciar sonidos", "Mute sounds", "nüün", new KeyChord(Modifiers.Ctrl | Modifiers.Alt, "S"), ShortcutScope.Global, "S", "Silencia o activa los sonidos de la interfaz."),

        new("file.new_ingest", "Nueva ingesta", "New ingest", "Archivo", Ctrl("N"), ShortcutScope.Global, "N", "Empieza otra vez desde Entrada."),
        new("file.choose_source", "Elegir fuente…", "Choose source…", "Archivo", Ctrl("O"), ShortcutScope.Global, "O", "Abre Ingreso y elige una carpeta de origen."),
        new("file.eject_sd", "Expulsar SD", "Eject SD", "Archivo", Ctrl("E"), ShortcutScope.Global, "E", "Sólo la SD elegida y sin operaciones en curso."),

        new("view.home", "Inicio", "Home", "Ver", Ctrl("1"), ShortcutScope.Global, "1", "Pendientes, Poner al día, Luces y Notas rápidas."),
        new("view.ingest", "Ingreso", "Ingest", "Ver", Ctrl("2"), ShortcutScope.Global, "2", "Entrada → Flujo → Resultado para una fuente."),
        new("view.files", "Archivos", "Files", "Ver", Ctrl("3"), ShortcutScope.Global, "3", "Biblioteca → Archivos: los respaldos y sus copias."),
        new("view.activity", "Actividad", "Activity", "Ver", Ctrl("4"), ShortcutScope.Global, "4", "Biblioteca → Actividad: trabajos, reanudar y avisos."),
        new("view.disks", "Discos", "Disks", "Ver", Ctrl("5"), ShortcutScope.Global, "5", "Biblioteca → Discos: qué ocupa cada disco."),
        new("view.flows", "Flujos", "Flows", "Ver", Ctrl("6"), ShortcutScope.Global, "6", "Lo que la receta reconoce y qué hace cada flujo."),
        new("app.mode", "Vista compacta / completa", "Compact / full", "Ver", Ctrl("Backslash"), ShortcutScope.Global, "\\", "Cambia el tamaño sin perder lo que estás editando."),
        new("app.fullscreen", "Pantalla completa", "Full screen", "Ver", new KeyChord(Modifiers.None, "F11"), ShortcutScope.Global, "F11", "Entra o sale de pantalla completa."),

        new("ingest.previous_step", "Paso anterior", "Previous step", "Ingreso", Ctrl("BracketLeft"), ShortcutScope.View, "[", "Vuelve un paso sin perder la selección."),
        new("ingest.next_step", "Siguiente paso", "Next step", "Ingreso", Ctrl("BracketRight"), ShortcutScope.View, "]", "Avanza si el paso actual está completo."),
        new("ingest.review_plan", "Revisar plan", "Review plan", "Ingreso", Ctrl("R"), ShortcutScope.View, "R", "Pide al motor el plan; no copia nada."),
        new("ingest.apply_plan", "Ejecutar plan revisado…", "Run reviewed plan…", "Ingreso", Ctrl("Enter"), ShortcutScope.View, "↵", "Autoriza el plan mostrado y su limpieza verificada."),
        new("ingest.cancel", "Cancelar operación", "Cancel operation", "Ingreso", Ctrl("."), ShortcutScope.Global, ".", "Pausa en el siguiente punto recuperable; lo verificado queda."),
    ];

    public static Shortcut Get(string id) => All.Single(s => s.Id == id);

    /// <summary>
    /// The shortcut in the window's language: its own English title (<see cref="Shortcut.TitleEn"/>), and its group and
    /// help through <see cref="Loc"/>. The catalog keeps the Spanish; tooltips, the Ctrl+/ panel and «no disponible» read this.
    /// </summary>
    public static Shortcut Localized(Shortcut shortcut) => Loc.English
        ? shortcut with { Title = shortcut.TitleEn, Group = Loc.T(shortcut.Group), Help = Loc.T(shortcut.Help) }
        : shortcut;

    /// <summary>The shortcut by id, localized, or null: what <c>UI.Shortcuts</c> reads for every tooltip.</summary>
    public static Shortcut? Find(string id) => All.FirstOrDefault(s => s.Id == id) is { } found ? Localized(found) : null;

    public static IReadOnlyList<KeyChord> Reserved => ShortcutRules.Reserved;

    public static IEnumerable<(Shortcut A, Shortcut B)> Conflicts() => ShortcutRules.Conflicts(All);
}
