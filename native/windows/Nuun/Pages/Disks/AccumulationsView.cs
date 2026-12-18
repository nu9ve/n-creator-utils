using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Disks;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Pages.Library;
using Nuun.Ui;

namespace Nuun.Pages.Disks;

/// <summary>
/// Acumulados (AccumulationsView.swift, docs/features/storage-map.md#acumulados): builds, dependencies, caches and backups
/// that grow by themselves. Phase 1, the scan and the plan, only read. Phase 2: the marked folders are measured again
/// (`storage_accumulations_release_plan`), checked once more right before (`…_release_check`), sent one at a time to the
/// Windows Recycle Bin by the app (the engine never deletes), and the engine keeps the receipt (`…_released`). What does
/// not regenerate asks twice. Nothing is deleted for good from here.
/// </summary>
public static class AccumulationsView
{
    /// <summary>A rule of `plan.groups` the table shows; empty is every rule. Exclusive with <see cref="selection"/>.</summary>
    static string group = "";
    /// <summary>A group of `plan.selections`: the table shows only its findings.</summary>
    static string selection = "";
    /// <summary>The folders marked by hand; only these go to the review.</summary>
    static HashSet<string> marked = [];
    /// <summary>The reviewed plan (phase 2), measured again just now; null while browsing.</summary>
    static JsonNode? release;
    /// <summary>The plan came from folders marked by hand, not from a whole group.</summary>
    static bool picked;
    /// <summary>What the move is doing now: checking, moving (n of m, folder), recording; null at rest.</summary>
    static (string Stage, int Processed, int Total, string Folder)? progress;
    /// <summary>The receipt the engine still has to keep (the folders already left); retried on its own.</summary>
    static JsonObject? pendingReceipt;
    static JsonNode? receipt;

    public static (UIElement Content, UIElement? Footer) Build(AppState state, MainWindow shell)
    {
        if (DisksModel.Accumulations is null && !DisksModel.AccumulationsRunning && state.Calls.IsLive) _ = DisksModel.LoadAccumulationsAsync(state);
        var back = UI.Button(Loc.T("Discos"), Back, glyph: "\uE72B");
        ToolTipService.SetToolTip(back, Loc.T("Volver al mapa de Discos"));
        back.IsEnabled = progress is null;
        var column = UI.Column(Space.S12, PageHeader.Build(Loc.T("Acumulados"),
            Loc.T("Builds, dependencias, cachés y respaldos que crecen solos. Escanear sólo lee; un grupo va a la Papelera de reciclaje sólo después de revisarlo."), back));
        if (!state.Calls.IsLive)
        {
            column.Children.Add(Banner.Build(BannerTone.Info, LibraryKit.NoEngine));
            return (column, null);
        }
        if (DisksModel.Error.Length > 0)
            column.Children.Add(Banner.Build(BannerTone.Warning, DisksModel.Error, () => { DisksModel.Error = ""; DisksModel.Notify(); }));

        if (progress is { } now)
        {
            column.Children.Add(Progress(now));
            return (column, null);
        }
        if (pendingReceipt is not null)
        {
            column.Children.Add(UI.Surface(SurfaceKind.Panel, UI.Column(Space.S8,
                UI.Text(Loc.T("Recibo pendiente"), TextRole.Heading, 15),
                UI.Text(Loc.T("Las carpetas ya están en la Papelera de reciclaje, pero el motor no guardó el recibo. Reintenta: no se mueve nada más."), TextRole.Muted, 12)), Space.S16));
            var retry = UI.Button(Loc.T("Reintentar guardar el recibo"), () => _ = RecordAsync(state, shell), prominent: true);
            retry.IsEnabled = state.Operation is null;
            return (column, Foot(UI.Button(Loc.T("Cerrar"), Back), retry));
        }
        if (receipt is { } done)
        {
            column.Children.Add(Receipt(done));
            return (column, Foot(UI.Button(Loc.T("Abrir la Papelera de reciclaje"), DisksModel.OpenRecycleBin, glyph: "\uE74D"),
                UI.Button(Loc.T("Listo"), () => { receipt = null; DisksModel.Notify(); }, prominent: true)));
        }
        if (release is { } plan)
        {
            column.Children.Add(Review(plan));
            return (column, ReviewFooter(state, shell, plan));
        }

        var data = DisksModel.Accumulations;
        if (data is null)
        {
            column.Children.Add(UI.Row(Space.S8, LibraryKit.Spinner(16), UI.Text(Loc.T("Leyendo el último escaneo…"), TextRole.Muted, 12)));
            return (column, BrowseFooter(state, shell, data));
        }
        column.Children.Add(Volumes(state, J.Arr(data, "volumes")));
        if (J.S(data, "state") == "none")
        {
            column.Children.Add(EmptyState.Build("\uE7B8",
                Loc.T("Se leen sólo nombres, tamaños y fechas de tus carpetas de código y de las cachés conocidas. Sólo se abre el .git/config de cada repo, para su remoto.")));
            return (column, BrowseFooter(state, shell, data));
        }
        var findings = J.Arr(data, "findings");
        marked = AccumulationPick.Kept(marked, findings);
        var planNode = J.At(data, "plan");
        column.Children.Add(Summary(data));

        var groupIds = AccumulationPick.GroupIds(planNode, selection).ToHashSet(StringComparer.Ordinal);
        var shown = findings.Where(f => (group.Length == 0 || J.S(f, "rule") == group) && (selection.Length == 0 || groupIds.Contains(J.S(f, "id"))))
            .Take(500).ToList();
        var markBar = new Border();
        void RefreshMarks() => markBar.Child = MarkBar(state, shell, shown, findings, planNode);
        var left = UI.Column(Space.S12, Selections(planNode), Groups(J.Arr(planNode, "groups")));
        left.Width = 330;
        var right = UI.Column(Space.S8, Findings(shown, RefreshMarks), markBar);
        RefreshMarks();
        var split = UI.Columns((left, GridLength.Auto), (right, new GridLength(1, GridUnitType.Star)));
        split.ColumnSpacing = Space.S12;
        column.Children.Add(split);
        column.Children.Add(Libraries(J.Arr(data, "libraries")));
        return (column, BrowseFooter(state, shell, data));
    }

    static void Back()
    {
        if (progress is not null) return;
        release = null;
        DisksModel.Screen = DisksScreen.Map;
        DisksModel.Notify();
    }

    static UIElement Foot(params UIElement[] buttons)
    {
        var row = UI.Row(Space.S8, buttons);
        row.HorizontalAlignment = HorizontalAlignment.Right;
        return UI.Surface(SurfaceKind.Panel, row, Space.S12);
    }

    // ----- Browse -----

    static UIElement Volumes(AppState state, IReadOnlyList<JsonNode?> volumes)
    {
        var column = UI.Column(Space.S4);
        foreach (var volume in volumes)
        {
            var line = UI.Row(Space.S8,
                UI.Icon(J.B(volume, "internal") ? "\uEDA2" : "\uE88E", 14),
                UI.Text(J.S(volume, "label"), TextRole.Label, 13),
                UI.Text(Loc.F("{0} libres de {1}", DiskTargets.Bytes(J.D(volume, "free_bytes")), DiskTargets.Bytes(J.D(volume, "total_bytes"))), TextRole.Muted, 12));
            if (J.D(volume, "accumulated", "bytes") > 0)
                line.Children.Add(UI.Text(Loc.F("· {0} acumulados", DiskTargets.Bytes(J.D(volume, "accumulated", "bytes"))), TextRole.Muted, 12));
            UIElement? full = null;
            if (J.B(volume, "almost_full"))
            {
                var warning = UI.Row(Space.S4, UI.Icon("\uE7BA", 12, "warning"), UI.Colored(Loc.T("Casi lleno"), "warning", 12));
                ToolTipService.SetToolTip(warning, Loc.F("Quedan menos de {0} libres", DiskTargets.Bytes(J.D(volume, "min_free_bytes"))));
                full = warning;
            }
            column.Children.Add(full is null ? (UIElement)line : UI.Columns((line, new GridLength(1, GridUnitType.Star)), (full, GridLength.Auto)));
        }
        if (volumes.FirstOrDefault(v => J.B(v, "internal")) is { } system)
        {
            const double gib = 1_073_741_824;
            var current = J.D(system, "min_free_bytes");
            var choice = new ComboBox { MinWidth = 100 };
            double[] options = [5, 10, 20, 50, 100];
            foreach (var option in options) choice.Items.Add($"{option:0} GiB");
            choice.SelectedIndex = Math.Max(0, Array.FindIndex(options, o => Math.Abs(o * gib - current) < gib / 2));
            AutomationProperties.SetName(choice, Loc.T("Avisar en este PC con menos de"));
            choice.SelectionChanged += (_, _) =>
            {
                if (choice.SelectedIndex < 0) return;
                var bytes = (long)(options[choice.SelectedIndex] * gib);
                if (Math.Abs(bytes - current) < 1) return;
                _ = DisksModel.AccumulationSettingsAsync(state, new JsonObject { ["internal_min_free_bytes"] = bytes });
            };
            column.Children.Add(UI.Row(Space.S8, UI.Text(Loc.T("Avisar en este PC con menos de"), TextRole.Muted, 12), choice));
        }
        return UI.Surface(SurfaceKind.Panel, column, Space.S12);
    }

    static UIElement Summary(JsonNode data)
    {
        var now = J.D(data, "summary", "bytes");
        var row = UI.Row(Space.S8, UI.Text(Loc.F("{0} en {1} hallazgos", DiskTargets.Bytes(now), J.I(data, "summary", "findings")), TextRole.Heading, 15));
        if (AccumulationPick.Previous(data) is { } previous)
            row.Children.Add(UI.Text(Loc.F("({0}{1} desde el escaneo anterior)", (now >= previous ? "+" : "−"), DiskTargets.Bytes(Math.Abs(now - previous))), TextRole.Muted, 12));
        row.Children.Add(UI.Text(Loc.F("Escaneado {0}", DiskTargets.Ago(J.S(data, "scanned_at"))), TextRole.Muted, 12));
        var kinds = J.Strings(data, "kinds");
        if (kinds.Count > 0)
        {
            var partial = UI.Text(Loc.F("Análisis parcial: {0}", string.Join(", ", kinds.Select(AccumulationPick.KindTitle))), TextRole.Muted, 12);
            ToolTipService.SetToolTip(partial, Loc.T("Este escaneo sólo buscó esos tipos. En «Análisis», elige «Todo» para el resto."));
            row.Children.Add(partial);
        }
        if (J.B(data, "truncated"))
        {
            var truncated = UI.Colored(Loc.T("Incompleto"), "warning", 12);
            ToolTipService.SetToolTip(truncated, Loc.T("Se alcanzó el tope de entradas; elige carpetas más pequeñas."));
            row.Children.Add(truncated);
        }
        return row;
    }

    /// <summary>U2: pick a whole group at once; only a list to review.</summary>
    static UIElement Selections(JsonNode? plan)
    {
        var days = J.I(plan, "in_use_days");
        var column = UI.Column(Space.S8, UI.Text(Loc.T("Por grupo"), TextRole.Heading, 14),
            Caption(Loc.T("Un grupo marca sus carpetas. En la tabla desmarca lo que sigas usando o marca otras; sólo lo marcado pasa a la revisión.")));
        foreach (var item in J.Arr(plan, "selections"))
        {
            var id = J.S(item, "id");
            var count = J.I(item, "findings");
            var title = UI.Columns((UI.Text(AccumulationPick.SelectionTitle(id), selection == id ? TextRole.Label : TextRole.Body, 13), new GridLength(1, GridUnitType.Star)),
                (UI.Text(DiskTargets.Bytes(J.D(item, "bytes")), TextRole.Mono), GridLength.Auto));
            var facts = new List<string> { Loc.F("Hallazgos: {0}", count) };
            if (J.I(item, "held_in_use", "findings") is > 0 and var held)
                facts.Add(Loc.F("quedan fuera {0} en uso ({1})", held, DiskTargets.Bytes(J.D(item, "held_in_use", "bytes"))));
            var line = UI.Row(Space.S4, UI.Text(string.Join(" · ", facts), TextRole.Muted, 11));
            if (J.D(item, "confirmations") >= 2)
            {
                var shield = UI.Icon("\uEA18", 11, "warning");
                ToolTipService.SetToolTip(shield, Loc.T("Incluye respaldos que no se regeneran: pedirán dos confirmaciones"));
                line.Children.Add(shield);
            }
            var content = UI.Column(2, title, Caption(AccumulationPick.SelectionNote(id, days)), line);
            var button = new NuToggle { Content = content, IsChecked = selection == id, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            button.IsEnabled = count > 0;
            AutomationProperties.SetName(button, $"{AccumulationPick.SelectionTitle(id)}, {DiskTargets.Bytes(J.D(item, "bytes"))}");
            button.Click += (_, _) =>
            {
                selection = selection == id ? "" : id;
                group = "";
                // Choosing a group marks exactly its folders; choosing it again only shows every finding.
                if (selection == id) marked = AccumulationPick.GroupIds(plan, id).ToHashSet(StringComparer.Ordinal);
                DisksModel.Notify();
            };
            column.Children.Add(button);
        }
        if (J.Arr(DisksModel.Accumulations, "releases").FirstOrDefault() is { } last)
            column.Children.Add(UI.Text(Loc.F("Última vez: {0} carpetas, {1}, {2}", J.I(last, "moved"), DiskTargets.Bytes(J.D(last, "moved_bytes")), DiskTargets.Ago(J.S(last, "released_at"))), TextRole.Muted, 11));
        return UI.Surface(SurfaceKind.Panel, column, Space.S12);
    }

    /// <summary>«Plan por tipo»: every rule with its size, whether it regenerates and what it costs to free.</summary>
    static UIElement Groups(IReadOnlyList<JsonNode?> groups)
    {
        var column = UI.Column(Space.S8, UI.Text(Loc.T("Plan por tipo"), TextRole.Heading, 14),
            Caption(Loc.T("Nada se borra en definitiva desde aquí. Un grupo revisado va a la Papelera de reciclaje; lo que no se regenera pide dos confirmaciones.")));
        var all = UI.Toggle(Loc.T("Todos"), group.Length == 0 && selection.Length == 0, () => { group = ""; selection = ""; DisksModel.Notify(); });
        column.Children.Add(all);
        foreach (var item in groups)
        {
            var rule = J.S(item, "rule");
            var head = UI.Columns((UI.Text(J.S(item, "label"), group == rule ? TextRole.Label : TextRole.Body, 13), new GridLength(1, GridUnitType.Star)),
                (UI.Text(DiskTargets.Bytes(J.D(item, "bytes")), TextRole.Mono), GridLength.Auto));
            var note = Caption($"{AccumulationPick.RegenTitle(J.S(item, "regenerates"))} · {J.S(item, "cost_note")}");
            note.MaxLines = 2;
            var content = UI.Column(2, head, note);
            if (J.S(item, "action") == "manual")
                content.Children.Add(UI.Row(Space.S4, UI.Icon("\uE90F", 11, "muted"), UI.Text(Loc.T("Se libera desde su herramienta, no a la Papelera"), TextRole.Muted, 11)));
            else if (J.D(item, "confirmations") >= 2)
                content.Children.Add(UI.Row(Space.S4, UI.Icon("\uEA18", 11, "warning"), UI.Colored(Loc.T("Pide dos confirmaciones"), "warning", 11)));
            var button = new NuToggle { Content = content, IsChecked = group == rule, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetName(button, $"{J.S(item, "label")}, {DiskTargets.Bytes(J.D(item, "bytes"))}");
            button.Click += (_, _) => { group = rule; selection = ""; DisksModel.Notify(); };
            column.Children.Add(button);
        }
        var scroll = new ScrollViewer { Content = column, MaxHeight = 420, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        return UI.Surface(SurfaceKind.Panel, scroll, Space.S12);
    }

    /// <summary>
    /// The findings: a box to mark each one the engine sends to the Recycle Bin, its path, kind, size, last use, activity,
    /// owner and remote. Several rows selected can be marked or unmarked at once from the context menu.
    /// </summary>
    static UIElement Findings(IReadOnlyList<JsonNode?> rows, Action marksChanged)
    {
        var list = new ListView { SelectionMode = ListViewSelectionMode.Extended, MaxHeight = 520 };
        AutomationProperties.SetName(list, Loc.T("Hallazgos"));
        var boxes = new Dictionary<string, CheckBox>();
        foreach (var finding in rows)
        {
            var id = J.S(finding, "id");
            var path = J.S(finding, "path");
            var markable = AccumulationPick.Markable(finding);
            var box = new CheckBox { IsChecked = marked.Contains(id), IsEnabled = markable, MinWidth = 0, Padding = new Thickness(0) };
            AutomationProperties.SetName(box, markable ? Loc.F("Marcar {0} para revisar", path) : Loc.F("{0}: se libera desde su herramienta", path));
            ToolTipService.SetToolTip(box, markable ? Loc.T("Marcar para revisar") : Loc.T("Se libera desde su herramienta, no a la Papelera"));
            box.Checked += (_, _) => { if (marked.Add(id)) marksChanged(); };
            box.Unchecked += (_, _) => { if (marked.Remove(id)) marksChanged(); };
            boxes[id] = box;

            var pathText = UI.Text(path, TextRole.Body, 12);
            pathText.TextWrapping = TextWrapping.NoWrap;
            pathText.TextTrimming = TextTrimming.CharacterEllipsis;
            ToolTipService.SetToolTip(pathText, path);
            var owner = AccumulationPick.Owner(finding);
            var remote = J.S(finding, "repo_remote");
            var facts = new[] { J.S(finding, "label"), owner, remote }.Where(p => p.Length > 0);
            var sub = UI.Text(string.Join(" · ", facts), TextRole.Muted, 11);
            sub.TextWrapping = TextWrapping.NoWrap;
            sub.TextTrimming = TextTrimming.CharacterEllipsis;
            var activity = AccumulationPick.Activity(finding);
            var activityText = UI.Text(activity.Length == 0 ? "—" : DiskTargets.Ago(activity), TextRole.Muted, 12);
            ToolTipService.SetToolTip(activityText, Loc.T("Último commit o checkout del repo, o la última conversación de agentes del proyecto"));
            var grid = UI.Columns(
                (box, new GridLength(28)),
                (UI.Column(0, pathText, sub), new GridLength(1, GridUnitType.Star)),
                (UI.Text(DiskTargets.Bytes(J.D(finding, "bytes_on_disk")), TextRole.Mono), new GridLength(80)),
                (UI.Text(DiskTargets.Ago(J.S(finding, "last_used_at")), TextRole.Muted, 12), new GridLength(90)),
                (activityText, new GridLength(90)));
            grid.ColumnSpacing = Space.S8;
            var item = new ListViewItem { Content = grid, Tag = id, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetName(item, $"{path}, {J.S(finding, "label")}, {DiskTargets.Bytes(J.D(finding, "bytes_on_disk"))}");
            list.Items.Add(item);
        }

        IReadOnlyList<JsonNode?> Highlighted() =>
            list.SelectedItems.OfType<ListViewItem>().Select(i => i.Tag as string).Select(id => rows.FirstOrDefault(r => J.S(r, "id") == id)).Where(r => r is not null).ToList();
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var chosen = Highlighted();
            var ids = chosen.Select(r => J.S(r, "id")).ToList();
            var markable = chosen.Where(AccumulationPick.Markable).Select(r => J.S(r, "id")).ToList();
            var several = ids.Count > 1;
            menu.Items.Add(LibraryKit.Item(several ? Loc.F("Marcar las {0}", ids.Count) : Loc.T("Marcar"), () =>
            {
                foreach (var id in markable) if (boxes.TryGetValue(id, out var box)) box.IsChecked = true;
            }, enabled: markable.Any(id => !marked.Contains(id))));
            menu.Items.Add(LibraryKit.Item(several ? Loc.F("Desmarcar las {0}", ids.Count) : Loc.T("Desmarcar"), () =>
            {
                foreach (var id in ids) if (boxes.TryGetValue(id, out var box)) box.IsChecked = false;
            }, enabled: ids.Any(marked.Contains)));
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(LibraryKit.Item(Loc.T("Mostrar en el Explorador"), () =>
            {
                foreach (var finding in chosen.Take(5)) LibraryKit.Reveal(J.S(finding, "path"));
            }, Glyphs.Folder, enabled: chosen.Count > 0));
        };
        list.ContextFlyout = menu;
        var header = UI.Columns(
            (UI.Text("", TextRole.Label, 11), new GridLength(28)),
            (UI.Text(Loc.T("Ruta"), TextRole.Label, 11), new GridLength(1, GridUnitType.Star)),
            (UI.Text(Loc.T("Tamaño"), TextRole.Label, 11), new GridLength(80)),
            (UI.Text(Loc.T("Último uso"), TextRole.Label, 11), new GridLength(90)),
            (UI.Text(Loc.T("Actividad"), TextRole.Label, 11), new GridLength(90)));
        header.ColumnSpacing = Space.S8;
        header.Padding = new Thickness(Space.S12, 0, Space.S12, 0);
        var body = rows.Count == 0 ? (UIElement)EmptyState.Build("\uE7B8", Loc.T("Nada en este grupo.")) : list;
        return UI.Surface(SurfaceKind.Panel, UI.Column(Space.S4, header, body), Space.S8);
    }

    /// <summary>What is marked, across every view of the table, and the review of exactly that.</summary>
    static UIElement MarkBar(AppState state, MainWindow shell, IReadOnlyList<JsonNode?> shown, IReadOnlyList<JsonNode?> all, JsonNode? plan)
    {
        var picks = all.Where(f => marked.Contains(J.S(f, "id"))).ToList();
        var bytes = picks.Sum(f => J.D(f, "bytes_on_disk"));
        var days = J.I(plan, "in_use_days");
        var inUse = picks.Count(f => AccumulationPick.InUse(f, days));
        var visible = shown.Where(AccumulationPick.Markable).Select(f => J.S(f, "id")).ToList();
        var request = AccumulationPick.For(marked, selection, plan);
        var left = UI.Row(Space.S8, UI.Text(marked.Count == 0 ? Loc.T("Nada marcado") : Loc.F("{0} marcadas · {1}", picks.Count, DiskTargets.Bytes(bytes)), TextRole.Body, 13));
        if (inUse > 0)
        {
            var warning = UI.Row(Space.S4, UI.Icon("\uE823", 12, "warning"), UI.Colored(Loc.F("{0} con uso en los últimos {1} días", inUse, days), "warning", 12));
            ToolTipService.SetToolTip(warning, Loc.T("Las usó un build, su repo o los agentes del proyecto hace poco. Desmárcalas si las sigues usando."));
            left.Children.Add(warning);
        }
        var markVisible = UI.Button(Loc.T("Marcar las visibles"), () => { marked.UnionWith(visible); DisksModel.Notify(); });
        markVisible.IsEnabled = visible.Any(id => !marked.Contains(id));
        var clear = UI.Button(Loc.T("Desmarcar todo"), () => { marked.Clear(); DisksModel.Notify(); });
        clear.IsEnabled = marked.Count > 0;
        var review = UI.Button(Loc.T("Revisar para la Papelera…"), () =>
        {
            if (request is not null) _ = PlanAsync(state, shell, request.Selection, request.Ids);
        }, prominent: true, glyph: "\uE74D");
        review.IsEnabled = request is not null && state.Operation is null && !DisksModel.AccumulationsRunning;
        ToolTipService.SetToolTip(review, Loc.T("Vuelve a medir cada carpeta marcada y muestra el plan. Todavía no mueve nada."));
        var grid = UI.Columns((left, new GridLength(1, GridUnitType.Star)), (UI.Row(Space.S8, markVisible, clear, review), GridLength.Auto));
        return grid;
    }

    static UIElement Libraries(IReadOnlyList<JsonNode?> profiles)
    {
        var column = UI.Column(Space.S4);
        foreach (var profile in profiles)
        {
            column.Children.Add(UI.Text($"{J.S(profile, "display_name")} · {J.S(profile, "profile_id")}", TextRole.Label, 13));
            foreach (var app in J.Arr(profile, "apps"))
            {
                var line = UI.Text($"{J.S(app, "app")}: {J.S(app, "library")}", J.B(app, "present") ? TextRole.Body : TextRole.Muted, 12);
                line.IsTextSelectionEnabled = true;
                column.Children.Add(line);
            }
        }
        if (profiles.Count == 0) column.Children.Add(Caption(Loc.T("Sin perfiles de la suite en este PC.")));
        return new Expander
        {
            Header = Loc.T("Bibliotecas de los perfiles (datos vivos, nunca acumulados)"), Content = column,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
    }

    static UIElement BrowseFooter(AppState state, MainWindow shell, JsonNode? data)
    {
        var folders = LibraryKit.MenuButton(Loc.T("Carpetas"), Glyphs.Folder, Loc.T("Carpetas"), flyout =>
        {
            flyout.Items.Add(LibraryKit.Item(Loc.T("Elegir carpeta de código…"), () => _ = AddRootAsync(state, shell), Glyphs.Folder));
            flyout.Items.Add(LibraryKit.Item(Loc.T("Volver a las de siempre (%USERPROFILE%\\code…)"), () =>
                _ = DisksModel.AccumulationSettingsAsync(state, new JsonObject { ["roots"] = null })));
        });
        var analysis = AnalysisMenu(state, data);
        var left = UI.Row(Space.S8, folders, analysis);
        if (DisksModel.AnalysisRunning)
        {
            left.Children.Add(LibraryKit.Spinner());
            left.Children.Add(UI.Text(Loc.T("Analizando…"), TextRole.Muted, 12));
        }
        var analyze = UI.Button(Loc.T("Analizar"), () => DisksModel.Analyze(state, shell), prominent: true, glyph: Glyphs.Refresh);
        analyze.IsEnabled = !DisksModel.AnalysisRunning;
        ToolTipService.SetToolTip(analyze, Loc.T("Busca acumulados y vuelve a medir el disco que tienes abierto en Discos. Sólo lee."));
        var row = UI.Columns((left, new GridLength(1, GridUnitType.Star)), (UI.Row(Space.S8, UI.Button(Loc.T("Cerrar"), Back), analyze), GridLength.Auto));
        return UI.Surface(SurfaceKind.Panel, row, Space.S12);
    }

    /// <summary>U2: what the next scan looks for; by default, every kind.</summary>
    static UIElement AnalysisMenu(AppState state, JsonNode? data)
    {
        var kinds = J.Arr(data, "analysis_kinds").Select(k => J.S(k, "kind")).Where(k => k.Length > 0).ToList();
        var saved = J.Strings(data, "settings", "kinds");
        IReadOnlyList<string>? chosen = saved.Count == 0 ? null : saved;
        var title = chosen is null ? Loc.T("Análisis: todo") : Loc.F("Análisis: {0} de {1} tipos", chosen.Count, kinds.Count);
        var menu = LibraryKit.MenuButton(title, "\uE71C", Loc.T("Qué tipos busca el próximo escaneo"), flyout =>
        {
            flyout.Items.Add(LibraryKit.Item(Loc.T("Todo"), () => _ = DisksModel.AccumulationSettingsAsync(state, new JsonObject { ["kinds"] = null })));
            flyout.Items.Add(new MenuFlyoutSeparator());
            foreach (var kind in kinds)
            {
                var on = chosen?.Contains(kind) ?? true;
                var item = new ToggleMenuFlyoutItem { Text = AccumulationPick.KindTitle(kind), IsChecked = on };
                item.Click += (_, _) =>
                {
                    var next = (chosen ?? kinds).ToList();
                    if (on) next.Remove(kind); else next.Add(kind);
                    var ordered = kinds.Where(next.Contains).ToList();
                    // Every kind is the default; none is not an analysis.
                    if (ordered.Count == 0) return;
                    JsonNode? value = ordered.Count == kinds.Count ? null : J.Array(ordered);
                    _ = DisksModel.AccumulationSettingsAsync(state, new JsonObject { ["kinds"] = value });
                };
                flyout.Items.Add(item);
            }
        });
        menu.IsEnabled = kinds.Count > 0 && !DisksModel.AccumulationsRunning;
        return menu;
    }

    static async Task AddRootAsync(AppState state, MainWindow shell)
    {
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary };
        picker.FileTypeFilter.Add("*");
        LibraryKit.Own(picker, shell);
        if (await picker.PickSingleFolderAsync() is not { } folder) return;
        var current = J.Strings(DisksModel.Accumulations, "settings", "roots");
        var roots = current.Append(folder.Path).Distinct(StringComparer.OrdinalIgnoreCase).Order(StringComparer.OrdinalIgnoreCase).ToList();
        await DisksModel.AccumulationSettingsAsync(state, new JsonObject { ["roots"] = J.Array(roots) });
    }

    // ----- Phase 2: review, move, receipt -----

    /// <summary>
    /// Step 1: the group, or the folders marked by hand (<paramref name="ids"/>), measured again now, as a plan with its id
    /// and digest. Nothing moves.
    /// </summary>
    public static async Task PlanAsync(AppState state, MainWindow shell, string group, IReadOnlyList<string>? ids)
    {
        receipt = null;
        JsonNode? plan = null;
        var parameters = new JsonObject { ["selection"] = group };
        if (ids is not null) parameters["ids"] = J.Array(ids);
        var problem = await state.OperateAsync(ids is null ? Loc.T("Revisando el grupo") : Loc.T("Revisando las carpetas elegidas"),
            async () => plan = J.Copy(await state.Calls.WriteAsync("storage_accumulations_release_plan", parameters)),
            Loc.T("Grupo listo para revisar; no se movió nada"));
        if (problem is not null) { DisksModel.Error = problem; DisksModel.Notify(); return; }
        release = plan;
        picked = ids is not null;
        DisksModel.Screen = DisksScreen.Accumulations;
        DisksModel.Notify();
    }

    static UIElement Review(JsonNode plan)
    {
        var entries = J.Arr(plan, "entries");
        var what = picked ? Loc.T("carpetas elegidas") : AccumulationPick.SelectionTitle(J.S(plan, "selection"));
        var column = UI.Column(Space.S8,
            UI.Columns((UI.Text(Loc.F("A la Papelera de reciclaje: {0}", what), TextRole.Heading, 15), new GridLength(1, GridUnitType.Star)),
                (UI.Text(Loc.F("{0} carpetas · {1}", entries.Count, DiskTargets.Bytes(J.D(plan, "bytes"))), TextRole.Mono), GridLength.Auto)),
            Caption(Loc.T("Medido otra vez justo ahora. Antes de mover se vuelve a medir: si algo cambió, no se mueve nada.")));
        if (J.I(plan, "not_regenerable") is > 0 and var hard)
            column.Children.Add(UI.Row(Space.S4, UI.Icon("\uEA18", 12, "warning"),
                UI.Colored(Loc.F("Incluye {0} que no se regeneran solos. Se pedirá una segunda confirmación.", hard), "warning", 12)));
        if (J.I(plan, "changed_since_scan") is > 0 and var changed)
            column.Children.Add(Caption(Loc.F("{0} cambiaron desde el escaneo; el tamaño es el de ahora.", changed)));
        if (J.Arr(plan, "gone").Count is > 0 and var gone)
            column.Children.Add(Caption(Loc.F("{0} ya no estaban en su sitio y quedan fuera.", gone)));
        var list = new ListView { SelectionMode = ListViewSelectionMode.Single, MaxHeight = 420 };
        AutomationProperties.SetName(list, Loc.T("Carpetas que irán a la Papelera de reciclaje"));
        foreach (var entry in entries)
        {
            var path = J.S(entry, "path");
            var pathText = UI.Text(path, TextRole.Body, 12);
            pathText.TextWrapping = TextWrapping.NoWrap;
            pathText.TextTrimming = TextTrimming.CharacterEllipsis;
            ToolTipService.SetToolTip(pathText, path);
            var facts = new List<string> { J.S(entry, "label"), AccumulationPick.RegenTitle(J.S(entry, "regenerates")) };
            if (J.B(entry, "changed_since_scan")) facts.Add(Loc.T("cambió desde el escaneo"));
            var grid = UI.Columns((UI.Column(0, pathText, UI.Text(string.Join(" · ", facts.Where(f => f.Length > 0)), TextRole.Muted, 11)), new GridLength(1, GridUnitType.Star)),
                (UI.Text(DiskTargets.Bytes(J.D(entry, "stamp", "bytes_on_disk")), TextRole.Mono), GridLength.Auto));
            var item = new ListViewItem { Content = grid, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            var reveal = new MenuFlyout();
            reveal.Items.Add(LibraryKit.Item(Loc.T("Mostrar en el Explorador"), () => LibraryKit.Reveal(path), Glyphs.Folder));
            item.ContextFlyout = reveal;
            AutomationProperties.SetName(item, $"{path}, {DiskTargets.Bytes(J.D(entry, "stamp", "bytes_on_disk"))}");
            list.Items.Add(item);
        }
        column.Children.Add(UI.Surface(SurfaceKind.Panel, list, Space.S8));
        column.Children.Add(UI.Row(Space.S4, UI.Icon(Glyphs.Info, 12, "muted"),
            Caption(Loc.T("La Papelera de reciclaje no libera espacio hasta vaciarla. Desde ahí puedes restaurar cualquier carpeta."))));
        return column;
    }

    static UIElement ReviewFooter(AppState state, MainWindow shell, JsonNode plan)
    {
        var entries = J.Arr(plan, "entries");
        var twice = J.D(plan, "confirmations") >= 2;
        var cancel = UI.Button(Loc.T("Cancelar"), () => { release = null; DisksModel.Notify(); });
        var again = UI.Button(Loc.T("Revisar de nuevo"), () =>
            _ = PlanAsync(state, shell, J.S(plan, "selection"), picked ? entries.Select(e => J.S(e, "id")).ToList() : null));
        var send = UI.Button(Loc.F("Mandar {0} a la Papelera", DiskTargets.Bytes(J.D(plan, "bytes"))), () => _ = SendAsync(state, shell, plan, twice),
            prominent: true, glyph: "\uE74D");
        again.IsEnabled = send.IsEnabled = state.Operation is null && entries.Count > 0;
        var left = UI.Row(Space.S8, cancel, again);
        var right = UI.Row(Space.S8);
        if (state.Operation is { } doing) { right.Children.Add(LibraryKit.Spinner()); right.Children.Add(UI.Text(doing, TextRole.Muted, 12)); }
        right.Children.Add(send);
        return UI.Surface(SurfaceKind.Panel, UI.Columns((left, new GridLength(1, GridUnitType.Star)), (right, GridLength.Auto)), Space.S12);
    }

    /// <summary>The button is the first confirmation; a plan with something that does not come back asks a second time.</summary>
    static async Task SendAsync(AppState state, MainWindow shell, JsonNode plan, bool twice)
    {
        if (twice && !await SkinDialog.ConfirmAsync(shell.Content.XamlRoot, Loc.T("¿Mandar también lo que no se regenera?"),
                Loc.T("Hay respaldos o builds que ninguna herramienta vuelve a crear. Quedan en la Papelera de reciclaje hasta que la vacíes."),
                Loc.T("Mandar a la Papelera"), destructive: true))
            return;
        await ApplyAsync(state, shell, plan, twice ? 2 : 1);
    }

    /// <summary>
    /// Steps 2 and 3: the engine checks the confirmations and that nothing changed since the review; the app moves each
    /// folder to the Recycle Bin, one at a time off the window's thread; the engine closes the receipt with what left.
    /// A folder that could not move stays where it is and the receipt lists it under `kept`.
    /// </summary>
    static async Task ApplyAsync(AppState state, MainWindow shell, JsonNode plan, int confirmations)
    {
        if (pendingReceipt is not null) return;
        progress = ("checking", 0, 0, "");
        DisksModel.Notify();
        var problem = await state.OperateAsync(Loc.T("Mandando a la Papelera de reciclaje"), async () =>
        {
            var reviewed = new JsonObject { ["plan_id"] = J.Copy(J.At(plan, "id")), ["digest"] = J.Copy(J.At(plan, "digest")) };
            var check = J.Copy(await state.Calls.WriteAsync("storage_accumulations_release_check", new JsonObject
            {
                ["plan_id"] = J.Copy(J.At(plan, "id")), ["digest"] = J.Copy(J.At(plan, "digest")), ["confirmations"] = confirmations,
            }));
            if (J.At(check, "receipt") is JsonObject)
            {
                Show(check);
                return;
            }
            var entries = J.Arr(check, "release");
            var trashed = new JsonArray();
            for (var index = 0; index < entries.Count; index++)
            {
                var path = J.S(entries[index], "path");
                progress = ("moving", index, entries.Count, Tail(path));
                Platform.TaskbarProgress.Set(shell, entries.Count == 0 ? null : (double)index / entries.Count);
                DisksModel.Notify();
                if (await RecycleAsync(path))
                    trashed.Add(new JsonObject { ["path"] = path, ["trash_path"] = "recycle-bin:" + path });
            }
            reviewed["trashed"] = trashed;
            pendingReceipt = reviewed;
            await RecordCoreAsync(state);
        });
        progress = null;
        Platform.TaskbarProgress.Set(shell, null);
        if (problem is not null) DisksModel.Error = problem;
        DisksModel.Notify();
    }

    /// <summary>The Recycle Bin takes one folder (or file); false when it could not, and the folder stays.</summary>
    static Task<bool> RecycleAsync(string path) => Task.Run(() =>
    {
        try
        {
            if (Directory.Exists(path))
                Microsoft.VisualBasic.FileIO.FileSystem.DeleteDirectory(path,
                    Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
            else if (File.Exists(path))
                Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(path,
                    Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);
            else return false;
            return true;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or OperationCanceledException
                                          or System.Security.SecurityException or ArgumentException)
        {
            return false;
        }
    });

    static async Task RecordAsync(AppState state, MainWindow shell)
    {
        var problem = await state.OperateAsync(Loc.T("Guardando el recibo"), () => RecordCoreAsync(state));
        progress = null;
        Platform.TaskbarProgress.Set(shell, null);
        if (problem is not null) DisksModel.Error = problem;
        DisksModel.Notify();
    }

    static async Task RecordCoreAsync(AppState state)
    {
        if (pendingReceipt is not { } parameters) return;
        progress = ("recording", 0, 0, "");
        DisksModel.Notify();
        var done = J.Copy(await state.Calls.WriteAsync("storage_accumulations_released", (JsonObject)parameters.DeepClone()));
        pendingReceipt = null;
        Show(done);
        await DisksModel.LoadAccumulationsAsync(state);
        await CodeProjectsList.LoadAccumulationsAsync(state);
    }

    static void Show(JsonNode? done)
    {
        release = null;
        receipt = done;
        progress = null;
        var bytes = DiskTargets.Bytes(J.D(done, "receipt", "moved_bytes"));
        Platform.Notifier.Show(Loc.T("Acumulados en la Papelera"), Loc.F("{0} en la Papelera de reciclaje; se liberan al vaciarla.", bytes), "library:disks");
        DisksModel.Notify();
    }

    static string Tail(string path)
    {
        var parts = path.Replace('\\', '/').Split('/', StringSplitOptions.RemoveEmptyEntries);
        return string.Join("/", parts.Skip(Math.Max(0, parts.Length - 2)));
    }

    static UIElement Progress((string Stage, int Processed, int Total, string Folder) now)
    {
        var title = now.Stage switch
        {
            "moving" => Loc.T("Mandando a la Papelera de reciclaje"),
            "recording" => Loc.T("Guardando el recibo"),
            _ => Loc.T("Comprobando las carpetas revisadas…"),
        };
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Height = 6, IsIndeterminate = now.Stage != "moving" || now.Total == 0 };
        if (!bar.IsIndeterminate) bar.Value = (double)now.Processed / now.Total;
        AutomationProperties.SetName(bar, Loc.T("Avance del envío a la Papelera de reciclaje"));
        var column = UI.Column(Space.S8, UI.Row(Space.S8, UI.Icon("\uE74D", 16, "warning"), UI.Text(title, TextRole.Heading, 15)), bar);
        if (now.Stage == "moving")
        {
            column.Children.Add(UI.Text(now.Folder, TextRole.Body, 13));
            column.Children.Add(UI.Text(Loc.F("{0} de {1} carpetas procesadas", now.Processed, now.Total), TextRole.Muted, 12));
        }
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }

    /// <summary>A compact receipt, with a bounded list when some folders stayed behind.</summary>
    static UIElement Receipt(JsonNode done)
    {
        var r = J.At(done, "receipt");
        var kept = J.Arr(r, "kept");
        var column = UI.Column(Space.S8,
            UI.Row(Space.S8, UI.Icon("\uE74D", 16, "success"),
                UI.Text(Loc.F("{0} carpetas en la Papelera de reciclaje · {1}", J.Arr(r, "moved").Count, DiskTargets.Bytes(J.D(r, "moved_bytes"))), TextRole.Heading, 15)),
            Caption(Loc.T("El espacio se libera al vaciar la Papelera de reciclaje. Hasta entonces puedes restaurar cualquiera desde ahí.")));
        if (kept.Count > 0)
        {
            column.Children.Add(UI.Text(Loc.F("Siguen en su sitio ({0}): no se pudieron mover.", kept.Count), TextRole.Body, 13));
            var list = UI.Column(Space.S4);
            foreach (var entry in kept)
            {
                var line = UI.Text(J.S(entry, "path"), TextRole.Muted, 12);
                line.IsTextSelectionEnabled = true;
                list.Children.Add(line);
            }
            column.Children.Add(new ScrollViewer { Content = list, MaxHeight = 144, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        }
        return UI.Surface(SurfaceKind.Panel, column, Space.S16);
    }

    static TextBlock Caption(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.TextWrapping = TextWrapping.Wrap;
        return block;
    }
}
