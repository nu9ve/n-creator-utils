using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Ui;
using static Nuun.Settings.SettingsKit;

namespace Nuun.Settings;

/// <summary>
/// Ajustes → Conversaciones (SuiteFlowsView.swift `ConversationsSettings`): which conversations leave this PC, to which
/// backup disk and when, and the optional working copy. Every «sí» is recorded with its date (`conversations_settings`
/// with `confirm_personal`). On the Mac «Respaldar ahora» and the export run as a step of the main window's run; here,
/// until Windows has that runner for them, they run from this section with the same `action_progress` record
/// (`conversations_run`, `conversations_export_working`), the taskbar and a notification when nüün is not in front.
/// </summary>
static class ConversationsSettings
{
    static JsonNode? status;
    static bool loaded;
    /// <summary>`backup` or `export` while one runs, with its record; the section survives leaving and coming back.</summary>
    static string running = "";
    static ActionRecord record = ActionRecord.Unknown;
    static Outcome? outcome;
    static string exportResult = "";
    static JsonNode? workingPreview;
    static bool checkingWorking;
    static string workingError = "";
    static readonly HashSet<string> exportCollections = new(StringComparer.Ordinal);
    static Action? redraw;

    /// <summary>The last «Respaldar ahora» of this session (U3): the receipts or where it stopped.</summary>
    sealed record Outcome(string Archive, string? Failure, IReadOnlyList<Receipt> Receipts);
    sealed record Receipt(string Title, string Path, int Copied, JsonNode? Working);

    public static UIElement Build(SettingsContext context)
    {
        var host = new Border();
        redrawState = context.State;
        void Render() => host.Child = Compose(context);
        host.Loaded += (_, _) =>
        {
            redraw = Render;
            if (!loaded) _ = LoadAsync(context.State);
        };
        host.Unloaded += (_, _) => { if (redraw == (Action)Render) redraw = null; };
        Render();
        return host;
    }

    static void Redraw() => redraw?.Invoke();

    static async Task LoadAsync(AppState state)
    {
        if (!state.Calls.IsLive) return;
        try { status = J.Copy(await state.Calls.ReadAsync("conversations_status", new JsonObject())); }
        catch (EngineFailure failure) { workingError = EngineWrites.Explain(failure); }
        loaded = true;
        Redraw();
    }

    static UIElement Compose(SettingsContext context)
    {
        var state = context.State;
        var settings = J.At(status, "settings");
        var archive = J.S(settings, "archive");
        var column = UI.Column(Space.S12, Heading(Glyphs.Conversations, "Conversaciones"));
        if (running.Length > 0)
        {
            // While it copies, the action replaces the pane (nu9ve-interaction-v1 §7): stage, files and bytes.
            column.Children.Add(Progress(archive));
            return column;
        }
        column.Children.Add(Body("Respalda el historial de tus agentes (Claude Code, Codex, Claude) en un disco de respaldo, en una carpeta por dispositivo. Nunca credenciales, ajustes ni cachés. Nada sale de este equipo sin que lo decidas aquí."));
        if (NoEngine(state) is { } none) { column.Children.Add(none); return column; }
        if (!loaded)
        {
            column.Children.Add(UI.Row(Space.S8, Pages.Library.LibraryKit.Spinner(), UI.Text("Leyendo el historial…", TextRole.Muted, 12)));
            return column;
        }

        // The backup disk: choosing another one is a new decision.
        var disk = new ComboBox { Header = "Disco de respaldo", MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left };
        disk.Items.Add(new ComboBoxItem { Content = "Sin elegir", Tag = "" });
        foreach (var volume in state.Volumes.Where(v => v.Role == VolumeRole.Archive))
            disk.Items.Add(new ComboBoxItem { Content = volume.Name, Tag = volume.Name });
        disk.SelectedItem = disk.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == archive) ?? disk.Items[0];
        AutomationProperties.SetName(disk, "Disco de respaldo");
        disk.SelectionChanged += (_, _) =>
        {
            var name = (disk.SelectedItem as ComboBoxItem)?.Tag as string ?? "";
            if (name == archive) return;
            _ = SettingsAsync(context, new JsonObject { ["archive"] = name.Length == 0 ? null : name, ["confirm_personal"] = true });
        };
        column.Children.Add(disk);
        column.Children.Add(Caption($"En {J.S(settings, "base")}/<colección>/<dispositivo>/. Cambiar de disco cuenta como una decisión nueva."));
        foreach (var collection in J.Arr(status, "collections")) column.Children.Add(Row(context, collection, archive));

        column.Children.Add(Schedule(context, settings));
        column.Children.Add(Working(context));

        var collections = J.Arr(status, "collections");
        var now = UI.Button(outcome?.Failure is not null ? "Reintentar" : "Respaldar ahora", () => _ = BackupAsync(context), prominent: true);
        now.IsEnabled = state.Operation is null && archive.Length > 0 && collections.Any(c => J.S(c, "decided_at").Length > 0);
        column.Children.Add(UI.Columns((new Border(), new GridLength(1, GridUnitType.Star)), (now, GridLength.Auto)));
        if (outcome is { } last) column.Children.Add(OutcomeView(last));

        column.Children.Add(UI.Rule());
        column.Children.Add(Export(context));
        return column;
    }

    // ----- Collections and schedule -----

    static UIElement Row(SettingsContext context, JsonNode? collection, string archive)
    {
        var id = J.S(collection, "id");
        var title = J.S(collection, "title");
        var decided = J.S(collection, "decided_at").Length > 0;
        var box = new CheckBox
        {
            Content = UI.Column(Space.S2, UI.Text(title), UI.Text(CollectionCaption(collection), TextRole.Muted, 12)),
            IsChecked = decided,
            IsEnabled = J.B(collection, "present") && archive.Length > 0 && context.State.Operation is null,
        };
        AutomationProperties.SetName(box, title);
        box.Checked += async (_, _) =>
        {
            if (decided) return;
            // Personal history leaves this PC only after this «sí», recorded with its date.
            var yes = await SkinDialog.ConfirmAsync(context.XamlRoot, $"¿Respaldar {title} en {archive}?",
                "Tus conversaciones son personales. Su historial saldrá de este equipo hacia ese disco, en la carpeta de este dispositivo, cada vez que respaldes. Puedes quitarlo cuando quieras; lo ya copiado se queda en el disco.",
                "Sí, respaldar");
            if (yes) await SettingsAsync(context, new JsonObject { ["collections"] = new JsonObject { [id] = true }, ["confirm_personal"] = true });
            else Redraw();
        };
        box.Unchecked += (_, _) =>
        {
            if (decided) _ = SettingsAsync(context, new JsonObject { ["collections"] = new JsonObject { [id] = false } });
        };
        UIElement due = J.B(collection, "due") ? UI.Colored("Toca respaldar", "warning", 12) : new Border();
        return UI.Columns((box, new GridLength(1, GridUnitType.Star)), (due, GridLength.Auto));
    }

    static string CollectionCaption(JsonNode? collection)
    {
        if (!J.B(collection, "present")) return "No está en este equipo";
        var parts = new List<string> { $"{J.I(collection, "history", "files")} archivos · {Nuun.Core.Shell.Presentation.Bytes((long)J.D(collection, "history", "bytes"))}" };
        var decided = J.S(collection, "decided_at");
        if (decided.Length > 0) parts.Add($"decidido el {Day(decided)}");
        var last = J.S(collection, "backup", "updated_at");
        parts.Add(last.Length == 0 ? "nunca respaldado" : $"último respaldo {Day(last)}");
        return string.Join(" · ", parts);
    }

    static string Day(string iso) => iso.Length > 10 ? iso[..10] : iso;

    static UIElement Schedule(SettingsContext context, JsonNode? settings)
    {
        var mode = J.S(settings, "schedule", "mode");
        var days = Math.Max(1, J.I(settings, "schedule", "every_days"));
        var when = new ComboBox { Header = "Cuándo", MinWidth = 140 };
        foreach (var (key, title) in new[] { ("manual", "A pedido"), ("suggest", "Sugerir"), ("auto", "Automático") })
            when.Items.Add(new ComboBoxItem { Content = title, Tag = key });
        when.SelectedItem = when.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == mode) ?? when.Items[0];
        AutomationProperties.SetName(when, "Cuándo respaldar");
        when.SelectionChanged += (_, _) =>
        {
            var chosen = (when.SelectedItem as ComboBoxItem)?.Tag as string ?? "manual";
            if (chosen != mode)
                _ = SettingsAsync(context, new JsonObject { ["schedule"] = new JsonObject { ["mode"] = chosen, ["every_days"] = days } });
        };
        var every = new NumberBox
        {
            Header = "Cada cuántos días", Minimum = 1, Maximum = 365, Value = days, SmallChange = 1,
            SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, IsEnabled = mode is "suggest" or "auto", MinWidth = 140,
        };
        AutomationProperties.SetName(every, "Cada cuántos días");
        every.ValueChanged += (box, args) =>
        {
            if (double.IsNaN(args.NewValue)) return;
            var chosen = (int)Math.Clamp(Math.Round(args.NewValue), 1, 365);
            if (chosen != days)
                _ = SettingsAsync(context, new JsonObject { ["schedule"] = new JsonObject { ["mode"] = mode, ["every_days"] = chosen } });
        };
        var row = UI.Row(Space.S12, when, every);
        return row;
    }

    static async Task SettingsAsync(SettingsContext context, JsonObject parameters)
    {
        var state = context.State;
        if (await context.RunAsync("Guardando la decisión de conversaciones", () => state.Calls.WriteAsync("conversations_settings", parameters)))
            await LoadAsync(state);
        else Redraw();
    }

    // ----- Working copy -----

    static UIElement Working(SettingsContext context)
    {
        var state = context.State;
        var working = J.At(status, "working");
        var column = UI.Column(Space.S8, Subheading("Copia de trabajo"));
        var decidedAt = J.S(working, "decided_at");
        if (decidedAt.Length == 0)
            column.Children.Add(Caption("Opcional: después de cada respaldo, una copia verificada con la misma forma en un disco de trabajo o una carpeta de análisis, para que nove la lea en sitio."));
        else
        {
            var where = UI.Row(Space.S8, UI.Icon("\uE73E", 14, "success"), UI.Text($"{J.S(working, "root")} · decidido el {Day(decidedAt)}"));
            column.Children.Add(where);
        }

        // The portable work disks the engine found, then the registered work disks that are connected.
        var disks = new List<(string Name, string Root, string? VolumeId)>();
        foreach (var portable in J.Arr(status, "working_disks"))
            disks.Add((J.S(portable, "name"), J.S(portable, "root"), J.S(portable, "volume_id") is { Length: > 0 } v ? v : null));
        foreach (var volume in state.Volumes.Where(v => v.Role == VolumeRole.Work && v.Online && v.Root.Length > 0))
            if (disks.All(d => !string.Equals(d.Root, volume.Root, StringComparison.OrdinalIgnoreCase)))
                disks.Add((volume.Name, volume.Root, volume.Id.Length > 0 ? volume.Id : null));

        var buttons = UI.Row(Space.S8);
        if (disks.Count > 0)
        {
            var ssd = Pages.Library.LibraryKit.MenuButton("Elegir SSD…", Glyphs.Disk, "Elegir SSD para la copia de trabajo", menu =>
            {
                foreach (var (name, root, volumeId) in disks)
                    menu.Items.Add(Pages.Library.LibraryKit.Item(name, () => _ = PreviewAsync(state, root, volumeId)));
            });
            ssd.IsEnabled = !checkingWorking;
            buttons.Children.Add(ssd);
        }
        var folder = UI.Button("Elegir carpeta…", async () =>
        {
            if (await PickFolderAsync(context.Window) is { } root) await PreviewAsync(state, root, null);
        });
        folder.IsEnabled = !checkingWorking;
        buttons.Children.Add(folder);
        if (decidedAt.Length > 0)
            buttons.Children.Add(UI.Button("Dejar de copiar", () => _ = SettingsAsync(context, new JsonObject { ["working"] = null })));
        if (checkingWorking) buttons.Children.Add(Pages.Library.LibraryKit.Spinner());
        column.Children.Add(buttons);
        if (workingError.Length > 0) column.Children.Add(UI.Colored(workingError, "warning", 12));
        if (workingPreview is { } preview) column.Children.Add(Review(context, preview));
        return column;
    }

    static async Task PreviewAsync(AppState state, string root, string? volumeId)
    {
        workingPreview = null;
        workingError = "";
        checkingWorking = true;
        Redraw();
        try
        {
            var parameters = new JsonObject { ["working_preview"] = new JsonObject { ["root"] = root, ["volume_id"] = volumeId } };
            workingPreview = J.Copy(await state.Calls.ReadAsync("conversations_status", parameters));
        }
        catch (EngineFailure failure) { workingError = EngineWrites.Explain(failure); }
        checkingWorking = false;
        Redraw();
    }

    static UIElement Review(SettingsContext context, JsonNode preview)
    {
        var where = UI.Text($"{J.S(preview, "root")}/{J.S(preview, "base")}", TextRole.Mono);
        where.IsTextSelectionEnabled = true;
        var column = UI.Column(Space.S4, UI.Text("Revisar copia de trabajo", TextRole.Heading, 14), where);
        var histories = J.Arr(preview, "existing");
        if (histories.Count == 0) column.Children.Add(UI.Text("Aquí se creará la copia de este equipo.", TextRole.Body, 12));
        foreach (var item in histories)
        {
            var name = J.S(item, "device") is { Length: > 0 } device ? device : J.S(item, "device_id");
            var files = J.IsNull(item, "files") ? "carpeta existente" : $"{J.I(item, "files")} archivos en el manifiesto";
            column.Children.Add(UI.Text($"{J.S(item, "collection")} · {name} · {files}", TextRole.Body, 12));
        }
        if (histories.Count > 0)
            column.Children.Add(Caption("Se conservan los historiales de otros equipos. Los archivos en conflicto se conservan para revisión."));
        var cancel = UI.Button("Cancelar", () => { workingPreview = null; Redraw(); });
        var use = UI.Button("Usar como copia de trabajo", () =>
        {
            var parameters = new JsonObject
            {
                ["working"] = new JsonObject { ["root"] = J.Copy(J.At(preview, "root")), ["volume_id"] = J.Copy(J.At(preview, "volume_id")) },
                ["confirm_personal"] = true,
            };
            workingPreview = null;
            _ = SettingsAsync(context, parameters);
        }, prominent: true);
        column.Children.Add(UI.Row(Space.S8, cancel, use));
        return UI.Surface(SurfaceKind.Panel, column, Space.S12);
    }

    // ----- Backup now -----

    static async Task BackupAsync(SettingsContext context)
    {
        var state = context.State;
        if (running.Length > 0) return;
        var archive = J.S(status, "settings", "archive");
        var titles = J.Arr(status, "collections").GroupBy(c => J.S(c, "id")).ToDictionary(g => g.Key, g => J.S(g.First(), "title"));
        var progressId = ActionRun.NewProgressId("conversations");
        var (answer, failure) = await RunAsync(context, "backup", progressId, "Respaldando conversaciones",
            () => state.Calls.WriteAsync("conversations_run", new JsonObject { ["when"] = "now", ["progress_id"] = progressId }));
        if (failure is not null)
        {
            // U3: «Reintentar» plans again: what was already verified on the disk is not copied twice.
            outcome = new Outcome(archive, failure, []);
            state.Report(failure);
        }
        else
        {
            var results = J.Arr(answer, "results");
            var copied = results.Sum(r => J.I(r, "result", "copied") + J.I(r, "result", "versioned"));
            if (results.Count > 0)
            {
                outcome = new Outcome(archive, null, results.Select(r =>
                {
                    var id = J.S(r, "collection");
                    return new Receipt(titles.GetValueOrDefault(id) is { Length: > 0 } title ? title : id, J.S(r, "receipt", "path"),
                        J.I(r, "result", "copied") + J.I(r, "result", "versioned"), J.Copy(J.At(r, "working")));
                }).ToList());
                state.Notify($"Conversaciones respaldadas: {copied} archivos nuevos o cambiados");
                Platform.Notifier.Show("Conversaciones respaldadas", $"{copied} archivos nuevos o cambiados en {archive}.", "settings:conversations");
            }
            else outcome = null;
        }
        await LoadAsync(state);
    }

    static UIElement OutcomeView(Outcome last)
    {
        var column = UI.Column(Space.S4);
        if (last.Failure is { } failure)
        {
            var stopped = UI.Colored($"Se detuvo: {failure}. «Reintentar» vuelve a revisar; lo ya verificado en el disco no se copia otra vez.", "warning", 12);
            stopped.TextWrapping = TextWrapping.Wrap;
            stopped.IsTextSelectionEnabled = true;
            column.Children.Add(stopped);
        }
        else
        {
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE73E", 14, "success"), UI.Colored($"Respaldo verificado en {last.Archive}", "success", 13)));
            foreach (var receipt in last.Receipts)
            {
                var line = UI.Text($"{receipt.Title}: {receipt.Copied} archivos nuevos o cambiados", TextRole.Body, 12);
                ToolTipService.SetToolTip(line, receipt.Path);
                column.Children.Add(line);
                var path = ReceiptPath(last.Archive, receipt.Path);
                if (path is not null)
                {
                    var show = new HyperlinkButton { Content = "Ver el recibo", Padding = new Thickness(0), FontSize = 12 };
                    show.Click += (_, _) => Pages.Library.LibraryKit.Reveal(path);
                    column.Children.Add(show);
                }
                switch (J.S(receipt.Working, "state"))
                {
                    case "completed":
                        var disk = Path.GetFileName(J.S(receipt.Working, "root").TrimEnd('\\', '/'));
                        column.Children.Add(UI.Text($"Copia en {disk}: {J.I(receipt.Working, "copied")} archivos copiados", TextRole.Body, 12));
                        break;
                    case "failed":
                        column.Children.Add(UI.Colored(J.S(receipt.Working, "message"), "warning", 12));
                        break;
                }
            }
        }
        return UI.Surface(SurfaceKind.Panel, column, Space.S12);
    }

    /// <summary>The receipt on the backup disk when it is connected here (`receipt.path` is relative to its root).</summary>
    static string? ReceiptPath(string archive, string relative)
    {
        if (relative.Length == 0) return null;
        if (Path.IsPathRooted(relative)) return File.Exists(relative) ? relative : null;
        var volume = redrawState?.Volumes.FirstOrDefault(v => v.Name == archive && v.Online && v.Root.Length > 0);
        if (volume is null) return null;
        var full = Path.Combine(volume.Root, relative.Replace('/', Path.DirectorySeparatorChar));
        return File.Exists(full) ? full : null;
    }

    static AppState? redrawState;

    // ----- Export to a work SSD -----

    static UIElement Export(SettingsContext context)
    {
        var state = context.State;
        var column = UI.Column(Space.S8,
            Caption("Crea una copia verificable para consultar en otro equipo. Vuelve a exportar cuando quieras actualizarla."));
        foreach (var collection in J.Arr(status, "collections").Where(c => J.B(c, "present")))
        {
            var id = J.S(collection, "id");
            var box = new CheckBox { Content = J.S(collection, "title"), IsChecked = exportCollections.Contains(id) };
            box.Checked += (_, _) => { exportCollections.Add(id); Redraw(); };
            box.Unchecked += (_, _) => { exportCollections.Remove(id); Redraw(); };
            column.Children.Add(box);
        }
        var choose = UI.Button("Elegir SSD…", async () =>
        {
            if (await PickFolderAsync(context.Window) is not { } root) return;
            var name = Path.GetFileName(root.TrimEnd('\\', '/')) is { Length: > 0 } leaf ? leaf : root;
            if (!await SkinDialog.ConfirmAsync(context.XamlRoot, $"¿Exportar el historial a {name}?",
                    "Los historiales elegidos son personales. Se copiarán en una carpeta de este dispositivo. Puedes actualizar la copia cuando lo decidas.",
                    "Sí, exportar"))
                return;
            await ExportAsync(context, root);
        });
        choose.IsEnabled = exportCollections.Count > 0 && running.Length == 0 && state.Operation is null;
        column.Children.Add(choose);
        if (exportResult.Length > 0) column.Children.Add(UI.Text(exportResult, TextRole.Body, 12));
        return new Expander
        {
            Header = "Exportar historial a un SSD de trabajo", Content = column, IsExpanded = exportCollections.Count > 0 || exportResult.Length > 0,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
    }

    static async Task ExportAsync(SettingsContext context, string root)
    {
        var state = context.State;
        var progressId = ActionRun.NewProgressId("conversations-export");
        var parameters = new JsonObject
        {
            ["destination"] = root, ["collections"] = J.Array(exportCollections.Order(StringComparer.Ordinal)),
            ["confirm_personal"] = true, ["progress_id"] = progressId,
        };
        exportResult = "";
        var (answer, failure) = await RunAsync(context, "export", progressId, "Exportando conversaciones",
            () => state.Calls.WriteAsync("conversations_export_working", parameters));
        if (failure is not null) { state.Report(failure); Redraw(); return; }
        var results = J.Arr(answer, "results");
        var copied = results.Sum(r => J.I(r, "copied"));
        var pending = results.Sum(r => J.I(r, "changed_during_copy"));
        exportResult = pending > 0
            ? $"Copia actualizada · {copied} archivos copiados · {pending} pendientes"
            : $"Copia de conversaciones actualizada · {copied} archivos copiados";
        state.Notify(exportResult);
        Platform.Notifier.Show("Conversaciones exportadas", exportResult, "settings:conversations");
        await LoadAsync(state);
    }

    // ----- Running -----

    /// <summary>One write with its record read every half second; returns the answer or the failure in words.</summary>
    static async Task<(JsonNode? Answer, string? Failure)> RunAsync(SettingsContext context, string kind, string progressId, string doing,
        Func<Task<JsonNode?>> write)
    {
        var state = context.State;
        redrawState = state;
        running = kind;
        record = ActionRecord.Unknown;
        Platform.TaskbarProgress.Set(context.Shell, double.NaN);
        Redraw();
        using var watching = new CancellationTokenSource();
        var watch = WatchAsync(context, progressId, watching.Token);
        JsonNode? answer = null;
        var problem = await state.OperateAsync(doing, async () => answer = J.Copy(await write()));
        watching.Cancel();
        await watch;
        running = "";
        Platform.TaskbarProgress.Set(context.Shell, null);
        Redraw();
        return (answer, problem);
    }

    static async Task WatchAsync(SettingsContext context, string progressId, CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            try { await Task.Delay(500, token); }
            catch (OperationCanceledException) { return; }
            try
            {
                record = ActionRecord.Parse(J.Copy(await context.State.Calls.ReadAsync("action_progress", new JsonObject { ["progress_id"] = progressId }, token)));
                Platform.TaskbarProgress.Set(context.Shell, record.Fraction ?? double.NaN);
                Redraw();
            }
            catch (EngineFailure) { }
            catch (OperationCanceledException) { return; }
        }
    }

    /// <summary>What the backup is doing while there is no amount yet, from the record's common stage (U1.1).</summary>
    static string Phase(string stage) => stage switch
    {
        "copying" or "verifying" => "Copiando y verificando el historial",
        "finishing" => "Colección respaldada",
        "listing" or "scanning" => "Leyendo el historial",
        _ => "Preparando",
    };

    static UIElement Progress(string archive)
    {
        var exporting = running == "export";
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Height = 6, IsIndeterminate = record.Fraction is null };
        if (record.Fraction is { } fraction) bar.Value = fraction;
        AutomationProperties.SetName(bar, exporting ? "Avance de la exportación" : "Avance del respaldo de conversaciones");
        var column = UI.Column(Space.S8,
            UI.Text(exporting ? "Exportando conversaciones" : "Respaldando conversaciones", TextRole.Heading, 15), bar,
            UI.Text(record.Percent is null && record.FilesTotal is null ? Phase(record.Stage) : record.Line(false), TextRole.Muted, 12));
        if (record.Current is { } current) column.Children.Add(UI.Text(current, TextRole.Body, 12));
        foreach (var line in record.Log.TakeLast(6)) column.Children.Add(UI.Text(line.Text, TextRole.Mono));
        column.Children.Add(Caption(exporting
            ? "Puedes seguir usando nüün. Mantén conectado el SSD hasta que aparezca el resultado."
            : $"Puedes seguir usando nüün. Mantén conectado {archive} hasta que aparezca el resultado."));
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }
}
