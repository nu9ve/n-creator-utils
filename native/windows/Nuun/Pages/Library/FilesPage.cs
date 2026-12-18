using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// Biblioteca → Archivos (LibraryView in Presentation.swift): the verified backups of `library`, with their copy for
/// editing. «Copiar al SSD» (`deliver_work`) copies from the backup and verifies each file; «Omitir copias»
/// (`set_work_state`), «Restaurar…» (`restore`) and «Exportar selección…» (`handoff`) act on the selection.
/// </summary>
public static class FilesPage
{
    static List<JsonNode?>? assets;
    static List<JsonNode?> profiles = [];
    static List<JsonNode?> volumes = [];
    static string? loadError;
    static bool loading;
    static string query = "";
    static string workFilter = "";
    static string sortColumn = "project";
    static bool sortDescending;
    static HashSet<string> selected = [];
    /// <summary>The work disk «Copiar al SSD» copies to (its id); empty is «Sin SSD».</summary>
    static string work = "";
    static bool busy;
    static string busyText = "";
    static JsonNode? deliverProgress;
    static CancellationTokenSource? delivering;
    static (BannerTone Tone, string Text)? notice;

    sealed record View(AppState State, MainWindow Shell, Border Body, Border Notices, Border Footer, TextBox Search);
    static View? current;

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var search = new TextBox { PlaceholderText = Loc.T("Buscar proyecto, perfil, cámara o lugar"), Text = query, Width = 360 };
        AutomationProperties.SetName(search, Loc.T("Buscar proyecto, perfil, cámara o lugar"));
        search.TextChanged += (_, _) => { query = search.Text; RenderBody(); };
        var view = new View(state, shell, new Border(), new Border(), new Border(), search);
        current = view;
        var refresh = UI.Button(Loc.T("Actualizar"), () => _ = ReloadAsync(), glyph: "\uE72C");
        var filters = new Border();
        void DrawFilters() => filters.Child = LibraryKit.Segmented(Loc.T("Copias para editar"), LibraryText.WorkFilters, workFilter, key =>
        {
            workFilter = key;
            selected.Clear();
            DrawFilters();
            Render();
        });
        DrawFilters();
        var column = UI.Column(Space.S12,
            PageHeader.Build(Loc.T("Biblioteca"), Loc.T("Respaldos verificados y copias para editar"), refresh),
            UI.Row(Space.S12, search, filters),
            view.Notices,
            view.Body);
        Render();
        if (assets is null && !loading && state.Calls.IsLive) _ = ReloadAsync();
        return LibraryKit.Page(column, view.Footer);
    }

    /// <summary>«Ver archivos» of a project: Archivos searching its name.</summary>
    public static void ShowProject(MainWindow shell, string project)
    {
        query = project;
        selected.Clear();
        if (current is { } view && view.Search.Text != project) view.Search.Text = project;
        shell.ShowLibrary("files");
    }

    static void Render()
    {
        RenderBody();
        RenderFooter();
    }

    static string ProfileName(string id)
    {
        var name = profiles.FirstOrDefault(p => J.S(p, "id") == id) is { } profile ? J.S(profile, "name") : "";
        return name.Length == 0 ? id : name;
    }

    static List<LibraryRow> Rows() =>
        LibraryText.Sort((assets ?? []).Where(a => workFilter.Length == 0 || J.S(a, "work_delivery_status") == workFilter)
            .Select(a => LibraryRow.From(a, ProfileName)).Where(r => r.Matches(query)), sortColumn, sortDescending).ToList();

    static void RenderBody()
    {
        if (current is not { } view) return;
        view.Notices.Child = notice is { } n ? Banner.Build(n.Tone, n.Text, () => { notice = null; RenderBody(); }) : null;
        if (!view.State.Calls.IsLive) { view.Body.Child = EmptyState.Build("\uE946", LibraryKit.NoEngine); return; }
        if (assets is null)
        {
            view.Body.Child = loadError is { } error ? Banner.Build(BannerTone.Danger, error)
                : UI.Row(Space.S8, LibraryKit.Spinner(), UI.Text(Loc.T("Leyendo la biblioteca…"), TextRole.Muted, 12));
            return;
        }
        if (delivering is not null)
        {
            view.Body.Child = DeliverProgress();
            return;
        }
        var rows = Rows();
        if (rows.Count == 0)
        {
            view.Body.Child = assets.Count == 0
                ? UI.Column(Space.S8, EmptyState.Build("\uE8F1", Loc.T("Lo que respaldes desde Ingreso aparecerá aquí.")),
                    UI.Button(Loc.T("Ingreso"), () => view.Shell.Navigate("ingest")))
                : EmptyState.Build("\uE71C", Loc.T("Ningún archivo coincide con estos filtros."));
            return;
        }
        view.Body.Child = UI.Column(Space.S8, SectionHeader.Build(Loc.T("Archivos"), rows.Count), Table(rows));
    }

    static readonly GridLength[] Widths =
    [
        new(2, GridUnitType.Star), new(1, GridUnitType.Star), new(1, GridUnitType.Star), new(1, GridUnitType.Star),
        new(1.2, GridUnitType.Star), new(70), new(2, GridUnitType.Star),
    ];

    static Grid Cells(params UIElement[] cells)
    {
        var grid = new Grid { ColumnSpacing = Space.S8 };
        for (var i = 0; i < cells.Length; i++)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = Widths[i] });
            Grid.SetColumn((FrameworkElement)cells[i], i);
            grid.Children.Add(cells[i]);
        }
        return grid;
    }

    static TextBlock Cell(string text, TextRole role = TextRole.Body)
    {
        var block = UI.Text(text, role, 13);
        block.TextWrapping = TextWrapping.NoWrap;
        block.TextTrimming = TextTrimming.CharacterEllipsis;
        block.VerticalAlignment = VerticalAlignment.Center;
        return block;
    }

    /// <summary>The table: a header that sorts by column, then one row per backup, with multiple selection.</summary>
    static UIElement Table(List<LibraryRow> rows)
    {
        var header = Cells(LibraryText.Columns.Select(c =>
        {
            var arrow = c.Key == sortColumn ? (sortDescending ? " ↓" : " ↑") : "";
            var button = new HyperlinkButton { Content = c.Title + arrow, Padding = new Thickness(0), Foreground = ThemeService.Current.Brush("muted") };
            AutomationProperties.SetName(button, Loc.F("Ordenar por {0}", c.Title));
            button.Click += (_, _) =>
            {
                if (sortColumn == c.Key) sortDescending = !sortDescending;
                else { sortColumn = c.Key; sortDescending = false; }
                RenderBody();
            };
            return (UIElement)button;
        }).ToArray());
        header.Padding = new Thickness(Space.S12 + 28, 0, Space.S12, 0);
        var list = new ListView { SelectionMode = ListViewSelectionMode.Multiple, MaxHeight = 640 };
        AutomationProperties.SetName(list, Loc.T("Respaldos"));
        foreach (var row in rows)
        {
            var item = Cells(Cell(row.Project), Cell(row.Profile, TextRole.Muted), Cell(row.Kind, TextRole.Muted), Cell(row.Camera, TextRole.Muted),
                Cell(row.Place, TextRole.Muted), Cell(row.Files.ToString(), TextRole.Mono), Cell(row.Work, TextRole.Muted));
            AutomationProperties.SetName(item, $"{row.Project} · {row.Kind} · {row.Work}");
            list.Items.Add(item);
        }
        for (var i = 0; i < rows.Count; i++)
            if (selected.Contains(rows[i].Id)) list.SelectedItems.Add(list.Items[i]);
        list.SelectionChanged += (_, _) =>
        {
            selected = list.SelectedItems.Select(item => list.Items.IndexOf(item)).Where(i => i >= 0 && i < rows.Count)
                .Select(i => rows[i].Id).ToHashSet();
            RenderFooter();
        };
        return UI.Surface(Nu9ve.Theme.SurfaceKind.Panel, UI.Column(Space.S4, header, list), Space.S8);
    }

    static UIElement DeliverProgress()
    {
        var p = deliverProgress;
        var done = J.D(p, "overall_done") > 0 ? J.D(p, "overall_done") : J.D(p, "files_done");
        var total = J.D(p, "overall_total") > 0 ? J.D(p, "overall_total") : J.D(p, "files_total");
        var meter = total > 0 ? UI.Meter(done / total, Loc.T("Copiando desde el respaldo")) : (UIElement)new ProgressBar { IsIndeterminate = true };
        var line = total > 0 ? $"{(int)done}/{(int)total}" : Loc.T("Preparando…");
        if (J.S(p, "current", "name") is { Length: > 0 } file) line += $" · {file}";
        return UI.Surface(Nu9ve.Theme.SurfaceKind.Panel, UI.Column(Space.S8,
            UI.Text(Loc.T("Copiando desde el respaldo"), TextRole.Heading),
            meter,
            UI.Text(line, TextRole.Muted, 12),
            UI.Text(Loc.T("Cada archivo se copia desde MEDIA al disco de edición y se verifica contra su huella. Puedes pausar: lo verificado se conserva y se adopta al reintentar."), TextRole.Muted, 12)));
    }

    static void RenderFooter()
    {
        if (current is not { } view) return;
        if (!view.State.Calls.IsLive) { view.Footer.Child = null; return; }
        var ssd = new ComboBox { MinWidth = 190 };
        AutomationProperties.SetName(ssd, "SSD");
        ssd.Items.Add(Loc.T("Sin SSD"));
        var works = volumes.Where(v => J.S(v, "role") == "work").ToList();
        foreach (var volume in works) ssd.Items.Add(J.B(volume, "online") ? J.S(volume, "name") : Loc.F("{0} · desconectado", J.S(volume, "name")));
        var chosen = works.FindIndex(v => J.S(v, "id") == work);
        ssd.SelectedIndex = chosen < 0 ? 0 : chosen + 1;
        ssd.SelectionChanged += (_, _) =>
        {
            work = ssd.SelectedIndex <= 0 ? "" : J.S(works[ssd.SelectedIndex - 1], "id");
            RenderFooter();
        };
        var skip = UI.Button(Loc.T("Omitir copias"), () => _ = SkipAsync());
        skip.IsEnabled = selected.Count > 0 && !busy;
        var restore = UI.Button(Loc.T("Restaurar…"), () => _ = RestoreAsync());
        restore.IsEnabled = selected.Count == 1 && !busy;
        var export = UI.Button(Loc.T("Exportar selección…"), () => _ = ExportAsync());
        export.IsEnabled = selected.Count > 0 && !busy;
        var copy = UI.Button(Loc.T("Copiar al SSD"), () => _ = DeliverAsync(), prominent: true, glyph: "\uEDA2");
        copy.IsEnabled = selected.Count > 0 && work.Length > 0 && !busy;
        UIElement status = delivering is { } running
            ? UI.Button(Loc.T("Pausar"), () => running.Cancel())
            : busy ? UI.Row(Space.S8, LibraryKit.Spinner(), UI.Text(busyText, TextRole.Muted, 12)) : new Border();
        view.Footer.Child = ActionFooter.Build(ssd, skip, restore, export, status, copy);
    }

    // ----- Reads -----

    public static async Task ReloadAsync()
    {
        if (current is not { } view || loading || !view.State.Calls.IsLive) return;
        loading = true;
        try
        {
            assets = J.Arr(await view.State.Calls.ReadAsync("library")).Select(J.Copy).ToList();
            loadError = null;
            if (await LibraryKit.TryReadAsync(view.State, "profiles") is JsonArray p) profiles = p.ToList();
            if (await LibraryKit.TryReadAsync(view.State, "volumes") is JsonArray v) volumes = v.ToList();
            if (work.Length == 0)
                work = volumes.FirstOrDefault(x => J.S(x, "role") == "work" && J.B(x, "online")) is { } first ? J.S(first, "id") : "";
            var ids = assets.Select(a => J.S(a, "id")).ToHashSet();
            selected.RemoveWhere(id => !ids.Contains(id));
        }
        catch (EngineFailure failure) { loadError = LibraryText.Explain(failure.Code, failure.Message); }
        finally { loading = false; }
        Render();
    }

    // ----- Actions: one engine call, then the library again -----

    static async Task RunAsync(string text, Func<AppState, Task<string?>> run)
    {
        if (current is not { } view || busy) return;
        busy = true;
        busyText = text;
        Render();
        try
        {
            if (await run(view.State) is { } done) notice = (BannerTone.Success, done);
        }
        catch (EngineFailure failure) { notice = (BannerTone.Danger, LibraryText.Explain(failure.Code, failure.Message)); }
        finally { busy = false; busyText = ""; }
        await ReloadAsync();
        Render();
    }

    static Task SkipAsync()
    {
        var ids = selected.OrderBy(i => i, StringComparer.Ordinal).ToList();
        return RunAsync(Loc.T("Actualizando pendientes"), async state =>
        {
            await state.Calls.WriteAsync("set_work_state", new JsonObject { ["asset_ids"] = J.Array(ids), ["state"] = "skipped" });
            selected.Clear();
            return Loc.T("Copias para editar omitidas");
        });
    }

    static async Task RestoreAsync()
    {
        if (current is not { } view || selected.Count != 1) return;
        var id = selected.First();
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add("*");
        LibraryKit.Own(picker, view.Shell);
        if (await picker.PickSingleFolderAsync() is not { } folder) return;
        await RunAsync(Loc.T("Restaurando selección"), async state =>
        {
            var result = await state.Calls.WriteAsync("restore", new JsonObject { ["asset_id"] = id, ["destination"] = folder.Path });
            LibraryKit.Reveal(J.S(result, "path"));
            return Loc.T("Restauración verificada");
        });
    }

    static async Task ExportAsync()
    {
        if (current is not { } view || selected.Count == 0) return;
        var ids = selected.OrderBy(i => i, StringComparer.Ordinal).ToList();
        var picker = new Windows.Storage.Pickers.FileSavePicker
        {
            SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary, SuggestedFileName = "media-handoff",
        };
        picker.FileTypeChoices.Add("JSON", [".json"]);
        LibraryKit.Own(picker, view.Shell);
        if (await picker.PickSaveFileAsync() is not { } file) return;
        await RunAsync(Loc.T("Preparando selección de biblioteca"), async state =>
        {
            var data = await state.Calls.ReadAsync("handoff", new JsonObject { ["asset_ids"] = J.Array(ids) });
            await Windows.Storage.FileIO.WriteTextAsync(file, data?.ToJsonString() ?? "{}");
            return Loc.T("Selección exportada; requiere soporte de biblioteca en Clipper");
        });
    }

    /// <summary>
    /// «Copiar al SSD»: `deliver_work` with a progress id, read with `action_progress` while it runs. «Pausar» cancels
    /// the call: the engine stops at a recoverable point and what was verified is kept.
    /// </summary>
    static async Task DeliverAsync()
    {
        if (current is not { } view || busy || selected.Count == 0 || work.Length == 0) return;
        var ids = selected.OrderBy(i => i, StringComparer.Ordinal).ToList();
        var progressId = Guid.NewGuid().ToString();
        var cancellation = new CancellationTokenSource();
        delivering = cancellation;
        deliverProgress = null;
        var state = view.State;
        async Task Watch()
        {
            while (!cancellation.IsCancellationRequested && delivering == cancellation)
            {
                try { await Task.Delay(1000, cancellation.Token); }
                catch (OperationCanceledException) { return; }
                deliverProgress = await LibraryKit.TryReadAsync(state, "action_progress", new JsonObject { ["progress_id"] = progressId });
                RenderBody();
            }
        }
        await RunAsync(Loc.T("Preparando copias para editar"), async calls =>
        {
            var watching = Watch();
            try
            {
                await calls.Calls.WriteAsync("deliver_work",
                    new JsonObject { ["asset_ids"] = J.Array(ids), ["work"] = work, ["progress_id"] = progressId }, cancellation.Token);
                selected.Clear();
                return Loc.T("Copias para editar verificadas");
            }
            catch (OperationCanceledException) { return Loc.T("En pausa: lo verificado se conserva y se adopta al reintentar."); }
            catch (EngineFailure failure) when (failure.Code == "cancelled") { return Loc.T("En pausa: lo verificado se conserva y se adopta al reintentar."); }
            finally
            {
                delivering = null;
                cancellation.Cancel();
                await watching;
            }
        });
    }
}
