using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Settings;

/// <summary>
/// Ajustes, a window of its own (windows-app-v1 §7, as the Mac's Settings scene): Ctrl+, opens it or brings it forward,
/// it remembers the section it was on, and it follows the same theme and skin as the main window. A sidebar of 170 with
/// the Mac's eleven sections in its order; the section's content scrolls on the right.
/// </summary>
public sealed partial class SettingsWindow : Window
{
    public static readonly (string Id, string Title, string Glyph)[] Sections =
    [
        ("profiles", "Perfiles", Glyphs.Profile),
        ("disks", "Discos", Glyphs.Disk),
        ("suite", "Suite", Glyphs.Suite),
        ("account", "Cuenta", Glyphs.Account),
        ("conversations", "Conversaciones", Glyphs.Conversations),
        ("ingest", "Ingreso", Glyphs.Ingest),
        ("capture", "Capturas", Glyphs.Capture),
        ("snapshots", "Respaldos del catálogo", Glyphs.Snapshots),
        ("appearance", "Apariencia", Glyphs.Appearance),
        ("language", "Idioma", Glyphs.Language),
        ("runtime", "Diagnóstico", Glyphs.Diagnostics),
    ];

    readonly AppState state;
    readonly MainWindow shell;
    readonly Grid root = new();
    readonly TitleBar titleBar = new() { Title = Loc.T("Ajustes"), IsBackButtonVisible = false, IsPaneToggleButtonVisible = false };
    readonly StackPanel sidebar = new() { Spacing = 2, Width = 170, Padding = new Thickness(10) };
    readonly Border sidebarHost = new() { BorderThickness = new Thickness(0, 0, 1, 0) };
    readonly StackPanel banners = new() { Spacing = 6 };
    readonly ScrollViewer content = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    string section;

    public SettingsWindow(AppState state, MainWindow shell)
    {
        this.state = state;
        this.shell = shell;
        section = Sections.Any(s => s.Id == AppPreferences.SettingsSection) ? AppPreferences.SettingsSection : "profiles";
        Title = Loc.T("Ajustes") + " · nüün";
        AppWindow.SetIcon(MainWindow.IconPath());
        ExtendsContentIntoTitleBar = true;

        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.Children.Add(titleBar);
        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        body.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        sidebarHost.Child = sidebar;
        body.Children.Add(sidebarHost);
        var right = new Grid();
        right.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        right.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        right.Children.Add(banners);
        Grid.SetRow(content, 1);
        right.Children.Add(content);
        Grid.SetColumn(right, 1);
        body.Children.Add(right);
        Grid.SetRow(body, 1);
        root.Children.Add(body);
        AutomationProperties.SetName(sidebar, Loc.T("Secciones de Ajustes"));

        Content = root;
        SetTitleBar(titleBar);
        var close = new Microsoft.UI.Xaml.Input.KeyboardAccelerator { Key = Windows.System.VirtualKey.Escape };
        close.Invoked += (_, e) => { e.Handled = true; Close(); };
        root.KeyboardAccelerators.Add(close);
        // nu9ve-sound-v1 §7: Silenciar a step away, here as in the main window.
        var mute = new Microsoft.UI.Xaml.Input.KeyboardAccelerator
        {
            Key = Windows.System.VirtualKey.S,
            Modifiers = Windows.System.VirtualKeyModifiers.Control | Windows.System.VirtualKeyModifiers.Menu,
        };
        mute.Invoked += (_, e) => { e.Handled = true; Nuun.Platform.Sounds.ToggleMuted(); };
        root.KeyboardAccelerators.Add(mute);
        root.KeyboardAcceleratorPlacementMode = Microsoft.UI.Xaml.Input.KeyboardAcceleratorPlacementMode.Hidden;

        ThemeService.Current.Changed += OnTheme;
        state.PropertyChanged += OnState;
        Closed += (_, _) =>
        {
            ThemeService.Current.Changed -= OnTheme;
            state.PropertyChanged -= OnState;
        };
        root.Loaded += (_, _) =>
        {
            Place();
            ApplyTheme();
            Show(section);
        };
        // One of nüün's own windows opens at the person's gesture (sound §2, `windowOpen`).
        Nuun.Platform.Sounds.Play(Nuun.Platform.SoundCue.WindowOpen);
    }

    /// <summary>760×600 (Mac `Settings` frame), centered over the main window and inside its monitor.</summary>
    void Place()
    {
        var scale = root.XamlRoot?.RasterizationScale ?? 1;
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)(560 * scale);
            presenter.PreferredMinimumHeight = (int)(420 * scale);
            presenter.IsMinimizable = false;
        }
        var (w, h) = ((int)Math.Round(760 * scale), (int)Math.Round(600 * scale));
        var owner = shell.AppWindow;
        var area = DisplayArea.GetFromWindowId(owner.Id, DisplayAreaFallback.Nearest).WorkArea;
        var x = owner.Position.X + (owner.Size.Width - w) / 2;
        var y = owner.Position.Y + Math.Max(0, (owner.Size.Height - h) / 3);
        var frame = Nuun.Core.Shell.WindowLayout.Fit((x, y, w, h), (area.X, area.Y, area.Width, area.Height));
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(frame.X, frame.Y, frame.Width, frame.Height));
    }

    void OnTheme(bool skinChanged) => DispatcherQueue.TryEnqueue(() =>
    {
        ApplyTheme();
        // A new skin changes every control; the color alone only repaints. Apariencia rebuilds itself either way.
        if (skinChanged || section == "appearance") Show(section);
    });

    void OnState(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(AppState.Error) or nameof(AppState.Notice) or nameof(AppState.Operation): ShowBanners(); break;
            // What the engine knows changed (a write refreshed it): sections that list it read it again.
            case nameof(AppState.Snapshot) when section is "profiles" or "disks" or "capture": Show(section); break;
        }
    }

    void ApplyTheme()
    {
        var theme = ThemeService.Current;
        WindowChrome.Apply(this, root);
        AppWindow.SetIcon(MainWindow.IconPath());
        root.Background = theme.Brush("backdrop");
        sidebarHost.Background = theme.Brush("surface");
        sidebarHost.BorderBrush = theme.Brush("line");
        titleBar.Foreground = theme.Brush("ink");
    }

    /// <summary>Shows a section and remembers it for the next time Ajustes opens.</summary>
    public void Show(string id)
    {
        if (Sections.All(s => s.Id != id)) id = "profiles";
        section = id;
        AppPreferences.SettingsSection = id;
        BuildSidebar();
        ShowBanners();
        var context = new SettingsContext(state, shell, this);
        UIElement page = id switch
        {
            "profiles" => SettingsSections.Profiles(context),
            "disks" => SettingsSections.Disks(context),
            "suite" => SettingsSections.Suite(context),
            "account" => SettingsSections.Account(context),
            "conversations" => SettingsSections.Conversations(context),
            "ingest" => SettingsSections.Ingest(context),
            "capture" => SettingsSections.Captures(context),
            "snapshots" => SnapshotsSettings.Build(context),
            "appearance" => AppearanceSettings.Build(context),
            "language" => SettingsSections.Language(context),
            _ => SettingsSections.Diagnostics(context),
        };
        content.Content = new Border { Child = page, Padding = new Thickness(Space.S24, Space.S16, Space.S24, Space.S24), MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Left };
        content.ChangeView(null, 0, null, true);
    }

    void BuildSidebar()
    {
        sidebar.Children.Clear();
        foreach (var (id, title, glyph) in Sections)
        {
            var row = UI.Row(Space.S8, UI.Icon(glyph, 14), new TextBlock { Text = Loc.T(title), VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
            if (row.Children[0] is FontIcon icon) icon.ClearValue(FontIcon.ForegroundProperty);
            var item = new NuToggle
            {
                Content = row, IsChecked = id == section, HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left, Padding = new Thickness(10, 6, 10, 6),
            };
            AutomationProperties.SetName(item, Loc.T(title));
            var target = id;
            item.Click += (_, _) => Show(target);
            sidebar.Children.Add(item);
        }
    }

    void ShowBanners()
    {
        banners.Children.Clear();
        if (state.Error is { } error) banners.Children.Add(Banner.Build(BannerTone.Danger, error, state.ClearError));
        if (state.Notice is { } notice) banners.Children.Add(Banner.Build(BannerTone.Success, notice, state.ClearNotice));
        if (state.Operation is { } doing) banners.Children.Add(Banner.Build(BannerTone.Info, doing));
        banners.Margin = banners.Children.Count == 0 ? new Thickness(0) : new Thickness(Space.S16, Space.S8, Space.S16, 0);
    }

}

/// <summary>What a section needs: the state, the main window (pages, Acerca de) and this window (pickers, dialogs).</summary>
public sealed record SettingsContext(AppState State, MainWindow Shell, SettingsWindow Window)
{
    public XamlRoot XamlRoot => Window.Content.XamlRoot;

    /// <summary>Runs one engine write with its name on the bar; a refusal is said in words in both windows.</summary>
    public async Task<bool> RunAsync(string doing, Func<Task> work, string? done = null)
    {
        var problem = await State.OperateAsync(doing, work, done);
        if (problem is not null) State.Report(problem);
        return problem is null;
    }
}

/// <summary>Small pieces every section shares, so they read like the Mac's (`Label(…).font(.title3)`, captions).</summary>
static class SettingsKit
{
    public static UIElement Heading(string glyph, string title)
    {
        var text = UI.Text(title, TextRole.Heading, 17);
        AutomationProperties.SetHeadingLevel(text, AutomationHeadingLevel.Level1);
        var icon = UI.Icon(glyph, 17, "accentText");
        return UI.Row(Space.S8, icon, text);
    }

    public static TextBlock Caption(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.TextWrapping = TextWrapping.Wrap;
        return block;
    }

    public static TextBlock Body(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 13);
        block.TextWrapping = TextWrapping.Wrap;
        return block;
    }

    public static TextBlock Subheading(string text)
    {
        var block = UI.Text(text, TextRole.Heading, 14);
        AutomationProperties.SetHeadingLevel(block, AutomationHeadingLevel.Level2);
        return block;
    }

    public static TextBox Field(string placeholder, string text, string name, double width = 0)
    {
        var box = new TextBox { PlaceholderText = placeholder, Text = text, HorizontalAlignment = HorizontalAlignment.Stretch };
        if (width > 0) { box.Width = width; box.HorizontalAlignment = HorizontalAlignment.Left; }
        AutomationProperties.SetName(box, name);
        return box;
    }

    public static ToggleSwitch Switch(string header, bool on, Action<bool> changed)
    {
        var toggle = new ToggleSwitch { Header = header, IsOn = on, OnContent = Loc.T("Sí"), OffContent = Loc.T("No") };
        toggle.Toggled += (_, _) => changed(toggle.IsOn);
        return toggle;
    }

    /// <summary>The engine is not there (maqueta): the section says it and its actions stay off.</summary>
    public static UIElement? NoEngine(AppState state) => state.Calls.IsLive ? null
        : Banner.Build(BannerTone.Info, Loc.T("Sin el motor de nüün junto a la app (maqueta): estos ajustes se ven, pero no se guardan."));

    public static async Task<string?> PickFolderAsync(Window owner)
    {
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add("*");
        // Unpackaged WinUI: the picker needs its owner window.
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(owner));
        return await picker.PickSingleFolderAsync() is { } folder ? folder.Path : null;
    }

    public static async Task<string?> PickExecutableAsync(Window owner)
    {
        var picker = new Windows.Storage.Pickers.FileOpenPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add(".exe");
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(owner));
        return await picker.PickSingleFileAsync() is { } file ? file.Path : null;
    }
}
