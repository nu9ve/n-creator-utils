using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Pages.FlowRun;
using Nuun.Ui;
using static Nuun.Settings.SettingsKit;

namespace Nuun.Settings;

/// <summary>
/// Ajustes → Conversaciones (SuiteFlowsView.swift `ConversationsSettings`): which conversations leave this PC, to which
/// backup disk and when, and the optional working copy. Every «sí» is recorded with its date (`conversations_settings`
/// with `confirm_personal`). «Respaldar ahora» and the export run as a step of the main window's run, as on the Mac
/// and as from Inicio (<see cref="CatchUpState.StartConversationsBackup"/>, <see cref="CatchUpState.StartConversationsExport"/>):
/// plan, review, apply and receipt in Ingreso, with its progress, the taskbar and the notice there.
/// </summary>
static class ConversationsSettings
{
    static JsonNode? status;
    static bool loaded;
    static JsonNode? workingPreview;
    static bool checkingWorking;
    static string workingError = "";
    static readonly HashSet<string> exportCollections = new(StringComparer.Ordinal);
    static Action? redraw;

    public static UIElement Build(SettingsContext context)
    {
        var host = new Border();
        void Render() => host.Child = Compose(context);
        host.Loaded += (_, _) =>
        {
            redraw = Render;
            // Read again on every visit: a backup or an export that ran in the main window changed the dates.
            _ = LoadAsync(context.State);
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
        var column = UI.Column(Space.S12, Heading(Glyphs.Conversations, Loc.T("Conversaciones")));
        column.Children.Add(Body(Loc.T("Respalda el historial de tus agentes (Claude Code, Codex, Claude) en un disco de respaldo, en una carpeta por dispositivo. Nunca credenciales, ajustes ni cachés. Nada sale de este equipo sin que lo decidas aquí.")));
        if (NoEngine(state) is { } none) { column.Children.Add(none); return column; }
        if (!loaded)
        {
            column.Children.Add(UI.Row(Space.S8, Pages.Library.LibraryKit.Spinner(), UI.Text(Loc.T("Leyendo el historial…"), TextRole.Muted, 12)));
            return column;
        }

        // The backup disk: choosing another one is a new decision.
        var disk = new ComboBox { Header = Loc.T("Disco de respaldo"), MinWidth = 260, HorizontalAlignment = HorizontalAlignment.Left };
        disk.Items.Add(new ComboBoxItem { Content = Loc.T("Sin elegir"), Tag = "" });
        foreach (var volume in state.Volumes.Where(v => v.Role == VolumeRole.Archive))
            disk.Items.Add(new ComboBoxItem { Content = volume.Name, Tag = volume.Name });
        disk.SelectedItem = disk.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == archive) ?? disk.Items[0];
        AutomationProperties.SetName(disk, Loc.T("Disco de respaldo"));
        disk.SelectionChanged += (_, _) =>
        {
            var name = (disk.SelectedItem as ComboBoxItem)?.Tag as string ?? "";
            if (name == archive) return;
            _ = SettingsAsync(context, new JsonObject { ["archive"] = name.Length == 0 ? null : name, ["confirm_personal"] = true });
        };
        column.Children.Add(disk);
        column.Children.Add(Caption(Loc.F("En {0}/<colección>/<dispositivo>/. Cambiar de disco cuenta como una decisión nueva.", J.S(settings, "base"))));
        foreach (var collection in J.Arr(status, "collections")) column.Children.Add(Row(context, collection, archive));

        column.Children.Add(Schedule(context, settings));
        column.Children.Add(Working(context));

        // The same step as Inicio's «Respaldar ahora»: the main window opens the run in Ingreso.
        var collections = J.Arr(status, "collections");
        var now = UI.Button(Loc.T("Respaldar ahora"), () =>
        {
            CatchUpState.StartConversationsBackup(state, context.Shell);
            context.Shell.BringToFront();
        }, prominent: true);
        now.IsEnabled = state.Operation is null && archive.Length > 0 && collections.Any(c => J.S(c, "decided_at").Length > 0);
        column.Children.Add(UI.Columns((new Border(), new GridLength(1, GridUnitType.Star)), (now, GridLength.Auto)));
        column.Children.Add(Caption(Loc.T("El respaldo corre en la ventana principal, en Ingreso: plan, revisión, aplicar y recibo.")));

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
            var yes = await SkinDialog.ConfirmAsync(context.XamlRoot, Loc.F("¿Respaldar {0} en {1}?", title, archive),
                Loc.T("Tus conversaciones son personales. Su historial saldrá de este equipo hacia ese disco, en la carpeta de este dispositivo, cada vez que respaldes. Puedes quitarlo cuando quieras; lo ya copiado se queda en el disco."),
                Loc.T("Sí, respaldar"));
            if (yes) await SettingsAsync(context, new JsonObject { ["collections"] = new JsonObject { [id] = true }, ["confirm_personal"] = true });
            else Redraw();
        };
        box.Unchecked += (_, _) =>
        {
            if (decided) _ = SettingsAsync(context, new JsonObject { ["collections"] = new JsonObject { [id] = false } });
        };
        UIElement due = J.B(collection, "due") ? UI.Colored(Loc.T("Toca respaldar"), "warning", 12) : new Border();
        return UI.Columns((box, new GridLength(1, GridUnitType.Star)), (due, GridLength.Auto));
    }

    static string CollectionCaption(JsonNode? collection)
    {
        if (!J.B(collection, "present")) return Loc.T("No está en este equipo");
        var parts = new List<string>
        {
            Loc.Count(J.I(collection, "history", "files"), "{0} archivo", "{0} archivos") + " · " + Nuun.Core.Shell.Presentation.Bytes((long)J.D(collection, "history", "bytes")),
        };
        var decided = J.S(collection, "decided_at");
        if (decided.Length > 0) parts.Add(Loc.F("decidido el {0}", Day(decided)));
        var last = J.S(collection, "backup", "updated_at");
        parts.Add(last.Length == 0 ? Loc.T("nunca respaldado") : Loc.F("último respaldo {0}", Day(last)));
        return string.Join(" · ", parts);
    }

    static string Day(string iso) => iso.Length > 10 ? iso[..10] : iso;

    static UIElement Schedule(SettingsContext context, JsonNode? settings)
    {
        var mode = J.S(settings, "schedule", "mode");
        var days = Math.Max(1, J.I(settings, "schedule", "every_days"));
        var when = new ComboBox { Header = Loc.T("Cuándo"), MinWidth = 140 };
        foreach (var (key, title) in new[] { ("manual", Loc.T("A pedido")), ("suggest", Loc.T("Sugerir")), ("auto", Loc.T("Automático")) })
            when.Items.Add(new ComboBoxItem { Content = title, Tag = key });
        when.SelectedItem = when.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == mode) ?? when.Items[0];
        AutomationProperties.SetName(when, Loc.T("Cuándo respaldar"));
        when.SelectionChanged += (_, _) =>
        {
            var chosen = (when.SelectedItem as ComboBoxItem)?.Tag as string ?? "manual";
            if (chosen != mode)
                _ = SettingsAsync(context, new JsonObject { ["schedule"] = new JsonObject { ["mode"] = chosen, ["every_days"] = days } });
        };
        var every = new NumberBox
        {
            Header = Loc.T("Cada cuántos días"), Minimum = 1, Maximum = 365, Value = days, SmallChange = 1,
            SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, IsEnabled = mode is "suggest" or "auto", MinWidth = 140,
        };
        AutomationProperties.SetName(every, Loc.T("Cada cuántos días"));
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
        if (await context.RunAsync(Loc.T("Guardando la decisión de conversaciones"), () => state.Calls.WriteAsync("conversations_settings", parameters)))
            await LoadAsync(state);
        else Redraw();
    }

    // ----- Working copy -----

    static UIElement Working(SettingsContext context)
    {
        var state = context.State;
        var working = J.At(status, "working");
        var column = UI.Column(Space.S8, Subheading(Loc.T("Copia de trabajo")));
        var decidedAt = J.S(working, "decided_at");
        if (decidedAt.Length == 0)
            column.Children.Add(Caption(Loc.T("Opcional: después de cada respaldo, una copia verificada con la misma forma en un disco de trabajo o una carpeta de análisis, para que nove la lea en sitio.")));
        else
        {
            var where = UI.Row(Space.S8, UI.Icon("\uE73E", 14, "success"), UI.Text(Loc.F("{0} · decidido el {1}", J.S(working, "root"), Day(decidedAt))));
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
            var ssd = Pages.Library.LibraryKit.MenuButton(Loc.T("Elegir SSD…"), Glyphs.Disk, Loc.T("Elegir SSD para la copia de trabajo"), menu =>
            {
                foreach (var (name, root, volumeId) in disks)
                    menu.Items.Add(Pages.Library.LibraryKit.Item(name, () => _ = PreviewAsync(state, root, volumeId)));
            });
            ssd.IsEnabled = !checkingWorking;
            buttons.Children.Add(ssd);
        }
        var folder = UI.Button(Loc.T("Elegir carpeta…"), async () =>
        {
            if (await PickFolderAsync(context.Window) is { } root) await PreviewAsync(state, root, null);
        });
        folder.IsEnabled = !checkingWorking;
        buttons.Children.Add(folder);
        if (decidedAt.Length > 0)
            buttons.Children.Add(UI.Button(Loc.T("Dejar de copiar"), () => _ = SettingsAsync(context, new JsonObject { ["working"] = null })));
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
        var column = UI.Column(Space.S4, UI.Text(Loc.T("Revisar copia de trabajo"), TextRole.Heading, 14), where);
        var histories = J.Arr(preview, "existing");
        if (histories.Count == 0) column.Children.Add(UI.Text(Loc.T("Aquí se creará la copia de este equipo."), TextRole.Body, 12));
        foreach (var item in histories)
        {
            var name = J.S(item, "device") is { Length: > 0 } device ? device : J.S(item, "device_id");
            var files = J.IsNull(item, "files") ? Loc.T("carpeta existente") : Loc.F("{0} archivos en el manifiesto", J.I(item, "files"));
            column.Children.Add(UI.Text($"{J.S(item, "collection")} · {name} · {files}", TextRole.Body, 12));
        }
        if (histories.Count > 0)
            column.Children.Add(Caption(Loc.T("Se conservan los historiales de otros equipos. Los archivos en conflicto se conservan para revisión.")));
        var cancel = UI.Button(Loc.T("Cancelar"), () => { workingPreview = null; Redraw(); });
        var use = UI.Button(Loc.T("Usar como copia de trabajo"), () =>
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

    // ----- Export to a work SSD -----

    static UIElement Export(SettingsContext context)
    {
        var state = context.State;
        var column = UI.Column(Space.S8,
            Caption(Loc.T("Crea una copia verificable para consultar en otro equipo. Vuelve a exportar cuando quieras actualizarla.")));
        foreach (var collection in J.Arr(status, "collections").Where(c => J.B(c, "present")))
        {
            var id = J.S(collection, "id");
            var box = new CheckBox { Content = J.S(collection, "title"), IsChecked = exportCollections.Contains(id) };
            box.Checked += (_, _) => { exportCollections.Add(id); Redraw(); };
            box.Unchecked += (_, _) => { exportCollections.Remove(id); Redraw(); };
            column.Children.Add(box);
        }
        var choose = UI.Button(Loc.T("Elegir SSD…"), async () =>
        {
            if (await PickFolderAsync(context.Window) is not { } root) return;
            var name = Path.GetFileName(root.TrimEnd('\\', '/')) is { Length: > 0 } leaf ? leaf : root;
            if (!await SkinDialog.ConfirmAsync(context.XamlRoot, Loc.F("¿Exportar el historial a {0}?", name),
                    Loc.T("Los historiales elegidos son personales. Se copiarán en una carpeta de este dispositivo. Puedes actualizar la copia cuando lo decidas."),
                    Loc.T("Sí, exportar")))
                return;
            // The same step as Inicio's export: the main window opens the run in Ingreso.
            CatchUpState.StartConversationsExport(state, context.Shell, root, exportCollections.Order(StringComparer.Ordinal).ToList());
            context.Shell.BringToFront();
        });
        choose.IsEnabled = exportCollections.Count > 0 && state.Operation is null;
        column.Children.Add(choose);
        return new Expander
        {
            Header = Loc.T("Exportar historial a un SSD de trabajo"), Content = column, IsExpanded = exportCollections.Count > 0,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
    }
}
