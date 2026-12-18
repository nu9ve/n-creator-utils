using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Pages.FlowRun;
using Nuun.Pages.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Home;

/// <summary>What a flow panel shows: its title and count, its actions, and its rows (the window lists as many as fit).</summary>
public sealed record PanelBody(string Title, int Count, IReadOnlyList<UIElement> Actions, IReadOnlyList<Func<UIElement>> Rows, string Empty, UIElement? Note = null);

/// <summary>
/// Inicio's flow panels (Mac HomeFlowPanels): Stalker, Finales, Conversaciones and Tandas, each with what it has to do
/// and its one next step. They read what <see cref="CatchUpState"/> already read, so Inicio asks the engine once.
/// </summary>
public static class FlowPanels
{
    public const double RowHeight = 48;
    public const double FixedHeight = 64;

    /// <summary>Tandas only when the engine answers `download_batches` on this system.</summary>
    public static bool Available(HomePanel panel) => panel != HomePanel.Music || CatchUpState.Batches is not null;

    /// <summary>What the panel has to do, for the order and the height (null: «al día»).</summary>
    public static FlowDemand Demand(HomePanel panel)
    {
        var (status, rows) = panel switch
        {
            HomePanel.Stalker => (Worst(StepAction.Stalker), Pending().Count),
            HomePanel.Finals => (Worst(StepAction.Finals), FinalsGroups().Count),
            HomePanel.Conversations => (Worst(StepAction.Suite, conversations: true), CatchUpState.Items.Any(i => i.IsConversations) ? 1 : 0),
            HomePanel.Music => (CatchUpState.Batches is { Count: > 0 } ? CatchUpStatus.Review : (CatchUpStatus?)null, CatchUpState.Batches?.Count ?? 0),
            HomePanel.Code => (CodeRows() > 0 ? CatchUpStatus.Review : (CatchUpStatus?)null, Math.Min(CodeRows(), 6)),
            _ => ((CatchUpStatus?)null, 0),
        };
        if (rows == 0) status = null;
        return new FlowDemand(panel, status, rows, FixedHeight, RowHeight);
    }

    static int CodeRows() => CodeProjects.QuickRows(CodeProjectsList.Repos).Count;

    static CatchUpStatus? Worst(StepAction action, bool conversations = false)
    {
        var items = CatchUpState.Items.Where(i => i.Action == action && (!conversations || i.IsConversations)).ToList();
        return items.Count == 0 ? null : items.Max(i => CatchUpState.Status(i));
    }

    static IReadOnlyList<JsonNode?> Pending() => J.Arr(CatchUpState.Captures, "pending");
    static IReadOnlyList<JsonNode?> FinalsGroups() => J.Arr(CatchUpState.Finals, "groups").Where(g => J.D(g, "pending") > 0).ToList();

    public static PanelBody Body(HomePanel panel, AppState state, MainWindow shell) => panel switch
    {
        HomePanel.Stalker => Stalker(state, shell),
        HomePanel.Finals => Finals(state, shell),
        HomePanel.Conversations => Conversations(state, shell),
        _ => Music(shell),
    };

    static void Open(AppState state, MainWindow shell, IEnumerable<CatchUpItem> items, string title)
    {
        var list = items.Where(i => i.Blocked is null).ToList();
        if (list.Count == 0) return;
        CatchUpState.Start(state, list, title);
        shell.Navigate("ingest");
    }

    static TextBlock Line(string text, TextRole role = TextRole.Muted, double size = 12)
    {
        var block = UI.Text(text, role, size);
        block.TextTrimming = TextTrimming.CharacterEllipsis;
        block.TextWrapping = TextWrapping.NoWrap;
        return block;
    }

    static UIElement Row(string glyph, string iconRole, string title, string detail, params UIElement[] actions)
    {
        var row = UI.Columns(
            (UI.Icon(glyph, 14, iconRole), new GridLength(20)),
            (UI.Column(Space.S2, Line(title, TextRole.Body, 13), Line(detail, TextRole.Mono, 11)), new GridLength(1, GridUnitType.Star)),
            (UI.Row(Space.S4, actions), GridLength.Auto));
        row.ColumnSpacing = Space.S8;
        row.MinHeight = RowHeight - 8;
        AutomationProperties.SetName(row, $"{title}, {detail}");
        return row;
    }

    // ----- Stalker -----

    static PanelBody Stalker(AppState state, MainWindow shell)
    {
        var pending = Pending();
        var items = CatchUpState.Items.Where(i => i.Action == StepAction.Stalker).ToList();
        var actions = new List<UIElement>();
        var untagged = pending.Where(c => J.S(c, "tag", "name").Length == 0).ToList();
        if (untagged.Count > 1)
            actions.Add(UI.Button(Loc.F("Asignar {0}…", untagged.Count), () => _ = TagAsync(state, shell, untagged)));
        if (items.Count > 0)
            actions.Add(UI.Button(Loc.T("Preparar"), () => Open(state, shell, items, "Stalker"), prominent: items.All(i => CatchUpState.Status(i) == CatchUpStatus.Auto)));
        var rows = pending.Select(capture => (Func<UIElement>)(() => StalkerRow(state, shell, capture))).ToList();
        UIElement? note = CatchUpState.CaptureError.Length > 0 ? UI.Colored(CatchUpState.CaptureError, "warning", 12) : null;
        return new PanelBody("Stalker", pending.Count, actions, rows, Loc.T("Sin sesiones de Stalker por respaldar."), note);
    }

    static UIElement StalkerRow(AppState state, MainWindow shell, JsonNode? capture)
    {
        var path = J.S(capture, "path");
        var tag = J.S(capture, "tag", "name");
        var hint = J.S(capture, "project_hint");
        var created = J.S(capture, "created_at_local") is { Length: > 0 } local ? local : J.S(capture, "created_at");
        var parts = new List<string>();
        if (created.Length > 0) parts.Add(Timestamps.Label(created));
        if (J.D(capture, "duration_seconds") > 0) parts.Add(Timestamps.Duration(J.D(capture, "duration_seconds")));
        parts.Add(Loc.Count(J.I(capture, "track_count"), "{0} pista", "{0} pistas"));
        parts.Add(tag.Length > 0 ? $"→ {tag}" : hint.Length > 0 ? Loc.F("¿{0}?", hint) : Loc.T("sin proyecto"));
        var assign = UI.Button(tag.Length > 0 ? Loc.T("Cambiar…") : Loc.T("Asignar…"), () => _ = TagAsync(state, shell, (JsonNode?[])[capture]));
        AutomationProperties.SetName(assign, Loc.F("Asignar proyecto a {0}", CatchUpItems.LastName(path)));
        var discard = LibraryKit.IconButton("\uE74D", Loc.F("Descartar {0}…", CatchUpItems.LastName(path)), () => _ = DiscardAsync(state, shell, capture));
        return Row(Glyphs.Capture, tag.Length > 0 ? "success" : "warning", CatchUpItems.LastName(path), string.Join(" · ", parts), assign, discard);
    }

    /// <summary>«Asignar…» (`save_capture_tags`): the project and the country of one or more sessions.</summary>
    static async Task TagAsync(AppState state, MainWindow shell, IReadOnlyList<JsonNode?> captures)
    {
        if (captures.Count == 0) return;
        var first = captures[0];
        var project = new TextBox
        {
            Header = Loc.T("Proyecto"), PlaceholderText = Loc.T("nombre-del-proyecto"),
            Text = J.S(first, "tag", "name") is { Length: > 0 } tag ? tag : J.S(first, "project_hint"),
        };
        var country = new TextBox { Header = Loc.T("País (opcional)"), PlaceholderText = "mx", Text = J.S(first, "tag", "country") };
        var help = UI.Text(captures.Count == 1 ? Loc.T("La sesión queda con este proyecto; su respaldo va a su carpeta.") : Loc.F("Las {0} sesiones quedan con este proyecto.", captures.Count),
            TextRole.Muted, 12);
        help.TextWrapping = TextWrapping.Wrap;
        var content = UI.Column(Space.S8, help, project, country);
        if (!await LibraryKit.AskAsync(shell, Loc.T("Asignar proyecto"), content, Loc.T("Asignar"))) return;
        if (project.Text.Trim() is not { Length: > 0 } name) { state.Report(Loc.T("Escribe el nombre del proyecto.")); return; }
        var parameters = new JsonObject
        {
            ["session_ids"] = J.Array(captures.Select(c => J.S(c, "session_id")).Where(s => s.Length > 0)), ["project"] = name,
        };
        if (country.Text.Trim() is { Length: > 0 } place) parameters["country"] = place;
        var problem = await state.OperateAsync(Loc.T("Asignando el proyecto…"), () => state.Calls.WriteAsync("save_capture_tags", parameters), Loc.T("Proyecto asignado"));
        if (problem is not null) state.Report(problem);
        else await CatchUpState.RefreshAsync(state);
    }

    /// <summary>
    /// «Descartar…» a session never backed up: the engine says what it means (`capture_discard_check`), the folder goes to
    /// the Recycle Bin (never deleted here), and the decision is noted (`capture_discarded`).
    /// </summary>
    static async Task DiscardAsync(AppState state, MainWindow shell, JsonNode? capture)
    {
        var path = J.S(capture, "path");
        JsonNode? check;
        try
        {
            var overrideRoot = state.Snapshot.Integrations.CaptureOverride;
            var parameters = new JsonObject { ["path"] = path };
            if (overrideRoot.Length > 0) parameters["override"] = overrideRoot;
            check = J.Copy(await state.Calls.ReadAsync("capture_discard_check", parameters));
        }
        catch (EngineFailure failure) { state.Report(EngineWrites.Explain(failure)); return; }

        var blockers = J.Arr(check, "blockers");
        var lines = new List<string>
        {
            Loc.F("{0}: {1} archivos, {2}.", J.S(check, "name"), J.I(check, "files"), Presentation.Bytes((long)J.D(check, "bytes"))),
            Loc.T("Nunca se respaldó. Va a la Papelera de reciclaje; puedes restaurarla desde ahí."),
        };
        if (J.S(check, "project") is { Length: > 0 } project) lines.Add(Loc.F("Proyecto asignado: {0} (se conserva por si la restauras).", project));
        if (blockers.Count > 0) lines.Add(Loc.T("Clipper todavía la usa en un proyecto: quítala de ahí primero."));
        if (J.Strings(check, "warnings").Contains("clipper_unknown")) lines.Add(Loc.T("No se pudo consultar a Clipper."));
        var text = UI.Text(string.Join("\n", lines));
        text.TextWrapping = TextWrapping.Wrap;
        if (!await LibraryKit.AskAsync(shell, Loc.T("Descartar la sesión"), text, Loc.T("Mover a la Papelera"), destructive: true, canPrimary: () => blockers.Count == 0))
            return;

        var problem = await state.OperateAsync(Loc.T("Moviendo a la Papelera…"), async () =>
        {
            await Task.Run(() => Microsoft.VisualBasic.FileIO.FileSystem.DeleteDirectory(path,
                Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin));
            await state.Calls.WriteAsync("capture_discarded", new JsonObject
            {
                ["session_id"] = J.S(check, "session_id"), ["name"] = J.S(check, "name"),
                ["trash_path"] = "recycle-bin:" + path, ["bytes"] = (long)J.D(check, "bytes"),
            });
        }, Loc.T("Sesión en la Papelera"));
        if (problem is not null) state.Report(problem);
        else await CatchUpState.RefreshAsync(state);
    }

    // ----- Finales -----

    static PanelBody Finals(AppState state, MainWindow shell)
    {
        var groups = FinalsGroups();
        var items = CatchUpState.Items.Where(i => i.Action == StepAction.Finals).ToList();
        var actions = new List<UIElement>();
        if (items.Any(i => i.Blocked is null))
            actions.Add(UI.Button(Loc.T("Mover al respaldo…"), () => Open(state, shell, items, Loc.T("Finales")), prominent: true));
        var rows = groups.Select(group => (Func<UIElement>)(() =>
        {
            var item = items.FirstOrDefault(i => i.Key == J.S(group, "folder"));
            var detail = Loc.F("{0} finales · {1} · {2}", J.I(group, "pending"), Presentation.Bytes((long)J.D(group, "pending_bytes")), J.S(group, "work"));
            UIElement action = item?.Blocked is { } blocked
                ? Tip(UI.Button(Loc.T("Elegir en Flujos"), () => shell.Navigate("flows")), blocked)
                : UI.Button(Loc.T("Preparar"), () => { if (item is not null) Open(state, shell, (CatchUpItem[])[item], item.Title); });
            return Row(Glyphs.Folder, item?.Blocked is null ? "accentText" : "warning", item?.Title ?? J.S(group, "profile"),
                item?.Blocked ?? detail, action);
        })).ToList();
        return new PanelBody(Loc.T("Finales"), groups.Count, actions, rows, Loc.T("Sin finales publicados por respaldar."));
    }

    static UIElement Tip(FrameworkElement element, string tip)
    {
        ToolTipService.SetToolTip(element, tip);
        return element;
    }

    // ----- Conversaciones -----

    static PanelBody Conversations(AppState state, MainWindow shell)
    {
        var status = CatchUpState.Conversations;
        var collections = J.Arr(status, "collections").Where(c => J.B(c, "present")).ToList();
        var item = CatchUpState.Items.FirstOrDefault(i => i.IsConversations);
        var actions = new List<UIElement>();
        // Mac fase 4b: both open the run as one step in the main window, with its progress and the processing window.
        var backup = UI.Button(Loc.T("Respaldar ahora"), () => ConversationsRun.BackUp(state, shell), glyph: Glyphs.Conversations);
        backup.IsEnabled = status is not null && ConversationsRun.CanBackUp(state) && !state.Busy;
        actions.Add(backup);
        var export = LibraryKit.IconButton("\uEDE1", Loc.T("Exportar historial a un SSD de trabajo…"), () => _ = ConversationsRun.ExportAsync(state, shell));
        export.IsEnabled = status is not null && state.Calls.IsLive && !state.Busy && CatchUpState.Run is not { Stage: RunStage.Applying };
        actions.Add(export);
        if (item is not null) actions.Add(UI.Button(Loc.T("Poner al día"), () => Open(state, shell, (CatchUpItem[])[item], Loc.T("Conversaciones")), prominent: true));
        var rows = new List<Func<UIElement>>();
        if (item is not null) rows.Add(() => Row(Glyphs.Conversations, "warning", item.Title, item.Detail));
        var archive = J.S(status, "settings", "archive");
        UIElement? note = status is null ? null
            : Line(archive.Length > 0 ? Loc.F("{0} colecciones · respaldo en {1}", collections.Count, archive) : Loc.F("{0} colecciones", collections.Count));
        return new PanelBody(Loc.T("Conversaciones"), rows.Count, actions, rows, Loc.T("Conversaciones al día."), note);
    }

    // ----- Tandas -----

    /// <summary>
    /// Tandas: <see cref="MusicPanel"/> reviews, copies and backs up (with «Destinos de música»), drawn again when it
    /// says it changed. While it reads, or where the engine does not apply them, the batches are listed read only.
    /// </summary>
    static PanelBody Music(MainWindow shell)
    {
        var batches = CatchUpState.Batches ?? Array.Empty<JsonNode?>();
        UIElement Full()
        {
            var host = new Border();
            void Draw() => host.Child = MusicPanel.Build(shell.State, shell) ?? Summary();
            void OnChanged() => host.DispatcherQueue.TryEnqueue(Draw);
            host.Loaded += (_, _) => { MusicPanel.Changed += OnChanged; Draw(); };
            host.Unloaded += (_, _) => MusicPanel.Changed -= OnChanged;
            Draw();
            return host;
        }
        UIElement Summary() => UI.Column(Space.S4, batches.Select(batch => (UIElement)Row("\uE8D6", "muted",
            J.S(batch, "name") is { Length: > 0 } name ? name : CatchUpItems.LastName(J.S(batch, "folder")),
            Loc.F("{0} archivos · {1}", J.Arr(batch, "files").Count, J.S(batch, "state")))).ToArray());
        return new PanelBody(Loc.T("Tandas"), batches.Count, (UIElement[])[UI.Button(Loc.T("Ver en Flujos"), () => shell.Navigate("flows"))], (Func<UIElement>[])[Full], Loc.T("Sin tandas por revisar."));
    }
}
