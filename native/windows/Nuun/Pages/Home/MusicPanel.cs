using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Disks;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Pages.Disks;
using Nuun.Pages.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Home;

/// <summary>
/// Tandas en Descargas (HomeQuick.swift `MusicQuickPanel`, HomeCatchup.swift): each folder of audio in Downloads, each
/// transfer left unfinished, and the backup of the music SSD's working folder, with «Destinos de música». A batch shows
/// its reviewed plan (`download_batch_plan`) before anything moves; applying copies to the SSD and verifies
/// (`download_batch_apply`), then the verified local tracks go to the Recycle Bin and the engine records it
/// (`download_batch_released`). The backup is `download_batch_archive_plan`/`_apply`: one way and incremental.
/// The engine declares these writes only on macOS for now: here they show disabled with that reason until
/// `engine_info.writes` has them, and the batches are still seen.
/// </summary>
public static class MusicPanel
{
    const string BackupKey = "music-backup";
    static IReadOnlyList<JsonNode?>? batches;
    static IReadOnlyList<JsonNode?> history = [];
    static bool notPorted;
    static bool loading;
    static string status = "";
    /// <summary>The plan read for one row (`music:NAME` or the backup), and the row whose review is open.</summary>
    static readonly Dictionary<string, JsonNode?> plans = new(StringComparer.Ordinal);
    static readonly Dictionary<string, string> outcomes = new(StringComparer.Ordinal);
    static string reviewing = "";
    static string applying = "";
    static ActionRecord record = ActionRecord.Unknown;
    static IReadOnlySet<string> writes = new HashSet<string>();
    static MusicDestinations? destinations;

    /// <summary>Raised when what the panel shows changed: Inicio calls <see cref="Build"/> again.</summary>
    public static event Action? Changed;

    static void Notify() => Changed?.Invoke();

    static MusicDestinations Destinations => destinations ??= MusicDestinations.Parse(Storage.Read(MusicDestinations.FileName));

    static void Save()
    {
        Storage.Write(MusicDestinations.FileName, Destinations.Serialize());
        // A plan read for other destinations is not the one to apply.
        plans.Clear();
        Notify();
    }

    /// <summary>
    /// The panel, or null when there is nothing to show: no engine, the engine does not answer `download_batches` here
    /// (`not_ported`), nothing in Downloads, nothing unfinished and no backup owed. The first call starts the read and
    /// answers null; <see cref="Changed"/> says when to build again.
    /// </summary>
    public static UIElement? Build(AppState state, MainWindow shell)
    {
        if (!state.Calls.IsLive || notPorted) return null;
        if (batches is not { } found)
        {
            if (!loading) _ = RefreshAsync(state);
            return null;
        }
        var unfinished = MusicDestinations.Unfinished(history)
            .Where(h => found.All(b => J.S(b, "name") != J.S(h, "batch"))).ToList();
        var owed = MusicDestinations.OnlyOnWork(history);
        var backupPending = plans.ContainsKey(BackupKey) || owed.Batches > 0;
        if (found.Count == 0 && unfinished.Count == 0 && !backupPending) return null;

        var column = UI.Column(Space.S8, Header(state, shell, unfinished.Count, backupPending));
        if (Destinations.Work.Length == 0)
        {
            var choose = new HyperlinkButton { Content = Loc.T("Elige el SSD de música para que las tandas entren en «Poner al día»"), Padding = new Thickness(0), FontSize = 12 };
            choose.Click += (_, _) => { pendingFlyout = true; Notify(); };
            column.Children.Add(choose);
        }
        if (!CanApply("download_batch_apply"))
            column.Children.Add(Note(Loc.T("Copiar tandas al SSD y respaldarlas todavía no corre en Windows: el motor sólo lo declara en macOS. Aquí se ven y se revisan.")));
        if (applying.Length > 0) column.Children.Add(Progress());
        foreach (var batch in found) column.Children.Add(BatchRow(state, shell, batch));
        foreach (var batch in unfinished) column.Children.Add(UnfinishedRow(state, shell, batch));
        if (backupPending) column.Children.Add(BackupRow(state, shell, owed));
        if (status.Length > 0) column.Children.Add(Note(status));
        return UI.Surface(SurfaceKind.Panel, column, Space.S12);
    }

    /// <summary>`download_batches` and `download_batch_history`, then the backup probed with both disks here.</summary>
    public static async Task RefreshAsync(AppState state)
    {
        if (!state.Calls.IsLive || loading) return;
        loading = true;
        Notify();
        try
        {
            writes = await DisksModel.WritesAsync(state);
            var found = J.Copy(await state.Calls.ReadAsync("download_batches", new JsonObject()));
            batches = (found as JsonArray)?.ToList() ?? J.Arr(found, "batches");
            history = await HistoryAsync(state);
            // A plan whose folder left Downloads (or was applied) is no longer one to show.
            var names = batches.Select(b => "music:" + J.S(b, "name"))
                .Concat(history.Where(h => J.S(h, "state") != "completed").Select(h => "music:" + J.S(h, "batch"))).ToHashSet(StringComparer.Ordinal);
            foreach (var key in plans.Keys.Where(k => k != BackupKey && !names.Contains(k)).ToList()) plans.Remove(key);
            await ProbeBackupAsync(state);
        }
        catch (EngineFailure failure) when (failure.Code == "not_ported") { notPorted = true; }
        catch (EngineFailure failure) { status = EngineWrites.Explain(failure); batches ??= Array.Empty<JsonNode?>(); }
        finally { loading = false; }
        Notify();
    }

    static async Task<IReadOnlyList<JsonNode?>> HistoryAsync(AppState state)
    {
        try
        {
            var read = J.Copy(await state.Calls.ReadAsync("download_batch_history", new JsonObject()));
            return (read as JsonArray)?.ToList() ?? J.Arr(read, "history");
        }
        catch (EngineFailure) { return []; }
    }

    static bool Online(AppState state, string id) => id.Length > 0 && state.Volumes.Any(v => v.Online && (v.Id == id || v.Name == id));

    static string VolumeName(AppState state, string id) =>
        state.Volumes.FirstOrDefault(v => v.Id == id || v.Name == id)?.Name ?? (id.Length > 0 ? id : Loc.T("sin elegir"));

    static bool CanApply(string method) => writes.Contains(method);

    /// <summary>With both disks here, what is new or changed in the working folder (by size and date); nothing new stores no plan.</summary>
    static async Task ProbeBackupAsync(AppState state)
    {
        var chosen = Destinations;
        if (!Online(state, chosen.Work) || !Online(state, chosen.Archive) || !CanApply("download_batch_archive_plan"))
        {
            plans.Remove(BackupKey);
            return;
        }
        try
        {
            var plan = J.Copy(await state.Calls.WriteAsync("download_batch_archive_plan", chosen.BackupParameters()));
            if (J.S(plan, "digest").Length == 0) plans.Remove(BackupKey); else plans[BackupKey] = plan;
            if (J.D(plan, "unsupported_count") > 0) status = Unsupported(plan);
            if (J.Arr(plan, "archived").Count > 0) history = await HistoryAsync(state);
        }
        catch (EngineFailure failure)
        {
            plans.Remove(BackupKey);
            outcomes[BackupKey] = EngineWrites.Explain(failure);
        }
    }

    static string Unsupported(JsonNode? plan)
    {
        var names = string.Join(", ", J.Strings(plan, "unsupported").Take(3));
        return Loc.F("{0} nombres chocan con otro al cambiar «:» por «_» y se quedan sólo en el SSD: {1}.", J.I(plan, "unsupported_count"), names);
    }

    // ----- Header and destinations -----

    static bool pendingFlyout;

    static UIElement Header(AppState state, MainWindow shell, int unfinished, bool backupPending)
    {
        var parts = new List<string>();
        if (batches is { Count: > 0 } found) parts.Add(Loc.F("{0} en Descargas", found.Count));
        if (unfinished > 0) parts.Add(Loc.F("{0} sin terminar", unfinished));
        if (backupPending) parts.Add(Loc.T("respaldo pendiente"));
        var title = UI.Row(Space.S8, UI.Icon("\uE8D6", 14, "accentText"), UI.Text(Loc.T("Tandas"), TextRole.Heading, 14),
            UI.Text(string.Join(" · ", parts), TextRole.Muted, 12));
        foreach (var child in title.Children.OfType<FrameworkElement>()) child.VerticalAlignment = VerticalAlignment.Center;

        var settings = new NuButton { Content = UI.Icon("\uE9E9", 14) };
        AutomationProperties.SetName(settings, Loc.T("Destinos de música"));
        ToolTipService.SetToolTip(settings, Loc.T("Destinos de música"));
        settings.Flyout = new Flyout { Content = DestinationsForm(state, shell), Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.Bottom };
        settings.IsEnabled = state.Operation is null;
        if (pendingFlyout)
        {
            pendingFlyout = false;
            settings.Loaded += (_, _) => settings.Flyout.ShowAt(settings);
        }
        var refresh = new NuButton { Content = loading ? LibraryKit.Spinner() : (UIElement)UI.Icon("\uE72C", 14) };
        AutomationProperties.SetName(refresh, Loc.T("Actualizar"));
        ToolTipService.SetToolTip(refresh, Loc.T("Actualizar"));
        refresh.IsEnabled = !loading && state.Operation is null;
        refresh.Click += (_, _) => _ = RefreshAsync(state);
        return UI.Columns((title, new GridLength(1, GridUnitType.Star)), (UI.Row(Space.S4, settings, refresh), GridLength.Auto));
    }

    /// <summary>«Destinos de música» (MusicDestinationsForm): the SSD and its folder, the active backup and its folder.</summary>
    static UIElement DestinationsForm(AppState state, MainWindow shell)
    {
        var chosen = Destinations;
        var work = Choice(state, VolumeRole.Work, Loc.T("Disco de trabajo"), chosen.Work, id => { chosen.Work = id; Save(); });
        var workFolder = new TextBox { Header = Loc.T("Carpeta de trabajo"), Text = chosen.WorkFolder, Width = 300 };
        workFolder.LostFocus += (_, _) =>
        {
            var text = workFolder.Text.Trim();
            if (text.Length > 0 && text != chosen.WorkFolder) { chosen.WorkFolder = text; Save(); }
        };
        var archive = Choice(state, VolumeRole.Archive, Loc.T("Respaldo activo"), chosen.Archive, id => { chosen.Archive = id; Save(); });
        var archiveFolder = new TextBox { Header = Loc.T("Carpeta en respaldo"), Text = chosen.ArchiveFolder, Width = 300 };
        archiveFolder.LostFocus += (_, _) =>
        {
            var text = archiveFolder.Text.Trim();
            if (text.Length > 0 && text != chosen.ArchiveFolder) { chosen.ArchiveFolder = text; Save(); }
        };
        // Registering a disk lives in Ajustes → Discos, where its folder is chosen and its identity is checked.
        var add = UI.Button(Loc.T("Añadir disco…"), () => shell.OpenSettings("disks"), glyph: Glyphs.Add);
        return UI.Column(Space.S8, UI.Text(Loc.T("Destinos de música"), TextRole.Heading, 14), work, workFolder, archive, archiveFolder, add);
    }

    static ComboBox Choice(AppState state, VolumeRole role, string title, string selected, Action<string> choose)
    {
        var box = new ComboBox { Header = title, Width = 300 };
        box.Items.Add(new ComboBoxItem { Content = Loc.T("Elegir disco"), Tag = "" });
        foreach (var volume in state.Volumes.Where(v => v.Role == role))
        {
            var id = volume.Id.Length > 0 ? volume.Id : volume.Name;
            box.Items.Add(new ComboBoxItem { Content = volume.Online ? volume.Name : Loc.F("{0} · desconectado", volume.Name), Tag = id });
        }
        box.SelectedItem = box.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == selected) ?? box.Items[0];
        AutomationProperties.SetName(box, title);
        box.SelectionChanged += (_, _) =>
        {
            var id = (box.SelectedItem as ComboBoxItem)?.Tag as string ?? "";
            if (id != selected) choose(id);
        };
        return box;
    }

    // ----- Rows -----

    static UIElement BatchRow(AppState state, MainWindow shell, JsonNode? batch)
    {
        var name = J.S(batch, "name");
        var tracks = J.At(batch, "tracks") is JsonValue ? J.I(batch, "tracks") : J.Arr(batch, "files").Count;
        var key = "music:" + name;
        var online = Online(state, Destinations.Work);
        var detail = Destinations.Work.Length == 0 ? Loc.F("{0} pistas · elige el SSD de música", tracks)
            : online ? Loc.F("{0} pistas → {1}/{2}", tracks, VolumeName(state, Destinations.Work), Destinations.WorkFolder)
            : Loc.F("{0} pistas · {1} no está conectado", tracks, VolumeName(state, Destinations.Work));
        var review = UI.Button(reviewing == key ? Loc.T("Ocultar") : Loc.T("Revisar"), () => Toggle(state, key, () => PlanBatchAsync(state, key, name)));
        review.IsEnabled = online && applying.Length == 0;
        return RowWith(state, shell, key, "\uE8D6", "muted", name, detail, review, false);
    }

    static UIElement UnfinishedRow(AppState state, MainWindow shell, JsonNode? batch)
    {
        var name = J.S(batch, "batch");
        var key = "music:" + name;
        var online = Online(state, Destinations.Work);
        // Its stored review applies again and resumes.
        var review = UI.Button(reviewing == key ? Loc.T("Ocultar") : Loc.T("Revisar"), () =>
        {
            plans[key] = J.Copy(batch);
            Toggle(state, key, null);
        });
        review.IsEnabled = online && applying.Length == 0;
        return RowWith(state, shell, key, "\uE7BA", "warning", name, Loc.T("Sin terminar"), review, true);
    }

    static UIElement BackupRow(AppState state, MainWindow shell, (int Batches, int Tracks) owed)
    {
        var chosen = Destinations;
        var title = Loc.F("Respaldo de {0}", chosen.WorkFolder);
        string? blocked = chosen.Archive.Length == 0 ? Loc.T("Elige el respaldo activo en Destinos de música")
            : !Online(state, chosen.Archive) ? Loc.F("Conecta {0} para respaldar", VolumeName(state, chosen.Archive))
            : !Online(state, chosen.Work) ? Loc.F("Conecta {0} para respaldar", VolumeName(state, chosen.Work))
            : null;
        var detail = blocked ?? (plans.TryGetValue(BackupKey, out var plan) && plan is not null
            ? Loc.F("{0} archivos nuevos o cambiados", J.Arr(plan, "new").Count + J.Arr(plan, "changed").Count)
            : Loc.F("{0} pistas de {1} tandas sólo en el SSD", owed.Tracks, owed.Batches));
        var review = UI.Button(reviewing == BackupKey ? Loc.T("Ocultar") : Loc.T("Revisar"), () => Toggle(state, BackupKey, () => PlanBackupAsync(state)));
        review.IsEnabled = blocked is null && applying.Length == 0;
        return RowWith(state, shell, BackupKey, Glyphs.Disk, blocked is null ? "muted" : "warning", title, detail, review, blocked is not null);
    }

    static UIElement RowWith(AppState state, MainWindow shell, string key, string glyph, string role, string title, string detail,
        UIElement action, bool warning)
    {
        var text = UI.Column(Space.S2, UI.Text(title), warning ? UI.Colored(detail, "warning", 12) : UI.Text(detail, TextRole.Muted, 12));
        var row = UI.Columns((UI.Icon(glyph, 14, role), new GridLength(24)), (text, new GridLength(1, GridUnitType.Star)), (action, GridLength.Auto));
        var column = UI.Column(Space.S4, row);
        if (outcomes.TryGetValue(key, out var outcome) && outcome.Length > 0)
        {
            var line = UI.Colored(outcome, "warning", 12);
            line.TextWrapping = TextWrapping.Wrap;
            line.IsTextSelectionEnabled = true;
            column.Children.Add(line);
        }
        if (reviewing == key) column.Children.Add(Review(state, shell, key));
        return column;
    }

    static void Toggle(AppState state, string key, Func<Task>? plan)
    {
        if (reviewing == key) { reviewing = ""; Notify(); return; }
        reviewing = key;
        outcomes.Remove(key);
        Notify();
        if (plan is not null && (!plans.TryGetValue(key, out var known) || known is null)) _ = PlanAndNotifyAsync(plan);
    }

    static async Task PlanAndNotifyAsync(Func<Task> plan)
    {
        await plan();
        Notify();
    }

    // ----- Plan, review and apply -----

    /// <summary>The batch's plan, read only: nothing moves until it is applied.</summary>
    static async Task PlanBatchAsync(AppState state, string key, string name)
    {
        if (!CanApply("download_batch_plan"))
        {
            outcomes[key] = Loc.T("Revisar una tanda todavía no corre en Windows: el motor sólo lo declara en macOS.");
            return;
        }
        try
        {
            plans[key] = J.Copy(await state.Calls.WriteAsync("download_batch_plan", new JsonObject
            {
                ["batch"] = name, ["work"] = Destinations.Work, ["folder"] = Destinations.WorkFolder,
            }));
        }
        catch (EngineFailure failure) { outcomes[key] = EngineWrites.Explain(failure); }
    }

    static async Task PlanBackupAsync(AppState state)
    {
        if (!CanApply("download_batch_archive_plan"))
        {
            outcomes[BackupKey] = Loc.T("Respaldar la carpeta de música todavía no corre en Windows: el motor sólo lo declara en macOS.");
            return;
        }
        try
        {
            var plan = J.Copy(await state.Calls.WriteAsync("download_batch_archive_plan", Destinations.BackupParameters()));
            if (J.S(plan, "digest").Length == 0)
            {
                plans.Remove(BackupKey);
                reviewing = "";
                status = Loc.F("El respaldo de {0} ya está al día.", Destinations.WorkFolder);
                history = await HistoryAsync(state);
            }
            else plans[BackupKey] = plan;
        }
        catch (EngineFailure failure) { outcomes[BackupKey] = EngineWrites.Explain(failure); }
    }

    static UIElement Review(AppState state, MainWindow shell, string key)
    {
        var backup = key == BackupKey;
        var column = UI.Column(Space.S4);
        if (!plans.TryGetValue(key, out var plan) || plan is null)
        {
            if (!outcomes.ContainsKey(key))
                column.Children.Add(UI.Row(Space.S8, LibraryKit.Spinner(), UI.Text(Loc.T("Leyendo la tanda…"), TextRole.Muted, 12)));
            return Indented(column);
        }
        if (backup)
        {
            column.Children.Add(Selectable($"{J.S(plan, "source")} → {J.S(plan, "folder")}"));
            column.Children.Add(UI.Text(Loc.F("{0} nuevos · {1} cambiados · {2}", J.Arr(plan, "new").Count, J.Arr(plan, "changed").Count, DiskTargets.Bytes(J.D(plan, "bytes"))), TextRole.Body, 12));
            column.Children.Add(Note(Loc.T("Va en un solo sentido: se copia y verifica sólo lo nuevo o cambiado. Una versión anterior se guarda en _nuun/versions y nada que borres en el SSD se borra del respaldo.")));
            var renamed = J.I(plan, "renamed_count");
            if (renamed > 0)
            {
                column.Children.Add(Listing(Loc.F("{0} nombres con «:» se guardan con «_» en el respaldo", renamed), J.Strings(plan, "renamed")));
                column.Children.Add(Note(Loc.T("En el SSD no cambian. El nombre original queda en el manifiesto del respaldo.")));
            }
            if (J.D(plan, "unsupported_count") > 0) column.Children.Add(Note(Unsupported(plan)));
        }
        else
        {
            var files = J.Arr(plan, "files");
            var present = J.I(plan, "existing");
            column.Children.Add(Selectable(J.S(plan, "destination")));
            column.Children.Add(UI.Text(Loc.F("{0} ya presentes · {1} por copiar", present, files.Count - present), TextRole.Body, 12));
            column.Children.Add(Note(Loc.T("Después de verificar el SSD, las pistas revisadas de Descargas irán a la Papelera de reciclaje.")));
            column.Children.Add(Listing(Loc.T("Revisar pistas"), files.Select(file =>
            {
                var original = Path.GetFileName(J.S(file, "source"));
                var destination = Path.GetFileName(J.S(file, "target"));
                return original == destination ? original : $"{original} → {destination}";
            }).ToList()));
        }
        var method = backup ? "download_batch_archive_apply" : "download_batch_apply";
        var apply = UI.Button(backup ? Loc.T("Respaldar") : Loc.T("Copiar al SSD y liberar Descargas"), () => _ = ApplyAsync(state, shell, key), prominent: true, glyph: "\uE8F5");
        apply.IsEnabled = CanApply(method) && applying.Length == 0 && state.Operation is null;
        if (!CanApply(method)) ToolTipService.SetToolTip(apply, Loc.T("Todavía no en Windows: el motor sólo lo declara en macOS."));
        column.Children.Add(UI.Columns((new Border(), new GridLength(1, GridUnitType.Star)), (apply, GridLength.Auto)));
        return Indented(column);
    }

    static UIElement Indented(UIElement content)
    {
        var surface = UI.Surface(SurfaceKind.Well, content, Space.S8);
        surface.Margin = new Thickness(24, 0, 0, 0);
        return surface;
    }

    /// <summary>Applies the plan that was shown (its id and digest), with its record read while it copies.</summary>
    static async Task ApplyAsync(AppState state, MainWindow shell, string key)
    {
        if (applying.Length > 0 || !plans.TryGetValue(key, out var plan) || plan is null) return;
        var backup = key == BackupKey;
        var progressId = ActionRun.NewProgressId("music");
        applying = key;
        record = ActionRecord.Unknown;
        outcomes.Remove(key);
        Platform.TaskbarProgress.Set(shell, double.NaN);
        Notify();
        using var watching = new CancellationTokenSource();
        var watch = WatchAsync(state, shell, progressId, watching.Token);
        var title = backup ? Loc.F("Respaldo de {0}", Destinations.WorkFolder) : key["music:".Length..];
        string? message = null;
        var problem = await state.OperateAsync(Loc.F("Copiando {0}", title), async () =>
        {
            var reviewed = new JsonObject { ["plan_id"] = J.Copy(J.At(plan, "id")), ["digest"] = J.Copy(J.At(plan, "digest")) };
            if (backup)
            {
                reviewed["progress_id"] = progressId;
                var done = await state.Calls.WriteAsync("download_batch_archive_apply", reviewed);
                var copied = J.I(done, "result", "copied") + J.I(done, "result", "adopted");
                message = Loc.F("Respaldo de {0} verificado: {1} archivos.", Destinations.WorkFolder, copied);
                return;
            }
            var parameters = (JsonObject)reviewed.DeepClone();
            parameters["progress_id"] = progressId;
            var verified = J.Copy(await state.Calls.WriteAsync("download_batch_apply", parameters));
            if (J.S(verified, "state") == "releasing")
            {
                // The engine verified the SSD copy and names the tracks it checked just now; the app sends them to
                // the Recycle Bin, one at a time, and the engine records it.
                var failed = new List<string>();
                foreach (var track in J.Arr(verified, "release"))
                {
                    var path = J.S(track, "path");
                    if (!await Task.Run(() => Recycle(path))) failed.Add(Path.GetFileName(path));
                }
                if (failed.Count > 0)
                    throw new EngineFailure("release_incomplete",
                        Loc.F("Copia verificada en el SSD, pero no se pudieron mover a la Papelera de reciclaje: {0}. Vuelve a aplicar la tanda.", string.Join(", ", failed)));
                await state.Calls.WriteAsync("download_batch_released", reviewed);
            }
            message = Loc.T("Tanda verificada en el SSD. Las pistas locales están en la Papelera de reciclaje.");
        });
        watching.Cancel();
        await watch;
        applying = "";
        Platform.TaskbarProgress.Set(shell, null);
        if (problem is not null) outcomes[key] = problem;
        else
        {
            plans.Remove(key);
            reviewing = "";
            status = message ?? "";
            Platform.Notifier.Show(backup ? Loc.T("Música respaldada") : Loc.T("Tanda copiada"), status, "home");
        }
        Notify();
        await RefreshAsync(state);
    }

    static bool Recycle(string path)
    {
        try
        {
            if (!File.Exists(path)) return false;
            Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(path,
                Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
            return true;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException or OperationCanceledException) { return false; }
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
                Notify();
            }
            catch (EngineFailure) { }
            catch (OperationCanceledException) { return; }
        }
    }

    static UIElement Progress()
    {
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Height = 4, IsIndeterminate = record.Fraction is null };
        if (record.Fraction is { } fraction) bar.Value = fraction;
        AutomationProperties.SetName(bar, Loc.T("Avance de la tanda"));
        var column = UI.Column(Space.S4, bar, UI.Text(record.Line(false), TextRole.Muted, 12));
        if (record.Current is { } current) column.Children.Add(UI.Text(current, TextRole.Body, 12));
        return column;
    }

    // ----- Pieces -----

    static TextBlock Note(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.TextWrapping = TextWrapping.Wrap;
        block.IsTextSelectionEnabled = true;
        return block;
    }

    static TextBlock Selectable(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.IsTextSelectionEnabled = true;
        block.TextTrimming = TextTrimming.CharacterEllipsis;
        return block;
    }

    static UIElement Listing(string header, IReadOnlyList<string> lines)
    {
        var list = UI.Column(Space.S2);
        foreach (var line in lines.Take(300)) list.Children.Add(UI.Text(line, TextRole.Body, 12));
        return new Expander
        {
            Header = header, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = new ScrollViewer { Content = list, MaxHeight = 160, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
        };
    }
}
