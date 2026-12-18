using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Shell;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Disks;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Pages.Disks;

/// <summary>
/// The pieces of Discos (DisksView.swift): the strip of disks, the summary bar of the disk, the treemap, the table and
/// the detail of the row in focus. They draw what <see cref="DisksModel"/> holds and call back; they never ask the engine.
/// </summary>
public static class DiskViews
{
    /// <summary>A class's own color (the Mac's system colors), at <paramref name="opacity"/>.</summary>
    public static SolidColorBrush ClassBrush(string key, double opacity = 1) =>
        ThemeService.NewBrush(ThemeColor.Hex(DiskClasses.Color(key)), opacity);

    // ----- Disks -----

    /// <summary>One chip per disk or folder: its icon, name and free space; the one on screen is selected.</summary>
    public static UIElement TargetStrip(IReadOnlyList<JsonNode?> targets, string? selected, Action<string> select)
    {
        var row = UI.Row(Space.S8);
        AutomationProperties.SetName(row, Loc.T("Discos"));
        foreach (var target in targets)
        {
            var id = DiskTargets.Id(target);
            var online = DiskTargets.Online(target);
            var usage = UI.Text(DiskTargets.Usage(target), TextRole.Muted, 12);
            var name = UI.Text(DiskTargets.Name(target), TextRole.Label, 12);
            var content = UI.Row(6, UI.Icon(DiskTargets.Glyph(target), 14, online ? "ink" : "muted"), name, usage);
            var chip = new NuToggle { Content = content, IsChecked = id == selected };
            AutomationProperties.SetName(chip, $"{DiskTargets.Name(target)}, {DiskTargets.Usage(target)}");
            ToolTipService.SetToolTip(chip, $"{Role(DiskTargets.Role(target))} · {J.S(target, "root")}");
            chip.Click += (_, _) => select(id);
            row.Children.Add(chip);
        }
        return new ScrollViewer
        {
            Content = row, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled,
        };
    }

    public static string Role(string role) => role switch
    {
        "archive" => Loc.T("Respaldo"), "work" => Loc.T("Edición"), "sound" => Loc.T("Sonido"), "builtin" or "system" => Loc.T("Este equipo"), "other" => Loc.T("Carpeta"), _ => role,
    };

    /// <summary>
    /// The disk's bar to scale of its whole capacity, by the lens's classes, with what was not counted; the legend, and
    /// when and how much was analyzed.
    /// </summary>
    public static UIElement Summary(JsonNode? target, string lens)
    {
        var parts = DiskClasses.Amounts(J.At(target, lens == DiskClasses.Content ? "kinds" : "safety"), DiskClasses.Order(lens));
        var total = Math.Max(1, J.D(target, "fs_total"));
        var uncounted = J.D(target, "uncounted");
        var uncountedTitle = DiskTargets.UncountedTitle(target);

        var bar = new Grid { Height = 10, Background = ThemeService.Current.Brush("raised"), CornerRadius = new CornerRadius(4) };
        var used = parts.Sum(p => p.Bytes) + uncounted;
        var columns = parts.Select(p => (p.Key, p.Bytes, Brush: ClassBrush(p.Key, 0.75), Tip: $"{DiskClasses.Title(p.Key)} · {DiskTargets.Bytes(p.Bytes)}")).ToList();
        if (uncounted > 0) columns.Add(("uncounted", uncounted, ThemeService.NewBrush(ThemeColor.Hex("#8E8E93"), 0.3), $"{uncountedTitle} · {DiskTargets.Bytes(uncounted)}"));
        foreach (var column in columns)
        {
            bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(column.Bytes, 0), GridUnitType.Star) });
            var cell = new Border { Background = column.Brush, Margin = new Thickness(0, 0, 1, 0) };
            ToolTipService.SetToolTip(cell, column.Tip);
            Grid.SetColumn(cell, bar.ColumnDefinitions.Count - 1);
            bar.Children.Add(cell);
        }
        // The free part of the disk, empty.
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(0, total - used), GridUnitType.Star) });
        AutomationProperties.SetAccessibilityView(bar, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);

        var legend = new StackPanel { Orientation = Orientation.Horizontal, Spacing = Space.S12 };
        foreach (var part in parts)
            legend.Children.Add(UI.Row(Space.S4, ColoredIcon(part.Key, 12), UI.Text($"{DiskClasses.Title(part.Key)} {DiskTargets.Bytes(part.Bytes)}", TextRole.Body, 12)));
        if (uncounted > 0) legend.Children.Add(UI.Text($"{uncountedTitle} {DiskTargets.Bytes(uncounted)}", TextRole.Muted, 12));
        legend.Children.Add(UI.Text(Loc.F("{0} libres", DiskTargets.Bytes(J.D(target, "fs_free"))), TextRole.Muted, 12));
        var legendScroll = new ScrollViewer
        {
            Content = legend, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled,
        };

        var facts = new List<string> { Loc.F("Analizado {0} · {1} archivos", DiskTargets.Ago(J.S(target, "indexed_at")), J.I(target, "files")) };
        if (!DiskTargets.Online(target)) facts.Add(Loc.T("datos de la última conexión"));
        var line = UI.Row(Space.S4, UI.Text(string.Join(" · ", facts), TextRole.Muted, 12));
        if (J.I(target, "unreadable") is > 0 and var unreadable)
        {
            var warning = UI.Colored(Loc.F("· {0} carpetas sin acceso", unreadable), "warning", 12);
            ToolTipService.SetToolTip(warning, string.Join("\n", J.Strings(target, "samples").Take(10)));
            line.Children.Add(warning);
        }
        return UI.Column(6, bar, legendScroll, line);
    }

    public static FontIcon ColoredIcon(string key, double size)
    {
        var icon = new FontIcon
        {
            Glyph = DiskClasses.Glyph(key), FontSize = size, FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
            Foreground = key == "mixed" ? ThemeService.Current.Brush("muted") : ClassBrush(key),
        };
        AutomationProperties.SetAccessibilityView(icon, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        return icon;
    }

    /// <summary>How a folder divides, drawn to scale (`ClassStrip`).</summary>
    public static UIElement ClassStrip(IReadOnlyList<(string Key, double Bytes)> parts, double width, double height = 5)
    {
        var grid = new Grid { Width = width, Height = height, ColumnSpacing = 1, CornerRadius = new CornerRadius(2) };
        foreach (var part in parts)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(part.Bytes, 0), GridUnitType.Star) });
            var cell = new Border { Background = ClassBrush(part.Key, part.Key == "unknown" ? 0.45 : 0.85) };
            Grid.SetColumn(cell, grid.ColumnDefinitions.Count - 1);
            grid.Children.Add(cell);
        }
        AutomationProperties.SetAccessibilityView(grid, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        return grid;
    }

    // ----- Treemap -----

    /// <summary>
    /// Squarified treemap (Nu9ve.Shell.Treemap) of the largest 40 rows and «Otros». A folder opens; an opaque folder or a
    /// file becomes the row in focus. A tile carries its class and, from the last Acumulados scan, what piles up inside.
    /// </summary>
    public static UIElement Treemap(IReadOnlyList<DiskRow> rows, double rest, string lens, string? selection, Func<DiskRow, double> accumulated,
        Action<DiskRow> act, double height = 300)
    {
        var shown = rows.Where(r => r.Allocated > 0).Take(40).ToList();
        var others = rest + rows.Where(r => r.Allocated > 0).Skip(40).Sum(r => r.Allocated);
        var canvas = new Canvas { Height = height };
        var surface = new Border
        {
            Child = canvas, Background = ThemeService.Current.Brush("surface"), CornerRadius = Space.Panel,
            BorderBrush = ThemeService.Current.Brush("line"), BorderThickness = new Thickness(ThemeService.Current.Roles.Skin.LineWidth()),
        };
        AutomationProperties.SetName(surface, Loc.T("Mapa de lo que ocupa"));
        if (shown.Count == 0 && others <= 0)
        {
            surface.Child = EmptyState.Build(Glyphs.Folder, Loc.T("Esta carpeta está vacía"));
            return surface;
        }
        void Draw(double width)
        {
            canvas.Children.Clear();
            if (width <= 0) return;
            var values = shown.Select(r => r.Allocated).Append(others).ToArray();
            var rects = Nu9ve.Shell.Treemap.Layout(values, new Nu9ve.Shell.Treemap.Rect(0, 0, width, height));
            var radius = new CornerRadius(Math.Min(4, ThemeService.Current.Roles.Skin.ControlRadius()));
            for (var i = 0; i < shown.Count; i++)
            {
                var r = rects[i];
                if (r.Width < 1 || r.Height < 1) continue;
                canvas.Children.Add(Tile(shown[i], r, lens, selection, accumulated(shown[i]), act, radius));
            }
            if (others > 0 && rects[^1] is { Width: > 1 } last)
            {
                var tile = new Border
                {
                    Width = Math.Max(0, last.Width - 2), Height = Math.Max(0, last.Height - 2), CornerRadius = radius,
                    Background = ThemeService.Current.Brush("raised"), Padding = new Thickness(5),
                };
                if (last.Width > 56 && last.Height > 32)
                    tile.Child = UI.Column(1, UI.Text(Loc.T("Otros"), TextRole.Body, 11), UI.Text(DiskTargets.Bytes(others), TextRole.Muted, 11));
                ToolTipService.SetToolTip(tile, Loc.F("Otros · {0}", DiskTargets.Bytes(others)));
                AutomationProperties.SetName(tile, Loc.F("Otros: {0}", DiskTargets.Bytes(others)));
                Canvas.SetLeft(tile, last.X + 1);
                Canvas.SetTop(tile, last.Y + 1);
                canvas.Children.Add(tile);
            }
        }
        canvas.SizeChanged += (_, e) => Draw(e.NewSize.Width);
        return surface;
    }

    static Border Tile(DiskRow row, Nu9ve.Shell.Treemap.Rect rect, string lens, string? selection, double piled, Action<DiskRow> act, CornerRadius radius)
    {
        var key = row.Key(lens);
        var tile = new Border
        {
            Width = Math.Max(0, rect.Width - 2), Height = Math.Max(0, rect.Height - 2), CornerRadius = radius, Padding = new Thickness(5),
            Background = key == "mixed" ? ThemeService.Current.Brush("raised") : ClassBrush(key, DiskClasses.TileOpacity(key)),
            BorderBrush = ThemeService.Current.Brush("ink"), BorderThickness = new Thickness(selection == row.Id ? 1.5 : 0),
        };
        var column = UI.Column(1);
        if (rect.Width > 56 && rect.Height > 32)
        {
            var name = UI.Text(row.Name, TextRole.Body, 11);
            name.TextWrapping = TextWrapping.NoWrap;
            name.TextTrimming = TextTrimming.CharacterEllipsis;
            column.Children.Add(UI.Row(3, ColoredIcon(key, 10), name));
            column.Children.Add(UI.Text(DiskTargets.Bytes(row.Allocated), TextRole.Muted, 11));
            if (piled > 0 && rect.Height > 46) column.Children.Add(UI.Row(3, UI.Icon("\uE7B8", 10, "warning"), UI.Colored(DiskTargets.Bytes(piled), "warning", 11)));
        }
        if (key == "mixed" && rect.Height > 44 && rect.Width > 30)
        {
            var strip = ClassStrip(row.Parts(lens), Math.Max(1, rect.Width - 12));
            if (strip is FrameworkElement element) element.Margin = new Thickness(0, 4, 0, 0);
            column.Children.Add(strip);
        }
        tile.Child = column;
        var tip = $"{row.Name} · {DiskTargets.Bytes(row.Allocated)} · {DiskClasses.Title(key)}" + (piled > 0 ? " · " + Loc.F("{0} acumulados", DiskTargets.Bytes(piled)) : "");
        ToolTipService.SetToolTip(tile, tip);
        AutomationProperties.SetName(tile, $"{row.Name}, {DiskTargets.Bytes(row.Allocated)}, {DiskClasses.Title(key)}");
        tile.Tapped += (_, _) => act(row);
        tile.PointerEntered += (_, _) => tile.Opacity = 0.85;
        tile.PointerExited += (_, _) => tile.Opacity = 1;
        Canvas.SetLeft(tile, rect.X + 1);
        Canvas.SetTop(tile, rect.Y + 1);
        return tile;
    }

    // ----- Table -----

    /// <summary>The table's order (the Mac's sortable columns): size by default.</summary>
    public static string Sort { get; set; } = "size";

    public static IReadOnlyList<DiskRow> Sorted(IReadOnlyList<DiskRow> rows) => Sort switch
    {
        "name" => rows.OrderBy(r => r.Name, StringComparer.CurrentCultureIgnoreCase).ToList(),
        "files" => rows.OrderByDescending(r => r.Files).ToList(),
        "state" => rows.OrderBy(r => r.StateTitle, StringComparer.CurrentCultureIgnoreCase).ToList(),
        _ => rows.OrderByDescending(r => r.Allocated).ToList(),
    };

    /// <summary>
    /// Nombre, Tamaño, Archivos and Estado, as the Mac's table. Selecting a row puts it in focus; a double click (or Enter)
    /// opens a folder. A header orders by its column.
    /// </summary>
    public static UIElement Table(IReadOnlyList<DiskRow> rows, string? selection, Action<DiskRow?> focus, Action<DiskRow> open, Action resort)
    {
        UIElement Header(string title, string key, GridLength width)
        {
            var button = new HyperlinkButton { Content = title + (Sort == key ? " ▾" : ""), Padding = new Thickness(0), FontSize = 12 };
            AutomationProperties.SetName(button, Loc.F("Ordenar por {0}", title.ToLowerInvariant()));
            button.Click += (_, _) => { Sort = key; resort(); };
            return button;
        }
        var header = Columns(Header(Loc.T("Nombre"), "name", Star), Header(Loc.T("Tamaño"), "size", Size), Header(Loc.T("Archivos"), "files", Count), Header(Loc.T("Estado"), "state", State));
        header.Padding = new Thickness(Space.S12, 0, Space.S12, 0);

        var list = new ListView { SelectionMode = ListViewSelectionMode.Single, MaxHeight = 360 };
        AutomationProperties.SetName(list, Loc.T("Contenido de la carpeta"));
        ListViewItem? chosen = null;
        foreach (var row in Sorted(rows))
        {
            var name = UI.Text(row.Name);
            name.TextWrapping = TextWrapping.NoWrap;
            name.TextTrimming = TextTrimming.CharacterEllipsis;
            var glyph = row.IsFolder ? (row.Opaque ? "\uE7B8" : Glyphs.Folder) : DiskClasses.Glyph(row.ContentKey);
            var state = UI.Row(6, ColoredIcon(row.SafetyKey, 11),
                row.SafetyKey == "mixed" ? UI.Text(row.StateTitle, TextRole.Muted, 12) : UI.Text(row.StateTitle, TextRole.Body, 12));
            if (row.SafetyKey == "mixed") state.Children.Add(ClassStrip(row.Parts(DiskClasses.Safety), 44));
            var size = UI.Text(DiskTargets.Bytes(row.Allocated), TextRole.Mono);
            var files = UI.Text(row.Files.ToString(System.Globalization.CultureInfo.InvariantCulture), TextRole.Mono);
            var grid = Columns(UI.Row(Space.S8, UI.Icon(glyph, 14, row.IsFolder ? "accentText" : "muted"), name), size, files, state);
            var item = new ListViewItem { Content = grid, Tag = row.Id, HorizontalContentAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetName(item, $"{row.Name}, {DiskTargets.Bytes(row.Allocated)}, {row.StateTitle}");
            var target = row;
            item.DoubleTapped += (_, _) => { if (target.IsFolder && !target.Opaque) open(target); };
            item.KeyDown += (_, e) =>
            {
                if (e.Key == Windows.System.VirtualKey.Enter && target.IsFolder && !target.Opaque) { e.Handled = true; open(target); }
            };
            list.Items.Add(item);
            if (row.Id == selection) chosen = item;
        }
        if (chosen is not null) list.SelectedItem = chosen;
        list.SelectionChanged += (_, _) =>
        {
            var id = (list.SelectedItem as ListViewItem)?.Tag as string;
            focus(rows.FirstOrDefault(r => r.Id == id));
        };
        var body = UI.Column(Space.S4, header, list);
        return UI.Surface(SurfaceKind.Panel, body, Space.S8);
    }

    static readonly GridLength Star = new(1, GridUnitType.Star);
    static readonly GridLength Size = new(84);
    static readonly GridLength Count = new(64);
    static readonly GridLength State = new(170);

    static Grid Columns(UIElement name, UIElement size, UIElement files, UIElement state)
    {
        var grid = UI.Columns((name, Star), (size, Size), (files, Count), (state, State));
        grid.ColumnSpacing = Space.S8;
        return grid;
    }

    // ----- Detail -----

    /// <summary>
    /// Plain words for the row in focus, or for the folder on screen: its size, what piles up inside and its classes.
    /// Never «safe to delete»: only a release plan can decide that.
    /// </summary>
    public static UIElement Detail(JsonNode? target, JsonNode? tree, DiskRow? row, string folderPath, JsonNode? accumulations, Action openAccumulations)
    {
        var folderName = folderPath.Length == 0 ? (target is null ? "" : DiskTargets.Name(target)) : J.S(tree, "name");
        var name = UI.Text(row?.Name ?? folderName, TextRole.Body, 13);
        name.IsTextSelectionEnabled = true;
        name.TextWrapping = TextWrapping.NoWrap;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        var size = UI.Text(DiskTargets.Bytes(row?.Allocated ?? J.D(tree, "allocated")), TextRole.Muted, 13);
        var column = UI.Column(2, UI.Row(6, name, size));
        var here = row is { IsFolder: false } ? (0.0, 0) : DiskTargets.Accumulated(target, accumulations, row?.Id ?? folderPath);
        if (here.Item2 > 0)
        {
            var link = new HyperlinkButton { Content = Loc.T("Ver acumulados…"), Padding = new Thickness(0), FontSize = 12 };
            link.Click += (_, _) => openAccumulations();
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE7B8", 12, "warning"),
                UI.Colored(Loc.F("{0} acumulados en {1} lugares", DiskTargets.Bytes(here.Item1), here.Item2), "warning", 12), link));
        }
        if (row is { IsFolder: false } file)
        {
            var explanation = UI.Text(file.FileExplanation(), TextRole.Muted, 12);
            explanation.IsTextSelectionEnabled = true;
            column.Children.Add(explanation);
        }
        else
        {
            var safety = row?.Value is { } value ? J.At(value, "safety") : J.At(tree, "safety");
            var parts = DiskClasses.Amounts(safety, DiskClasses.SafetyOrder).Select(p => $"{DiskClasses.Title(p.Key)} {DiskTargets.Bytes(p.Bytes)}");
            var line = UI.Text(string.Join(" · ", parts), TextRole.Muted, 12);
            line.TextWrapping = TextWrapping.NoWrap;
            line.TextTrimming = TextTrimming.CharacterEllipsis;
            column.Children.Add(line);
        }
        return column;
    }
}
