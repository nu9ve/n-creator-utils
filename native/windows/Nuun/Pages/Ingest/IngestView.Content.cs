using System.Diagnostics;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Ingest;
using Nuun.Core.Shell;
using Nuun.Pages.Ingest;
using Nuun.Ui;
using Windows.System;
using Nuun.Core.Localization;

namespace Nuun.Pages;

/// <summary>
/// Entrada, second half: what the source holds (Mac `ContentStep`, `ImportGrid`, `UnitPreview`, `AssignPanel`).
/// Filters, a 16:9 grid of the system's thumbnails, selection with click, Ctrl and Mayús, the preview with Espacio,
/// and the bulk assignment that goes to the planner as `assignments`.
/// </summary>
public sealed partial class IngestView
{
    const int GridPage = 240;
    static readonly string[] Cameras = ["auto", "dji-drone", "dji-360", "dji-action", "sony", "canon", "nikon", "gopro", "h6", "insta360", "generic"];
    static readonly SolidColorBrush Scrim = new(ColorHelper.FromArgb(178, 0, 0, 0));
    static readonly SolidColorBrush OnScrim = new(Colors.White);

    readonly Border contentHost = new();
    readonly Border panelHost = new();
    readonly Dictionary<string, Border> rings = [];
    readonly Dictionary<string, FrameworkElement> cards = [];
    Grid? cardGrid;
    int gridColumns = 1;
    int shownUnits = GridPage;
    string shownFor = "";
    /// <summary>The unit whose project is being typed on its card.</summary>
    string? editingUnit;

    bool SourceOnWorkDisk => state.SourceWorkVolume is not null;

    UIElement ContentStep()
    {
        contentHost.Child = BuildContent();
        if (contentHost.Parent is Panel parent) parent.Children.Remove(contentHost);
        return contentHost;
    }

    /// <summary>Filters and assignments change only this part: the source and the project field keep the keyboard.</summary>
    void RefreshContent()
    {
        contentHost.Child = BuildContent();
        RefreshFooter();
    }

    UIElement BuildContent()
    {
        rings.Clear();
        cards.Clear();
        if (shownFor != Draft.SourceKey(state.Archive) + Draft.TypeFilter + Draft.DayFilter + Draft.SessionFilter)
        {
            shownFor = Draft.SourceKey(state.Archive) + Draft.TypeFilter + Draft.DayFilter + Draft.SessionFilter;
            shownUnits = GridPage;
        }
        var column = UI.Column(Space.S12, FilterRow());
        var support = Draft.Units.Where(u => u.IsSupport).ToList();
        if (support.Count > 0 && Draft.TypeFilter is not ("support" or "all"))
            column.Children.Add(UI.Text(Loc.F("Datos de cámara incluidos en el respaldo: {0} archivos", support.Sum(u => u.Paths.Count)), TextRole.Muted, 12));
        if (MissionViews.ContentBanner(state) is { } banner) column.Children.Add(banner);
        if (Draft.TypeFilter == "likely_unregistered" && Draft.VisibleUnits.FirstOrDefault()?.MissionFlowProject is { Length: > 0 } flowProject)
        {
            var visible = Draft.VisibleUnits.Select(u => u.Id).ToHashSet();
            column.Children.Add(UI.Row(Space.S8,
                UI.Text(Loc.T("Sin registro de misión, pero son nadir a altura de vuelo."), TextRole.Muted, 12),
                Link(Loc.F("Usar «{0}» en las {1}", flowProject, visible.Count), () =>
                {
                    state.ChangeUnits(d => { foreach (var unit in d.Units.Where(u => visible.Contains(u.Id))) unit.Project = flowProject; });
                    RefreshContent();
                })));
        }
        if (state.DiscoveryLoading)
            column.Children.Add(UI.Row(Space.S8, new ProgressRing { IsActive = true, Width = 16, Height = 16 },
                UI.Text(Loc.T("Leyendo archivos… Las miniaturas se cargan conforme aparecen."), TextRole.Muted, 12)));
        if (state.DiscoveryError.Length > 0)
            column.Children.Add(UI.Column(Space.S4, Banner.Build(BannerTone.Warning, state.DiscoveryError),
                UI.Button(Loc.T("Reintentar"), () => _ = state.DiscoverAsync(), glyph: Glyphs.Refresh)));
        if (state.Maqueta && state.Source is not null)
            column.Children.Add(Wrap(UI.Text(Loc.T("Maqueta: el contenido lo lee el motor de Rust junto a la app; aquí no hay archivos que mostrar."), TextRole.Muted, 12)));

        var grid = UnitGrid();
        var showsPanel = Draft.Units.Count > 0 && Draft.TargetIds.Count > 0;
        panelHost.Child = showsPanel && !Compact ? AssignPanel() : null;
        if (panelHost.Parent is Panel old) old.Children.Remove(panelHost);
        if (Compact)
        {
            column.Children.Add(grid);
            if (showsPanel) column.Children.Add(CompactAssign());
        }
        else if (showsPanel)
            column.Children.Add(UI.Columns((grid, new GridLength(1, GridUnitType.Star)), (panelHost, new GridLength(280 + Space.S16))));
        else column.Children.Add(grid);
        column.IsHitTestVisible = !state.Busy;
        return column;
    }

    // ---------- Filters (type, date, session) ----------

    UIElement FilterRow()
    {
        var chips = UI.Row(Space.S4);
        foreach (var (key, label, glyph) in IngestDraft.Filters)
        {
            if (!Draft.ShowsFilter(key)) continue;
            var total = Draft.Count(key);
            var chip = UI.Toggle($"{label} {total}", Draft.TypeFilter == key, () =>
            {
                Draft.TypeFilter = key;
                Draft.Selection.Clear();
                Draft.Anchor = null;
                RefreshContent();
            }, glyph);
            AutomationProperties.SetName(chip, Loc.F("{0}, {1}", label, total));
            chips.Children.Add(chip);
        }
        var scroll = new ScrollViewer
        {
            Content = chips, HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        };
        var tools = UI.Row(Space.S8);
        if (Draft.UnitDays.Count > 1)
            tools.Children.Add(Choice(Draft.DayFilter.Length == 0 ? Loc.T("Fecha") : Draft.DayFilter, "\uE787", Loc.T("Todas las fechas"),
                Draft.UnitDays.Select(d => (d.Day, $"{d.Day} · {d.Count}")), value => Draft.DayFilter = value));
        if (Draft.UnitSessions.Count > 1)
            tools.Children.Add(Choice(Draft.SessionFilter.Length == 0 ? Loc.T("Sesión") : Draft.SessionFilter, "\uE707", Loc.T("Todas las sesiones"),
                Draft.UnitSessions.Select(s => (s.Session, $"{s.Session} · {s.Count}")), value => Draft.SessionFilter = value));
        var bytes = UI.Text(Presentation.Bytes(Draft.VisibleUnits.Sum(u => u.Bytes)), TextRole.Muted, 12);
        bytes.VerticalAlignment = VerticalAlignment.Center;
        tools.Children.Add(bytes);
        var read = UI.Button(Draft.Units.Count == 0 ? Loc.T("Inspeccionar") : Loc.T("Actualizar"), () => _ = state.DiscoverAsync(), glyph: Glyphs.Refresh);
        read.IsEnabled = Draft.Source.Length > 0 && !state.DiscoveryLoading && !state.Maqueta && !state.Busy;
        tools.Children.Add(read);
        return UI.Columns((scroll, new GridLength(1, GridUnitType.Star)), (tools, GridLength.Auto));
    }

    DropDownButton Choice(string title, string glyph, string all, IEnumerable<(string Value, string Label)> options, Action<string> choose)
    {
        var menu = new MenuFlyout();
        var reset = new MenuFlyoutItem { Text = all };
        reset.Click += (_, _) => { choose(""); Draft.Selection.Clear(); RefreshContent(); };
        menu.Items.Add(reset);
        foreach (var (value, label) in options)
        {
            var item = new MenuFlyoutItem { Text = label };
            item.Click += (_, _) => { choose(value); Draft.Selection.Clear(); Draft.Anchor = null; RefreshContent(); };
            menu.Items.Add(item);
        }
        return new DropDownButton { Content = UI.Row(Space.S4, UI.Icon(glyph, 12), UI.Text(title, TextRole.Body, 12)), Flyout = menu };
    }

    // ---------- The grid (Mac `ImportGrid`) ----------

    UIElement UnitGrid()
    {
        var visible = Draft.VisibleUnits;
        if (visible.Count == 0)
        {
            if (state.DiscoveryLoading) return new Border { Height = 0 };
            var text = Draft.Source.Length == 0 ? Loc.T("Elige una fuente para comenzar.")
                : !state.ContentLoaded ? Loc.T("Pulsa «Inspeccionar» para ver sus archivos.")
                : Loc.T("No hay archivos de este tipo o capturas terminadas nuevas.");
            return EmptyState.Build("\uE91B", text);
        }
        var shown = visible.Take(shownUnits).ToList();
        var grid = new Grid { ColumnSpacing = 14, RowSpacing = 14, Padding = new Thickness(Space.S4, Space.S4, Space.S12, Space.S4) };
        cardGrid = grid;
        var items = new List<FrameworkElement>(shown.Count);
        foreach (var unit in shown)
        {
            var card = Card(unit);
            cards[unit.Id] = card;
            items.Add(card);
            grid.Children.Add(card);
        }
        var minimum = Compact ? 150.0 : 180.0;
        grid.SizeChanged += (_, e) =>
        {
            var count = Math.Clamp((int)((e.NewSize.Width + 14) / (minimum + 14)), 1, Math.Max(1, shown.Count));
            if (count != gridColumns || grid.ColumnDefinitions.Count == 0) Place(grid, items, count);
        };
        Place(grid, items, Math.Min(gridColumns, Math.Max(1, shown.Count)));
        var column = UI.Column(Space.S8, grid);
        if (visible.Count > shown.Count)
            column.Children.Add(UI.Button(Loc.F("Mostrar más ({0} restantes)", visible.Count - shown.Count), () => { shownUnits += GridPage; RefreshContent(); }));
        return column;
    }

    void Place(Grid grid, List<FrameworkElement> items, int columns)
    {
        gridColumns = columns;
        grid.ColumnDefinitions.Clear();
        grid.RowDefinitions.Clear();
        for (var c = 0; c < columns; c++) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var rows = (items.Count + columns - 1) / columns;
        for (var r = 0; r < rows; r++) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        for (var i = 0; i < items.Count; i++)
        {
            Grid.SetRow(items[i], i / columns);
            Grid.SetColumn(items[i], i % columns);
        }
    }

    /// <summary>Redraws one card in place (a mark, a discard, its project), keeping its cell.</summary>
    void RefreshCard(string id)
    {
        if (cardGrid is not { } grid || !cards.TryGetValue(id, out var old) || Draft.Units.FirstOrDefault(u => u.Id == id) is not { } unit) return;
        var index = grid.Children.IndexOf(old);
        if (index < 0) return;
        var card = Card(unit);
        Grid.SetRow(card, Grid.GetRow(old));
        Grid.SetColumn(card, Grid.GetColumn(old));
        grid.Children[index] = card;
        cards[id] = card;
        RefreshFooter();
    }

    /// <summary>The selection rings and the assignment panel follow a click; nothing else is drawn again.</summary>
    void RefreshSelection()
    {
        foreach (var (id, ring) in rings) ring.BorderBrush = Draft.Selection.Contains(id) ? Brush("accentText") : null;
        var showsPanel = Draft.Units.Count > 0 && Draft.TargetIds.Count > 0;
        panelHost.Child = showsPanel && !Compact ? AssignPanel() : null;
        if (selectionNote is not null)
            selectionNote.Text = Draft.Selection.Count == 0 ? "" : Loc.F("Aplicar a {0} seleccionados", Draft.Selection.Count);
    }

    // ---------- One unit (Mac `UnitPreview`) ----------

    FrameworkElement Card(IngestUnit unit)
    {
        var selected = Draft.Selection.Contains(unit.Id);
        var frame = new Grid { CornerRadius = Space.Control, Background = Brush("raised") };
        var preview = Draft.PreviewFile(unit);
        var video = preview is not null && IngestUnit.IsVideoPath(preview);
        var placeholder = UI.Icon(video ? "\uE714" : preview is not null ? "\uE91B" : "\uE8A5", 22, "muted");
        placeholder.HorizontalAlignment = HorizontalAlignment.Center;
        placeholder.VerticalAlignment = VerticalAlignment.Center;
        var image = new Image { Stretch = Stretch.Uniform };
        frame.Children.Add(placeholder);
        frame.Children.Add(image);
        // 16:9 at any width.
        frame.SizeChanged += (_, e) =>
        {
            var height = e.NewSize.Width * 9 / 16;
            if (Math.Abs(frame.Height - height) > 0.5 || double.IsNaN(frame.Height)) frame.Height = height;
        };
        if (preview is not null) LoadWhenSeen(frame, image, placeholder, preview);
        frame.Opacity = unit.Discard ? 0.35 : 1;

        // Overlays: the profile, what a Stalker session or a clip group holds, the discard and the editing mark.
        var profile = Pill(state.ProfileName(unit.Profile.Length > 0 ? unit.Profile : Draft.Profile));
        profile.HorizontalAlignment = HorizontalAlignment.Right;
        profile.VerticalAlignment = VerticalAlignment.Top;
        var overlays = new Grid();
        overlays.Children.Add(profile);
        if (unit.IsStalker)
        {
            var parts = new List<string> { Loc.Count(unit.Tracks, "{0} pista", "{0} pistas") };
            if (IngestUnit.DurationLabel(unit.Duration) is { } duration) parts.Add(duration);
            parts.Add(Loc.Count(unit.Paths.Count, "{0} archivo", "{0} archivos"));
            var caption = Caption(UI.Column(0,
                Trim(Colored($"Stalker · {(unit.CreatedAt.Length >= 16 ? unit.CreatedAt[..16] : unit.CreatedAt).Replace('T', ' ')}", 11, true)),
                Trim(Colored(string.Join(" · ", parts), 11, false))));
            caption.Margin = new Thickness(Space.S4, 0, Space.S32, Space.S8);
            overlays.Children.Add(caption);
        }
        else if ((unit.IsInsta360 || unit.DetectedFamily == "h6") && unit.Paths.Count > 1)
            overlays.Children.Add(Caption(Colored(Loc.F("{0} archivos juntos", unit.Paths.Count), 11, true)));
        if (unit.CanDiscard)
        {
            var discard = OverlayButton(unit.Discard ? "\uE74D" : "\uE74D", unit.Discard ? "warning" : "ink",
                unit.Discard ? Loc.T("Conservar: vuelve al respaldo") : Loc.T("Descartar: no se respalda; si limpias la SD, se borra sin copia"),
                unit.Discard ? Loc.T("Conservar") : Loc.T("Descartar"));
            discard.HorizontalAlignment = HorizontalAlignment.Right;
            discard.VerticalAlignment = VerticalAlignment.Bottom;
            discard.Click += (_, _) =>
            {
                state.ChangeUnits(_ => unit.Discard = !unit.Discard);
                RefreshCard(unit.Id);
            };
            overlays.Children.Add(discard);
        }
        var marked = Draft.CopyChoice == "some" && unit.CopyForEditing;
        Button? editing = null;
        if (Draft.MarksEditingPerUnit(SourceOnWorkDisk) && unit.CanCopyForEditing)
        {
            editing = new Button
            {
                Content = UI.Row(Space.S4, UI.Icon(marked ? Glyphs.Check : "\uE8C6", 10, marked ? "onAccent" : "ink"),
                    Colored(marked ? Loc.T("Edición") : Loc.T("+ Edición"), 11, true, marked ? "onAccent" : "ink")),
                Background = marked ? Brush("accentText") : Brush("canvas"), Padding = Space.Pad(Space.S8, Space.S2),
                CornerRadius = Space.Pill(20), BorderThickness = new Thickness(0), Margin = Space.All(Space.S4),
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
                Visibility = marked || Draft.CopyChoice == "some" ? Visibility.Visible : Visibility.Collapsed,
            };
            var tip = marked ? Loc.T("Va al respaldo y también al SSD para editar. Toca para dejarla sólo en el respaldo.")
                : Loc.T("Copiar también al SSD para editar; el respaldo no cambia");
            ToolTipService.SetToolTip(editing, tip);
            AutomationProperties.SetName(editing, marked ? Loc.T("Quitar de la copia para editar") : Loc.T("Copiar también para editar"));
            editing.Click += (_, _) =>
            {
                var choice = Draft.CopyChoice;
                var changed = false;
                state.ChangeUnits(d => changed = d.ToggleEditingCopy(unit.Id, SourceOnWorkDisk));
                if (!changed) return;
                // The choice of the whole batch moved (none ⇄ some): the destinations say it too.
                if (Draft.CopyChoice != choice) RefreshContent();
                else RefreshCard(unit.Id);
            };
            overlays.Children.Add(editing);
        }

        var ring = new Border
        {
            BorderThickness = new Thickness(3), CornerRadius = Space.Control, IsHitTestVisible = false,
            BorderBrush = selected ? Brush("accentText") : null,
        };
        rings[unit.Id] = ring;
        var stack = new Grid();
        stack.Children.Add(frame);
        stack.Children.Add(ring);
        var thumbnail = new Button
        {
            Content = stack, Padding = new Thickness(0), BorderThickness = new Thickness(0), Background = null,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            VerticalContentAlignment = VerticalAlignment.Stretch,
        };
        AutomationProperties.SetName(thumbnail, unit.Discard ? Loc.F("{0}, {1}, descartada", UnitTitle(unit), Presentation.Bytes(unit.Bytes))
            : $"{UnitTitle(unit)}, {Presentation.Bytes(unit.Bytes)}");
        thumbnail.Click += (_, _) =>
        {
            Draft.Select(unit.Id, extend: Down(VirtualKey.Control), range: Down(VirtualKey.Shift));
            RefreshSelection();
        };
        thumbnail.AddHandler(UIElement.DoubleTappedEvent, new DoubleTappedEventHandler((_, _) => _ = PreviewAsync(unit)), true);
        var cell = new Grid();
        cell.Children.Add(thumbnail);
        cell.Children.Add(overlays);
        if (editing is { } mark)
        {
            cell.PointerEntered += (_, _) => mark.Visibility = Visibility.Visible;
            cell.PointerExited += (_, _) => mark.Visibility = marked || Draft.CopyChoice == "some" ? Visibility.Visible : Visibility.Collapsed;
        }
        var details = Details(unit);
        return UI.Column(Space.S4, cell, details);
    }

    static string UnitTitle(IngestUnit unit) => unit.IsStalker ? Loc.T("Sesión Stalker") : IngestUnit.FileName(unit.Paths.FirstOrDefault() ?? "");

    static bool Down(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);

    /// <summary>The system's thumbnail, asked for only when the card comes near the screen.</summary>
    static void LoadWhenSeen(FrameworkElement frame, Image image, UIElement placeholder, string path)
    {
        var started = false;
        frame.EffectiveViewportChanged += async (_, e) =>
        {
            if (started || e.BringIntoViewDistanceY > 600 || e.BringIntoViewDistanceX > 600) return;
            started = true;
            if (await ThumbnailCache.LoadAsync(path) is { } bitmap)
            {
                image.Source = bitmap;
                placeholder.Visibility = Visibility.Collapsed;
            }
        };
    }

    UIElement Details(IngestUnit unit)
    {
        var column = UI.Column(Space.S2);
        if (!unit.IsStalker)
        {
            var name = UI.Text(IngestUnit.FileName(unit.Paths.FirstOrDefault() ?? ""), TextRole.Body, 12);
            name.TextTrimming = TextTrimming.CharacterEllipsis;
            column.Children.Add(name);
            column.Children.Add(Trim(UI.Text(Presentation.Bytes(unit.Bytes) + (unit.DetectedCamera.Length == 0 ? "" : " · " + unit.DetectedCamera), TextRole.Muted, 11)));
            if (unit.ConvertsHandycamMovie) column.Children.Add(Mark("\uE714", Loc.T("Video · Convertir a MP4"), "muted"));
            if (unit.Discard) column.Children.Add(Mark("\uE74D", Loc.T("Descartada · no se respalda"), "warning"));
            else if (unit.MissionState == "matched") column.Children.Add(Mark("\uE707", unit.MissionPlan, "ink"));
            else if (unit.MissionState == "none" && unit.MissionLikely) column.Children.Add(Mark("\uE1D3", Loc.T("Sin registro · parece de misión"), "muted"));
            else if (unit.MissionState == "pending_export")
                column.Children.Add(Mark("\uE823", unit.MissionLikely ? Loc.T("Falta el export · parece de misión") : Loc.T("Falta el export"), "warning"));
        }
        if (unit.IsOther)
        {
            var include = Link(unit.IncludeOther ? Loc.T("Incluir en el respaldo ✓") : Loc.T("Se queda en la SD"), () =>
            {
                state.ChangeUnits(_ => unit.IncludeOther = !unit.IncludeOther);
                RefreshCard(unit.Id);
            });
            ToolTipService.SetToolTip(include, Loc.T("Incluye este archivo para respaldarlo y aplicarle la limpieza del plan"));
            column.Children.Add(include);
        }
        else if (unit.IsSupport) column.Children.Add(UI.Text(Loc.T("Datos de cámara incluidos · sin proyecto propio"), TextRole.Muted, 12));
        else if (editingUnit == unit.Id) column.Children.Add(UnitProjectEditor(unit));
        else
        {
            var effective = unit.Project.Length > 0 ? unit.Project : Draft.Project;
            UIElement label = effective.Length == 0
                ? Trim(UI.Colored(unit.SuggestedProject.Length == 0 ? Loc.T("Sin proyecto") : Loc.F("Sugerido: {0}", unit.SuggestedProject), "warning", 11))
                : UI.Row(Space.S4, Trim(UI.Text(effective, TextRole.Body, 11)), unit.Project.Length == 0 ? UI.Text(Loc.T("lote"), TextRole.Muted, 9) : null);
            var pencil = new Button { Content = UI.Icon("\uE70F", 11), Background = null, BorderThickness = new Thickness(0), Padding = Space.All(Space.S2) };
            AutomationProperties.SetName(pencil, Loc.T("Cambiar proyecto de esta unidad"));
            ToolTipService.SetToolTip(pencil, Loc.T("Cambiar proyecto de esta unidad"));
            pencil.Click += (_, _) => { editingUnit = unit.Id; RefreshCard(unit.Id); };
            column.Children.Add(UI.Columns((label, new GridLength(1, GridUnitType.Star)), (pencil, GridLength.Auto)));
        }
        if (unit.DetectedCamera.StartsWith("dji", StringComparison.OrdinalIgnoreCase) || unit.Camera != "auto")
            column.Children.Add(CameraMenu(unit));
        return column;
    }

    /// <summary>The pencil puts the cursor in the field: type and Enter saves, no second click.</summary>
    UIElement UnitProjectEditor(IngestUnit unit)
    {
        var field = new TextBox { Text = unit.Project, PlaceholderText = unit.IsStalker ? Loc.T("Proyecto de esta sesión") : Loc.T("Proyecto de este archivo"), FontSize = 12 };
        AutomationProperties.SetName(field, field.PlaceholderText);
        var preview = new ProjectNamePreview(state);
        preview.Update(unit.Project);
        void Done() { editingUnit = null; RefreshCard(unit.Id); }
        field.TextChanged += (_, _) =>
        {
            var value = field.Text.Trim();
            if (value == unit.Project) return;
            state.ChangeUnits(_ => unit.Project = value);
            preview.Update(value);
        };
        field.KeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Enter) { e.Handled = true; Done(); }
            else if (e.Key == VirtualKey.Escape) { e.Handled = true; Done(); }
        };
        field.Loaded += (_, _) => field.Focus(FocusState.Programmatic);
        var ok = new Button { Content = UI.Icon(Glyphs.Check, 11), Background = null, BorderThickness = new Thickness(0), Padding = Space.All(Space.S2) };
        AutomationProperties.SetName(ok, Loc.T("Listo"));
        ok.Click += (_, _) => Done();
        var column = UI.Column(Space.S2, UI.Columns((field, new GridLength(1, GridUnitType.Star)), (ok, GridLength.Auto)), preview.Root);
        if (unit.Project.Length == 0 && unit.SuggestedProject.Length > 0)
            column.Children.Add(Link(Loc.F("Sugerido: {0}", unit.SuggestedProject), () =>
            {
                state.ChangeUnits(_ => { unit.Project = unit.SuggestedProject; unit.Country = unit.SuggestedCountry; });
                Done();
            }));
        return column;
    }

    UIElement CameraMenu(IngestUnit unit)
    {
        var menu = new MenuFlyout();
        foreach (var value in Cameras.Take(8).Append("generic").Distinct())
        {
            var item = new MenuFlyoutItem { Text = value == "auto" ? Loc.T("Detectada") : value };
            item.Click += (_, _) => { state.ChangeUnits(_ => unit.Camera = value); RefreshContent(); };
            menu.Items.Add(item);
        }
        var review = unit.NeedsCameraReview;
        var label = unit.Camera == "auto" ? unit.DetectedCamera : unit.Camera;
        var button = new DropDownButton
        {
            Content = UI.Row(Space.S4, UI.Icon(review ? "\uE897" : "\uE722", 11, review ? "warning" : "ink"), UI.Text(label, TextRole.Body, 11)),
            Flyout = menu, Padding = Space.Pad(Space.S4, Space.S2),
        };
        AutomationProperties.SetName(button, Loc.F("Clasificar cámara: {0}", label));
        ToolTipService.SetToolTip(button, Loc.T("Clasificar cámara"));
        return button;
    }

    // ---------- Bulk assignment (Mac `AssignPanel`) ----------

    TextBlock? selectionNote;

    UIElement CompactAssign()
    {
        selectionNote = UI.Text(Draft.Selection.Count == 0 ? "" : Loc.F("Aplicar a {0} seleccionados", Draft.Selection.Count), TextRole.Muted, 12);
        selectionNote.VerticalAlignment = VerticalAlignment.Center;
        var open = UI.Button(Loc.T("Editar asignación"), glyph: "\uE9E9");
        open.Click += (_, _) =>
        {
            var scroll = new ScrollViewer { Content = AssignPanel(), MaxHeight = 350, Width = 320 };
            new Flyout { Content = scroll }.ShowAt(open);
        };
        return UI.Columns((selectionNote, new GridLength(1, GridUnitType.Star)), (open, GridLength.Auto));
    }

    UIElement AssignPanel()
    {
        // Computed once: `TargetIds` builds a set from every visible unit (Mac fix of 2026-12-18).
        var ids = Draft.TargetIds;
        var count = ids.Count;
        var targets = Draft.Units.Where(u => ids.Contains(u.Id)).ToList();
        var column = UI.Column(Space.S8);
        var title = UI.Text(Draft.Selection.Count == 0 ? Loc.F("Aplicar a los {0} visibles", count) : Loc.F("Aplicar a {0} seleccionados", count), TextRole.Heading, 14);
        UIElement? select = Draft.Selection.Count > 0
            ? Link(Loc.T("Quitar selección"), () => { Draft.Selection.Clear(); Draft.Anchor = null; RefreshSelection(); })
            : Draft.VisibleUnits.Count > 0
                ? Link(Loc.T("Seleccionar todo"), () => { foreach (var unit in Draft.VisibleUnits) Draft.Selection.Add(unit.Id); RefreshSelection(); })
                : null;
        column.Children.Add(select is null ? title : UI.Columns((title, new GridLength(1, GridUnitType.Star)), (select, GridLength.Auto)));
        if (!targets.Any(u => !u.IsSupport))
        {
            column.Children.Add(Wrap(UI.Text(Loc.T("Los auxiliares se respaldan con el ingreso; no necesitan proyecto propio."), TextRole.Muted, 12)));
            return UI.Surface(SurfaceKind.Panel, column, Space.S12);
        }

        // A click on a project applies it at once; typing waits for Aplicar.
        ProjectPicker? picker = null;
        void ApplyTitle()
        {
            var value = picker?.Text.Trim() ?? "";
            if (value.Length > 0) Apply(u => u.Project = value);
        }
        picker = new ProjectPicker(state, "", Loc.T("Proyecto de la selección"), state.ContextProjectNames, chips: 5,
            onPick: _ => ApplyTitle(), onSubmit: ApplyTitle);
        projectFields["assign"] = picker.Field;
        var apply = UI.Button(Loc.T("Aplicar"), ApplyTitle);
        column.Children.Add(UI.Columns((picker.Root, new GridLength(1, GridUnitType.Star)), (apply, GridLength.Auto)));
        column.Children.Add(Link(Loc.T("Usar el proyecto del lote"), () => Apply(u => u.Project = "")));
        if (DiscardControls(targets) is { } discard) column.Children.Add(discard);
        column.Children.Add(MetadataMenus());
        column.Children.Add(UI.Rule());
        foreach (var part in CopyControls()) column.Children.Add(part);
        if (RawControls(targets) is { } raw) column.Children.Add(raw);
        column.Children.Add(Wrap(UI.Text(Loc.T("Clic selecciona · Ctrl o Mayús amplían · Espacio abre la vista previa"), TextRole.Muted, 11)));
        return UI.Surface(SurfaceKind.Panel, column, Space.S12);
    }

    /// <summary>One bulk change on the selection (or what is visible), then the grid and the panel again.</summary>
    void Apply(Action<IngestUnit> change)
    {
        state.ChangeUnits(d => d.UpdateTargets(change));
        RefreshContent();
    }

    UIElement MetadataMenus()
    {
        var profiles = new MenuFlyout();
        var batch = new MenuFlyoutItem { Text = Loc.F("Perfil del lote: {0}", state.ProfileName(Draft.Profile)) };
        batch.Click += (_, _) => Apply(u => u.Profile = "");
        profiles.Items.Add(batch);
        foreach (var profile in state.Snapshot.Profiles)
        {
            var item = new MenuFlyoutItem { Text = profile.Name };
            var id = profile.Id;
            item.Click += (_, _) => Apply(u => u.Profile = id);
            profiles.Items.Add(item);
        }
        var cameras = new MenuFlyout();
        foreach (var value in Cameras)
        {
            var item = new MenuFlyoutItem { Text = value == "auto" ? Loc.T("Detectada") : value };
            item.Click += (_, _) => Apply(u => u.Camera = value);
            cameras.Items.Add(item);
        }
        var country = new TextBox { PlaceholderText = Loc.T("País"), Width = 72 };
        AutomationProperties.SetName(country, Loc.T("País de la selección"));
        country.KeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Enter) return;
            e.Handled = true;
            var value = country.Text.Trim();
            Apply(u => u.Country = value);
        };
        return UI.Row(Space.S8,
            new DropDownButton { Content = UI.Row(Space.S4, UI.Icon(Glyphs.Profile, 12), UI.Text(Loc.T("Perfil"), TextRole.Body, 12)), Flyout = profiles },
            new DropDownButton { Content = UI.Row(Space.S4, UI.Icon("\uE722", 12), UI.Text(Loc.T("Cámara"), TextRole.Body, 12)), Flyout = cameras },
            country);
    }

    /// <summary>Left out of the backup and the editing copy; with cleanup, the reviewed plan deletes it from the card.</summary>
    UIElement? DiscardControls(List<IngestUnit> targets)
    {
        var discardable = targets.Where(u => u.CanDiscard).ToList();
        if (discardable.Count == 0) return null;
        var row = UI.Row(Space.S8);
        if (discardable.Any(u => !u.Discard)) row.Children.Add(UI.Button(Loc.T("Descartar"), () => Apply(u => { if (u.CanDiscard) u.Discard = true; }), glyph: "\uE74D"));
        if (discardable.Any(u => u.Discard)) row.Children.Add(UI.Button(Loc.T("Conservar"), () => Apply(u => u.Discard = false), glyph: "\uE7A7"));
        return row;
    }

    IEnumerable<UIElement> CopyControls()
    {
        var choice = Draft.CopyChoice;
        if (choice == "some")
        {
            yield return UI.Row(Space.S8,
                UI.Button(Loc.T("Copiar al SSD"), () => Apply(u => { if (u.CanCopyForEditing) u.CopyForEditing = true; })),
                UI.Button(Loc.T("No copiar"), () => Apply(u => u.CopyForEditing = false)));
            yield return UI.Text(Loc.F("{0} de {1} se copiarán al SSD para editar", Draft.Units.Count(u => u.CopyForEditing), Draft.Units.Count), TextRole.Muted, 12);
            yield break;
        }
        if (choice == "all" && !Draft.HandycamArchiveOnly)
            yield return UI.Text(Loc.T("Todo el lote se copia al SSD para editar."), TextRole.Muted, 12);
        else
            yield return Wrap(UI.Text(Draft.ProposesBackupOnly
                ? Loc.T("Sólo respaldo, como propone esta fuente. Pasa el puntero sobre un clip y toca «+ Edición» para copiarlo también al SSD.")
                : Loc.T("Sólo respaldo: nada se copia al SSD. Toca «+ Edición» en un archivo para copiarlo también."), TextRole.Muted, 12));
        yield return Link(Loc.T("Elegir qué copiar al SSD"), () => state.SetCopyChoice("some"));
    }

    /// <summary>A drone still is a JPG and a DNG; editing gets the JPG unless the person asks for the DNG too (U1.6).</summary>
    UIElement? RawControls(List<IngestUnit> targets)
    {
        var pairs = targets.Where(u => u.HasRawPair && !u.Discard).ToList();
        if (pairs.Count == 0 || Draft.NoWork) return null;
        var withRaw = pairs.Count(u => u.WorkRaw);
        var text = withRaw == 0 ? Loc.T("A edición va sólo el JPG. El DNG queda en el archivo y puedes pedirlo después.")
            : withRaw == pairs.Count ? Loc.T("A edición van el JPG y el DNG.")
            : Loc.F("{0} de {1} fotos van a edición con su DNG; las demás, sólo con el JPG.", withRaw, pairs.Count);
        var row = UI.Row(Space.S8);
        if (withRaw < pairs.Count) row.Children.Add(UI.Button(Loc.T("También el DNG"), () => Apply(u => { if (u.HasRawPair) u.WorkRaw = true; })));
        if (withRaw > 0) row.Children.Add(UI.Button(Loc.T("Sólo el JPG"), () => Apply(u => u.WorkRaw = false)));
        return UI.Column(Space.S4, Wrap(UI.Text(text, TextRole.Muted, 12)), row);
    }

    // ---------- Preview with Espacio (Mac Quick Look) ----------

    async Task PreviewAsync(IngestUnit unit)
    {
        if (host.XamlRoot is null || Draft.PreviewFile(unit) is not { } path || !File.Exists(path)) return;
        UIElement content;
        Microsoft.UI.Xaml.Controls.MediaPlayerElement? player = null;
        if (IngestUnit.IsVideoPath(path))
        {
            player = new Microsoft.UI.Xaml.Controls.MediaPlayerElement
            {
                Source = Windows.Media.Core.MediaSource.CreateFromUri(new Uri(path)), AreTransportControlsEnabled = true, AutoPlay = true,
                Width = 720, Height = 405,
            };
            content = player;
        }
        else
        {
            var image = new Image { Stretch = Stretch.Uniform, MaxWidth = 900, MaxHeight = 600 };
            content = image;
            var bitmap = await ThumbnailCache.LoadAsync(path, 1024);
            if (bitmap is not null) image.Source = bitmap;
            else content = UI.Text(Loc.T("El sistema no tiene vista previa para este archivo."), TextRole.Muted);
        }
        var details = UI.Text($"{Presentation.Bytes(unit.Bytes)}{(unit.DetectedCamera.Length > 0 ? " · " + unit.DetectedCamera : "")}" +
            $"{(unit.CreatedAt.Length >= 16 ? " · " + unit.CreatedAt[..16].Replace('T', ' ') : "")}", TextRole.Muted, 12);
        var dialog = new SkinDialog(host.XamlRoot)
        {
            Title = IngestUnit.FileName(path), Content = UI.Column(Space.S8, content, details),
            PrimaryButtonText = Loc.T("Abrir"), SecondaryButtonText = Loc.T("Mostrar en el Explorador"), CloseButtonText = Loc.T("Cerrar"),
            DefaultButton = ContentDialogButton.Close,
        };
        var answer = await dialog.ShowSafelyAsync();
        if (player is not null)
        {
            player.MediaPlayer?.Pause();
            player.Source = null;
        }
        try
        {
            if (answer == ContentDialogResult.Primary) Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
            else if (answer == ContentDialogResult.Secondary) Process.Start("explorer.exe", $"/select,\"{path}\"");
        }
        catch (System.ComponentModel.Win32Exception error) { state.Report(Loc.F("No se pudo abrir el archivo: {0}", error.Message)); }
    }

    // ---------- Small parts ----------

    static Border Pill(string text) => new()
    {
        Child = Trim(Colored(text, 10, true)), Background = Scrim, CornerRadius = Space.Pill(18),
        Padding = Space.Pad(Space.S8, Space.S2), Margin = Space.All(Space.S4), MaxWidth = 140,
    };

    static Border Caption(UIElement child) => new()
    {
        Child = child, Background = Scrim, CornerRadius = Space.Control, Padding = Space.Pad(Space.S8, Space.S4),
        Margin = Space.All(Space.S4), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom,
        IsHitTestVisible = false,
    };

    /// <summary>Text over a thumbnail: white on a dark scrim, whatever the theme (the image is not themed).</summary>
    static TextBlock Colored(string text, double size, bool strong, string? role = null)
    {
        var block = role is null ? UI.Text(text, TextRole.Body, size) : UI.Colored(text, role, size, strong);
        if (role is null)
        {
            block.Foreground = OnScrim;
            if (strong) block.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        }
        return block;
    }

    static Button OverlayButton(string glyph, string role, string tip, string name)
    {
        var button = new Button
        {
            Content = UI.Icon(glyph, 12, role), Background = Brush("canvas"), BorderThickness = new Thickness(0),
            Padding = Space.All(Space.S4), CornerRadius = Space.Pill(22), Margin = Space.All(Space.S4),
        };
        ToolTipService.SetToolTip(button, tip);
        AutomationProperties.SetName(button, name);
        return button;
    }

    static UIElement Mark(string glyph, string text, string role) =>
        UI.Row(Space.S4, UI.Icon(glyph, 11, role), Trim(UI.Colored(text, role, 11)));
}
