using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Ingest;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Ingest;

/// <summary>
/// The project field of every ingest step (the Mac's `ProjectPickerField`): it suggests while typing with the engine's
/// own ranking (`project_picks`), keeps pinned projects first (`pin_project`), says when a name is new («Nuevo
/// proyecto: «X» · Enter para usarlo así») and, empty, offers chips (or a menu, compact) with the pinned and recent ones.
/// </summary>
public sealed class ProjectPicker
{
    const int ShelfLimit = 30;
    const int MatchLimit = 8;

    readonly AppState state;
    readonly IReadOnlyList<string> prefer;
    readonly int chips;
    readonly Action<string> changed;
    readonly Action<string>? picked;
    readonly Action? submitted;
    readonly StackPanel root;
    readonly StackPanel matchList = UI.Column(0);
    readonly StackPanel chipRow = UI.Row(Space.S4);
    readonly DropDownButton? shelfMenu;
    readonly ProjectNamePreview? preview;
    readonly Border matchBox;
    ProjectPicks shelf = ProjectPicks.Empty;
    ProjectPicks matches = ProjectPicks.Empty;
    string matchedFor = "";
    string settled = "";
    int? highlighted;
    bool listOpen;
    CancellationTokenSource? asking;

    public TextBox Field { get; }
    public UIElement Root => root;
    public string Text => Field.Text;
    string Typed => Field.Text.Trim();
    bool ShowsMatches => listOpen && Typed.Length > 0 && Typed != settled && matchedFor == Typed && matches.Projects.Count > 0;

    /// <param name="chips">Chips under the empty field; 0 puts a menu next to the field instead.</param>
    /// <param name="onChange">Every edit, typed or picked: the caller keeps the value (the batch, a unit, the selection).</param>
    public ProjectPicker(AppState state, string text, string placeholder, IReadOnlyList<string> prefer, int chips = 6, bool large = false,
        bool showPreview = true, Action<string>? onChange = null, Action<string>? onPick = null, Action? onSubmit = null)
    {
        this.state = state;
        this.prefer = prefer;
        this.chips = chips;
        changed = onChange ?? (_ => { });
        picked = onPick;
        submitted = onSubmit;
        Field = new TextBox { Text = text, PlaceholderText = placeholder, HorizontalAlignment = HorizontalAlignment.Stretch, MinWidth = 200 };
        if (large) Field.FontSize = 18;
        AutomationProperties.SetName(Field, placeholder);
        AutomationProperties.SetHelpText(Field, Loc.T("Escribe para buscar proyectos; flechas para elegir"));
        Field.TextChanged += (_, _) => { changed(Field.Text); Ask(); preview?.Update(Field.Text); };
        Field.PreviewKeyDown += OnKey;
        Field.GotFocus += (_, _) => { listOpen = true; ShowList(); };
        // A click on a match takes the focus from the field before the button sees it: close a moment late.
        Field.LostFocus += async (_, _) =>
        {
            await Task.Delay(250);
            if (Field.FocusState == FocusState.Unfocused) { listOpen = false; ShowList(); }
        };

        var top = new Grid { ColumnSpacing = Space.S8 };
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.Children.Add(Field);
        if (chips == 0)
        {
            shelfMenu = new DropDownButton { Content = UI.Icon("\uE823", 14), VerticalAlignment = VerticalAlignment.Stretch };
            AutomationProperties.SetName(shelfMenu, Loc.T("Proyectos fijados y recientes"));
            ToolTipService.SetToolTip(shelfMenu, Loc.T("Proyectos fijados y recientes"));
            top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(shelfMenu, 1);
            top.Children.Add(shelfMenu);
        }

        chipRow.Visibility = Visibility.Collapsed;
        matchBox = new Border
        {
            Child = matchList, Padding = Space.All(Space.S4), CornerRadius = Space.Control, BorderThickness = new Thickness(1),
            BorderBrush = ThemeService.Current.Brush("line"), Background = ThemeService.Current.Brush("surface"),
        };
        matchBox.Visibility = Visibility.Collapsed;
        root = UI.Column(Space.S4, top, matchBox, chipRow);
        if (showPreview)
        {
            preview = new ProjectNamePreview(state);
            root.Children.Add(preview.Root);
            preview.Update(text);
        }
        _ = ReadShelfAsync();
    }

    /// <summary>Sets the text without asking again (a chip of the caller, a suggestion).</summary>
    public void SetText(string value)
    {
        settled = value.Trim();
        Field.Text = value;
        Field.SelectionStart = value.Length;
    }

    public void Focus() => Field.Focus(FocusState.Programmatic);

    async Task ReadShelfAsync()
    {
        shelf = await state.ProjectPicksAsync("", prefer, ShelfLimit);
        ShowShelf();
    }

    void Ask()
    {
        asking?.Cancel();
        var query = Typed;
        if (query.Length == 0) { matches = ProjectPicks.Empty; matchedFor = ""; ShowList(); return; }
        var cancellation = new CancellationTokenSource();
        asking = cancellation;
        _ = Later();

        async Task Later()
        {
            // Typing fast asks once, for what is in the field when the keys stop.
            try { await Task.Delay(90, cancellation.Token); }
            catch (OperationCanceledException) { return; }
            var found = await state.ProjectPicksAsync(query, prefer, MatchLimit, cancellation.Token);
            if (cancellation.IsCancellationRequested || query != Typed) return;
            matches = found;
            matchedFor = query;
            highlighted = null;
            ShowList();
        }
    }

    void OnKey(object sender, KeyRoutedEventArgs e)
    {
        switch (e.Key)
        {
            case Windows.System.VirtualKey.Down when ShowsMatches: Move(1); e.Handled = true; break;
            case Windows.System.VirtualKey.Up when ShowsMatches: Move(-1); e.Handled = true; break;
            case Windows.System.VirtualKey.Escape when ShowsMatches:
                settled = Typed; highlighted = null; ShowList(); e.Handled = true; break;
            case Windows.System.VirtualKey.Enter:
                e.Handled = true;
                if (ShowsMatches && highlighted is { } index && index < matches.Projects.Count) Take(matches.Projects[index].Project);
                else
                {
                    settled = Typed;
                    ShowList();
                    submitted?.Invoke();
                }
                break;
        }
    }

    void Move(int step)
    {
        var count = matches.Projects.Count;
        highlighted = highlighted is { } at ? (at + step + count) % count : step > 0 ? 0 : count - 1;
        ShowList();
    }

    void Take(string title)
    {
        if (title.Length == 0) return;
        settled = title;
        highlighted = null;
        Field.Text = title;
        Field.SelectionStart = title.Length;
        ShowList();
        picked?.Invoke(title);
    }

    void ShowList()
    {
        matchList.Children.Clear();
        if (ShowsMatches)
        {
            for (var i = 0; i < matches.Projects.Count; i++) matchList.Children.Add(Row(matches.Projects[i], i == highlighted));
            if (!matches.Exact)
            {
                var note = UI.Text(Loc.F("Nuevo proyecto: «{0}» · Enter para usarlo así", Typed), TextRole.Muted, 12);
                note.Margin = Space.Pad(Space.S8, Space.S4);
                matchList.Children.Add(note);
            }
        }
        matchBox.Visibility = ShowsMatches ? Visibility.Visible : Visibility.Collapsed;
        ShowShelf();
    }

    /// <summary>One match while typing: the name, why it is there, and its pin.</summary>
    UIElement Row(ProjectPick item, bool lit)
    {
        var name = UI.Text(item.Project, item.Finished ? TextRole.Muted : TextRole.Body);
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        var line = UI.Row(Space.S8, UI.Icon(item.Pinned ? "\uE718" : Glyphs.Folder, 12, item.Pinned ? "accentText" : "muted"), name,
            item.Alias(Typed) is { } alias ? UI.Text(Loc.F("antes «{0}»", alias), TextRole.Muted, 12) : null,
            item.Note is { } note ? UI.Text(note, TextRole.Muted, 12) : null);
        var take = new Button
        {
            Content = line, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Background = lit ? ThemeService.Current.Brush("accentSoft") : null, BorderThickness = new Thickness(0),
            Padding = Space.Pad(Space.S8, Space.S4), CornerRadius = Space.Control,
        };
        AutomationProperties.SetName(take, item.Project + (item.Note is { } n ? ", " + n : ""));
        take.Click += (_, _) => Take(item.Project);
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.Children.Add(take);
        if (!item.Finished)
        {
            var label = item.Pinned ? Loc.T("Quitar de fijados")
                : item.SuggestPin ? Loc.T("Lo usas desde hace semanas: fíjalo para tenerlo siempre arriba") : Loc.T("Fijar arriba");
            var pin = new Button
            {
                Content = UI.Icon(item.Pinned ? "\uE77A" : "\uE718", 12, item.SuggestPin ? "accentText" : "muted"),
                Background = null, BorderThickness = new Thickness(0), Padding = Space.All(Space.S4),
            };
            AutomationProperties.SetName(pin, item.Pinned ? Loc.T("Quitar de fijados") : Loc.T("Fijar arriba"));
            ToolTipService.SetToolTip(pin, label);
            pin.Click += async (_, _) => { if (await state.PinProjectAsync(item.Key, !item.Pinned)) { Ask(); await ReadShelfAsync(); } };
            Grid.SetColumn(pin, 1);
            grid.Children.Add(pin);
        }
        return grid;
    }

    void ShowShelf()
    {
        if (shelfMenu is not null)
        {
            shelfMenu.IsEnabled = shelf.Projects.Count > 0;
            shelfMenu.Flyout = Menu(shelf.Projects);
        }
        chipRow.Children.Clear();
        var shows = chips > 0 && shelf.Projects.Count > 0 && !ShowsMatches;
        chipRow.Visibility = shows ? Visibility.Visible : Visibility.Collapsed;
        if (!shows) return;
        foreach (var item in shelf.Projects.Take(chips))
        {
            var chip = UI.Button(item.Project, () => Take(item.Project), prominent: Field.Text == item.Project, glyph: item.Pinned ? "\uE718" : null);
            ToolTipService.SetToolTip(chip, item.Project);
            if (PinItem(item) is { } pin) chip.ContextFlyout = new MenuFlyout { Items = { pin } };
            chipRow.Children.Add(chip);
        }
        if (shelf.Projects.Count > chips)
        {
            var more = new DropDownButton { Content = Loc.T("Más"), Flyout = Menu(shelf.Projects.Skip(chips).ToList()) };
            chipRow.Children.Add(more);
        }
    }

    MenuFlyout Menu(IReadOnlyList<ProjectPick> items)
    {
        var menu = new MenuFlyout();
        var pinned = items.Where(p => p.Pinned).ToList();
        if (pinned.Count > 0)
        {
            menu.Items.Add(new MenuFlyoutItem { Text = Loc.T("Fijados"), IsEnabled = false });
            foreach (var item in pinned) menu.Items.Add(MenuItem(item));
            menu.Items.Add(new MenuFlyoutSeparator());
        }
        menu.Items.Add(new MenuFlyoutItem { Text = pinned.Count == 0 ? Loc.T("Recientes") : Loc.T("Recientes y de esta ventana"), IsEnabled = false });
        foreach (var item in items.Where(p => !p.Pinned)) menu.Items.Add(MenuItem(item));
        return menu;
    }

    MenuFlyoutItem MenuItem(ProjectPick item)
    {
        var entry = new MenuFlyoutItem { Text = item.Project };
        if (item.Pinned) entry.Icon = new FontIcon { Glyph = "\uE718" };
        entry.Click += (_, _) => Take(item.Project);
        return entry;
    }

    MenuFlyoutItem? PinItem(ProjectPick item)
    {
        if (!item.Pinned && item.Finished) return null;
        var entry = new MenuFlyoutItem
        {
            Text = item.Pinned ? Loc.T("Quitar de fijados") : Loc.T("Fijar arriba"),
            Icon = new FontIcon { Glyph = item.Pinned ? "\uE77A" : "\uE718" },
        };
        entry.Click += async (_, _) => { if (await state.PinProjectAsync(item.Key, !item.Pinned)) await ReadShelfAsync(); };
        return entry;
    }
}

/// <summary>«Se guardará como: …»: asks the same engine that names projects; no second slug implementation here.</summary>
public sealed class ProjectNamePreview
{
    readonly AppState state;
    readonly TextBlock text = UI.Text("", TextRole.Muted, 12);
    CancellationTokenSource? asking;

    public ProjectNamePreview(AppState state)
    {
        this.state = state;
        text.IsTextSelectionEnabled = true;
        text.TextWrapping = TextWrapping.Wrap;
        text.Visibility = Visibility.Collapsed;
    }

    public UIElement Root => text;

    public void Update(string name)
    {
        asking?.Cancel();
        text.Visibility = Visibility.Collapsed;
        if (name.Trim().Length == 0) return;
        var cancellation = new CancellationTokenSource();
        asking = cancellation;
        _ = Later();

        async Task Later()
        {
            try { await Task.Delay(200, cancellation.Token); }
            catch (OperationCanceledException) { return; }
            var saved = await state.ProjectPreviewAsync(name, cancellation.Token);
            if (cancellation.IsCancellationRequested || saved is null) return;
            text.Text = Loc.F("Se guardará como: {0}", saved);
            text.Visibility = Visibility.Visible;
        }
    }
}
