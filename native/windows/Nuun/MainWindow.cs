using System.Reflection;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Shell;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Shell;
using Nuun.Pages;
using Nuun.Pages.FlowRun;
using Nuun.Platform;
using Nuun.Settings;
using Nuun.Ui;
using Windows.System;

namespace Nuun;

/// <summary>
/// One window, four presentations (compact, selection, full, processing) of the same <see cref="AppState"/>.
/// windows-app-v1 §1: the system's TitleBar (drag, Snap Layouts, caption buttons on the right); nüün's bar — mark,
/// tabs, disks, the long action and its Cancelar, Ajustes and the mode — lives inside it, or in a second row under a
/// period caption (Macintosh, Windows 9x), the same rule as the Mac app's WindowTopBar and SkinWindowBar.
/// </summary>
public sealed partial class MainWindow : Window
{
    public AppState State { get; }
    readonly Grid root = new();
    readonly SkinCaption caption = new();
    readonly TitleBar titleBar = new() { IsBackButtonVisible = false, IsPaneToggleButtonVisible = false };
    readonly Grid toolbarRow = new() { Padding = new Thickness(8, 0, 8, 0) };
    readonly Border toolbarRule = new() { Height = 2, VerticalAlignment = VerticalAlignment.Bottom, IsHitTestVisible = false };
    readonly StackPanel brand = new() { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(12, 0, 8, 0) };
    // Macintosh: the title sits in a white box over the pinstripes (nüün en Mac, SkinWindowBar).
    readonly Border brandBox = new() { VerticalAlignment = VerticalAlignment.Center };
    readonly StackPanel navigation = new() { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
    readonly NuSurface navGroup = new() { Kind = SurfaceKind.Group, Padding = new Thickness(2), VerticalAlignment = VerticalAlignment.Center };
    readonly StackPanel actions = new() { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) };
    readonly StackPanel disks = new() { Orientation = Orientation.Horizontal, Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
    readonly StackPanel indicator = new() { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
    readonly StackPanel banners = new() { Spacing = 6 };
    readonly Border body = new();
    readonly Scanlines scanlines = new() { Visibility = Visibility.Collapsed };
    readonly TextBlock mark = new() { FontSize = 14, VerticalAlignment = VerticalAlignment.Center };
    readonly TextBlock wordmark = new() { Text = "nüün", FontSize = 14, VerticalAlignment = VerticalAlignment.Center };
    readonly TextBlock subtitle = new() { FontSize = 12, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
    readonly List<TextBlock> navLabels = [];
    readonly List<TextBlock> diskFree = [];
    string page = "home";
    IngestView? ingest;
    ProcessingView? processing;
    RunProcessingView? runProcessing;
    SettingsWindow? settings;
    WindowMode before = WindowMode.Full;
    bool processingDetails;
    // W3: what Ingreso shows while a run of «Poner al día» is open (the run, or Elegir over Ingreso), the badge drawn,
    // and the cards seen, so a new disk brings back what «Ahora no» hid.
    (bool Open, string? Choosing) runView;
    int badge = -1;
    int cardsSeen;
    readonly Border choosingBar = new();
    bool windowActive = true;

    /// <summary>The top-level tabs, in the Mac's order (`Route`). Biblioteca has no key of its own: ⌘3–⌘5 go to its subtabs.</summary>
    static readonly (string Id, string Label, string Glyph, string? Shortcut, string AccessKey)[] Tabs =
    [
        ("home", "Inicio", Glyphs.Home, "view.home", "I"),
        ("ingest", "Ingreso", Glyphs.Ingest, "view.ingest", "N"),
        ("flows", "Flujos", Glyphs.Flows, "view.flows", "F"),
        ("library", "Biblioteca", Glyphs.Library, null, "B"),
    ];

    public static readonly string[] Pages = ["home", "ingest", "flows", "library", "about"];

    public MainWindow()
    {
        State = new AppState(DispatcherQueue);
        Title = "nüün";
        AppWindow.SetIcon(IconPath());
        ExtendsContentIntoTitleBar = true;

        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.Background = ThemeService.Current.Brush("backdrop");

        var titleArea = new Grid();
        titleArea.Children.Add(caption);
        titleArea.Children.Add(titleBar);
        root.Children.Add(titleArea);
        toolbarRow.Children.Add(toolbarRule);
        Grid.SetRow(toolbarRow, 1);
        root.Children.Add(toolbarRow);
        Grid.SetRow(banners, 2);
        root.Children.Add(banners);
        Grid.SetRow(body, 3);
        root.Children.Add(body);
        Grid.SetRowSpan(scanlines, 4);
        root.Children.Add(scanlines);

        brand.Children.Add(mark);
        brand.Children.Add(wordmark);
        brand.Children.Add(subtitle);
        navGroup.Child = navigation;
        brandBox.Child = brand;
        AutomationProperties.SetName(wordmark, "nüün");
        AutomationProperties.SetHeadingLevel(wordmark, AutomationHeadingLevel.Level1);
        AutomationProperties.SetAccessibilityView(mark, AccessibilityView.Raw);
        AutomationProperties.SetName(navigation, "Secciones");
        // One tab stop for the tabs, arrows between them (a segmented control); then the bar's actions, then the page.
        navigation.TabFocusNavigation = KeyboardNavigationMode.Once;
        navigation.XYFocusKeyboardNavigation = XYFocusKeyboardNavigationMode.Enabled;

        Content = root;
        SetTitleBar(titleBar);
        InstallAccelerators();

        ThemeService.Current.Follow(DispatcherQueue);
        ThemeService.Current.Changed += skinChanged => ApplyTheme(skinChanged);
        root.Loaded += (_, _) =>
        {
            ApplyTheme(true);
            SetMode(Program.RequestedMode, initial: true);
            if (Program.RequestedPage == "settings") OpenSettings();
            else if (State.Mode != WindowMode.Compact && State.Mode != WindowMode.Processing) Navigate(Program.RequestedPage ?? "home");
        };
        root.SizeChanged += (_, e) => Fit(e.NewSize.Width);
        State.PropertyChanged += (_, e) => OnState(e.PropertyName);
        CatchUpState.Changed += () => DispatcherQueue.TryEnqueue(OnCatchUp);
        Activated += (_, e) =>
        {
            windowActive = e.WindowActivationState != WindowActivationState.Deactivated;
            ingest?.SetActive(windowActive);
        };
        // The last frame of the mode on screen, for the next time it opens (windows-app-v1 §2). Ajustes closes with it,
        // also when App cancels the close to keep nüün in the notification area (HideToTray does the same).
        AppWindow.Closing += (_, _) => { RememberFrame(); settings?.Close(); };
        // A card connected before Ingreso was ever visited can still open the quick importer.
        Nuun.Pages.Ingest.CardWatcher.Attach(this);
        _ = State.StartAsync();
    }

    public void BringToFront()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter) presenter.Restore();
        Activate();
    }

    /// <summary>
    /// The window leaves the screen and nüün stays in the notification area (App, the X with work running or with
    /// «Seguir en el área de notificación»): the frame is kept and Ajustes closes, so nothing is left without its window.
    /// </summary>
    public void HideToTray()
    {
        RememberFrame();
        settings?.Close();
        AppWindow.Hide();
    }

    /// <summary>
    /// What the window shows: `processing` while a run applies, `ingest` in compact (the quick importer), else the page
    /// (`home`, `ingest`, `flows`, `library`, `about`). <see cref="OnScreen"/> says whether anyone can see it.
    /// </summary>
    public string CurrentPage => State.Mode switch
    {
        WindowMode.Processing => "processing",
        WindowMode.Compact => "ingest",
        _ => page,
    };

    /// <summary>The window is visible and not minimized (hidden in the notification area is not on screen).</summary>
    public bool OnScreen => AppWindow.IsVisible && AppWindow.Presenter is not OverlappedPresenter { State: OverlappedPresenterState.Minimized };

    /// <summary>
    /// nu9ve-icon-v1 §6: the `.ico` of the chosen icon (Bender or Original) under Assets\icons\&lt;variant&gt;\app.ico, or the
    /// executable's own when the package does not carry it.
    /// </summary>
    public static string IconPath()
    {
        var chosen = ThemeService.Current.Preferences.Icon.IcoPath(Path.Combine(AppContext.BaseDirectory, "Assets", "icons"));
        return File.Exists(chosen) ? chosen : Path.Combine(AppContext.BaseDirectory, "Assets", "nuun.ico");
    }

    // ---------- Theme and bar ----------

    bool TwoRows => ThemeService.Current.Roles.Skin is ThemeSkin.ClassicMac or ThemeSkin.Win9x && !ThemeService.Current.HighContrast;

    void ApplyTheme(bool skinChanged)
    {
        var theme = ThemeService.Current;
        WindowChrome.Apply(this, root);
        AppWindow.SetIcon(IconPath());
        var roles = theme.Roles;
        scanlines.Visibility = roles.Skin == ThemeSkin.Terminal && !theme.HighContrast ? Visibility.Visible : Visibility.Collapsed;
        wordmark.FontFamily = theme.DisplayFont;
        wordmark.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        // Terminal writes its name as a prompt, as on Mac.
        wordmark.Text = roles.Skin == ThemeSkin.Terminal && !theme.HighContrast ? "~$ nüün" : "nüün";
        mark.FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
        mark.Text = Glyphs.Ingest;
        var light = roles.Skin == ThemeSkin.Win9x && !theme.HighContrast;
        wordmark.Foreground = light ? new SolidColorBrush(Microsoft.UI.Colors.White) : theme.Brush("ink");
        mark.Foreground = light ? new SolidColorBrush(Microsoft.UI.Colors.White) : theme.Brush("accentText");
        subtitle.Foreground = light ? new SolidColorBrush(Windows.UI.Color.FromArgb(220, 255, 255, 255)) : theme.Brush("muted");
        subtitle.FontFamily = theme.UiFont;
        var mac = roles.Skin == ThemeSkin.ClassicMac && !theme.HighContrast;
        brandBox.Background = mac ? new SolidColorBrush(Microsoft.UI.Colors.White) : null;
        brandBox.Padding = mac ? new Thickness(6, 0, 6, 0) : new Thickness(0);
        brand.Margin = mac ? new Thickness(0) : new Thickness(12, 0, 8, 0);
        brandBox.Margin = mac ? new Thickness(12, 0, 8, 0) : new Thickness(0);
        toolbarRule.Background = roles.Skin == ThemeSkin.Win9x && !theme.HighContrast ? ThemeService.NewBrush(new ThemeColor(128 / 255.0, 128 / 255.0, 128 / 255.0)) : theme.Brush("ink");
        // «Efectos de animación» (UISettings.AnimationsEnabled) also arrives here: the transfer animations on screen
        // start or stop again (TransferAnimation only runs while the setting is on).
        ingest?.SetActive(windowActive);
        processing?.Update();
        if (skinChanged)
        {
            Arrange();
            BuildBar();
            ShowBanners();
            Rebuild();
        }
    }

    /// <summary>Single row in the TitleBar, or caption + toolbar row for period skins (nüün en Mac, SkinWindowBar).</summary>
    void Arrange()
    {
        Detach(brandBox); Detach(navGroup); Detach(actions);
        titleBar.LeftHeader = null; titleBar.Content = null; titleBar.RightHeader = null;
        var grid = toolbarRow.Children.OfType<Grid>().FirstOrDefault();
        if (grid is not null) toolbarRow.Children.Remove(grid);
        if (TwoRows)
        {
            AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Standard;
            titleBar.LeftHeader = brandBox;
            var row = UI.Columns((navGroup, new GridLength(1, GridUnitType.Star)), (actions, GridLength.Auto));
            navGroup.HorizontalAlignment = HorizontalAlignment.Left;
            row.Height = ThemeService.Current.Roles.Skin == ThemeSkin.Win9x ? 40 : 38;
            toolbarRow.Children.Insert(0, row);
            toolbarRow.Visibility = Visibility.Visible;
        }
        else
        {
            AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
            navGroup.HorizontalAlignment = HorizontalAlignment.Center;
            titleBar.LeftHeader = brandBox;
            titleBar.Content = navGroup;
            titleBar.RightHeader = actions;
            toolbarRow.Visibility = Visibility.Collapsed;
        }
        static void Detach(FrameworkElement element)
        {
            switch (element.Parent)
            {
                case Panel panel: panel.Children.Remove(element); break;
                case TitleBar bar:
                    if (bar.LeftHeader == element) bar.LeftHeader = null;
                    if (bar.Content == element) bar.Content = null;
                    if (bar.RightHeader == element) bar.RightHeader = null;
                    break;
            }
        }
    }

    void BuildBar()
    {
        navigation.Children.Clear();
        navLabels.Clear();
        var attention = Attention;
        badge = attention;
        foreach (var tab in Tabs)
        {
            var label = new TextBlock { Text = tab.Label, VerticalAlignment = VerticalAlignment.Center };
            navLabels.Add(label);
            var content = UI.Row(5, UI.Icon(tab.Glyph, 14), label);
            if (content.Children[0] is FontIcon icon) icon.ClearValue(FontIcon.ForegroundProperty);
            if (tab.Id == "home" && attention > 0) content.Children.Add(AttentionBadge(attention));
            var toggle = new NuToggle { Content = content, IsChecked = page == tab.Id, Tag = tab.Id, AccessKey = tab.AccessKey, Padding = new Thickness(10, 4, 10, 4) };
            var name = tab.Id == "home" && attention > 0 ? $"{tab.Label}, {attention} pendientes" : tab.Label;
            AutomationProperties.SetName(toggle, name);
            UI.Describe(toggle, tab.Label, tab.Shortcut);
            var id = tab.Id;
            toggle.Click += (_, _) =>
            {
                if (id != page) Sounds.Play(SoundCue.TabMove);
                Navigate(id);
            };
            navigation.Children.Add(toggle);
        }
        // Mac: only the full window has tabs; compact and processing show the step or the run instead.
        navGroup.Visibility = State.Mode == WindowMode.Full ? Visibility.Visible : Visibility.Collapsed;

        actions.Children.Clear();
        actions.Children.Add(disks);
        BuildDisks();
        if (State.Mode != WindowMode.Full && State.Mode != WindowMode.Processing)
        {
            var catchUp = IconButton(Glyphs.CatchUp, "Poner al día…", null, CatchUp, AccessKeys.CatchUp);
            catchUp.IsEnabled = !State.Busy;
            actions.Children.Add(catchUp);
        }
        actions.Children.Add(indicator);
        UpdateIndicator();
        if (State.Engine.IsFixture)
        {
            var badge = UI.Badge("Maqueta", SurfaceKind.Well);
            ToolTipService.SetToolTip(badge, "Datos ficticios: no se lee ni se escribe ningún disco");
            AutomationProperties.SetName(badge, "Maqueta: datos ficticios");
            actions.Children.Add(badge);
        }
        if (State.Mode == WindowMode.Full) actions.Children.Add(IconButton(Glyphs.Keyboard, "Atajos de teclado", "app.shortcuts", ShowShortcuts, AccessKeys.Shortcuts));
        actions.Children.Add(IconButton(Glyphs.Settings, "Ajustes", "app.settings", () => OpenSettings(), AccessKeys.Settings));
        var full = State.Mode == WindowMode.Full;
        actions.Children.Add(IconButton(full ? Glyphs.ToCompact : Glyphs.ToFull, full ? "Vista compacta" : "Vista completa", "app.mode", ToggleMode, AccessKeys.Mode));
        UpdateSubtitle();
        Fit(root.ActualWidth);
    }

    /// <summary>
    /// Inicio's badge, the Mac's count (`attentionCount`): cards with something to suggest, Stalker waiting, jobs that need
    /// the person and closeouts to release. Until «Poner al día» has read, the snapshot's own count.
    /// </summary>
    int Attention => !State.Engine.IsFixture && CatchUpState.Loaded ? CatchUpState.Attention : State.Attention;

    static Border AttentionBadge(int count)
    {
        var text = new TextBlock
        {
            Text = count.ToString(System.Globalization.CultureInfo.InvariantCulture), FontSize = 11,
            Foreground = ThemeService.Current.Brush("onAccent"), VerticalAlignment = VerticalAlignment.Center,
        };
        var badge = new Border
        {
            Child = text, Background = ThemeService.Current.Brush("accent"), Padding = new Thickness(5, 0, 5, 0),
            CornerRadius = Space.Pill(16), VerticalAlignment = VerticalAlignment.Center, MinHeight = 16,
        };
        AutomationProperties.SetAccessibilityView(badge, AccessibilityView.Raw);
        return badge;
    }

    /// <summary>
    /// One chip per registered disk, online or not, with its free space when it fits (Mac `TitleBarDisks`). They give way
    /// before the tabs do. Each opens Biblioteca → Discos.
    /// </summary>
    void BuildDisks()
    {
        disks.Children.Clear();
        diskFree.Clear();
        foreach (var volume in State.Snapshot.Volumes)
        {
            var online = volume.Online;
            var free = new TextBlock
            {
                Text = Presentation.Bytes(volume.Free), Foreground = ThemeService.Current.Brush("muted"), FontSize = 12,
                Visibility = online && volume.Free is not null ? Visibility.Visible : Visibility.Collapsed,
            };
            if (online && volume.Free is not null) diskFree.Add(free);
            var row = UI.Row(4, UI.Icon(online ? Glyphs.Disk : Glyphs.DiskOff, 12, online ? "success" : "muted"),
                new TextBlock { Text = volume.Name, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold }, free);
            var chip = new NuButton { Content = row, Padding = new Thickness(7, 2, 7, 2), MinHeight = 24 };
            var role = volume.Role == VolumeRole.Archive ? "Respaldo" : "Edición";
            var state = !online ? "desconectado" : volume.Free is null ? "conectado" : $"{Presentation.Bytes(volume.Free)} libres";
            var detail = $"{volume.Name} · {role} · {state}";
            ToolTipService.SetToolTip(chip, detail);
            AutomationProperties.SetName(chip, $"{detail}. Abre Discos");
            chip.Click += (_, _) => ShowLibrary("disks");
            disks.Children.Add(chip);
        }
    }

    /// <summary>A bar button with only its icon: the name is what Narrador reads and the tooltip shows; Alt shows its letter.</summary>
    static NuButton IconButton(string glyph, string name, string? shortcut, Action action, string accessKey)
    {
        var button = new NuButton { Content = UI.Icon(glyph, 15), Padding = new Thickness(8, 4, 8, 4), MinHeight = 30, AccessKey = accessKey };
        ((FontIcon)button.Content).ClearValue(FontIcon.ForegroundProperty);
        AutomationProperties.SetName(button, name);
        UI.Describe(button, name, shortcut);
        button.Click += (_, _) => action();
        return button;
    }

    /// <summary>
    /// The long action on the bar (nu9ve-interaction-v1 §7, size 3): a ring with what runs and, while an ingest copies,
    /// Cancelar. `processing` has its own Detener, so the bar does not repeat it there.
    /// </summary>
    void UpdateIndicator()
    {
        indicator.Children.Clear();
        var busy = State.Busy;
        var operation = State.Operation;
        if (!busy && operation is null) { indicator.Visibility = Visibility.Collapsed; return; }
        indicator.Visibility = Visibility.Visible;
        var text = busy
            ? State.Progress is { } p ? $"{p.Verb} · {p.Fraction:P0}" : "Copiando…"
            : operation!;
        var ring = new ProgressRing { IsActive = true, Width = 16, Height = 16, IsIndeterminate = !busy || State.Progress is null };
        if (busy && State.Progress is { } progress) { ring.IsIndeterminate = false; ring.Maximum = 1; ring.Value = progress.Fraction; }
        var label = new TextBlock { Text = text, FontSize = 12, MaxWidth = 220, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
        var open = new NuButton { Content = UI.Row(6, ring, label), Padding = new Thickness(8, 2, 8, 2), MinHeight = 26 };
        AutomationProperties.SetName(open, text);
        ToolTipService.SetToolTip(open, busy ? "Ver el ingreso" : text);
        open.Click += (_, _) => { if (busy) Navigate("ingest"); };
        indicator.Children.Add(open);
        if (busy && State.Mode != WindowMode.Processing)
        {
            var cancel = UI.Button("Cancelar", State.Cancel, shortcut: "ingest.cancel");
            cancel.AccessKey = AccessKeys.Cancel;
            cancel.Padding = new Thickness(8, 2, 8, 2);
            cancel.MinHeight = 26;
            indicator.Children.Add(cancel);
        }
    }

    /// <summary>The subtitle says where the window is: the page in full, the ingest step in compact, the run in processing.</summary>
    void UpdateSubtitle()
    {
        subtitle.Text = State.Mode switch
        {
            WindowMode.Compact => State.Step switch { IngestStep.Flow => "Flujo", IngestStep.Result => "Resultado", _ => "Entrada" },
            WindowMode.Processing => "Aplicando",
            _ => page switch { "ingest" => "Ingreso", "flows" => "Flujos", "library" => "Biblioteca", "about" => "Acerca de", _ => "Inicio" },
        };
    }

    /// <summary>windows-app-v1 §1: the bar gives way step by step with a pure, tested rule (TitleBarFit).</summary>
    void Fit(double width)
    {
        if (width <= 0) return;
        var fit = TitleBarFit.For(width, State.Snapshot.Volumes.Count);
        disks.Visibility = fit.Disks && State.Mode == WindowMode.Full ? Visibility.Visible : Visibility.Collapsed;
        foreach (var free in diskFree) free.Visibility = fit.DiskFree ? Visibility.Visible : Visibility.Collapsed;
        subtitle.Visibility = fit.Subtitle || State.Mode != WindowMode.Full ? Visibility.Visible : Visibility.Collapsed;
        wordmark.Visibility = fit.Wordmark ? Visibility.Visible : Visibility.Collapsed;
        foreach (var label in navLabels) label.Visibility = fit.NavigationLabels ? Visibility.Visible : Visibility.Collapsed;
    }

    void ShowBanners()
    {
        banners.Children.Clear();
        if (State.Error is { } error) banners.Children.Add(Banner.Build(BannerTone.Danger, error, State.ClearError));
        if (State.Notice is { } notice) banners.Children.Add(Banner.Build(BannerTone.Success, notice, State.ClearNotice));
        var gutter = WindowLayout.Gutter(root.ActualWidth > 0 ? root.ActualWidth : 1180);
        banners.Margin = banners.Children.Count == 0 ? new Thickness(0) : new Thickness(gutter, Space.S8, gutter, 0);
    }

    // ---------- Navigation ----------

    /// <summary>
    /// Opens a page. Only the full window has pages besides Ingreso: from compact or processing it goes back to full first,
    /// as on Mac (`model.open(route)` + `changeMode(.full)`).
    /// </summary>
    public void Navigate(string target)
    {
        if (target != "ingest" && State.Mode is WindowMode.Compact or WindowMode.Processing)
        {
            page = target;
            SetMode(WindowMode.Full);
            return;
        }
        page = target;
        foreach (var toggle in navigation.Children.OfType<NuToggle>()) toggle.IsChecked = (string?)toggle.Tag == page;
        UpdateSubtitle();
        ingest = null;
        processing = null;
        runProcessing = null;
        runView = (CatchUpState.Run is not null, CatchUpState.Run?.Choosing);
        UIElement view = page switch
        {
            "ingest" when State.Mode == WindowMode.Full && CatchUpState.Run is { Choosing: null } => FlowRunView.Build(State, this),
            "ingest" when State.Mode == WindowMode.Full && CatchUpState.Run is { Choosing: not null } => Choosing(),
            "ingest" => (ingest = new IngestView(State, this)).Root,
            "flows" => FlowsView.Build(State, this),
            "library" => LibraryView.Build(State, this),
            "about" => AboutView.Build(State),
            _ => HomeView.Build(State, this),
        };
        body.Child = view;
        Fit(root.ActualWidth);
    }

    /// <summary>Biblioteca on one of its subtabs: projects, files, tray, disks, controllers or activity.</summary>
    public void ShowLibrary(string section)
    {
        LibraryView.Section = section;
        Navigate("library");
    }

    // ---------- nuun://show (nu9ve-mcp-v1 §2, ShowInApp.swift) ----------

    (string Target, string Path)? diskRequest;

    /// <summary>
    /// Where a `nuun://show` request takes the window: tab, subtab, search text, disk and folder. It only changes what
    /// is on screen. While a run applies its progress stays (the caller only brings the window forward); everything
    /// else ends in the full window, as on Mac. The agent's note is shown by <see cref="Activation"/>, never here.
    /// </summary>
    public void Open(ShowRequest request)
    {
        if (State.Mode == WindowMode.Processing) return;
        switch (request.View)
        {
            case "settings":
                OpenSettings();
                return;
            case "projects":
                ShowProjects(request.Query);
                break;
            case "files":
                ShowFiles(request.Query);
                break;
            case "disks":
                ShowDisk(request.Target, request.Path);
                break;
            case "controllers" or "activity":
                ShowLibrary(request.View);
                break;
            default:
                Navigate(request.View);
                break;
        }
        // Mac: `changeMode(.full)` after every request, Ingreso included.
        if (State.Mode != WindowMode.Full) SetMode(WindowMode.Full);
    }

    /// <summary>
    /// Proyectos (Medios) searching <paramref name="query"/>, with every state shown so a finished or paused project is
    /// still found (Mac `projectsQuery` + `projectFilter = all`). The text goes into the page's own search field, which
    /// keeps it the way it keeps what the person types.
    /// </summary>
    public void ShowProjects(string? query)
    {
        if (query is not null)
        {
            var preferences = Nuun.Pages.Library.LibraryKit.Preferences;
            preferences.ProjectsKind = "media";
            preferences.ProjectFilter = "all";
            preferences.ProjectFacet = "";
            Nuun.Pages.Library.LibraryKit.SavePreferences();
        }
        EnsureFull("library");
        ShowLibrary("projects");
        if (query is not null && Find<TextBox>(body.Child, box => AutomationProperties.GetName(box) == "Buscar proyecto") is { } search)
            search.Text = query;
    }

    /// <summary>Archivos searching <paramref name="query"/> (Mac `libraryQuery`).</summary>
    public void ShowFiles(string? query)
    {
        EnsureFull("library");
        if (query is not null) Nuun.Pages.Library.FilesPage.ShowProject(this, query);
        else ShowLibrary("files");
    }

    /// <summary>
    /// Discos on <paramref name="target"/> (a volume or folder id of `storage_overview`) and <paramref name="path"/> inside
    /// its index (empty is its root). Discos reads it once with <see cref="TakeDiskRequest"/>; an unknown disk falls back
    /// to the preferred one there, and a folder no longer in the index to the disk's root (Mac `storageTargetID`).
    /// </summary>
    public void ShowDisk(string? target, string? path)
    {
        if (target is { Length: > 0 }) diskRequest = (target, path ?? "");
        EnsureFull("library");
        ShowLibrary("disks");
    }

    /// <summary>The disk and folder a `nuun://show` asked for, once: Discos calls it when it builds.</summary>
    public (string Target, string Path)? TakeDiskRequest()
    {
        var request = diskRequest;
        diskRequest = null;
        return request;
    }

    /// <summary>The full window on <paramref name="target"/>, before a page reads what was asked of it.</summary>
    void EnsureFull(string target)
    {
        if (State.Mode == WindowMode.Full) return;
        page = target;
        SetMode(WindowMode.Full);
    }

    /// <summary>The first <typeparamref name="T"/> under <paramref name="node"/> that matches, through panels, borders and content.</summary>
    static T? Find<T>(object? node, Func<T, bool> match) where T : class
    {
        switch (node)
        {
            case T found when match(found):
                return found;
            case Panel panel:
                foreach (var child in panel.Children)
                    if (Find(child, match) is { } inPanel) return inPanel;
                return null;
            case Border border:
                return Find(border.Child, match);
            case ContentControl content:
                return Find(content.Content, match);
            case UserControl user:
                return Find(user.Content, match);
            default:
                return null;
        }
    }

    /// <summary>Builds what the mode shows again: the processing view, or the page on screen.</summary>
    void Rebuild()
    {
        if (State.Mode == WindowMode.Processing) ShowProcessing();
        else if (State.Mode == WindowMode.Compact) Navigate("ingest");
        else Navigate(page);
    }

    /// <summary>«Poner al día…» outside the full window: the run with what is checked, in Ingreso, in the full window.</summary>
    void CatchUp()
    {
        if (CatchUpState.Run is null) CatchUpState.StartCatchUp(State);
        page = "ingest";
        if (State.Mode == WindowMode.Full) Navigate("ingest");
        else SetMode(WindowMode.Full);
    }

    /// <summary>
    /// Elegir inside the run: Ingreso as it is, under a bar with «Volver al recorrido» and «Agregar al recorrido» (the plan
    /// Ingreso reviewed joins the run under the step being chosen).
    /// </summary>
    UIElement Choosing()
    {
        ingest = new IngestView(State, this);
        Detach(choosingBar);
        DrawChoosingBar();
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.Children.Add(choosingBar);
        var view = ingest.Root;
        Grid.SetRow((FrameworkElement)view, 1);
        grid.Children.Add(view);
        return grid;

        static void Detach(FrameworkElement element)
        {
            if (element.Parent is Panel panel) panel.Children.Remove(element);
        }
    }

    void DrawChoosingBar()
    {
        if (CatchUpState.Run is not { Choosing: { } id } run) { choosingBar.Child = null; return; }
        var title = CatchUpState.StepItems().FirstOrDefault(i => i.Id == id)?.Title ?? run.Title;
        var back = UI.Button("Volver al recorrido", () => CatchUpState.ReturnToRun(this), glyph: Glyphs.Up);
        var add = UI.Button("Agregar al recorrido", () => _ = CatchUpState.AddChosenPlanAsync(State, this), prominent: true, glyph: Glyphs.Add);
        add.IsEnabled = State.Plan?.Document is { Length: > 0 } && !State.Busy && !CatchUpState.Updating;
        var line = UI.Text(add.IsEnabled
            ? $"Elegir · {title}: el plan está revisado. «Agregar al recorrido» lo lleva a Revisar."
            : $"Elegir · {title}: elige la fuente y revisa su plan; luego «Agregar al recorrido».", TextRole.Muted, 12);
        line.TextTrimming = TextTrimming.CharacterEllipsis;
        line.VerticalAlignment = VerticalAlignment.Center;
        var row = UI.Columns((UI.Row(Space.S8, UI.Icon(Glyphs.CatchUp, 14, "accentText"), line), new GridLength(1, GridUnitType.Star)),
            (UI.Row(Space.S8, back, add), GridLength.Auto));
        var gutter = WindowLayout.Gutter(root.ActualWidth > 0 ? root.ActualWidth : 1180);
        choosingBar.Margin = new Thickness(gutter, Space.S8, gutter, 0);
        choosingBar.Child = UI.Surface(SurfaceKind.Well, row, Space.S8);
        AutomationProperties.SetName(choosingBar, "Recorrido «Poner al día»: elegir");
    }

    /// <summary>
    /// «Poner al día» changed: the badge when its count moved, Ingreso when the run opened, closed or went to Elegir, and
    /// the processing view when Aplicar started while the window was already there.
    /// </summary>
    void OnCatchUp()
    {
        if (Attention != badge) BuildBar();
        var now = (CatchUpState.Run is not null, CatchUpState.Run?.Choosing);
        if (State.Mode == WindowMode.Full && page == "ingest" && now != runView) Navigate("ingest");
        else if (runView.Choosing is not null) DrawChoosingBar();
        if (State.Mode == WindowMode.Processing && CatchUpState.Run is { Stage: RunStage.Applying } && runProcessing is null) ShowProcessing();
    }

    void OnState(string? property)
    {
        switch (property)
        {
            case nameof(AppState.Error) or nameof(AppState.Notice):
                ShowBanners();
                break;
            case nameof(AppState.Snapshot):
                var cards = (State.LiveCards ?? State.Snapshot.Cards).Count;
                if (cards > cardsSeen) CatchUpState.ForgetHidden();
                cardsSeen = cards;
                if (CatchUpState.Run is not { Stage: RunStage.Applying }) _ = CatchUpState.RefreshAsync(State);
                BuildBar();
                if (State.Mode == WindowMode.Full && page is "home" or "library" or "flows") Navigate(page);
                else if (page == "ingest" || State.Mode == WindowMode.Compact) ingest?.Rebuild();
                break;
            case nameof(AppState.Progress):
                ingest?.UpdateProgress();
                processing?.Update();
                UpdateIndicator();
                break;
            case nameof(AppState.Operation):
                UpdateIndicator();
                break;
            case nameof(AppState.Step) or nameof(AppState.Source) or nameof(AppState.Busy):
                if (property == nameof(AppState.Busy)) BuildBar();
                UpdateSubtitle();
                if (State.Mode == WindowMode.Processing) processing?.Update();
                else if (page == "ingest") { ingest?.Rebuild(); if (runView.Choosing is not null) DrawChoosingBar(); }
                else if (property == nameof(AppState.Step)) Navigate("ingest");
                break;
        }
    }

    // ---------- Modes and frames ----------

    public void ToggleMode() => SetMode(State.Mode == WindowMode.Processing ? before : WindowLayout.Toggle(State.Mode));

    /// <summary>
    /// W3 «Poner al día» applies in a 4:3 window (Mac `processing`): only from a full window the person left as a window.
    /// Full screen, maximized or filling the screen keep their size and show the large progress instead.
    /// </summary>
    public bool EnterProcessing()
    {
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        var fullScreen = AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen;
        var maximized = AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Maximized };
        if (!WindowLayout.EntersProcessing(State.Mode, (AppWindow.Size.Width, AppWindow.Size.Height), (area.Width, area.Height), fullScreen, maximized))
            return false;
        SetMode(WindowMode.Processing);
        return true;
    }

    /// <summary>Back from processing to the mode it came from.</summary>
    public void LeaveProcessing()
    {
        if (State.Mode == WindowMode.Processing) SetMode(before);
    }

    /// <summary>«Detalles» in processing: the window grows down from its top edge to show the steps and the log.</summary>
    public void SetProcessingDetails(bool details)
    {
        processingDetails = details;
        if (State.Mode != WindowMode.Processing) return;
        var scale = root.XamlRoot?.RasterizationScale ?? 1;
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        var frame = WindowLayout.ProcessingFrame((AppWindow.Position.X, AppWindow.Position.Y, AppWindow.Size.Width, AppWindow.Size.Height),
            details, scale, (area.X, area.Y, area.Width, area.Height));
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(frame.X, frame.Y, frame.Width, frame.Height));
    }

    public void SetMode(WindowMode mode, bool initial = false)
    {
        var previous = State.Mode;
        if (!initial && previous == mode) return;
        if (!initial) RememberFrame(previous);
        if (mode == WindowMode.Processing && previous != WindowMode.Processing) before = previous;
        State.Mode = mode;

        if (AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen) AppWindow.SetPresenter(AppWindowPresenterKind.Overlapped);
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            if (presenter.State == OverlappedPresenterState.Maximized) presenter.Restore();
            var (minWidth, minHeight) = WindowLayout.MinimumSize(mode);
            var pixels = root.XamlRoot?.RasterizationScale ?? 1;
            presenter.PreferredMinimumWidth = (int)Math.Round(minWidth * pixels);
            presenter.PreferredMinimumHeight = (int)Math.Round(minHeight * pixels);
            presenter.IsAlwaysOnTop = WindowLayout.AlwaysOnTop(mode);
        }
        var frame = FrameFor(mode);
        // The change is instant on Windows: the Mac's 0.24 s resize is not drawn here, so there is nothing for
        // «Efectos de animación» off to reduce. An animated change must ask ThemeService.Current.AnimationsEnabled first.
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(frame.X, frame.Y, frame.Width, frame.Height));

        BuildBar();
        // Mac: changing to compact opens Ingreso; processing shows the run.
        if (mode == WindowMode.Processing) ShowProcessing();
        else if (mode == WindowMode.Compact) Navigate("ingest");
        else if (!initial) Navigate(page);
    }

    /// <summary>The saved frame of the mode, only inside a monitor that is there now; else its default place.</summary>
    (int X, int Y, int Width, int Height) FrameFor(WindowMode mode)
    {
        var scale = root.XamlRoot?.RasterizationScale ?? 1;
        var current = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Nearest).WorkArea;
        var work = (current.X, current.Y, current.Width, current.Height);
        if (AppPreferences.Frame(mode) is { } saved
            && DisplayArea.GetFromRect(new Windows.Graphics.RectInt32(saved.X, saved.Y, saved.Width, saved.Height), DisplayAreaFallback.None) is { } display)
        {
            var area = display.WorkArea;
            var fitted = WindowLayout.Fit(saved, (area.X, area.Y, area.Width, area.Height));
            return mode == WindowMode.Processing
                ? WindowLayout.ProcessingFrame(fitted, processingDetails, scale, (area.X, area.Y, area.Width, area.Height))
                : fitted;
        }
        var (width, height) = WindowLayout.Size(mode);
        var (w, h) = ((int)Math.Round(width * scale), (int)Math.Round(height * scale));
        if (mode == WindowMode.Processing)
            // From the full window's own top-left, as on Mac: the run appears where the window was.
            return WindowLayout.ProcessingFrame((AppWindow.Position.X, AppWindow.Position.Y, w, h), processingDetails, scale, work);
        return WindowLayout.Place(mode, w, h, work);
    }

    /// <summary>
    /// Keeps the frame of the mode on screen. Closing by the X does it on its own; whoever quits otherwise («Salir» in
    /// the notification area) calls it first, because Window.Close does not raise AppWindow.Closing.
    /// </summary>
    public void RememberFrame() => RememberFrame(State.Mode);

    /// <summary>Keeps the frame of a mode the person left as a window (not maximized, minimized or full screen).</summary>
    void RememberFrame(WindowMode mode)
    {
        if (AppWindow.Presenter is not OverlappedPresenter { State: OverlappedPresenterState.Restored }) return;
        var size = AppWindow.Size;
        if (size.Width <= 0 || size.Height <= 0) return;
        AppPreferences.SetFrame(mode, (AppWindow.Position.X, AppWindow.Position.Y, size.Width, size.Height));
    }

    /// <summary>The run of «Poner al día» while it applies (its own record), else the ingest's progress.</summary>
    void ShowProcessing()
    {
        ingest = null;
        processing = null;
        runProcessing = null;
        if (CatchUpState.Run is { Stage: RunStage.Applying } run)
        {
            run.ProcessingDetails = processingDetails;
            runProcessing = new RunProcessingView(this, processingDetails);
            body.Child = runProcessing.Root;
        }
        else
        {
            processing = new ProcessingView(State, this, processingDetails);
            body.Child = processing.Root;
        }
        UpdateSubtitle();
    }

    // ---------- Ajustes (windows-app-v1 §7: its own window, Ctrl+, and the section it was on) ----------

    /// <summary>Opens Ajustes, or brings it forward. <paramref name="section"/> picks a section (`disks`, `appearance`…).</summary>
    public void OpenSettings(string? section = null)
    {
        if (section is not null) AppPreferences.SettingsSection = section;
        if (settings is null)
        {
            settings = new SettingsWindow(State, this);
            settings.Closed += (_, _) => settings = null;
        }
        else if (section is not null) settings.Show(section);
        settings.Activate();
    }

    // ---------- Keyboard (nu9ve-interaction-v1 §1: every accelerator comes from the catalog) ----------

    void InstallAccelerators()
    {
        foreach (var shortcut in ShortcutCatalog.All)
        {
            if (shortcut.Keys is not { } chord || Key(chord.Key) is not { } key) continue;
            var accelerator = new KeyboardAccelerator { Key = key, Modifiers = Mods(chord.Modifiers) };
            var id = shortcut.Id;
            accelerator.Invoked += (_, e) => e.Handled = Run(id);
            root.KeyboardAccelerators.Add(accelerator);
        }
        // Accelerators with no visible element: hide their default tooltip text.
        root.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
    }

    bool Run(string id)
    {
        switch (id)
        {
            case "view.home": Navigate("home"); return true;
            case "view.ingest": Navigate("ingest"); return true;
            case "view.files": ShowLibrary("files"); return true;
            case "view.activity": ShowLibrary("activity"); return true;
            case "view.disks": ShowLibrary("disks"); return true;
            case "view.flows": Navigate("flows"); return true;
            case "app.settings": OpenSettings(); return true;
            case "app.shortcuts": ShowShortcuts(); return true;
            case "app.help": _ = Launcher.LaunchUriAsync(new Uri("https://github.com/nu9ve/n-creator-utils/blob/master/docs/operations.md")); return true;
            case "app.mode": ToggleMode(); return true;
            case "app.toggle_sounds":
                // nu9ve-sound-v1 §7: the same toggle as the tray's «Silenciar sonidos».
                Sounds.ToggleMuted();
                State.Notify(Sounds.Muted ? "Sonidos silenciados (Ctrl+Alt+S para activarlos)" : "Sonidos activados");
                return true;
            case "app.fullscreen":
                AppWindow.SetPresenter(AppWindow.Presenter.Kind == AppWindowPresenterKind.FullScreen ? AppWindowPresenterKind.Overlapped : AppWindowPresenterKind.FullScreen);
                return true;
            case "file.new_ingest":
                if (State.Busy) return Unavailable(id);
                State.NewIngest();
                Navigate("ingest");
                return true;
            case "ingest.cancel":
                if (CatchUpState.Run is { Stage: RunStage.Applying }) { CatchUpState.Stop(); return true; }
                if (!State.Busy) return Unavailable(id);
                State.Cancel();
                return true;
            case "file.choose_source" or "file.eject_sd":
                if (page != "ingest" || ingest is null) Navigate("ingest");
                return ingest is not null && ingest.Run(id) || Unavailable(id);
            default:
                // View shortcuts: only while their view is on screen; otherwise «no disponible» (interaction §7).
                if (page == "ingest" && ingest is not null && ingest.Run(id)) return true;
                return Unavailable(id);
        }
    }

    bool Unavailable(string id)
    {
        State.Report($"«{ShortcutCatalog.Get(id).Title}» no está disponible ahora");
        return true;
    }

    static VirtualKey? Key(string name) => name switch
    {
        "Comma" => (VirtualKey)188, "." => (VirtualKey)190, "Slash" => (VirtualKey)191, "Backslash" => (VirtualKey)220,
        "BracketLeft" => (VirtualKey)219, "BracketRight" => (VirtualKey)221, "Enter" => VirtualKey.Enter,
        { Length: 1 } digit when char.IsDigit(digit[0]) => VirtualKey.Number0 + (digit[0] - '0'),
        { Length: 1 } letter when char.IsLetter(letter[0]) => Enum.Parse<VirtualKey>(letter),
        _ when Enum.TryParse<VirtualKey>(name, out var parsed) => parsed,
        _ => null,
    };

    static VirtualKeyModifiers Mods(Modifiers modifiers) =>
        (modifiers.HasFlag(Modifiers.Ctrl) ? VirtualKeyModifiers.Control : 0)
        | (modifiers.HasFlag(Modifiers.Shift) ? VirtualKeyModifiers.Shift : 0)
        | (modifiers.HasFlag(Modifiers.Alt) ? VirtualKeyModifiers.Menu : 0);

    /// <summary>Ctrl+/: the shortcut panel by menu (interaction §5), themed like every window.</summary>
    public async void ShowShortcuts()
    {
        var list = UI.Column(4);
        foreach (var group in ShortcutCatalog.All.GroupBy(s => s.Group))
        {
            list.Children.Add(SectionHeader.Build(group.Key));
            foreach (var shortcut in group)
            {
                var keys = shortcut.Keys?.Label ?? "—";
                list.Children.Add(UI.Columns(
                    (UI.Keycap(keys), new GridLength(96)),
                    (UI.Column(0, UI.Text(shortcut.Title), UI.Text(shortcut.Help, TextRole.Muted, 12)), new GridLength(1, GridUnitType.Star))));
            }
        }
        var dialog = new SkinDialog(root.XamlRoot)
        {
            Title = "Atajos de teclado", CloseButtonText = "Cerrar", DefaultButton = ContentDialogButton.Close,
            Content = new ScrollViewer { Content = list, MaxHeight = 460 },
        };
        await dialog.ShowSafelyAsync();
    }

    public static string Version =>
        typeof(MainWindow).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "0.1.0";
}

/// <summary>
/// The `processing` window (Mac `FlowRunProcessing`): the travel on top, then what runs, one bar and Detener; «Detalles»
/// grows the window down to show the log. It reads <see cref="AppState.Progress"/>, so the next batch's run (W3) only has
/// to report there.
/// </summary>
sealed class ProcessingView
{
    readonly AppState state;
    readonly MainWindow shell;
    readonly Grid host = new();
    readonly TextBlock verb = UI.Text("", TextRole.Heading, 17);
    readonly TextBlock file = UI.Text("", TextRole.Muted, 12);
    readonly ProgressBar bar = UI.Meter(0, "Progreso total", "info");
    readonly TextBlock numbers = UI.Text("", TextRole.Mono, 11);
    readonly TextBlock log = UI.Text("", TextRole.Mono, 11);
    readonly ScrollViewer logScroll;
    readonly TransferAnimation animation = new() { Width = 300, Height = 90, HorizontalAlignment = HorizontalAlignment.Center };
    readonly NuButton stop;
    readonly NuToggle details;

    public UIElement Root => host;

    public ProcessingView(AppState state, MainWindow shell, bool showDetails)
    {
        this.state = state;
        this.shell = shell;
        verb.HorizontalAlignment = HorizontalAlignment.Center;
        verb.TextAlignment = TextAlignment.Center;
        file.HorizontalAlignment = HorizontalAlignment.Center;
        file.TextTrimming = TextTrimming.CharacterEllipsis;
        file.TextWrapping = TextWrapping.NoWrap;
        numbers.HorizontalAlignment = HorizontalAlignment.Center;
        bar.Height = 8;
        logScroll = new ScrollViewer { Content = log, Visibility = showDetails ? Visibility.Visible : Visibility.Collapsed };
        stop = UI.Button("Detener", state.Cancel, destructive: true, shortcut: "ingest.cancel");
        details = UI.Toggle("Detalles", showDetails, () => { }, Glyphs.Details);
        details.Click += (_, _) =>
        {
            var on = details.IsChecked == true;
            logScroll.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            shell.SetProcessingDetails(on);
        };
        var back = UI.Button("Volver", shell.LeaveProcessing);
        var buttons = UI.Row(Space.S8, details, back, stop);
        buttons.HorizontalAlignment = HorizontalAlignment.Center;

        host.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        host.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        host.Padding = new Thickness(Space.S16, Space.S12, Space.S16, Space.S16);
        var top = UI.Column(Space.S8, animation, verb, file, bar, numbers, buttons);
        host.Children.Add(top);
        Grid.SetRow(logScroll, 1);
        logScroll.Margin = new Thickness(0, Space.S12, 0, 0);
        host.Children.Add(logScroll);
        Update();
    }

    public void Update()
    {
        var progress = state.Progress;
        verb.Text = progress is null ? "Esperando el siguiente paso…" : progress.Verb.Length > 0 ? progress.Verb : "Preparando";
        file.Text = progress?.CurrentFile ?? (progress is null ? "" : $"{progress.FilesDone} de {progress.FilesTotal} archivos");
        bar.Value = progress?.Fraction ?? 0;
        AutomationProperties.SetName(bar, $"Progreso total {(progress?.Fraction ?? 0):P0}");
        numbers.Text = progress is null ? "" : $"{progress.Fraction:P0} · {Presentation.Bytes(progress.OverallDone)} de {Presentation.Bytes(progress.OverallTotal)}";
        log.Text = progress is null || progress.Log.Count == 0 ? "Sin pasos todavía." : string.Join("\n", progress.Log);
        var running = state.Busy && progress is { Finished: false };
        animation.Running = running;
        stop.IsEnabled = running;
    }
}
