using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Pages.FlowRun;
using Nuun.Pages.Home;
using Nuun.Pages.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages;

/// <summary>
/// Inicio by pendings (Mac HomeWorkspace, 2026-12-08; U8, 2026-12-17): two columns with a divider that is dragged and
/// remembered (flows 62 %), one column under 860. The right column has «Poner al día» on top and Notas rápidas under
/// it; the left one the flow panels with something to do, the most urgent first, sharing the height. The ones with
/// nothing to do go to one line «Al día» that opens each in a popover. «Paneles» shows, hides and resets them.
/// </summary>
public static class HomeView
{
    static HomeLayout? layout;
    static HomeLayout Layout => layout ??= HomeLayout.Parse(Storage.Read(HomeLayout.FileName));
    static void SaveLayout() => Storage.Write(HomeLayout.FileName, Layout.Serialize());

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var catchUpHost = new Border();
        var flowsHost = new Border();
        var notesHost = new Border();
        var body = new Grid();
        Grid.SetRow(body, 2);
        var narrow = (bool?)null;
        var lastHeight = -1.0;
        var codeActive = CodeProjects.QuickRows(CodeProjectsList.Repos).Count > 0;
        UIElement? code = null;

        ScrollViewer Scroll() => new()
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        };
        // The hosts move between these on a width change. Each is let go by its holder, never by its `Parent`: WinUI
        // answers null there until the tree hangs from the window, and placing it again would throw.
        var flowsScroll = Scroll();
        var controlsScroll = Scroll();
        var narrowScroll = Scroll();
        var narrowColumn = UI.Column(Space.S12);
        var controlsColumn = UI.Column(Space.S12);
        controlsScroll.Content = controlsColumn;
        narrowScroll.Content = narrowColumn;

        UIElement Code() => code ??= CodeQuickPanel.Build(state, shell);

        void DrawCatchUp() => catchUpHost.Child = CatchUpPanel.Build(state, shell);

        void DrawNotes() => notesHost.Child = Layout.IsHidden(HomePanel.Links) ? null : QuickNotesPanel.Build(state, shell);

        void DrawFlows()
        {
            // The code panel is kept between draws: the column that holds it lets it go first.
            (flowsHost.Child as Panel)?.Children.Clear();
            var height = narrow == true ? double.PositiveInfinity : Math.Max(flowsScroll.ActualHeight, 320);
            flowsHost.Child = Flows(state, shell, height, Code, DrawFlows);
        }

        void Arrange(double width)
        {
            var isNarrow = width < HomeLayout.NarrowWidth;
            if (narrow == isNarrow) { if (!isNarrow) Columns(body, width); return; }
            narrow = isNarrow;
            body.Children.Clear();
            flowsScroll.Content = null;
            controlsColumn.Children.Clear();
            narrowColumn.Children.Clear();
            body.ColumnDefinitions.Clear();
            if (isNarrow)
            {
                foreach (var host in new[] { catchUpHost, flowsHost, notesHost }) narrowColumn.Children.Add(host);
                body.Children.Add(narrowScroll);
            }
            else
            {
                flowsScroll.Content = flowsHost;
                controlsColumn.Children.Add(catchUpHost);
                controlsColumn.Children.Add(notesHost);
                body.Children.Add(flowsScroll);
                var divider = Divider(body, () => SaveLayout());
                Grid.SetColumn(divider, 1);
                body.Children.Add(divider);
                Grid.SetColumn(controlsScroll, 2);
                body.Children.Add(controlsScroll);
                Columns(body, width);
            }
            DrawFlows();
        }

        void Redraw()
        {
            DrawCatchUp();
            DrawNotes();
            DrawFlows();
        }

        var panels = LibraryKit.MenuButton(Loc.T("Paneles"), "\uF0E2", Loc.T("Paneles"), menu =>
        {
            foreach (var panel in HomeLayout.Flows.Where(FlowPanels.Available).Concat(HomeLayout.Controls))
            {
                var toggle = new ToggleMenuFlyoutItem { Text = HomeLayout.Name(panel), IsChecked = !Layout.IsHidden(panel) };
                var chosen = panel;
                toggle.Click += (_, _) => { Layout.SetHidden(chosen, !toggle.IsChecked); SaveLayout(); Redraw(); };
                menu.Items.Add(toggle);
            }
            menu.Items.Add(new MenuFlyoutSeparator());
            menu.Items.Add(LibraryKit.Item(Loc.T("Restablecer la disposición"), Layout.IsPreset ? null : () =>
            {
                Layout.Reset();
                SaveLayout();
                Columns(body, body.ActualWidth);
                Redraw();
            }, Glyphs.Refresh));
        });
        root.Children.Add(PageHeader.Build(Loc.T("Inicio"), Loc.T("Lo que falta por respaldar y preparar, lo más urgente primero."), panels));
        if (state.Engine.IsFixture)
        {
            var banner = Banner.Build(BannerTone.Info, Loc.T("Maqueta: datos ficticios. No se lee ni se escribe ningún disco."));
            Grid.SetRow(banner, 1);
            banner.Margin = new Thickness(0, 0, 0, Space.S8);
            root.Children.Add(banner);
        }
        root.Children.Add(body);

        var pending = false;
        void Schedule()
        {
            if (pending) return;
            pending = true;
            root.DispatcherQueue.TryEnqueue(() =>
            {
                pending = false;
                DrawCatchUp();
                DrawFlows();
            });
        }
        void OnCode()
        {
            var active = CodeProjects.QuickRows(CodeProjectsList.Repos).Count > 0;
            if (active == codeActive) return;
            codeActive = active;
            Schedule();
        }
        root.Loaded += (_, _) =>
        {
            CatchUpState.Changed += Schedule;
            CodeProjectsList.Changed += OnCode;
            if (!CatchUpState.Loaded && !CatchUpState.Loading) _ = CatchUpState.RefreshAsync(state);
        };
        root.Unloaded += (_, _) => { CatchUpState.Changed -= Schedule; CodeProjectsList.Changed -= OnCode; };
        root.SizeChanged += (_, e) =>
        {
            var gutter = WindowLayout.Gutter(e.NewSize.Width);
            root.Padding = new Thickness(gutter, Space.S8, gutter, Space.S16);
            Arrange(e.NewSize.Width - 2 * gutter);
        };
        flowsScroll.SizeChanged += (_, e) =>
        {
            if (narrow != false || Math.Abs(e.NewSize.Height - lastHeight) < 24) return;
            lastHeight = e.NewSize.Height;
            DrawFlows();
        };
        DrawCatchUp();
        DrawNotes();
        return root;
    }

    /// <summary>The two columns at the remembered share, with the divider between them.</summary>
    static void Columns(Grid body, double width)
    {
        if (body.ColumnDefinitions.Count != 3)
        {
            body.ColumnDefinitions.Clear();
            body.ColumnDefinitions.Add(new ColumnDefinition());
            body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Space.S12) });
            body.ColumnDefinitions.Add(new ColumnDefinition());
        }
        if (width > 0) Layout.SetFlowsFraction(Layout.FlowsFraction, width);
        body.ColumnDefinitions[0].Width = new GridLength(Layout.FlowsFraction, GridUnitType.Star);
        body.ColumnDefinitions[2].Width = new GridLength(1 - Layout.FlowsFraction, GridUnitType.Star);
    }

    /// <summary>The divider: dragged, it moves the share (neither column under 300); a double tap puts back the preset.</summary>
    static FrameworkElement Divider(Grid body, Action save)
    {
        var line = new Rectangle { Width = 1, Fill = ThemeService.Current.Brush("line"), HorizontalAlignment = HorizontalAlignment.Center };
        var handle = new Border { Child = line, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        AutomationProperties.SetName(handle, Loc.T("Divisor entre columnas"));
        ToolTipService.SetToolTip(handle, Loc.T("Arrastra para cambiar el ancho; doble clic lo restablece"));
        var dragging = false;
        handle.PointerPressed += (_, e) => { dragging = handle.CapturePointer(e.Pointer); e.Handled = true; };
        handle.PointerMoved += (_, e) =>
        {
            if (!dragging || body.ActualWidth <= 0) return;
            var x = e.GetCurrentPoint(body).Position.X;
            Layout.SetFlowsFraction(x / body.ActualWidth, body.ActualWidth);
            Columns(body, body.ActualWidth);
        };
        void End()
        {
            if (!dragging) return;
            dragging = false;
            save();
        }
        handle.PointerReleased += (_, e) => { handle.ReleasePointerCapture(e.Pointer); End(); };
        handle.PointerCaptureLost += (_, _) => End();
        handle.PointerEntered += (_, _) => line.Fill = ThemeService.Current.Brush("accent");
        handle.PointerExited += (_, _) => { if (!dragging) line.Fill = ThemeService.Current.Brush("line"); };
        handle.DoubleTapped += (_, _) =>
        {
            Layout.SetFlowsFraction(HomeLayout.FlowsShare, body.ActualWidth);
            Columns(body, body.ActualWidth);
            save();
        };
        return handle;
    }

    /// <summary>
    /// The flow column: the panels with something to do by urgency, each listing the rows that fit in <paramref name="height"/>,
    /// then «Al día» with the rest.
    /// </summary>
    static UIElement Flows(AppState state, MainWindow shell, double height, Func<UIElement> code, Action redraw)
    {
        var (flows, _) = Layout.Columns();
        var demands = flows.Where(FlowPanels.Available).Select(FlowPanels.Demand)
            .Select(d => Layout.IsCollapsed(d.Kind) && d.Status is not null ? d with { Rows = 0, Fixed = HomeLayout.CollapsedHeight } : d)
            .Select(d => double.IsInfinity(height) ? d with { Rows = Math.Min(d.Rows, 4) } : d)
            .ToList();
        var active = HomeLayout.Active(demands);
        var idle = HomeLayout.Idle(demands);
        var budget = HomeLayout.RowBudget(active, height - (idle.Count > 0 ? HomeLayout.IdleLineHeight + Space.S12 : 0)).Rows;

        var column = UI.Column(Space.S12);
        foreach (var demand in active)
        {
            var collapsed = Layout.IsCollapsed(demand.Kind);
            if (demand.Kind == HomePanel.Code && !collapsed) { column.Children.Add(code()); continue; }
            column.Children.Add(FlowPanel(state, shell, demand.Kind, collapsed ? 0 : budget.GetValueOrDefault(demand.Kind), collapsed, redraw));
        }
        if (idle.Count > 0) column.Children.Add(IdleLine(state, shell, idle));
        if (active.Count == 0 && idle.Count == 0)
            column.Children.Add(EmptyState.Build(Glyphs.Info, Loc.T("Todos los paneles de flujos están ocultos. «Paneles» los vuelve a mostrar.")));
        return column;
    }

    /// <summary>A flow panel: its header (count, actions, fold) and the rows that fit, with «Ver las N» for the rest.</summary>
    static UIElement FlowPanel(AppState state, MainWindow shell, HomePanel kind, int rows, bool collapsed, Action? redraw)
    {
        var title = HomeLayout.Name(kind);
        var body = kind == HomePanel.Code ? null : FlowPanels.Body(kind, state, shell);
        var count = body?.Count ?? CodeProjects.QuickRows(CodeProjectsList.Repos).Count;
        var header = UI.Row(Space.S4);
        if (!collapsed && body is not null) foreach (var action in body.Actions) header.Children.Add(action);
        if (redraw is not null)
        {
            var fold = LibraryKit.IconButton(collapsed ? "\uE76C" : "\uE70D", collapsed ? Loc.F("Desplegar {0}", title) : Loc.F("Plegar {0}", title), () =>
            {
                Layout.SetCollapsed(kind, !collapsed);
                SaveLayout();
                redraw();
            });
            header.Children.Add(fold);
        }
        var column = UI.Column(Space.S8, UI.Columns(
            (SectionHeader.Build(title, count == 0 ? null : count), new GridLength(1, GridUnitType.Star)),
            (header, GridLength.Auto)));
        if (!collapsed && body is not null)
        {
            if (body.Note is not null) column.Children.Add(body.Note);
            if (body.Rows.Count == 0) column.Children.Add(UI.Text(body.Empty, TextRole.Muted, 12));
            foreach (var row in body.Rows.Take(Math.Max(rows, 0))) column.Children.Add(row());
            if (body.Rows.Count > rows)
            {
                var more = UI.Button(Loc.F("Ver las {0}", body.Rows.Count), null);
                more.Flyout = Popover(() => FlowPanel(state, shell, kind, int.MaxValue, false, null));
                AutomationProperties.SetName(more, Loc.F("Ver las {0} de {1}", body.Rows.Count, title));
                column.Children.Add(more);
            }
        }
        var surface = UI.Surface(SurfaceKind.Panel, column, Space.S12);
        AutomationProperties.SetName(surface, title);
        return surface;
    }

    /// <summary>«Al día»: the panels with nothing to do, each a button that opens it in a popover.</summary>
    static UIElement IdleLine(AppState state, MainWindow shell, IReadOnlyList<HomePanel> idle)
    {
        var row = UI.Row(Space.S8, UI.Icon(Glyphs.Check, 14, "success"), UI.Text(Loc.T("Al día:"), TextRole.Muted, 12));
        foreach (var kind in idle)
        {
            var open = new HyperlinkButton { Content = HomeLayout.Name(kind), Padding = new Thickness(4, 0, 4, 0), FontSize = 12 };
            var panel = kind;
            FlyoutBase.SetAttachedFlyout(open, Popover(() => kind == HomePanel.Code
                ? CodeQuickPanel.Build(state, shell)
                : FlowPanel(state, shell, panel, int.MaxValue, false, null)));
            open.Click += (_, _) => FlyoutBase.ShowAttachedFlyout(open);
            AutomationProperties.SetName(open, Loc.F("{0}, al día. Abre el panel", HomeLayout.Name(kind)));
            row.Children.Add(open);
        }
        row.MinHeight = HomeLayout.IdleLineHeight;
        return row;
    }

    static Flyout Popover(Func<UIElement> build)
    {
        var flyout = new Flyout();
        flyout.Opening += (_, _) => flyout.Content = new ScrollViewer { Content = build(), Width = 420, MaxHeight = 520 };
        return flyout;
    }

    /// <summary>A registered disk (Biblioteca → Discos lists them this way).</summary>
    public static UIElement Disk(Volume volume)
    {
        var fraction = volume.Capacity is > 0 && volume.Free is { } free ? 1 - (double)free / volume.Capacity.Value : 0;
        var role = volume.Role switch { VolumeRole.Archive => Loc.T("Archivo"), VolumeRole.Work => Loc.T("Trabajo"), _ => Loc.T("Otro") };
        var state = !volume.Online ? Loc.T("Desconectado")
            : volume.Capacity is null ? Loc.F("{0} libres", Presentation.Bytes(volume.Free)) : Loc.F("{0} libres de {1}", Presentation.Bytes(volume.Free), Presentation.Bytes(volume.Capacity));
        var row = UI.Columns(
            (UI.Row(10, UI.Icon("\uEDA2", 18, volume.Online ? "success" : "muted"), UI.Column(0, UI.Text(volume.Name, TextRole.Body), UI.Text($"{role} · {volume.Prefix}", TextRole.Muted, 12))), new GridLength(220)),
            (UI.Column(4, UI.Meter(fraction, $"{volume.Name}: {state}", volume.Online ? "accent" : "line"), UI.Text(state, TextRole.Muted, 12)), new GridLength(1, GridUnitType.Star)));
        return UI.Surface(SurfaceKind.Panel, row, 14);
    }

    public static string FamilyLabel(string family) => family switch
    {
        "sony" => "Sony", "dji" => "DJI", "stalker" => "Stalker", "h6" => "Zoom H6", "gopro" => "GoPro", "insta360" => "Insta360", "canon" => "Canon", _ => Loc.T("Tarjeta"),
    };
}
