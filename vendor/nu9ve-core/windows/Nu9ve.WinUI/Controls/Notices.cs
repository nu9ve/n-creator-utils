using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Theme;
using Nu9ve.WinUI;

namespace Nu9ve.WinUI.Controls;

// nu9ve-theme-v1 §8 «Avisos» y «Secciones» · origen: Nu9veBanner, Nu9veSectionHeader y Nu9veEmptyState de
// swift/Sources/Nu9vePeriod (2026-12-08). Divergencias Windows: los iconos son glifos de Segoe Fluent Icons
// (cambian de forma por rol, como los SF Symbols) y Narrador lee el aviso como región viva.

/// <summary>The words the shared controls say themselves. Spanish by default; an app in English sets <see cref="English"/> once.</summary>
public static class NuText
{
    public static bool English { get; set; }

    public static string Dismiss => English ? "Dismiss" : "Descartar";
    public static string Loading => English ? "Loading" : "Cargando";
    public static string Sections => English ? "Sections" : "Secciones";
    public static string SearchShortcuts => English ? "Search shortcuts" : "Buscar atajos";
    public static string NoShortcutMatches => English ? "No shortcut matches" : "Ningún atajo coincide";
    public static string NoKey => English ? "No key" : "Sin tecla";
    public static string Details => English ? "Details" : "Detalles";
    public static string Cancel => English ? "Cancel" : "Cancelar";
    public static string Resume => English ? "Resume" : "Reanudar";
    public static string Retry => English ? "Try again" : "Reintentar";
    public static string Close => English ? "Close" : "Cerrar";
}

/// <summary>The icon of each banner role: a different shape per role, so the role never depends on color alone.</summary>
public static class BannerGlyphs
{
    public static string Of(BannerRole role) => role switch
    {
        BannerRole.Danger => "\uEA39",   // StatusErrorFull: a filled circle with ×
        BannerRole.Warning => "\uE7BA",  // Warning: a triangle with !
        BannerRole.Info => "\uE946",     // Info: a circle with i
        _ => "\uE930",                   // Completed: a circle with ✓
    };
}

/// <summary>
/// An error, a warning, information or a success shown above a view's content (theme §8 «Avisos»): the role's icon,
/// the message in <c>ink</c>, selectable, at most one action as a skin button, and an optional close. Narrator reads
/// «Error: …» as a live region (assertive for an error). The drawing comes from <see cref="SurfaceChrome.Banner"/>.
/// </summary>
public sealed partial class NuBanner : UserControl
{
    readonly NuSurface surface = new() { Padding = new Thickness(10) };
    readonly FontIcon icon = UI.Icon(BannerGlyphs.Of(BannerRole.Info), 16, "info");
    readonly TextBlock message = new() { TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, FontSize = 13, VerticalAlignment = VerticalAlignment.Center };
    readonly Grid row = new() { ColumnSpacing = 8 };
    NuButton? actionButton;
    readonly Button close;

    public static readonly DependencyProperty RoleProperty = DependencyProperty.Register(nameof(Role), typeof(BannerRole),
        typeof(NuBanner), new PropertyMetadata(BannerRole.Info, (d, _) => ((NuBanner)d).Refresh()));
    public static readonly DependencyProperty MessageProperty = DependencyProperty.Register(nameof(Message), typeof(string),
        typeof(NuBanner), new PropertyMetadata("", (d, _) => ((NuBanner)d).Refresh()));
    public static readonly DependencyProperty ActionTitleProperty = DependencyProperty.Register(nameof(ActionTitle), typeof(string),
        typeof(NuBanner), new PropertyMetadata(null, (d, _) => ((NuBanner)d).Refresh()));
    public static readonly DependencyProperty CanCloseProperty = DependencyProperty.Register(nameof(CanClose), typeof(bool),
        typeof(NuBanner), new PropertyMetadata(false, (d, _) => ((NuBanner)d).Refresh()));

    public BannerRole Role { get => (BannerRole)GetValue(RoleProperty); set => SetValue(RoleProperty, value); }
    public string Message { get => (string)GetValue(MessageProperty); set => SetValue(MessageProperty, value); }
    /// <summary>The one action, drawn as a small skin button; null or empty: none.</summary>
    public string? ActionTitle { get => (string?)GetValue(ActionTitleProperty); set => SetValue(ActionTitleProperty, value); }
    /// <summary>Shows the close (×). Closing raises <see cref="Closed"/>; the owner removes the banner.</summary>
    public bool CanClose { get => (bool)GetValue(CanCloseProperty); set => SetValue(CanCloseProperty, value); }

    public event EventHandler? ActionInvoked;
    public event EventHandler? Closed;

    public NuBanner()
    {
        IsTabStop = false;
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        icon.VerticalAlignment = VerticalAlignment.Top;
        icon.Margin = new Thickness(0, 2, 0, 0);
        Grid.SetColumn(message, 1);
        row.Children.Add(icon);
        row.Children.Add(message);
        close = new Button
        {
            Content = UI.Icon("\uE711", 10, "ink"), Padding = new Thickness(6), MinWidth = 0, MinHeight = 0,
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            VerticalAlignment = VerticalAlignment.Top,
        };
        close.Click += (_, _) => Closed?.Invoke(this, EventArgs.Empty);
        Grid.SetColumn(close, 3);
        row.Children.Add(close);
        surface.Child = row;
        Content = surface;
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        Refresh();
    }

    void OnTheme(bool _) => Refresh();

    protected override AutomationPeer OnCreateAutomationPeer() => new FrameworkElementAutomationPeer(this);

    void Refresh()
    {
        var theme = ThemeService.Current;
        var role = Role;
        surface.CustomSpec = SurfaceChrome.Banner(theme.Roles, role);
        icon.Glyph = BannerGlyphs.Of(role);
        icon.Foreground = theme.Brush(role.RoleNames().Tone);
        message.Text = Message ?? "";
        message.Foreground = theme.Brush("ink");
        message.FontFamily = theme.UiFont;

        if (actionButton is not null) row.Children.Remove(actionButton);
        actionButton = null;
        if (!string.IsNullOrEmpty(ActionTitle))
        {
            actionButton = UI.Button(ActionTitle, () => ActionInvoked?.Invoke(this, EventArgs.Empty));
            actionButton.Padding = new Thickness(8, 3, 8, 3);
            actionButton.MinHeight = 24;
            actionButton.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(actionButton, 2);
            row.Children.Add(actionButton);
        }
        close.Visibility = CanClose ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(close, NuText.Dismiss);
        ToolTipService.SetToolTip(close, NuText.Dismiss);

        var spoken = $"{role.SpokenName(NuText.English)}: {Message}";
        AutomationProperties.SetName(this, spoken);
        AutomationProperties.SetLiveSetting(this, role == BannerRole.Danger ? AutomationLiveSetting.Assertive : AutomationLiveSetting.Polite);
    }

    /// <summary>Tells Narrator the message changed (call after setting <see cref="Message"/> on a banner already shown).</summary>
    public void Announce()
    {
        if (FrameworkElementAutomationPeer.FromElement(this) is { } peer)
            peer.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }
}

/// <summary>
/// The header of a content section (theme §8 «Secciones»): the title in the <c>heading</c> role and <c>ink</c>, its
/// count in <c>muted</c> (Terminal between brackets, Macintosh and Windows 9x in a 1 px box, Gótico on a plate of
/// <c>raised</c> with <c>line</c>, Cristal in a capsule of <c>raised</c>), a small ring while loading and the actions
/// on the right. Narrator reads it as a heading with its count («Discos, 3»).
/// </summary>
[ContentProperty(Name = nameof(Actions))]
public sealed partial class NuSectionHeader : UserControl
{
    readonly Grid row = new() { ColumnSpacing = 8 };
    readonly StackPanel titleGroup = new() { Orientation = Orientation.Horizontal, Spacing = 6, VerticalAlignment = VerticalAlignment.Center };
    readonly TextBlock title = new() { TextTrimming = TextTrimming.CharacterEllipsis, MaxLines = 1, VerticalAlignment = VerticalAlignment.Center };
    readonly ProgressRing ring = new() { Width = 14, Height = 14, IsActive = false, Visibility = Visibility.Collapsed, VerticalAlignment = VerticalAlignment.Center };
    readonly ContentPresenter actions = new() { VerticalAlignment = VerticalAlignment.Center };

    public static readonly DependencyProperty TitleProperty = DependencyProperty.Register(nameof(Title), typeof(string),
        typeof(NuSectionHeader), new PropertyMetadata("", (d, _) => ((NuSectionHeader)d).Refresh()));
    public static readonly DependencyProperty CountProperty = DependencyProperty.Register(nameof(Count), typeof(int),
        typeof(NuSectionHeader), new PropertyMetadata(-1, (d, _) => ((NuSectionHeader)d).Refresh()));
    public static readonly DependencyProperty IsLoadingProperty = DependencyProperty.Register(nameof(IsLoading), typeof(bool),
        typeof(NuSectionHeader), new PropertyMetadata(false, (d, _) => ((NuSectionHeader)d).Refresh()));
    public static readonly DependencyProperty ActionsProperty = DependencyProperty.Register(nameof(Actions), typeof(UIElement),
        typeof(NuSectionHeader), new PropertyMetadata(null, (d, _) => ((NuSectionHeader)d).Refresh()));

    public string Title { get => (string)GetValue(TitleProperty); set => SetValue(TitleProperty, value); }
    /// <summary>The count beside the title; negative (the default): none.</summary>
    public int Count { get => (int)GetValue(CountProperty); set => SetValue(CountProperty, value); }
    public bool IsLoading { get => (bool)GetValue(IsLoadingProperty); set => SetValue(IsLoadingProperty, value); }
    /// <summary>The section's actions, at the right in a small size (small <see cref="NuButton"/>s).</summary>
    public UIElement? Actions { get => (UIElement?)GetValue(ActionsProperty); set => SetValue(ActionsProperty, value); }

    public NuSectionHeader()
    {
        IsTabStop = false;
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        AutomationProperties.SetHeadingLevel(title, AutomationHeadingLevel.Level2);
        row.Children.Add(titleGroup);
        Grid.SetColumn(ring, 1);
        row.Children.Add(ring);
        Grid.SetColumn(actions, 3);
        row.Children.Add(actions);
        Content = row;
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        Refresh();
    }

    void OnTheme(bool _) => Refresh();

    void Refresh()
    {
        var theme = ThemeService.Current;
        title.Text = Title ?? "";
        title.Foreground = theme.Brush("ink");
        title.FontFamily = theme.DisplayFont;
        title.FontSize = 17;
        title.FontWeight = FontWeights.SemiBold;
        titleGroup.Children.Clear();
        titleGroup.Children.Add(title);
        if (Count >= 0) titleGroup.Children.Add(Badge(Count, theme));
        AutomationProperties.SetName(title, Count >= 0 ? $"{Title}, {Count}" : Title ?? "");

        ring.IsActive = IsLoading;
        ring.Visibility = IsLoading ? Visibility.Visible : Visibility.Collapsed;
        ring.Foreground = theme.Brush("muted");
        AutomationProperties.SetName(ring, NuText.Loading);
        actions.Content = Actions;
    }

    /// <summary>The count, drawn by the skin. Segoe UI's digits are tabular already, so counts line up as on the Mac.</summary>
    static FrameworkElement Badge(int count, ThemeService theme)
    {
        var skin = theme.Roles.Skin;
        var text = new TextBlock
        {
            Text = skin == ThemeSkin.Terminal ? $"[{count}]" : count.ToString(System.Globalization.CultureInfo.CurrentCulture),
            FontSize = 11, Foreground = theme.Brush("muted"), VerticalAlignment = VerticalAlignment.Center,
            FontFamily = skin == ThemeSkin.Terminal ? new FontFamily("Cascadia Mono, Consolas") : theme.UiFont,
        };
        FrameworkElement badge = skin switch
        {
            ThemeSkin.Terminal => text,
            ThemeSkin.ClassicMac or ThemeSkin.Win9x => new Border
            {
                Child = text, Padding = new Thickness(5, 0, 5, 1), BorderThickness = new Thickness(1), BorderBrush = theme.Brush("line"),
            },
            ThemeSkin.Gothic => new Border
            {
                Child = text, Padding = new Thickness(6, 0, 6, 1), Background = theme.Brush("raised"), BorderThickness = new Thickness(1),
                BorderBrush = theme.Brush("line"), CornerRadius = new CornerRadius(skin.ControlRadius()),
            },
            _ => new Border { Child = text, Padding = new Thickness(6, 0, 6, 1), Background = theme.Brush("raised"), CornerRadius = new CornerRadius(999) },
        };
        badge.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAccessibilityView(badge, AccessibilityView.Raw);
        return badge;
    }
}

/// <summary>
/// What an empty list or panel says (theme §8 «Secciones»): a decorative icon, one line in <c>muted</c> and an optional
/// action. Full, it is centered in its space with the icon at 28; <see cref="Compact"/>, one line at the leading
/// edge, for a panel folded into its header. In Terminal the line is monospaced after <c>&gt;</c> and has no icon.
/// </summary>
public sealed partial class NuEmptyState : UserControl
{
    public static readonly DependencyProperty MessageProperty = DependencyProperty.Register(nameof(Message), typeof(string),
        typeof(NuEmptyState), new PropertyMetadata("", (d, _) => ((NuEmptyState)d).Refresh()));
    public static readonly DependencyProperty GlyphProperty = DependencyProperty.Register(nameof(Glyph), typeof(string),
        typeof(NuEmptyState), new PropertyMetadata("\uE8B7", (d, _) => ((NuEmptyState)d).Refresh()));
    public static readonly DependencyProperty ActionTitleProperty = DependencyProperty.Register(nameof(ActionTitle), typeof(string),
        typeof(NuEmptyState), new PropertyMetadata(null, (d, _) => ((NuEmptyState)d).Refresh()));
    public static readonly DependencyProperty CompactProperty = DependencyProperty.Register(nameof(Compact), typeof(bool),
        typeof(NuEmptyState), new PropertyMetadata(false, (d, _) => ((NuEmptyState)d).Refresh()));

    public string Message { get => (string)GetValue(MessageProperty); set => SetValue(MessageProperty, value); }
    /// <summary>A Segoe Fluent Icons glyph (the default is a folder).</summary>
    public string Glyph { get => (string)GetValue(GlyphProperty); set => SetValue(GlyphProperty, value); }
    public string? ActionTitle { get => (string?)GetValue(ActionTitleProperty); set => SetValue(ActionTitleProperty, value); }
    public bool Compact { get => (bool)GetValue(CompactProperty); set => SetValue(CompactProperty, value); }

    public event EventHandler? ActionInvoked;

    public NuEmptyState()
    {
        IsTabStop = false;
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        Refresh();
    }

    void OnTheme(bool _) => Refresh();

    void Refresh()
    {
        var theme = ThemeService.Current;
        var terminal = theme.Roles.Skin == ThemeSkin.Terminal && !theme.HighContrast;
        var line = new TextBlock
        {
            Text = terminal ? $"> {Message}" : Message ?? "", Foreground = theme.Brush("muted"), FontSize = 13,
            FontFamily = terminal ? new FontFamily("Cascadia Mono, Consolas") : theme.UiFont,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var icon = terminal ? null : UI.Icon(Glyph ?? "\uE8B7", Compact ? 14 : 28, "muted");
        NuButton? button = null;
        if (!string.IsNullOrEmpty(ActionTitle))
        {
            button = UI.Button(ActionTitle, () => ActionInvoked?.Invoke(this, EventArgs.Empty));
            button.Padding = new Thickness(8, 3, 8, 3);
            button.MinHeight = 24;
        }
        if (Compact)
        {
            line.TextTrimming = TextTrimming.CharacterEllipsis;
            line.MaxLines = 1;
            var grid = new Grid { ColumnSpacing = 6, Padding = new Thickness(0, 4, 0, 4) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            if (icon is not null) grid.Children.Add(icon);
            Grid.SetColumn(line, 1);
            grid.Children.Add(line);
            if (button is not null)
            {
                Grid.SetColumn(button, 2);
                grid.Children.Add(button);
            }
            Content = grid;
        }
        else
        {
            line.TextWrapping = TextWrapping.Wrap;
            line.TextAlignment = TextAlignment.Center;
            line.HorizontalAlignment = HorizontalAlignment.Center;
            var column = new StackPanel { Spacing = 10, Padding = new Thickness(20), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            if (icon is not null)
            {
                icon.HorizontalAlignment = HorizontalAlignment.Center;
                column.Children.Add(icon);
            }
            column.Children.Add(line);
            if (button is not null)
            {
                button.HorizontalAlignment = HorizontalAlignment.Center;
                column.Children.Add(button);
            }
            Content = column;
            HorizontalContentAlignment = HorizontalAlignment.Stretch;
            VerticalContentAlignment = VerticalAlignment.Stretch;
        }
    }
}
