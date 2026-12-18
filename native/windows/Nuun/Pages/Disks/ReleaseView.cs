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
using Nuun.Pages.Library;
using Nuun.Ui;

namespace Nuun.Pages.Disks;

/// <summary>
/// «Revisar liberación…» from a folder of a work disk (StorageView.swift `ReleaseSheet`): the same reviewed plan as
/// always. `plan_release` checks the backup's copies and Clipper's references; `review_release` reads them again.
/// Retiring the originals (`apply_release`) and relinking Clipper (`relink_release`) depend on Clipper's lock, which only
/// exists on Unix: when this engine does not declare them, they are shown explained and disabled (windows-parity §8.2).
/// </summary>
public static class ReleaseView
{
    static string work = "";
    static string path = "";
    static string project = "";
    static string archive = "";
    static JsonNode? plan;
    /// <summary>The apply in course: its record (`action_progress` with the plan's id) and its pause.</summary>
    static ActionRecord? record;
    static CancellationTokenSource? applying;
    static string stop = "";
    static IReadOnlySet<string> writes = new HashSet<string>();

    /// <summary>Opens the review for <paramref name="relative"/> on the work disk <paramref name="target"/>.</summary>
    public static void Open(AppState state, MainWindow shell, JsonNode target, string relative)
    {
        work = DiskTargets.Id(target);
        path = relative;
        project = DiskTargets.LastPart(relative);
        plan = null;
        stop = "";
        if (archive.Length == 0)
            archive = Id(state.Volumes.FirstOrDefault(v => v.Role == VolumeRole.Archive && v.Online && (v.Name == state.Archive || v.Id == state.Archive))
                ?? state.Volumes.FirstOrDefault(v => v.Role == VolumeRole.Archive && v.Online));
        DisksModel.Screen = DisksScreen.Release;
        shell.ShowLibrary("disks");
        DisksModel.Notify();
        _ = LoadWritesAsync(state);
    }

    static async Task LoadWritesAsync(AppState state)
    {
        writes = await DisksModel.WritesAsync(state);
        DisksModel.Notify();
    }

    static string Id(Volume? volume) => volume is null ? "" : volume.Id.Length > 0 ? volume.Id : volume.Name;

    static bool Declares(string method) => writes.Contains(method);

    const string NotOnWindows = "Todavía no en Windows: retirar los originales y reenlazar Clipper dependen de su bloqueo compartido, que sólo existe en macOS y Linux (windows-parity §8). La revisión sí funciona: dice qué ya tiene copia verificada.";

    public static (UIElement Content, UIElement? Footer) Build(AppState state, MainWindow shell)
    {
        var back = UI.Button("Discos", Back, glyph: "\uE72B");
        back.IsEnabled = applying is null;
        var column = UI.Column(Space.S12, PageHeader.Build("Revisar liberación",
            "Comprueba las copias actuales antes de retirar nada. No se borra sin tu confirmación.", back));
        if (applying is not null)
        {
            column.Children.Add(Progress());
            var pause = UI.Button("Pausar", () => applying?.Cancel());
            return (column, Foot(null, pause));
        }
        if (plan is not { } reviewed)
        {
            column.Children.Add(Setup(state));
            var prepare = UI.Button("Revisar liberar trabajo", () => _ = PrepareAsync(state), prominent: true);
            prepare.IsEnabled = state.Calls.IsLive && path.Length > 0 && project.Trim().Length > 0 && archive.Length > 0 && work.Length > 0 && state.Operation is null;
            return (column, Foot(UI.Button("Cerrar", Back), prepare));
        }

        var completed = J.S(reviewed, "state") == "completed";
        column.Children.Add(UI.Text(completed ? "Liberación completada" : $"Revisar liberación · {J.S(reviewed, "project")}", TextRole.Heading, 15));
        var where = UI.Text($"{J.S(reviewed, "source_root")}/{J.S(reviewed, "scope")}", TextRole.Mono);
        where.IsTextSelectionEnabled = true;
        column.Children.Add(where);
        column.Children.Add(UI.Text($"{J.Arr(reviewed, "entries").Count} archivos · {DiskTargets.Bytes(J.D(reviewed, "bytes"))}"));
        column.Children.Add(Caption("El destino se vuelve a leer y verificar antes de retirar cada archivo. Se conservan carpetas de Clipper, renders y archivos auxiliares ajenos. Retirar estas copias puede dejar el respaldo como única réplica."));
        column.Children.Add(Caption("Clipper y nüün mantienen un bloqueo compartido durante la liberación; las referencias y las colas pendientes la detienen."));
        foreach (var blocker in J.Strings(reviewed, "consumers", "blockers"))
            column.Children.Add(UI.Row(Space.S4, UI.Icon("\uE7BA", 12, "warning"), UI.Colored(blocker, "warning", 12)));
        foreach (var relink in J.Arr(reviewed, "consumers", "relinks"))
        {
            var line = UI.Text($"Clipper: {J.S(relink, "project")}\n{J.S(relink, "from")} → {J.S(relink, "to")}", TextRole.Body, 12);
            line.IsTextSelectionEnabled = true;
            column.Children.Add(line);
        }
        if (completed)
        {
            var backup = J.S(reviewed, "metadata_backup", "path");
            if (backup.Length > 0) column.Children.Add(Caption($"Catálogo respaldado después de liberar: {backup}.json"));
        }
        else if (stop.Length > 0)
        {
            column.Children.Add(Banner.Build(BannerTone.Warning, stop));
        }
        if (!completed && !Declares("apply_release")) column.Children.Add(Banner.Build(BannerTone.Info, NotOnWindows));

        var files = UI.Column(Space.S2);
        foreach (var entry in J.Arr(reviewed, "entries").Take(500))
        {
            var line = UI.Text($"{J.S(entry, "path")} → {J.S(entry, "archive_path")}", TextRole.Muted, 12);
            line.IsTextSelectionEnabled = true;
            files.Children.Add(line);
        }
        foreach (var kept in J.Strings(reviewed, "preserved"))
            files.Children.Add(UI.Text($"Conservar: {kept}", TextRole.Muted, 12));
        column.Children.Add(new Expander
        {
            Header = "Archivos y destinos verificados", HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = new ScrollViewer { Content = files, MaxHeight = 320, VerticalScrollBarVisibility = ScrollBarVisibility.Auto },
        });
        return (column, completed ? Foot(UI.Button("Cerrar", Back)) : PlanFooter(state, shell, reviewed));
    }

    static void Back()
    {
        if (applying is not null) return;
        DisksModel.Screen = DisksScreen.Map;
        DisksModel.Notify();
    }

    static UIElement Setup(AppState state)
    {
        var choice = new ComboBox { Header = "Respaldo", MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left };
        choice.Items.Add(new ComboBoxItem { Content = "Elegir", Tag = "" });
        foreach (var volume in state.Volumes.Where(v => v.Role == VolumeRole.Archive))
            choice.Items.Add(new ComboBoxItem { Content = volume.Online ? volume.Name : $"{volume.Name} · desconectado", Tag = Id(volume) });
        choice.SelectedItem = choice.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == archive) ?? choice.Items[0];
        AutomationProperties.SetName(choice, "Disco de respaldo");
        choice.SelectionChanged += (_, _) =>
        {
            archive = (choice.SelectedItem as ComboBoxItem)?.Tag as string ?? "";
            DisksModel.Notify();
        };
        var where = UI.Text(path, TextRole.Mono);
        where.IsTextSelectionEnabled = true;
        var name = new TextBox { Header = "Proyecto que vas a liberar", Text = project, PlaceholderText = "Proyecto", MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(name, "Proyecto que vas a liberar");
        // The footer's button follows the field when focus leaves it, so typing is not interrupted by a redraw.
        name.LostFocus += (_, _) => { if (project != name.Text) { project = name.Text; DisksModel.Notify(); } };
        name.TextChanged += (_, _) => project = name.Text;
        return UI.Column(Space.S8, choice, where, name);
    }

    static UIElement PlanFooter(AppState state, MainWindow shell, JsonNode reviewed)
    {
        var blockers = J.Arr(reviewed, "consumers", "blockers").Count;
        var relinks = J.Arr(reviewed, "consumers", "relinks").Count;
        var idle = state.Operation is null;
        var refresh = UI.Button("Actualizar dependencias", () => _ = ReviewAsync(state));
        refresh.IsEnabled = idle;
        var buttons = new List<UIElement> { refresh };
        if (relinks > 0)
        {
            var relink = UI.Button("Reenlazar Clipper", () => _ = RelinkAsync(state));
            relink.IsEnabled = idle && blockers == 0 && Declares("relink_release");
            ToolTipService.SetToolTip(relink, Declares("relink_release") ? "Clipper cambia sus referencias al respaldo antes de liberar." : NotOnWindows);
            buttons.Add(relink);
        }
        var apply = UI.Button(stop.Length > 0 ? "Reanudar la liberación" : "Liberar copias verificadas", () => _ = ApplyAsync(state, shell),
            prominent: true, destructive: true);
        apply.IsEnabled = idle && blockers == 0 && relinks == 0 && Declares("apply_release");
        ToolTipService.SetToolTip(apply, Declares("apply_release") ? "Retira los originales cuyo respaldo se vuelve a verificar ahora." : NotOnWindows);
        buttons.Add(apply);
        return Foot(UI.Button("Cerrar", Back), [.. buttons]);
    }

    static UIElement Foot(UIElement? left, params UIElement[] right)
    {
        var row = UI.Columns((left ?? new Border(), new GridLength(1, GridUnitType.Star)), (UI.Row(Space.S8, right), GridLength.Auto));
        return UI.Surface(SurfaceKind.Panel, row, Space.S12);
    }

    static async Task PrepareAsync(AppState state)
    {
        JsonNode? answer = null;
        var parameters = new JsonObject { ["work"] = work, ["archive"] = archive, ["path"] = path, ["project"] = project.Trim() };
        var problem = await state.OperateAsync("Preparando liberación del proyecto",
            async () => answer = J.Copy(await state.Calls.WriteAsync("plan_release", parameters)));
        if (problem is not null) DisksModel.Error = problem;
        else { plan = answer; stop = ""; }
        DisksModel.Notify();
    }

    static async Task ReviewAsync(AppState state)
    {
        if (plan is not { } reviewed) return;
        JsonNode? answer = null;
        var parameters = new JsonObject { ["plan_id"] = J.Copy(J.At(reviewed, "id")), ["digest"] = J.Copy(J.At(reviewed, "digest")) };
        var problem = await state.OperateAsync("Actualizando dependencias del plan",
            async () => answer = J.Copy(await state.Calls.WriteAsync("review_release", parameters)));
        if (problem is not null) DisksModel.Error = problem;
        else plan = answer;
        DisksModel.Notify();
    }

    static async Task RelinkAsync(AppState state)
    {
        if (plan is not JsonObject reviewed) return;
        JsonNode? answer = null;
        var parameters = new JsonObject { ["plan_id"] = J.Copy(J.At(reviewed, "id")), ["digest"] = J.Copy(J.At(reviewed, "digest")) };
        var problem = await state.OperateAsync("Reenlazando mediante Clipper",
            async () => answer = await state.Calls.WriteAsync("relink_release", parameters),
            "Clipper confirmó los reenlaces; ya puedes revisar la liberación");
        if (problem is not null) DisksModel.Error = problem;
        else
        {
            var updated = (JsonObject)reviewed.DeepClone();
            updated["consumers"] = J.Copy(J.At(answer, "consumers"));
            plan = updated;
        }
        DisksModel.Notify();
    }

    /// <summary>
    /// `apply_release` with the reviewed id and digest, its record read every half second; «Pausar» stops at the next
    /// recoverable point, and the same plan resumes.
    /// </summary>
    static async Task ApplyAsync(AppState state, MainWindow shell)
    {
        if (plan is not { } reviewed || applying is not null) return;
        var id = J.S(reviewed, "id");
        var cancel = new CancellationTokenSource();
        applying = cancel;
        record = ActionRecord.Unknown;
        stop = "";
        Platform.TaskbarProgress.Set(shell, double.NaN);
        DisksModel.Notify();
        var watch = WatchAsync(state, shell, id, cancel.Token);
        JsonNode? answer = null;
        var parameters = new JsonObject { ["plan_id"] = id, ["digest"] = J.Copy(J.At(reviewed, "digest")) };
        var problem = await state.OperateAsync("Liberando copias verificadas",
            async () => answer = J.Copy(await state.Calls.WriteAsync("apply_release", parameters, cancel.Token)),
            "Espacio liberado; respaldo y catálogo conservados");
        applying = null;
        cancel.Cancel();
        await watch;
        cancel.Dispose();
        record = null;
        Platform.TaskbarProgress.Set(shell, null);
        if (problem is not null) stop = problem;
        else
        {
            plan = answer;
            if (J.S(answer, "metadata_backup_error") is { Length: > 0 } missing)
                state.Report("Falta respaldar el estado final del catálogo: " + missing);
            Platform.Notifier.Show("Liberación completada", $"{project}: originales retirados tras verificar el respaldo.", "library:disks");
        }
        DisksModel.Notify();
    }

    static async Task WatchAsync(AppState state, MainWindow shell, string id, CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            try { await Task.Delay(500, token); }
            catch (OperationCanceledException) { return; }
            try
            {
                record = ActionRecord.Parse(J.Copy(await state.Calls.ReadAsync("action_progress", new JsonObject { ["progress_id"] = id }, token)));
                Platform.TaskbarProgress.Set(shell, record.Fraction ?? double.NaN);
                DisksModel.Notify();
            }
            catch (EngineFailure) { }
            catch (OperationCanceledException) { return; }
        }
    }

    static UIElement Progress()
    {
        var now = record ?? ActionRecord.Unknown;
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Height = 6, IsIndeterminate = now.Fraction is null };
        if (now.Fraction is { } fraction) bar.Value = fraction;
        AutomationProperties.SetName(bar, "Avance de la liberación");
        var column = UI.Column(Space.S8, UI.Text("Liberando copias verificadas", TextRole.Heading, 15), bar,
            UI.Text(now.Line(false), TextRole.Muted, 12));
        if (now.Current is { } current) column.Children.Add(UI.Text(current, TextRole.Body, 12));
        foreach (var line in now.Log.TakeLast(6)) column.Children.Add(UI.Text(line.Text, TextRole.Mono));
        column.Children.Add(Caption("Cada copia del respaldo se vuelve a verificar y cada original se relee antes de retirarlo. Puedes pausar: lo retirado queda en el registro y se reanuda el mismo plan."));
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }

    static TextBlock Caption(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.TextWrapping = TextWrapping.Wrap;
        return block;
    }
}
