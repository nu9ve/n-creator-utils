using System.Diagnostics;
using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Settings;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Flows;

/// <summary>The panels of a flow's detail, each the pair of a view in FlowsView.swift.</summary>
static class FlowParts
{
    static NuSurface Framed(UIElement child) => UI.Surface(SurfaceKind.Panel, child, Space.S12);

    static TextBlock Caption(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.TextWrapping = TextWrapping.Wrap;
        return block;
    }

    static FontIcon Dot(string role, double size = 8)
    {
        var dot = UI.Icon("\uF127", size, role); // CircleFill
        dot.VerticalAlignment = VerticalAlignment.Center;
        return dot;
    }

    // ---------- Ahora ----------

    /// <summary>What this flow has pending right now, with the same action as «Poner al día» (`FlowNow`).</summary>
    public static UIElement Now(FlowsPage page, IReadOnlyList<FlowItem> items)
    {
        var column = UI.Column(6, SectionHeader.Build(Loc.T("Ahora"), items.Count > 0 ? items.Count : null));
        if (items.Count == 0) column.Children.Add(UI.Text(Loc.T("Nada pendiente en este flujo."), TextRole.Muted, 13));
        foreach (var item in items)
        {
            var title = UI.Text(item.Title, TextRole.Body, 13);
            title.MaxLines = 1;
            title.TextTrimming = TextTrimming.CharacterEllipsis;
            var line = item.Blocked is { } why ? UI.Colored(why, "warning", 12) : UI.Text(item.Detail, TextRole.Muted, 12);
            line.MaxLines = 1;
            line.TextTrimming = TextTrimming.CharacterEllipsis;
            NuButton button;
            if (item.Blocked is not null)
            {
                // A blocked row opens where it is fixed: for finals, the folders below.
                button = UI.Button(Loc.T("Resolver"), () => page.FinalsSection?.StartBringIntoView());
            }
            else
            {
                button = UI.Button(item.Action, item.Run);
                if (item.Run is null)
                {
                    button.IsEnabled = false;
                    ToolTipService.SetToolTip(button, Loc.T("Esto todavía no se hace desde aquí en Windows."));
                }
            }
            button.IsEnabled = button.IsEnabled && !page.State.Busy;
            button.Padding = new Thickness(8, 2, 8, 2);
            column.Children.Add(UI.Columns(
                (UI.Icon(item.Glyph, 14, "muted"), new GridLength(18)),
                (UI.Column(1, title, line), new GridLength(1, GridUnitType.Star)),
                (button, GridLength.Auto)));
        }
        if (AppPreferences.ShowDevelopment)
            column.Children.Add(Caption(Loc.T("En desarrollo: en Windows «Ahora» lista tarjetas, finales y trabajos; lo demás de «Poner al día» llega con su recorrido (W3).")));
        return Framed(column);
    }

    // ---------- Discos y qué sigue ----------

    /// <summary>The disks this flow uses (connected or not) and what the person can do next for it to work.</summary>
    public static UIElement DisksAndNext(FlowsPage page, ProductFlow flow)
    {
        var state = page.State;
        var disks = UI.Column(6, SectionHeader.Build(Loc.T("Discos")));
        if (flow.Disks.Count == 0) disks.Children.Add(Caption(Loc.T("Ningún disco por ahora.")));
        foreach (var disk in flow.Disks)
            disks.Children.Add(DiskLine(state.Snapshot.Volumes.FirstOrDefault(v => v.Id == disk.Id && disk.Id.Length > 0), disk.Use));
        var next = UI.Column(6, SectionHeader.Build(Loc.T("Qué sigue")));
        var steps = FlowCatalog.NextSteps(state, page.Shell, flow);
        if (steps.Count == 0) next.Children.Add(Caption(Loc.T("Listo: tiene todo lo que necesita.")));
        foreach (var step in steps)
        {
            var text = UI.Text(step.Text, TextRole.Body, 13);
            if (step.Run is null) next.Children.Add(text);
            else
            {
                var button = UI.Button(step.Label, step.Run);
                button.Padding = new Thickness(8, 2, 8, 2);
                next.Children.Add(UI.Columns((text, new GridLength(1, GridUnitType.Star)), (button, GridLength.Auto)));
            }
        }
        var left = Framed(disks);
        var right = Framed(next);
        left.VerticalAlignment = VerticalAlignment.Stretch;
        right.VerticalAlignment = VerticalAlignment.Stretch;
        var grid = UI.Columns((left, new GridLength(1, GridUnitType.Star)), (right, new GridLength(1, GridUnitType.Star)));
        grid.ColumnSpacing = 14;
        return grid;
    }

    static UIElement DiskLine(Volume? disk, string use)
    {
        var name = UI.Text(disk?.Name ?? Loc.T("Sin elegir"), TextRole.Body, 13);
        name.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        name.MaxLines = 1;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        if (disk is null) name.Foreground = ThemeService.Current.Brush("warning");
        var useText = UI.Text(use, TextRole.Muted, 12);
        useText.MaxLines = 1;
        var state = disk is null ? null : UI.Text(disk.Online ? Loc.T("Conectado") : Loc.T("Desconectado"), TextRole.Muted, 12);
        var cells = new List<(UIElement, GridLength)>
        {
            (Dot(disk?.Online == true ? "success" : "muted", 7), new GridLength(12)),
            (UI.Row(8, name, useText), new GridLength(1, GridUnitType.Star)),
        };
        if (state is not null) cells.Add((state, GridLength.Auto));
        var row = UI.Columns([.. cells]);
        AutomationProperties.SetName(row, disk is null ? Loc.F("{0}, {1}", Loc.T("Sin elegir"), use)
            : disk.Online ? Loc.F("{0}, {1}, conectado", disk.Name, use) : Loc.F("{0}, {1}, desconectado", disk.Name, use));
        return row;
    }

    // ---------- Lo que falta ----------

    /// <summary>«En desarrollo» → «Lo que falta»: each flow with how far it is and what is still to build or to accept.</summary>
    public static UIElement DevelopmentGaps(FlowsPage page, IReadOnlyList<ProductFlow> flows)
    {
        var column = UI.Column(10);
        foreach (var flow in flows)
        {
            var title = UI.Text(flow.Title, TextRole.Heading, 15);
            var maturity = UI.Row(4, Dot(flow.Maturity.Role(), 7), UI.Text(flow.Maturity.Title(), TextRole.Muted, 12));
            var head = UI.Columns(
                (UI.Icon(flow.Glyph, 14, "muted"), new GridLength(18)),
                (title, new GridLength(1, GridUnitType.Star)),
                (maturity, GridLength.Auto));
            var open = new NuButton { Content = head, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(4) };
            AutomationProperties.SetName(open, $"{flow.Title}, {flow.Maturity.Title()}");
            var id = flow.Id;
            open.Click += (_, _) => page.Select(id);
            var body = UI.Column(6, open);
            if (flow.Gaps.Count == 0) body.Children.Add(Caption(Loc.T("Nada pendiente de construir o probar.")));
            foreach (var gap in flow.Gaps)
            {
                var text = UI.Text(gap, TextRole.Body, 13);
                body.Children.Add(UI.Columns((UI.Icon(FlowStep.Missing.Glyph(), 12, "warning"), new GridLength(18)), (text, new GridLength(1, GridUnitType.Star))));
            }
            column.Children.Add(Framed(body));
        }
        return column;
    }

    // ---------- Discos y flujos ----------

    /// <summary>One row per disk: its role, whether it is here, and every flow that uses it (`DiskFlowMap`).</summary>
    public static UIElement DiskFlowMap(FlowsPage page, IReadOnlyList<ProductFlow> flows)
    {
        var column = UI.Column(10);
        var uses = FlowCatalog.DiskUses(page.State, flows);
        if (uses.Count == 0) column.Children.Add(EmptyState.Build(Glyphs.Disk, Loc.T("No hay discos registrados. Regístralos en Ajustes → Discos.")));
        foreach (var (disk, flowUses) in uses)
        {
            var name = UI.Text(disk?.Name ?? Loc.T("Sin elegir"), TextRole.Heading, 15);
            if (disk is null) name.Foreground = ThemeService.Current.Brush("warning");
            UIElement role = disk is null
                ? UI.Text(Loc.T("Un flujo lo necesita y no hay disco registrado elegido"), TextRole.Muted, 12)
                : UI.Text(disk.Role switch { VolumeRole.Archive => Loc.T("Respaldo"), VolumeRole.Work => Loc.T("Trabajo"), _ => Loc.T("Otro") }, TextRole.Muted, 12);
            var head = new List<(UIElement, GridLength)>
            {
                (Dot(disk?.Online == true ? "success" : "muted"), new GridLength(14)),
                (UI.Row(8, name, role), new GridLength(1, GridUnitType.Star)),
            };
            if (disk is not null) head.Add((UI.Text(disk.Online ? Loc.T("Conectado") : Loc.T("Desconectado"), TextRole.Muted, 12), GridLength.Auto));
            var body = UI.Column(6, UI.Columns([.. head]));
            if (flowUses.Count == 0) body.Children.Add(Caption(Loc.T("Ningún flujo lo usa.")));
            foreach (var (flow, use) in flowUses)
            {
                var row = UI.Row(8, UI.Icon(flow.Glyph, 13, "muted"), UI.Text(flow.Title, TextRole.Body, 13), UI.Text(use, TextRole.Muted, 12));
                var open = new NuButton { Content = row, HorizontalAlignment = HorizontalAlignment.Left, Padding = new Thickness(4, 2, 4, 2) };
                AutomationProperties.SetName(open, $"{flow.Title}: {use}");
                var id = flow.Id;
                open.Click += (_, _) => page.Select(id);
                body.Children.Add(open);
            }
            column.Children.Add(Framed(body));
        }
        return column;
    }

    // ---------- Lo que reconoce ----------

    /// <summary>What the effective recipe recognizes, read from the engine: card families, devices and mission flows.</summary>
    public static UIElement Recognition(AppState state)
    {
        var recipe = FlowData.Recipe;
        var name = recipe is null ? "nu9ve-default" : J.S(recipe, "name");
        var column = UI.Column(10, UI.Columns(
            (UI.Text(Loc.T("Lo que reconoce"), TextRole.Heading, 15), new GridLength(1, GridUnitType.Star)),
            (UI.Text(name, TextRole.Muted, 12), GridLength.Auto)));
        // Without the engine's recipe, the cards the window already knows (the maqueta's fixture or `recipe` summary).
        var cards = recipe is null ? state.Recipe.Select(c => c.Label).ToList() : Labels(recipe, "cards");
        column.Children.Add(Row(Loc.T("Tarjetas"), "\uE7F1", cards));
        if (recipe is not null)
        {
            column.Children.Add(Row(Loc.T("Dispositivos"), "\uE950", Labels(recipe, "devices")));
            column.Children.Add(Row(Loc.T("Misiones"), "\uE707", Labels(recipe, "missions")));
            if (J.I(recipe, "confirmed_devices") is var confirmed and > 0)
                column.Children.Add(Caption(Loc.F("Dispositivos confirmados: {0}", confirmed)));
        }
        column.Children.Add(Caption(Loc.T("Reglas de la receta; agregar una cámara es agregar datos, no código. Las garantías de copia y verificación no se editan.")));
        var surface = UI.Surface(SurfaceKind.Well, column, Space.S12);
        return surface;
    }

    static List<string> Labels(JsonNode recipe, string key) =>
        J.Arr(recipe, key).Select(item => J.S(item, "label")).Where(label => label.Length > 0).ToList();

    static UIElement Row(string title, string glyph, IReadOnlyList<string> items)
    {
        var label = UI.Row(6, UI.Icon(glyph, 13), UI.Text(title, TextRole.Body, 13));
        var values = UI.Text(items.Count == 0 ? "—" : string.Join(" · ", items), TextRole.Muted, 13);
        return UI.Columns((label, new GridLength(130)), (values, new GridLength(1, GridUnitType.Star)));
    }

    // ---------- Finales ----------

    /// <summary>Retiro editorial de Clipper at closeout (`FinalsRetirementSettings`): three switches saved with the window.</summary>
    public static UIElement FinalsRetirement(FlowsPage page)
    {
        var clipper = page.State.Snapshot.Integrations.ClipperExecutable;
        var available = clipper.Length > 0 && File.Exists(clipper);
        var column = UI.Column(7, SectionHeader.Build(Loc.T("Retiro editorial de Clipper")),
            UI.Row(6, UI.Icon(available ? "\uE73E" : "\uE9CE", 12, "muted"), UI.Text(available ? Loc.T("Clipper disponible") : Loc.T("Clipper no detectado"), TextRole.Muted, 12)));
        var after = Check(Loc.T("Esperar a que se publiquen todas las entregas"), AppPreferences.RetireClipperAfterPublication, on => AppPreferences.RetireClipperAfterPublication = on);
        var trash = Check(Loc.T("Enviar la carpeta editorial a la Papelera de reciclaje"), AppPreferences.TrashEditorWithCloseout, on => AppPreferences.TrashEditorWithCloseout = on);
        var retire = Check(Loc.T("Retirar edición de Clipper al completar"), AppPreferences.RetireClipperWithCloseout, on =>
        {
            AppPreferences.RetireClipperWithCloseout = on;
            after.Visibility = trash.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
        });
        after.Visibility = trash.Visibility = AppPreferences.RetireClipperWithCloseout ? Visibility.Visible : Visibility.Collapsed;
        column.Children.Add(retire);
        column.Children.Add(after);
        column.Children.Add(trash);
        if (AppPreferences.ShowDevelopment)
            column.Children.Add(Caption(Loc.T("En desarrollo: el cierre que aplica el retiro es sólo de Unix por ahora; en Windows se guarda la elección.")));
        return Framed(column);
    }

    static CheckBox Check(string text, bool on, Action<bool> changed)
    {
        var box = new CheckBox { Content = text, IsChecked = on };
        box.Click += (_, _) => changed(box.IsChecked == true);
        return box;
    }

    /// <summary>
    /// One row per profile (`FinalsFolders`): which folder means «published», and what that leaves due, waiting and
    /// already backed up. Comparing reads names and sizes only, and releases nothing.
    /// </summary>
    public static FrameworkElement FinalsFolders(FlowsPage page)
    {
        var state = page.State;
        var finals = FlowData.Finals;
        var groups = J.Arr(finals, "groups");
        var against = J.S(finals, "archive");
        var refresh = new NuButton { Content = UI.Icon(Glyphs.Refresh, 13), Padding = new Thickness(6, 2, 6, 2), IsEnabled = !FlowData.FinalsChecking && !state.Busy && state.Calls.IsLive };
        AutomationProperties.SetName(refresh, Loc.T("Comprobar de nuevo"));
        ToolTipService.SetToolTip(refresh, Loc.T("Comprobar de nuevo"));
        refresh.Click += (_, _) => page.CheckFinals(force: true);
        var head = UI.Row(Space.S8, SectionHeader.Build(Loc.T("Carpetas de finales")));
        if (against.Length > 0) head.Children.Add(UI.Text(Loc.F("contra {0}", against), TextRole.Muted, 12));
        if (FlowData.FinalsChecking) head.Children.Add(new ProgressRing { IsActive = true, Width = 14, Height = 14 });
        var column = UI.Column(8, UI.Columns((head, new GridLength(1, GridUnitType.Star)), (refresh, GridLength.Auto)));
        if (groups.Count == 0)
        {
            column.Children.Add(Caption(!state.Calls.IsLive ? Loc.T("Sin el motor de nüün no hay finales que comparar.")
                : FlowData.FinalsChecking ? Loc.T("Comparando nombres y tamaños…")
                : Loc.T("Conecta el disco de edición y el respaldo para compararlos.")));
            return column;
        }
        var grid = new Grid { ColumnSpacing = 14, RowSpacing = 8 };
        foreach (var width in new[] { GridLength.Auto, GridLength.Auto, GridLength.Auto, GridLength.Auto, GridLength.Auto, new GridLength(1, GridUnitType.Star) })
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        void Cell(UIElement element, int r, int c)
        {
            var framed = (FrameworkElement)element;
            framed.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetRow(framed, r);
            Grid.SetColumn(framed, c);
            grid.Children.Add(framed);
        }
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var headers = new[] { Loc.T("Perfil"), Loc.T("Carpeta de publicados"), Loc.T("Por respaldar"), Loc.T("Esperan publicarse"), Loc.T("Ya en respaldo") };
        for (var i = 0; i < headers.Length; i++) Cell(UI.Text(headers[i], TextRole.Muted, 12), 0, i);
        var row = 1;
        foreach (var group in groups)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var profile = J.S(group, "profile");
            var folder = J.S(group, "folder");
            var profileLink = new HyperlinkButton { Content = FlowCatalog.ProfileName(state, profile), Padding = new Thickness(0) };
            ToolTipService.SetToolTip(profileLink, Loc.T("Mostrar en el Explorador"));
            profileLink.Click += (_, _) => ShowInExplorer(folder);
            Cell(profileLink, row, 0);
            Cell(PublishedChooser(page, group, profile), row, 1);
            Cell(Count(group, "pending"), row, 2);
            Cell(Count(group, "waiting"), row, 3);
            Cell(Count(group, "in_archive"), row, 4);
            if (J.S(group, "published_folder").Length > 0 && J.D(group, "pending") > 0)
            {
                // Mac planFinals: the profile's plan, reviewed in the main window as a one-step run, then applied.
                var move = UI.Button(Loc.T("Mover al respaldo…"), () => _ = Nuun.Pages.FlowRun.CatchUpState.StartFinalsAsync(state, page.Shell, folder));
                move.IsEnabled = state.Calls.IsLive && !state.Busy && Nuun.Pages.FlowRun.CatchUpState.Run is not { Stage: Nuun.Pages.FlowRun.RunStage.Applying };
                move.Padding = new Thickness(8, 2, 8, 2);
                move.HorizontalAlignment = HorizontalAlignment.Left;
                ToolTipService.SetToolTip(move, Loc.T("Prepara el plan, lo revisas en la ventana principal y se aplica con su progreso. Nada se mueve sin un plan revisado."));
                Cell(move, row, 5);
            }
            row++;
        }
        column.Children.Add(new ScrollViewer
        {
            Content = grid, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Auto, VerticalScrollMode = ScrollMode.Disabled,
        });
        column.Children.Add(Caption(Loc.T("Se detecta una carpeta llamada subidos, con o sin número (03_subidos). Sin carpeta elegida, todo lo que no esté en el respaldo cuenta como por respaldar. Los masters sueltos van a la carpeta de su año, según el nombre o, si no lo trae, la fecha de creación; las subcarpetas se conservan. Ya en respaldo compara nombre y tamaño, sin leer contenido, y no libera nada.")));
        return column;
    }

    /// <summary>«Detectar automáticamente», «Ninguna» or one of the profile's subfolders (`set_finals_folder`).</summary>
    static UIElement PublishedChooser(FlowsPage page, JsonNode? group, string profile)
    {
        var current = J.S(group, "published_folder");
        var menu = new MenuFlyout();
        void Add(string text, string? folder)
        {
            var item = new MenuFlyoutItem { Text = text };
            item.Click += async (_, _) => await page.SetFinalsFolderAsync(profile, folder);
            menu.Items.Add(item);
        }
        Add(Loc.T("Detectar automáticamente"), null);
        Add(Loc.T("Ninguna"), "");
        var subfolders = J.Strings(group, "subfolders");
        if (subfolders.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var name in subfolders) Add(name, name);
        var button = new DropDownButton
        {
            Content = UI.Row(6, UI.Icon(Glyphs.Folder, 12), new TextBlock { Text = current.Length == 0 ? Loc.T("Ninguna") : current }),
            Flyout = menu, Padding = new Thickness(6, 2, 6, 2), IsEnabled = page.State.Calls.IsLive && !page.State.Busy,
        };
        AutomationProperties.SetName(button, Loc.F("Carpeta de publicados: {0}", current.Length == 0 ? Loc.T("ninguna") : current));
        ToolTipService.SetToolTip(button, Loc.T("Carpeta de publicados"));
        return button;
    }

    static UIElement Count(JsonNode? group, string key)
    {
        var files = J.D(group, key);
        var text = files > 0 ? $"{(long)files} · {Presentation.Bytes((long)J.D(group, key + "_bytes"))}" : "—";
        var block = UI.Text(text, files > 0 ? TextRole.Body : TextRole.Muted, 13);
        return block;
    }

    static void ShowInExplorer(string folder)
    {
        if (folder.Length == 0) return;
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{folder}\"") { UseShellExecute = false }); }
        catch (System.ComponentModel.Win32Exception) { }
    }
}
