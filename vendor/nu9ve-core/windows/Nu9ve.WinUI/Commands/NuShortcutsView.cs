using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Nu9ve.Commands;
using Nu9ve.Shell;
using Nu9ve.WinUI.Controls;

namespace Nu9ve.WinUI.Commands;

// nu9ve-interaction-v1 §3 «Atajos» y nu9ve-commands-v1 · origen: la hoja de atajos y la búsqueda de la paleta de
// Nu9veCommands (CommandSearch). Divergencia Windows: las teclas se escriben como en Windows (Ctrl, Mayús, Alt) y cada
// fila es un botón que Narrador lee «Título, Ctrl+K».

/// <summary>
/// The catalog's keys, by group, with a search box on top: the shortcuts sheet, and the body of a command palette when
/// <see cref="Invokable"/> is on (a row then runs its command through <see cref="CommandInvoked"/>). The search is
/// <see cref="CommandSearch"/>: title, short text, id and the key as either system writes it («⇧⌘Z», «Ctrl+Mayús+Z»).
/// Up and Down move between rows.
/// </summary>
public sealed partial class NuShortcutsView : UserControl
{
    readonly TextBox search = new();
    readonly StackPanel list = new() { Spacing = 2, XYFocusKeyboardNavigation = XYFocusKeyboardNavigationMode.Enabled };
    readonly TextBlock empty;
    CommandKeyBinding[] bindings = Array.Empty<CommandKeyBinding>();
    bool invokable;
    bool showUnassigned;

    /// <summary>A row was chosen while <see cref="Invokable"/> is on; the argument is the command's id.</summary>
    public event EventHandler<string>? CommandInvoked;

    public NuShortcutsView()
    {
        IsTabStop = false;
        empty = UI.Text(NuText.NoShortcutMatches, TextRole.Muted);
        search.PlaceholderText = NuText.SearchShortcuts;
        AutomationProperties.SetName(search, NuText.SearchShortcuts);
        search.TextChanged += (_, _) => Refresh();
        search.KeyDown += OnSearchKey;
        var scroll = new ScrollViewer { Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var grid = new Grid { RowSpacing = 8 };
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(scroll, 1);
        grid.Children.Add(search);
        grid.Children.Add(scroll);
        Content = grid;
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
    }

    /// <summary>Rows run their command (a palette) instead of only showing the key (a sheet).</summary>
    public bool Invokable { get => invokable; set { invokable = value; Refresh(); } }

    /// <summary>Also lists the commands without a key, with «Sin tecla»; a palette turns it on.</summary>
    public bool ShowUnassigned { get => showUnassigned; set { showUnassigned = value; Refresh(); } }

    /// <summary>What the search box holds.</summary>
    public string Query { get => search.Text; set => search.Text = value; }

    /// <summary>Shows these bindings, the catalog's order kept inside each group.</summary>
    public void Show(IReadOnlyList<CommandKeyBinding> shown)
    {
        bindings = shown.ToArray();
        Refresh();
    }

    /// <summary>Puts the focus in the search box, as a palette does when it opens.</summary>
    public void FocusSearch() => search.Focus(FocusState.Programmatic);

    void OnTheme(bool _) => Refresh();

    void OnSearchKey(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Down && list.Children.OfType<Button>().FirstOrDefault() is { } first)
        {
            e.Handled = true;
            first.Focus(FocusState.Keyboard);
        }
        else if (e.Key == Windows.System.VirtualKey.Enter && invokable && list.Children.OfType<Button>().FirstOrDefault()?.Tag is string id)
        {
            e.Handled = true;
            CommandInvoked?.Invoke(this, id);
        }
    }

    void Refresh()
    {
        list.Children.Clear();
        var byId = new Dictionary<string, CommandKeyBinding>();
        foreach (var binding in bindings) byId[binding.Id] = binding;
        var commands = bindings.Where(b => showUnassigned || b.Chords.Length > 0).Select(b => b.Command).ToArray();
        var found = CommandSearch.Matching(commands, search.Text, command => Also(byId, command));
        if (found.Length == 0)
        {
            list.Children.Add(empty);
            return;
        }
        // A search ranks; without one the catalog's groups show.
        if (search.Text.Trim().Length > 0)
        {
            foreach (var command in found) list.Children.Add(Row(byId[command.Id]));
            return;
        }
        foreach (var group in CatalogCommands.Groups(found))
        {
            var header = UI.Text(group.Name, TextRole.Label);
            header.Margin = new Thickness(0, 10, 0, 2);
            AutomationProperties.SetHeadingLevel(header, AutomationHeadingLevel.Level2);
            list.Children.Add(header);
            foreach (var command in group.Commands) list.Children.Add(Row(byId[command.Id]));
        }
    }

    static IEnumerable<string> Also(Dictionary<string, CommandKeyBinding> byId, CatalogCommand command)
    {
        if (!byId.TryGetValue(command.Id, out var binding)) yield break;
        foreach (var chord in binding.Chords)
        {
            yield return WindowsKeys.Text(chord);
            yield return WindowsKeys.Text(chord, english: true);
        }
    }

    Button Row(CommandKeyBinding binding)
    {
        var english = NuText.English;
        var title = UI.Text(binding.Command.Title);
        var texts = UI.Column(0, title);
        if (binding.Command.Short is { Length: > 0 } shortText) texts.Children.Add(UI.Text(shortText, TextRole.Muted, 12));
        var keys = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        if (binding.Chord is { } chord)
            foreach (var part in Parts(chord, english)) keys.Children.Add(UI.Keycap(part));
        else
            keys.Children.Add(UI.Text(NuText.NoKey, TextRole.Muted, 12));
        var row = UI.Columns((texts, new GridLength(1, GridUnitType.Star)), (keys, GridLength.Auto));
        var button = new Button
        {
            Content = row,
            Tag = binding.Id,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            Padding = new Thickness(8, 6, 8, 6),
        };
        var spoken = binding.Text(english);
        AutomationProperties.SetName(button, spoken is null ? binding.Command.Title : $"{binding.Command.Title}, {spoken}");
        if (spoken is not null) AutomationProperties.SetAcceleratorKey(button, spoken);
        if (binding.Command.Short is { Length: > 0 } help) AutomationProperties.SetHelpText(button, help);
        button.Click += OnRowClick;
        return button;
    }

    void OnRowClick(object sender, RoutedEventArgs e)
    {
        if (invokable && sender is Button { Tag: string id }) CommandInvoked?.Invoke(this, id);
    }

    /// <summary>The keycaps of a chord: «Ctrl», «Mayús», «Alt» and the key, in the order <see cref="WindowsKeys.Text(KeyChord, bool)"/> writes.</summary>
    public static string[] Parts(KeyChord chord, bool english = false)
    {
        var parts = new List<string>();
        if (chord.Modifiers.HasFlag(Modifiers.Ctrl)) parts.Add("Ctrl");
        if (chord.Modifiers.HasFlag(Modifiers.Shift)) parts.Add(english ? "Shift" : "Mayús");
        if (chord.Modifiers.HasFlag(Modifiers.Alt)) parts.Add("Alt");
        parts.Add(WindowsKeys.KeyText(chord.Key, english));
        return parts.ToArray();
    }
}
