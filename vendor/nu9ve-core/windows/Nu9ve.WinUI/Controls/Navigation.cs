using System.Collections.ObjectModel;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;

namespace Nu9ve.WinUI.Controls;

// nu9ve-theme-v1 §8 «Barra de título» y «Superficie de la navegación», windows-app-v1 §1 y §3 · origen:
// navigationSurface()/navigationItem(selected:) y PeriodWindowBar de swift/Sources/NuMacShell, y la primera barra
// de Windows de la suite. Divergencia Windows: la ventana y sus botones son del sistema (a la derecha); la
// época se dibuja detrás de la TitleBar y, con título de época (Macintosh, Windows 9x), la fila de la app baja.

/// <summary>One tab of <see cref="NuNavigationTabs"/>. Settable from XAML.</summary>
public sealed class NuNavigationItem
{
    /// <summary>Stable id the app navigates by (<c>home</c>, <c>data</c>); never the visible title.</summary>
    public string Id { get; set; } = "";
    public string Title { get; set; } = "";
    /// <summary>A Segoe Fluent Icons glyph before the title; null: text only.</summary>
    public string? Glyph { get; set; }
    /// <summary>The id of the action in the app's shortcut catalog, for the tooltip «Inicio (Ctrl+1)» (<see cref="UI.Describe"/>).</summary>
    public string? Shortcut { get; set; }
    public string? AccessKey { get; set; }
    /// <summary>A small count after the title (pending items); null or empty: none. Narrator reads «Inicio, 3».</summary>
    public string? Badge { get; set; }
}

/// <summary>
/// The navigation in the centre of the title bar (theme §8): a capsule drawn by the skin
/// (<see cref="SurfaceKind.Navigation"/>) with one tab per <see cref="NuNavigationItem"/>, the active one semibold on
/// <c>accentSoft</c> (<see cref="SurfaceKind.NavigationItemSelected"/>). One tab stop for the group and arrows between
/// tabs, like a segmented control. Choosing a tab sets <see cref="SelectedId"/> and raises <see cref="SelectionChanged"/>.
/// </summary>
public sealed partial class NuNavigationTabs : UserControl
{
    readonly NuSurface capsule = new() { Kind = SurfaceKind.Navigation, Padding = new Thickness(3) };
    readonly StackPanel tabs = new() { Orientation = Orientation.Horizontal, Spacing = 2 };

    public static readonly DependencyProperty SelectedIdProperty = DependencyProperty.Register(nameof(SelectedId), typeof(string),
        typeof(NuNavigationTabs), new PropertyMetadata(null, (d, _) => ((NuNavigationTabs)d).Mark()));

    public ObservableCollection<NuNavigationItem> Items { get; } = [];

    public string? SelectedId { get => (string?)GetValue(SelectedIdProperty); set => SetValue(SelectedIdProperty, value); }

    /// <summary>
    /// True on a period caption 32 high: the capsule and its tabs lose padding so they fit in it
    /// (<see cref="PeriodWindowBar.CaptionControlHeight"/>). <see cref="PeriodWindowBar"/> sets it for its navigation.
    /// </summary>
    public bool OnCaption
    {
        get => onCaption;
        set
        {
            if (onCaption == value) return;
            onCaption = value;
            capsule.Padding = new Thickness(value ? 1 : 3);
            Build();
        }
    }
    bool onCaption;

    /// <summary>The id chosen by the person (not raised when the app sets <see cref="SelectedId"/>).</summary>
    public event EventHandler<string>? SelectionChanged;

    public NuNavigationTabs()
    {
        IsTabStop = false;
        tabs.TabFocusNavigation = KeyboardNavigationMode.Once;
        tabs.XYFocusKeyboardNavigation = XYFocusKeyboardNavigationMode.Enabled;
        AutomationProperties.SetName(this, NuText.Sections);
        capsule.Child = tabs;
        capsule.VerticalAlignment = VerticalAlignment.Center;
        Content = capsule;
        Items.CollectionChanged += (_, _) => Build();
        Loaded += (_, _) => Build();
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new FrameworkElementAutomationPeer(this);

    /// <summary>Rebuilds the tabs: after changing an item's title, glyph or badge in place.</summary>
    public void Build()
    {
        tabs.Children.Clear();
        var index = 0;
        foreach (var item in Items)
        {
            var label = new TextBlock { Text = item.Title, VerticalAlignment = VerticalAlignment.Center };
            var content = UI.Row(5, item.Glyph is null ? null : UI.Icon(item.Glyph, 14), label);
            // The icon follows the tab's own foreground, as in UI.Button.
            if (item.Glyph is not null && content.Children[0] is FontIcon icon) icon.ClearValue(FontIcon.ForegroundProperty);
            if (!string.IsNullOrEmpty(item.Badge))
                content.Children.Add(new TextBlock { Text = item.Badge, FontSize = 11, Opacity = 0.75, VerticalAlignment = VerticalAlignment.Center });
            var toggle = new NuToggle
            {
                Navigation = true, Content = content, IsChecked = item.Id == SelectedId, Tag = item.Id,
                Padding = onCaption ? new Thickness(10, 1, 10, 1) : new Thickness(10, 4, 10, 4), MinHeight = onCaption ? 22 : 26,
            };
            if (item.AccessKey is not null) toggle.AccessKey = item.AccessKey;
            AutomationProperties.SetName(toggle, string.IsNullOrEmpty(item.Badge) ? item.Title : $"{item.Title}, {item.Badge}");
            AutomationProperties.SetPositionInSet(toggle, ++index);
            AutomationProperties.SetSizeOfSet(toggle, Items.Count);
            UI.Describe(toggle, item.Title, item.Shortcut);
            var id = item.Id;
            toggle.Click += (_, _) =>
            {
                var changed = id != SelectedId;
                SelectedId = id;
                Mark();
                if (changed) SelectionChanged?.Invoke(this, id);
            };
            tabs.Children.Add(toggle);
        }
    }

    /// <summary>Keeps exactly the selected tab checked (a click on the active tab must not uncheck it).</summary>
    void Mark()
    {
        foreach (var toggle in tabs.Children.OfType<NuToggle>())
            toggle.IsChecked = (string?)toggle.Tag == SelectedId;
    }
}

/// <summary>
/// The window's top bar for the suite (windows-app-v1 §1 and §3, theme §8): the period strip (<see cref="SkinCaption"/>)
/// behind the system <see cref="TitleBar"/>, the brand (<see cref="Mark"/> and <see cref="Title"/>) on the left, the
/// <see cref="Navigation"/> in the centre and the <see cref="Actions"/> before the system's buttons.
/// With a period caption that carries a title (Macintosh, Windows 9x), the app's row drops to a second row under the
/// caption, on the canvas with the era's rule, unless <see cref="SingleRow"/> keeps everything on the caption (the
/// Mac's one-row bar for main windows with navigation, theme §8). In high contrast it is always one row.
/// Use: put it in row 0 of the window's root, call <see cref="Attach"/> once; drag, double click, Snap Layouts and the
/// caption buttons stay the system's, and the TitleBar gives its headers pass-through.
/// </summary>
public sealed partial class PeriodWindowBar : Grid
{
    readonly Grid captionArea = new();
    readonly Grid rowArea = new() { Visibility = Visibility.Collapsed };
    readonly Grid rowContent = new() { Padding = new Thickness(8, 0, 8, 0), ColumnSpacing = 8 };
    readonly StackPanel rowRule = new() { VerticalAlignment = VerticalAlignment.Bottom, IsHitTestVisible = false };
    readonly StackPanel brand = new() { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
    readonly Border brandPlate = new() { VerticalAlignment = VerticalAlignment.Stretch };
    readonly ContentPresenter markHolder = new() { VerticalAlignment = VerticalAlignment.Center };
    readonly TextBlock name = new() { VerticalAlignment = VerticalAlignment.Center, MaxLines = 1, TextTrimming = TextTrimming.CharacterEllipsis };
    readonly TextBlock subtitle = new()
    {
        FontSize = 12, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis,
        Visibility = Visibility.Collapsed,
    };
    // With SingleRow on a period caption, each group sits on its margin of paper or its raised panel (the Mac's singleRow).
    readonly NuPeriodPlate navigationPlate = new();
    readonly NuPeriodPlate actionsPlate = new() { Plate = true };
    // The navigation centred on the window, as on the Mac, not on the TitleBar's middle column.
    readonly NuWindowCentered centered = new();
    Window? window;

    public SkinCaption Caption { get; } = new();

    /// <summary>The margin of the bar's first group from the window's edge (the Mac's <c>PeriodEra.inset</c>).</summary>
    public const double PeriodInset = 8;

    /// <summary>The height of a period caption with <see cref="SingleRow"/>: the system's standard caption buttons.</summary>
    public const double CaptionHeight = 32;

    /// <summary>The tallest an app's control may be on a period caption with <see cref="SingleRow"/>: the caption's 32
    /// less the paper's 2 + 1 and the capsule's shadow. Buttons there use it; tabs and chips stay a little under.</summary>
    public const double CaptionControlHeight = 24;

    /// <summary>The system title bar. <see cref="Attach"/> passes it to <c>Window.SetTitleBar</c>; its back and pane buttons are the app's.</summary>
    public TitleBar TitleBar { get; } = new() { IsBackButtonVisible = false, IsPaneToggleButtonVisible = false };

    /// <summary>The app's name as the bar writes it (lowercase, theme §8); also the bar's name for Narrator.</summary>
    public string Title { get => name.Text; set { name.Text = value; AutomationProperties.SetName(this, value); } }

    /// <summary>The app's mark (<see cref="NuMark"/> with the generated one, or another icon), 20 on the original and as tall as
    /// the title on a period caption; the bar inks it <c>accentText</c>, white on Windows 9x's gradient (icon §6).</summary>
    public IconElement? Mark { get => markHolder.Content as IconElement; set { markHolder.Content = value; Rearrange(); } }

    /// <summary>
    /// The mark's size; null: 20 on the original and 14 on a period caption (and Terminal). Given, a
    /// <see cref="FontIcon"/> mark also takes it as its font size, so a glyph mark sits at the name's height.
    /// </summary>
    public double? MarkSize { get => markSize; set { markSize = value; Rearrange(); } }
    double? markSize;

    /// <summary>
    /// The brand's distance from the window's left edge where it is not on paper (Macintosh's paper always keeps
    /// <see cref="PeriodInset"/>): 12 unless the app says otherwise.
    /// </summary>
    public double BrandInset { get => brandInset; set { brandInset = value; Rearrange(); } }
    double brandInset = 12;

    /// <summary>The least room between the brand and what follows it.</summary>
    const double BrandGap = 8;

    /// <summary>
    /// Where the window is, after the name (the page, a step, «Aplicando»): 12 in the UI face, <c>muted</c>, white at
    /// 86 % on Windows 9x's gradient. Null or empty: none.
    /// </summary>
    public string? Subtitle
    {
        get => subtitle.Text;
        set { subtitle.Text = value ?? ""; Refit(); }
    }

    /// <summary>Show the name. An app narrowing its bar (<see cref="Fitting"/>) may hide it and keep the mark.</summary>
    public bool ShowName { get => showName; set { showName = value; Refit(); } }
    bool showName = true;

    /// <summary>Show <see cref="Subtitle"/> when it has text. An app narrowing its bar may hide it.</summary>
    public bool ShowSubtitle { get => showSubtitle; set { showSubtitle = value; Refit(); } }
    bool showSubtitle = true;

    /// <summary>
    /// Raised with the bar's width when it changes size: the app hides what does not fit, step by step (its own
    /// labels, chips, <see cref="ShowSubtitle"/>, <see cref="ShowName"/>), as the Mac's bar gives way.
    /// </summary>
    public event EventHandler<double>? Fitting;

    public FrameworkElement? Navigation { get => navigation; set { Detach(navigation); navigation = value; Rearrange(); } }
    FrameworkElement? navigation;

    public FrameworkElement? Actions { get => actions; set { Detach(actions); actions = value; Rearrange(); } }
    FrameworkElement? actions;

    /// <summary>Keep the app's row on the period caption (theme §8, «una sola fila»). False (default): windows-app-v1 §3.</summary>
    public bool SingleRow { get => singleRow; set { singleRow = value; Rearrange(); } }
    bool singleRow;

    /// <summary>True while the app's row sits on a period caption (Macintosh, Windows 9x) with <see cref="SingleRow"/>.</summary>
    public bool OnPeriodCaption
    {
        get
        {
            var theme = ThemeService.Current;
            return SingleRow && !theme.HighContrast && theme.Roles.Skin.HasEra();
        }
    }

    /// <summary>True while the app's row sits under the caption, in its own row.</summary>
    public bool TwoRows
    {
        get
        {
            var theme = ThemeService.Current;
            return !SingleRow && !theme.HighContrast && theme.Roles.Skin.HasEra();
        }
    }

    /// <summary>Raised after the bar rearranged (a change of skin or contrast): the window may relayout below it.</summary>
    public event EventHandler? Arranged;

    public PeriodWindowBar()
    {
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        captionArea.Children.Add(Caption);
        captionArea.Children.Add(TitleBar);
        Children.Add(captionArea);
        rowArea.Children.Add(rowRule);
        rowContent.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        rowContent.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        rowArea.Children.Add(rowContent);
        SetRow(rowArea, 1);
        Children.Add(rowArea);
        brand.Children.Add(markHolder);
        brand.Children.Add(name);
        brand.Children.Add(subtitle);
        brandPlate.Child = brand;
        AutomationProperties.SetHeadingLevel(name, AutomationHeadingLevel.Level1);
        AutomationProperties.SetAccessibilityView(markHolder, AccessibilityView.Raw);
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Rearrange(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        SizeChanged += (_, e) => { if (e.NewSize.Width > 0) Fitting?.Invoke(this, e.NewSize.Width); };
    }

    /// <summary>Extends the window's content into the title bar and makes <see cref="TitleBar"/> its title bar.</summary>
    public void Attach(Window owner)
    {
        window = owner;
        owner.ExtendsContentIntoTitleBar = true;
        owner.SetTitleBar(TitleBar);
        Rearrange();
    }

    void OnTheme(bool _) => Rearrange();

    /// <summary>One row in the TitleBar, or caption + the app's row (the Mac's SkinWindowBar).</summary>
    public void Rearrange()
    {
        var theme = ThemeService.Current;
        var roles = theme.Roles;
        Detach(brandPlate);
        Detach(navigation);
        Detach(actions);
        Detach(navigationPlate);
        Detach(actionsPlate);
        centered.Child = null;
        TitleBar.LeftHeader = null;
        TitleBar.Content = null;
        TitleBar.RightHeader = null;
        StyleBrand(theme);
        TitleBar.LeftHeader = brandPlate;
        TitleBar.Resources.Remove("TitleBarExpandedHeight");
        TitleBar.ClearValue(HeightProperty);
        if (navigation is NuNavigationTabs tabs) tabs.OnCaption = OnPeriodCaption;

        if (TwoRows)
        {
            if (window is not null) window.AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Standard;
            rowArea.Height = roles.Skin == ThemeSkin.Win9x ? 40 : 38;
            rowArea.Background = theme.Brush("canvas");
            DrawRule(theme);
            if (navigation is not null)
            {
                navigation.HorizontalAlignment = HorizontalAlignment.Left;
                navigation.VerticalAlignment = VerticalAlignment.Center;
                rowContent.Children.Add(navigation);
            }
            if (actions is not null)
            {
                actions.VerticalAlignment = VerticalAlignment.Center;
                SetColumn(actions, 1);
                rowContent.Children.Add(actions);
            }
            rowArea.Visibility = Visibility.Visible;
        }
        else if (OnPeriodCaption)
        {
            // The Mac's singleRow: the standard caption height, so the stripes or the gradient stay a caption and the
            // groups keep the era's margins (theme §8). Navigation on paper (Macintosh), actions on a plate.
            if (window is not null) window.AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Standard;
            // With content the TitleBar takes its expanded height (48, TitleBarExpandedHeight): held at the system
            // buttons' 32, the caption ends with them and nothing is clipped. The app's controls on it stay ≤ 24.
            TitleBar.Resources["TitleBarExpandedHeight"] = CaptionHeight;
            TitleBar.Height = CaptionHeight;
            if (navigation is not null)
            {
                navigation.HorizontalAlignment = HorizontalAlignment.Center;
                navigationPlate.Child = navigation;
                centered.Child = navigationPlate;
                TitleBar.Content = centered;
            }
            if (actions is not null)
            {
                actionsPlate.Child = actions;
                TitleBar.RightHeader = actionsPlate;
            }
            centered.Limit = actions is null ? null : actionsPlate;
            rowArea.Visibility = Visibility.Collapsed;
        }
        else
        {
            if (window is not null) window.AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
            if (navigation is not null)
            {
                navigation.HorizontalAlignment = HorizontalAlignment.Left;
                centered.Child = navigation;
                TitleBar.Content = centered;
            }
            TitleBar.RightHeader = actions;
            centered.Limit = actions;
            rowArea.Visibility = Visibility.Collapsed;
        }
        Arranged?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>
    /// The brand: on a period caption the name at 12 in the era's display face, in white on Windows 9x's gradient and on
    /// a margin of paper over Macintosh's stripes; elsewhere the mark at 20 and the name at 14 semibold (theme §8).
    /// </summary>
    void StyleBrand(ThemeService theme)
    {
        var roles = theme.Roles;
        var period = !theme.HighContrast && roles.Skin is ThemeSkin.ClassicMac or ThemeSkin.Win9x or ThemeSkin.Terminal;
        name.FontFamily = theme.DisplayFont;
        name.FontWeight = FontWeights.SemiBold;
        name.FontSize = period ? 12 : 14;
        var white = !theme.HighContrast && roles.Skin == ThemeSkin.Win9x;
        name.Foreground = white ? new SolidColorBrush(Microsoft.UI.Colors.White) : theme.Brush("ink");
        var size = markSize ?? (period ? 14 : 20);
        // As tall as the size says and as wide as its drawing; another icon takes a square.
        var width = Mark is NuMark drawing ? size * drawing.Aspect : size;
        markHolder.Width = width;
        markHolder.Height = size;
        if (Mark is { } mark)
        {
            mark.Width = width;
            mark.Height = size;
            if (markSize is not null && mark is FontIcon glyph) glyph.FontSize = size;
            mark.Foreground = white ? new SolidColorBrush(Microsoft.UI.Colors.White) : theme.Brush("accentText");
        }
        markHolder.Visibility = Mark is null ? Visibility.Collapsed : Visibility.Visible;
        subtitle.FontFamily = theme.UiFont;
        subtitle.Foreground = white ? new SolidColorBrush(Windows.UI.Color.FromArgb(220, 255, 255, 255)) : theme.Brush("muted");
        Refit();
        var paper = !theme.HighContrast && roles.Skin == ThemeSkin.ClassicMac;
        brandPlate.Background = paper ? theme.Brush("surface") : null;
        // The paper reaches from 2 px under the caption's top to its bottom rule; the name stays centred on it.
        brandPlate.Padding = paper ? new Thickness(7, 0, 7, 0) : new Thickness(0);
        brandPlate.Margin = paper ? new Thickness(PeriodInset, 2, BrandGap, 1) : new Thickness(brandInset, 0, BrandGap, 0);
        brand.VerticalAlignment = VerticalAlignment.Center;
        brand.Spacing = period ? 4 : 6;
    }

    void Refit()
    {
        name.Visibility = showName ? Visibility.Visible : Visibility.Collapsed;
        subtitle.Visibility = showSubtitle && subtitle.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    /// <summary>The era's rule under the app's row: Windows 9x's sunken 2 px bevel, Macintosh's 1 px rule.</summary>
    void DrawRule(ThemeService theme)
    {
        rowRule.Children.Clear();
        var roles = theme.Roles;
        if (roles.Skin == ThemeSkin.Win9x)
        {
            rowRule.Children.Add(new Rectangle { Height = 1, Fill = ThemeService.NewBrush(roles.Line) });
            rowRule.Children.Add(new Rectangle { Height = 1, Fill = ThemeService.NewBrush(roles.Raised) });
        }
        else rowRule.Children.Add(new Rectangle { Height = 1, Fill = ThemeService.NewBrush(roles.Line, roles.LineOpacity) });
    }

    void Detach(FrameworkElement? element)
    {
        if (element is null) return;
        if (TitleBar.LeftHeader == element) TitleBar.LeftHeader = null;
        if (TitleBar.Content == element) TitleBar.Content = null;
        if (TitleBar.RightHeader == element) TitleBar.RightHeader = null;
        if (element.Parent is Panel panel) panel.Children.Remove(element);
        else if (element.Parent is Border border) border.Child = null;
        else if (element.Parent is NuPeriodPlate plate) plate.Child = null;
        SetColumn(element, 0);
    }
}
