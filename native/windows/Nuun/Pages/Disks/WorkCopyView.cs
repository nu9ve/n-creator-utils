using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Disks;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Pages.Library;
using Nuun.Ui;

namespace Nuun.Pages.Disks;

/// <summary>
/// «Copiar al otro disco…» (SuiteFlowsView.swift `WorkCopySheet`): a verified copy between two work disks. It keeps paths
/// and dates, leaves a receipt on both disks and deletes nothing. What to copy comes from the source disk's indexes
/// (`volume_apps`): nüün's projects and the roots other apps declare, or a folder chosen by hand. `work_copy_plan` reviews,
/// `work_copy_apply` copies and verifies the same reviewed plan; both report through `action_progress`.
/// </summary>
public static class WorkCopyView
{
    static string source = "";
    static string destination = "";
    static readonly HashSet<string> chosen = new(StringComparer.Ordinal);
    static bool update;
    static JsonNode? apps;
    static bool loadingApps;
    static JsonNode? plan;
    static JsonNode? done;
    static string failure = "";
    static bool copyFailed;
    /// <summary>`review` or `copy` while one runs, with its record.</summary>
    static string running = "";
    static ActionRecord record = ActionRecord.Unknown;
    /// <summary>The suite's `work_copy_changed` suggestions, read once per visit to offer them as a start.</summary>
    static IReadOnlyList<JsonNode?>? suggestions;

    /// <summary>Opens the copy prefilled with a `work_copy_changed` suggestion (`source.root`, `destination.root`, `paths[].path`).</summary>
    public static void Open(AppState state, MainWindow shell, JsonNode suggestion)
    {
        Reset();
        Use(state, suggestion);
        DisksModel.Screen = DisksScreen.Copy;
        shell.ShowLibrary("disks");
        DisksModel.Notify();
    }

    static void Use(AppState state, JsonNode? suggestion)
    {
        destination = J.S(suggestion, "destination", "root");
        update = J.OptionalBool(suggestion, "update") ?? true;
        chosen.Clear();
        foreach (var changed in J.Arr(suggestion, "paths"))
            if (J.S(changed, "path") is { Length: > 0 } path) chosen.Add(path);
        SetSource(state, J.S(suggestion, "source", "root"), keepChosen: true);
    }

    static void Reset()
    {
        source = destination = failure = running = "";
        chosen.Clear();
        update = false;
        apps = plan = done = null;
        copyFailed = loadingApps = false;
        suggestions = null;
        record = ActionRecord.Unknown;
    }

    static bool InFlight => running.Length > 0;

    public static (UIElement Content, UIElement? Footer) Build(AppState state, MainWindow shell)
    {
        var back = UI.Button(Loc.T("Discos"), Close, glyph: "\uE72B");
        back.IsEnabled = !InFlight;
        var column = UI.Column(Space.S12, PageHeader.Build(Loc.T("Copiar al otro disco"),
            Loc.T("Copia verificada entre dos discos de trabajo: conserva rutas y fechas, deja un recibo en los dos discos y no borra nada."), back));
        if (!state.Calls.IsLive)
        {
            column.Children.Add(Banner.Build(BannerTone.Info, LibraryKit.NoEngine));
            return (column, null);
        }
        if (running.Length > 0)
        {
            column.Children.Add(Progress());
            return (column, null);
        }
        if (suggestions is null && source.Length == 0) _ = LoadSuggestionsAsync(state);
        if (source.Length == 0 && suggestions is { Count: > 0 } offered) column.Children.Add(Suggested(state, offered));

        column.Children.Add(Disk(state, shell, Loc.T("Desde"), Loc.T("Elegir el disco desde"), source, path => SetSource(state, path, keepChosen: false)));
        column.Children.Add(Disk(state, shell, Loc.T("Hacia"), Loc.T("Elegir el disco hacia"), destination, path => { destination = path; plan = null; DisksModel.Notify(); }));
        if (apps is { } read) column.Children.Add(Candidates(state, shell, read));
        else if (loadingApps)
            column.Children.Add(UI.Row(Space.S8, LibraryKit.Spinner(), UI.Text(Loc.T("Leyendo los índices del disco…"), TextRole.Muted, 12)));
        if (plan is { } reviewed && done is null) column.Children.Add(Review(reviewed));
        if (done is { } receipt) column.Children.Add(Result(receipt));
        if (failure.Length > 0) column.Children.Add(Banner.Build(BannerTone.Warning, failure));
        return (column, Footer(state, shell));
    }

    static void Close()
    {
        if (InFlight) return;
        Reset();
        DisksModel.Screen = DisksScreen.Map;
        DisksModel.Notify();
    }

    static UIElement Footer(AppState state, MainWindow shell)
    {
        var close = UI.Button(done is null ? Loc.T("Cancelar") : Loc.T("Cerrar"), Close);
        var buttons = new List<UIElement>();
        if (done is null)
        {
            if (plan is { } reviewed)
                // After a failed copy the same reviewed plan is tried again; nothing verified is copied twice.
                buttons.Add(UI.Button(copyFailed ? Loc.T("Reintentar") : Loc.T("Copiar y verificar"), () => _ = ApplyAsync(state, shell, reviewed), prominent: true));
            else
            {
                var review = UI.Button(Loc.T("Revisar"), () => _ = ReviewAsync(state, shell), prominent: true);
                review.IsEnabled = chosen.Count > 0 && source.Length > 0 && destination.Length > 0;
                buttons.Add(review);
            }
        }
        var row = UI.Columns((new Border(), new GridLength(1, GridUnitType.Star)), (UI.Row(Space.S8, [close, .. buttons]), GridLength.Auto));
        return UI.Surface(SurfaceKind.Panel, row, Space.S12);
    }

    // ----- Choosing -----

    static async Task LoadSuggestionsAsync(AppState state)
    {
        suggestions = [];
        try
        {
            var read = await state.Calls.ReadAsync("suite_suggestions", new JsonObject());
            var list = J.Arr(read, "suggestions").Count > 0 ? J.Arr(read, "suggestions") : J.Arr(read);
            suggestions = list.Where(s => J.S(s, "flow") == "work_copy_changed").Select(J.Copy).ToList();
        }
        catch (EngineFailure) { }
        if (suggestions.Count > 0) DisksModel.Notify();
    }

    static UIElement Suggested(AppState state, IReadOnlyList<JsonNode?> offered)
    {
        var column = UI.Column(Space.S4, UI.Text(Loc.T("Trabajo nuevo o cambiado entre discos"), TextRole.Label));
        foreach (var suggestion in offered)
        {
            var from = J.S(suggestion, "source", "label");
            var to = J.S(suggestion, "destination", "label");
            var line = Loc.F("{0} → {1} · {2} archivos · {3}", (from.Length > 0 ? from : J.S(suggestion, "source", "root")), (to.Length > 0 ? to : J.S(suggestion, "destination", "root")), J.I(suggestion, "count"), DiskTargets.Bytes(J.D(suggestion, "bytes")));
            var use = UI.Button(Loc.T("Usar"), () => { Use(state, suggestion); DisksModel.Notify(); });
            column.Children.Add(UI.Columns((UI.Text(line, TextRole.Body, 12), new GridLength(1, GridUnitType.Star)), (use, GridLength.Auto)));
        }
        return UI.Surface(SurfaceKind.Group, column, Space.S12);
    }

    static UIElement Disk(AppState state, MainWindow shell, string label, string pickName, string path, Action<string> set)
    {
        var shown = UI.Text(path.Length == 0 ? Loc.T("Sin elegir") : path, path.Length == 0 ? TextRole.Muted : TextRole.Body);
        shown.TextTrimming = TextTrimming.CharacterEllipsis;
        // The registered work disks that are connected, then any folder: a work disk's root is what the plan expects.
        var pick = LibraryKit.MenuButton(Loc.T("Elegir disco…"), "\uEDA2", pickName, menu =>
        {
            foreach (var volume in state.Volumes.Where(v => v.Role == VolumeRole.Work && v.Online && v.Root.Length > 0))
            {
                var root = volume.Root;
                menu.Items.Add(LibraryKit.Item($"{volume.Name} · {root}", () => set(root), "\uEDA2"));
            }
            if (menu.Items.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(LibraryKit.Item(Loc.T("Otra carpeta…"), () => _ = PickAsync(shell, set), "\uE8B7"));
        });
        pick.IsEnabled = !InFlight;
        return UI.Columns((UI.Text(label, TextRole.Label), new GridLength(60)), (shown, new GridLength(1, GridUnitType.Star)), (pick, GridLength.Auto));
    }

    static async Task PickAsync(MainWindow shell, Action<string> set)
    {
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add("*");
        LibraryKit.Own(picker, shell);
        if (await picker.PickSingleFolderAsync() is { } folder) set(folder.Path);
    }

    static void SetSource(AppState state, string path, bool keepChosen)
    {
        source = path;
        if (!keepChosen) chosen.Clear();
        plan = done = null;
        DisksModel.Notify();
        if (path.Length > 0) _ = LoadAppsAsync(state);
    }

    static async Task LoadAppsAsync(AppState state)
    {
        var asked = source;
        failure = "";
        apps = null;
        loadingApps = true;
        DisksModel.Notify();
        try
        {
            var read = J.Copy(await state.Calls.ReadAsync("volume_apps", new JsonObject { ["root"] = asked }));
            if (asked == source) apps = read;
        }
        catch (EngineFailure engine) { if (asked == source) failure = EngineWrites.Explain(engine); }
        if (asked == source) loadingApps = false;
        DisksModel.Notify();
    }

    static UIElement Candidates(AppState state, MainWindow shell, JsonNode read)
    {
        var column = UI.Column(Space.S8, UI.Text(Loc.T("Qué copiar"), TextRole.Heading, 15));
        var projects = WorkCopy.Projects(read);
        if (projects.Count > 0)
            column.Children.Add(UI.Text(Loc.F("Proyectos de nüün en este disco · índice del {0}", projects[0].Indexed), TextRole.Muted, 12));
        foreach (var project in projects)
        {
            var paths = project.Paths;
            var lines = UI.Column(Space.S2, UI.Text(project.Title),
                Wrapped($"{string.Join(" · ", paths)} · {DiskTargets.Bytes(project.Bytes)}"));
            if (project.IncludesMissionMetadata) lines.Children.Add(Wrapped(Loc.T("Incluye el historial de misiones y el mapa de fotos.")));
            column.Children.Add(Check(lines, paths.All(chosen.Contains), on =>
            {
                if (on) chosen.UnionWith(paths); else chosen.ExceptWith(paths);
            }, project.Title));
        }
        var roots = WorkCopy.Roots(read);
        if (roots.Count == 0 && projects.Count == 0)
            column.Children.Add(Wrapped(Loc.T("Las apps de este disco no declaran carpetas en su índice. Puedes elegir una carpeta a mano.")));
        foreach (var root in roots)
        {
            var path = root.Path;
            column.Children.Add(Check(UI.Column(Space.S2, UI.Text(path), Wrapped(root.Note)), chosen.Contains(path), on =>
            {
                if (on) chosen.Add(path); else chosen.Remove(path);
            }, path));
        }
        foreach (var path in chosen.Where(p => roots.All(r => r.Path != p) && projects.All(pr => !pr.Paths.Contains(p))).Order(StringComparer.Ordinal).ToList())
        {
            var remove = UI.Button(Loc.T("Quitar"), () => { chosen.Remove(path); plan = null; DisksModel.Notify(); });
            remove.IsEnabled = !InFlight;
            column.Children.Add(UI.Columns((UI.Row(Space.S8, UI.Icon(Glyphs.Folder, 14, "muted"), UI.Text(path)), new GridLength(1, GridUnitType.Star)), (remove, GridLength.Auto)));
        }
        var other = UI.Button(Loc.T("Otra carpeta…"), () => _ = PickAsync(shell, folder =>
        {
            if (WorkCopy.Relative(source, folder) is { Length: > 0 } relative) { chosen.Add(relative); plan = null; failure = ""; }
            else failure = Loc.T("Esa carpeta no está en el disco de origen");
            DisksModel.Notify();
        }), glyph: "\uE8F4");
        other.IsEnabled = !InFlight && source.Length > 0;
        column.Children.Add(other);
        column.Children.Add(Check(UI.Column(Space.S2, UI.Text(Loc.T("Actualizar lo que cambió")),
            Wrapped(Loc.T("Si un archivo ya está en el destino con otro contenido, lo reemplaza después de verificar la copia y guarda la versión anterior en la carpeta de nüün de ese disco. Sin esto, el plan se detiene."))),
            update, on => update = on, Loc.T("Actualizar lo que cambió")));
        return column;
    }

    /// <summary>A checkbox whose change drops the reviewed plan (what to copy changed).</summary>
    static CheckBox Check(UIElement content, bool on, Action<bool> set, string name)
    {
        var box = new CheckBox { Content = content, IsChecked = on, IsEnabled = !InFlight };
        AutomationProperties.SetName(box, name);
        box.Checked += (_, _) => { set(true); plan = null; DisksModel.Notify(); };
        box.Unchecked += (_, _) => { set(false); plan = null; DisksModel.Notify(); };
        return box;
    }

    static TextBlock Wrapped(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.TextWrapping = TextWrapping.Wrap;
        return block;
    }

    // ----- Review and copy -----

    static UIElement Review(JsonNode reviewed)
    {
        var column = UI.Column(Space.S4, UI.Text(Loc.T("Plan revisado"), TextRole.Heading, 15),
            UI.Text(Loc.F("{0} archivos · {1} por copiar · {2} ya están iguales", J.I(reviewed, "file_count"), DiskTargets.Bytes(J.D(reviewed, "bytes")), J.I(reviewed, "adopt", "files"))));
        if (J.D(reviewed, "replace", "files") > 0)
        {
            var changed = UI.Colored(Loc.F("{0} cambiaron y se actualizan; su versión anterior queda en la carpeta de nüün del destino.", J.I(reviewed, "replace", "files")), "warning", 12);
            changed.TextWrapping = TextWrapping.Wrap;
            column.Children.Add(changed);
        }
        var projects = J.Strings(reviewed, "context", "projects")
            .Select(key => J.S(reviewed, "context", "titles", key) is { Length: > 0 } title ? title : key).ToList();
        if (projects.Count > 0) column.Children.Add(UI.Text(Loc.F("Proyectos: {0}", string.Join(", ", projects)), TextRole.Body, 12));
        var carried = J.Arr(reviewed, "carried").Select(c => J.S(c, "app")).Where(a => a.Length > 0).Distinct().Order(StringComparer.Ordinal).ToList();
        if (carried.Count > 0)
            column.Children.Add(Wrapped(Loc.F("Lleva una copia exacta de los índices de {0} en la carpeta de nüün del destino, para que esa app registre la copia sin volver a calcular hashes.", string.Join(", ", carried))));
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }

    static UIElement Result(JsonNode receipt)
    {
        var column = UI.Column(Space.S4,
            UI.Row(Space.S8, UI.Icon("\uE73E", 16, "success"), UI.Colored(Loc.T("Copia verificada"), "success", 15, strong: true)),
            UI.Text(Loc.F("{0} copiados · {1} actualizados · {2} ya estaban iguales", J.I(receipt, "receipt", "copied"), J.I(receipt, "receipt", "replaced"), J.I(receipt, "receipt", "adopted"))));
        var reused = J.I(receipt, "receipt", "reused");
        if (reused > 0) column.Children.Add(UI.Text(Loc.F("{0} archivos reconocidos por recibo previo", reused), TextRole.Muted, 12));
        var relative = J.S(receipt, "receipt", "path");
        var where = UI.Text(Loc.F("Recibo en los dos discos: {0}", relative), TextRole.Body, 12);
        where.IsTextSelectionEnabled = true;
        column.Children.Add(where);
        if (relative.Length > 0)
        {
            var file = Path.Combine(destination, relative.Replace('/', Path.DirectorySeparatorChar));
            if (File.Exists(file))
            {
                var show = new HyperlinkButton { Content = Loc.T("Ver el recibo"), Padding = new Thickness(0) };
                show.Click += (_, _) => LibraryKit.Reveal(file);
                column.Children.Add(show);
            }
        }
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }

    static UIElement Progress()
    {
        var copying = running == "copy";
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Height = 6, IsIndeterminate = record.Fraction is null };
        if (record.Fraction is { } fraction) bar.Value = fraction;
        AutomationProperties.SetName(bar, copying ? Loc.T("Avance de la copia") : Loc.T("Avance de la revisión"));
        var reusedFiles = J.I(plan, "adopt", "reused");
        var note = !copying
            ? Loc.T("nüün compara lo que ya está en el destino. Lo que un recibo verificó y conserva su tamaño y fecha no se vuelve a leer.")
            : reusedFiles > 0
                ? Loc.F("El recibo anterior cubre {0} archivos. Mantén conectados ambos discos.", reusedFiles)
                : Loc.T("Mantén conectados ambos discos hasta que aparezca el recibo.");
        var column = UI.Column(Space.S8, UI.Text(copying ? Loc.T("Copiando y verificando") : Loc.T("Revisando la copia"), TextRole.Heading, 15),
            bar, UI.Text(record.Line(false), TextRole.Muted, 12));
        if (record.Current is { } current) column.Children.Add(UI.Text(current, TextRole.Body, 12));
        foreach (var line in record.Log.TakeLast(6)) column.Children.Add(UI.Text(line.Text, TextRole.Mono));
        column.Children.Add(Wrapped(note));
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }

    static async Task ReviewAsync(AppState state, MainWindow shell)
    {
        if (InFlight || apps is null && chosen.Count == 0) return;
        var progressId = ActionRun.NewProgressId("work-copy-review");
        var paths = WorkCopy.Outermost(chosen.Concat(WorkCopy.MissionMetadata(apps, chosen)));
        var parameters = new JsonObject
        {
            ["source"] = source, ["destination"] = destination, ["paths"] = J.Array(paths),
            ["update"] = update, ["progress_id"] = progressId,
        };
        failure = "";
        var answer = await RunAsync(state, shell, "review", progressId, () => state.Calls.WriteAsync("work_copy_plan", parameters));
        if (answer.Failure is { } engine)
            failure = engine.Code == "destination_conflict"
                ? Loc.T("Hay archivos distintos con el mismo nombre en el destino. Marca «Actualizar lo que cambió» para reemplazarlos guardando su versión anterior, o elige otra carpeta.")
                : EngineWrites.Explain(engine);
        else plan = answer.Value;
        DisksModel.Notify();
    }

    static async Task ApplyAsync(AppState state, MainWindow shell, JsonNode reviewed)
    {
        if (InFlight) return;
        var id = J.S(reviewed, "id");
        var parameters = new JsonObject { ["plan_id"] = id, ["digest"] = J.Copy(J.At(reviewed, "digest")) };
        failure = "";
        copyFailed = false;
        var answer = await RunAsync(state, shell, "copy", id, () => state.Calls.WriteAsync("work_copy_apply", parameters));
        if (answer.Failure is { } engine)
        {
            failure = EngineWrites.Explain(engine);
            if (engine.Code is "source_changed" or "destination_changed" or "destination_conflict") plan = null;
            else copyFailed = true;
        }
        else
        {
            done = answer.Value;
            var to = destination.TrimEnd('\\', '/');
            var name = Path.GetFileName(to) is { Length: > 0 } leaf ? leaf : to;
            Platform.Notifier.Show(Loc.T("Copia verificada"), Loc.F("{0} archivos copiados a {1}, con recibo en los dos discos.", J.I(done, "receipt", "copied"), name), "library:disks");
        }
        DisksModel.Notify();
    }

    /// <summary>
    /// One write with its record read every half second (`action_progress`), the taskbar following the fraction and the
    /// state's operation marked so other writes wait. Returns the answer or the failure, never throws an engine failure.
    /// </summary>
    static async Task<(JsonNode? Value, EngineFailure? Failure)> RunAsync(AppState state, MainWindow shell, string kind, string progressId,
        Func<Task<JsonNode?>> write)
    {
        running = kind;
        record = ActionRecord.Unknown;
        Platform.TaskbarProgress.Set(shell, double.NaN);
        DisksModel.Notify();
        using var watching = new CancellationTokenSource();
        var watch = WatchAsync(state, shell, progressId, watching.Token);
        JsonNode? value = null;
        EngineFailure? failed = null;
        var problem = await state.OperateAsync(kind == "copy" ? Loc.T("Copiando y verificando entre discos") : Loc.T("Revisando la copia entre discos"), async () =>
        {
            try { value = J.Copy(await write()); }
            catch (EngineFailure engine) { failed = engine; }
        });
        watching.Cancel();
        await watch;
        running = "";
        Platform.TaskbarProgress.Set(shell, null);
        if (failed is null && problem is not null) failed = new EngineFailure("failed", problem);
        return (value, failed);
    }

    static async Task WatchAsync(AppState state, MainWindow shell, string progressId, CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            try { await Task.Delay(500, token); }
            catch (OperationCanceledException) { return; }
            try
            {
                record = ActionRecord.Parse(J.Copy(await state.Calls.ReadAsync("action_progress", new JsonObject { ["progress_id"] = progressId }, token)));
                Platform.TaskbarProgress.Set(shell, record.Fraction ?? double.NaN);
                DisksModel.Notify();
            }
            catch (EngineFailure) { }
            catch (OperationCanceledException) { return; }
        }
    }
}
