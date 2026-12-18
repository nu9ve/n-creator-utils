using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Shell;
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

/// <summary>
/// Flujos as on Mac (FlowsView.swift): a 210-wide sidebar with «Discos y flujos» and the flows a person uses, «En
/// desarrollo → Lo que falta» behind Ajustes → Diagnóstico, and the detail on the right: what is pending now, the
/// pipeline of blocks from the recipe, the disks and the next step, and what the recipe recognizes. Finales adds its
/// folders and the Clipper retirement settings.
/// </summary>
/// <remarks>Nothing here moves media: the page reads, and its buttons open the place where a plan is reviewed.</remarks>
sealed class FlowsPage
{
    readonly AppState state;
    readonly MainWindow shell;
    readonly Grid root = new();
    readonly StackPanel sidebar = new() { Spacing = Space.S2, Padding = new Thickness(10) };
    readonly StackPanel development = new() { Spacing = Space.S2, Padding = new Thickness(10) };
    readonly StackPanel detail = new() { Spacing = 18 };
    readonly Border detailHost = new();
    readonly ScrollViewer detailScroll;
    /// <summary>The finals folders, so «Resolver» can bring them into view.</summary>
    internal FrameworkElement? FinalsSection { get; set; }

    public AppState State => state;
    /// <summary>The window the page lives in: «Elegir…», «Asignar y planear» and «Ver actividad» go through it.</summary>
    public MainWindow Shell => shell;

    FlowsPage(AppState state, MainWindow shell)
    {
        this.state = state;
        this.shell = shell;
        var theme = ThemeService.Current;
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(210) });
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var left = new Grid();
        left.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        left.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        left.Children.Add(new ScrollViewer { Content = sidebar, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });
        Grid.SetRow(development, 1);
        left.Children.Add(development);
        AutomationProperties.SetName(sidebar, Loc.T("Flujos"));
        root.Children.Add(left);

        var divider = new Border { Width = 1, Background = theme.Brush("line") };
        Grid.SetColumn(divider, 1);
        root.Children.Add(divider);

        detailHost.Child = detail;
        detailScroll = new ScrollViewer { Content = detailHost, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetColumn(detailScroll, 2);
        root.Children.Add(detailScroll);
        root.SizeChanged += (_, e) =>
        {
            var gutter = Math.Min(WindowLayout.Gutter(e.NewSize.Width), 24);
            detailHost.Padding = new Thickness(Math.Max(gutter, 20), 14, Math.Max(gutter, 20), 14);
        };
        detailHost.Padding = new Thickness(20, 14, 20, 14);
    }

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var page = new FlowsPage(state, shell);
        page.Render();
        page.Load();
        return page.root;
    }

    /// <summary>The flow on screen; <see cref="FlowsView.Selection"/> keeps it between visits.</summary>
    public void Select(string id)
    {
        FlowsView.Selection = id;
        Render();
        detailScroll.ChangeView(null, 0, null, true);
    }

    /// <summary>Builds the sidebar and the detail again from what is known now.</summary>
    public void Render()
    {
        var flows = FlowCatalog.All(state);
        var user = FlowCatalog.UserFlows(state, flows);
        var items = FlowCatalog.Pending(state, shell);
        var showDevelopment = AppPreferences.ShowDevelopment;
        var selection = FlowsView.Selection;
        if (selection == "development" && !showDevelopment) selection = "";
        var selected = flows.FirstOrDefault(f => f.Id == selection) ?? user.FirstOrDefault() ?? flows[0];
        var current = selection is "disks" or "development" ? selection : selected.Id;

        sidebar.Children.Clear();
        sidebar.Children.Add(Entry("disks", FlowWords.Glyph("externaldrive.connected.to.line.below"), Loc.T("Discos y flujos"), null, current));
        sidebar.Children.Add(UI.Rule());
        foreach (var flow in user)
        {
            var count = items.Count(i => i.Flow == flow.Id);
            sidebar.Children.Add(Entry(flow.Id, flow.Glyph, flow.Title, count > 0 ? count : null, current));
        }

        development.Children.Clear();
        development.Visibility = showDevelopment ? Visibility.Visible : Visibility.Collapsed;
        if (showDevelopment)
        {
            development.Children.Add(UI.Rule());
            var label = UI.Text(Loc.T("En desarrollo"), TextRole.Label, 11);
            label.Margin = new Thickness(10, 0, 10, 0);
            development.Children.Add(label);
            development.Children.Add(Entry("development", FlowWords.Glyph("hammer"), Loc.T("Lo que falta"), flows.Sum(f => f.Gaps.Count), current, muted: true));
        }

        detail.Children.Clear();
        FinalsSection = null;
        if (current == "development")
        {
            detail.Children.Add(PageHeader.Build(Loc.T("Lo que falta"), Loc.T("Lo que falta construir o probar con equipo real, por flujo. Se apaga en Ajustes → Diagnóstico.")));
            detail.Children.Add(FlowParts.DevelopmentGaps(this, flows));
        }
        else if (current == "disks")
        {
            detail.Children.Add(PageHeader.Build(Loc.T("Discos y flujos"), Loc.T("Qué flujo usa cada disco y para qué. Se elige en Ajustes, en Discos y en Conversaciones.")));
            detail.Children.Add(FlowParts.DiskFlowMap(this, flows));
        }
        else
        {
            detail.Children.Add(PageHeader.Build(selected.Title, selected.Summary));
            detail.Children.Add(FlowParts.Now(this, items.Where(i => i.Flow == selected.Id).ToList()));
            if (!state.Calls.IsLive)
                detail.Children.Add(Banner.Build(BannerTone.Info, Loc.T("Maqueta: sin el motor de nüün no hay receta que dibujar ni discos que comparar.")));
            if (selected.Id == "finals")
            {
                var pipeline = FlowPipeline.Build(selected);
                var retirement = FlowParts.FinalsRetirement(this);
                detail.Children.Add(SideBySide(pipeline, retirement, 244, 430));
            }
            else detail.Children.Add(FlowPipeline.Build(selected));
            if (FlowData.RecipeError is { Length: > 0 } reason)
                detail.Children.Add(UI.Row(Space.S8, UI.Icon("\uE7BA", 12, "warning"), UI.Colored(Loc.F("La receta guardada no se puede dibujar: {0}", reason), "warning", 12)));
            detail.Children.Add(FlowPipeline.Legend());
            detail.Children.Add(FlowParts.DisksAndNext(this, selected));
            if (selected.Id == "finals")
            {
                var folders = FlowParts.FinalsFolders(this);
                FinalsSection = folders;
                detail.Children.Add(folders);
            }
            if (selected.Id is "camera" or "drone" or "photos") detail.Children.Add(FlowParts.Recognition(state));
        }
        detail.Children.Add(UI.Text(Loc.T("Muestra lo que hace nüün hoy, con tus discos. Todavía no se edita aquí; nada se mueve sin un plan revisado."), TextRole.Muted, 12));
    }

    /// <summary>Two panels next to each other when they fit (Mac `ViewThatFits`), one under the other when not.</summary>
    static Grid SideBySide(UIElement main, UIElement side, double sideWidth, double mainMinimum)
    {
        var grid = new Grid { ColumnSpacing = 12, RowSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.Children.Add(main);
        if (side is FrameworkElement element) element.Width = sideWidth;
        grid.Children.Add(side);
        void Arrange(double width)
        {
            var wide = width >= mainMinimum + sideWidth + 12;
            Grid.SetColumn((FrameworkElement)side, wide ? 1 : 0);
            Grid.SetRow((FrameworkElement)side, wide ? 0 : 1);
            if (side is FrameworkElement panel) panel.HorizontalAlignment = wide ? HorizontalAlignment.Stretch : HorizontalAlignment.Left;
        }
        Arrange(mainMinimum + sideWidth + 12);
        grid.SizeChanged += (_, e) => Arrange(e.NewSize.Width);
        return grid;
    }

    /// <summary>A sidebar row: symbol, name and its count; the selected one stands out, as on Mac.</summary>
    UIElement Entry(string id, string glyph, string title, int? count, string current, bool muted = false)
    {
        var selected = id == current;
        var name = new TextBlock
        {
            Text = title, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center,
            FontWeight = selected ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal,
        };
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(18) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var icon = UI.Icon(glyph, 14);
        icon.ClearValue(FontIcon.ForegroundProperty);
        row.Children.Add(icon);
        Grid.SetColumn(name, 1);
        row.Children.Add(name);
        if (count is { } n)
        {
            var badge = UI.Text(n.ToString(System.Globalization.CultureInfo.InvariantCulture), TextRole.Label, 11);
            badge.Foreground = ThemeService.Current.Brush(muted ? "muted" : "accentText");
            badge.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(badge, 2);
            row.Children.Add(badge);
        }
        var toggle = new NuToggle
        {
            Content = row, IsChecked = selected, HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = new Thickness(10, 6, 10, 6),
        };
        AutomationProperties.SetName(toggle, count is { } spoken ? Loc.F("{0}, {1} pendientes", title, spoken) : title);
        toggle.Click += (_, _) => Select(id);
        return toggle;
    }

    // ---------- Reading from the engine ----------

    /// <summary>
    /// The recipe once per engine, the conversations' disks and finals (names and sizes only, at most every 15 minutes:
    /// the same check Inicio makes on Mac). Each read that arrives draws the page again.
    /// </summary>
    void Load()
    {
        var calls = state.Calls;
        if (!calls.IsLive) return;
        if (!ReferenceEquals(FlowData.ReadFrom, calls))
        {
            FlowData.ReadFrom = calls;
            FlowData.Recipe = null;
            FlowData.RecipeError = null;
            FlowData.Conversations = null;
            FlowData.Finals = null;
            FlowData.FinalsCheckedAt = null;
            _ = LoadRecipeAsync(calls);
        }
        CheckFinals(force: false);
    }

    async Task LoadRecipeAsync(IEngineCalls calls)
    {
        try
        {
            FlowData.Recipe = await calls.ReadAsync("recipe");
            FlowData.RecipeError = J.S(FlowData.Recipe, "flows_error") is { Length: > 0 } reason ? reason : null;
        }
        catch (EngineFailure failure)
        {
            FlowData.Recipe = null;
            FlowData.RecipeError = EngineWrites.Explain(failure);
        }
        try { FlowData.Conversations = await calls.ReadAsync("conversations_status"); }
        catch (EngineFailure) { FlowData.Conversations = null; }
        Render();
    }

    /// <summary>`finals_status` against the archive the plans use; only with an archive and an editing disk connected.</summary>
    public void CheckFinals(bool force)
    {
        var calls = state.Calls;
        if (!calls.IsLive || FlowData.FinalsChecking || state.Busy) return;
        if (!force && FlowData.FinalsCheckedAt is { } last && DateTimeOffset.UtcNow - last < TimeSpan.FromMinutes(15)) return;
        var volumes = state.Snapshot.Volumes;
        if (!volumes.Any(v => v.Role == VolumeRole.Archive && v.Online) || !volumes.Any(v => v.Role == VolumeRole.Work && v.Online))
        {
            FlowData.Finals = null;
            return;
        }
        _ = CheckFinalsAsync(calls);
    }

    async Task CheckFinalsAsync(IEngineCalls calls)
    {
        FlowData.FinalsChecking = true;
        FlowData.FinalsCheckedAt = DateTimeOffset.UtcNow;
        Render();
        try
        {
            var parameters = FlowCatalog.Archive(state) is { } archive ? new JsonObject { ["archive"] = archive.Name } : null;
            FlowData.Finals = await calls.ReadAsync("finals_status", parameters);
        }
        catch (EngineFailure failure)
        {
            if (failure.Code == "cancelled") FlowData.FinalsCheckedAt = null;
            else state.Report(EngineWrites.Explain(failure));
        }
        finally
        {
            FlowData.FinalsChecking = false;
        }
        Render();
    }

    /// <summary>`set_finals_folder`: a subfolder by name, `""` for none, or null to detect it again; then compare again.</summary>
    public async Task SetFinalsFolderAsync(string profile, string? folder)
    {
        var parameters = new JsonObject { ["profile"] = profile, ["folder"] = folder is null ? null : JsonValue.Create(folder) };
        var failure = await state.OperateAsync(Loc.T("Guardando la carpeta de publicados"), () => state.Calls.WriteAsync("set_finals_folder", parameters));
        if (failure is not null) { state.Report(failure); return; }
        CheckFinals(force: true);
    }
}
