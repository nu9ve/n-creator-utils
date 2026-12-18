using System.Text.Json.Nodes;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// The Bandeja's state for one view (Biblioteca → Bandeja, or Inicio's Notas rápidas): what `items_inbox` answered
/// for its filter, the selected element and the actions. Every action is one engine write, then a fresh read
/// (TrayStore in TrayView.swift).
/// </summary>
public sealed class TrayStore
{
    public TrayPageData Page { get; private set; } = TrayPageData.Empty;
    public TrayFilter Filter { get; set; } = new();
    public string? SelectedId { get; set; }
    public bool Loading { get; private set; }
    public bool Busy { get; private set; }
    public string Status { get; set; } = "";
    /// <summary>Raised after a read or a write: the view draws again.</summary>
    public event Action? Changed;
    bool migrationTried;
    int reads;

    public TrayItem? Selected => Page.Items.FirstOrDefault(item => item.Id == SelectedId);

    /// <summary>A local change (selection, a status line): the view draws again without asking the engine.</summary>
    public void Notify() => Changed?.Invoke();

    /// <summary>Reads for the current filter. Only the newest read lands, so a slow one never covers a later one.</summary>
    public async Task LoadAsync(AppState state)
    {
        if (!state.Calls.IsLive) return;
        var ticket = ++reads;
        var filter = Filter;
        Loading = true;
        Changed?.Invoke();
        try
        {
            var page = TrayPageData.From(await state.Calls.ReadAsync("items_inbox", filter.Parameters()));
            // The old links are migrated once, the first time a Bandeja finds them pending (the engine records it).
            if (page.Migration == "pending" && !migrationTried)
            {
                migrationTried = true;
                await state.Calls.WriteAsync("items_migrate", new JsonObject());
                page = TrayPageData.From(await state.Calls.ReadAsync("items_inbox", filter.Parameters()));
            }
            if (ticket != reads) return;
            Page = page;
            if (SelectedId is not null && Page.Items.All(item => item.Id != SelectedId)) SelectedId = null;
        }
        catch (EngineFailure failure) { if (ticket == reads) Status = Tray.Explain(failure.Code, failure.Message); }
        finally { if (ticket == reads) Loading = false; }
        Changed?.Invoke();
    }

    /// <summary>One write, then the Bandeja again. The answer, or null after saying why it failed.</summary>
    public async Task<JsonNode?> PerformAsync(AppState state, string method, JsonObject parameters)
    {
        Busy = true;
        Changed?.Invoke();
        JsonNode? answer = null;
        try
        {
            answer = J.Copy(await state.Calls.WriteAsync(method, parameters));
            Status = "";
        }
        catch (EngineFailure failure) { Status = Tray.Explain(failure.Code, failure.Message); }
        finally { Busy = false; }
        await LoadAsync(state);
        return answer;
    }

    /// <summary>What nüün says of an element, its own or another app's: always an annotation of nüün's (items §5).</summary>
    public Task<JsonNode?> AnnotateAsync(AppState state, TrayItem item, JsonObject set) =>
        PerformAsync(state, "items_annotate", new JsonObject
        {
            ["target"] = new JsonObject { ["app"] = item.App, ["id"] = item.ItemId },
            ["set"] = set,
        });

    /// <summary>Only nüün's own elements; the engine refuses another app's.</summary>
    public async Task DeleteAsync(AppState state, TrayItem item)
    {
        if (!item.Own) return;
        if (await PerformAsync(state, "items_delete", new JsonObject { ["app"] = item.App, ["id"] = item.ItemId }) is not null && SelectedId == item.Id)
            SelectedId = null;
        Changed?.Invoke();
    }
}

/// <summary>Biblioteca → Bandeja: notes, links, ideas and sounds of every app, filtered by kind, profile and project.</summary>
public static class TrayPage
{
    static readonly TrayStore store = new();

    /// <summary>Opens Biblioteca → Bandeja with one element selected (Inicio's Notas rápidas), all filters cleared.</summary>
    public static void ShowItem(MainWindow shell, string id)
    {
        store.Filter = new TrayFilter();
        store.SelectedId = id;
        shell.ShowLibrary("tray");
    }

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var host = new Border();
        var header = new Border();
        var search = new TextBox { PlaceholderText = "Buscar en la Bandeja", Text = store.Filter.Query, MinWidth = 200 };
        AutomationProperties.SetName(search, "Buscar en la Bandeja");
        var filters = new Border();
        var notices = new Border();
        void Draw()
        {
            var refresh = UI.Button("Actualizar", () => _ = store.LoadAsync(state), glyph: "\uE72C");
            refresh.IsEnabled = !store.Loading;
            header.Child = store.Loading
                ? PageHeader.Build("Bandeja", "Notas, enlaces, ideas y sonidos de todas las apps", LibraryKit.Spinner(), refresh)
                : PageHeader.Build("Bandeja", "Notas, enlaces, ideas y sonidos de todas las apps", refresh);
            filters.Child = TrayViews.FilterBar(state, store);
            notices.Child = store.Status.Length > 0 ? Banner.Build(BannerTone.Warning, store.Status, () => { store.Status = ""; Draw(); }) : null;
            host.Child = state.Calls.IsLive ? Body(state, shell) : EmptyState.Build("\uE946", LibraryKit.NoEngine);
        }
        // The search reads again a moment after the last key (200 ms), as on Mac.
        var debounce = DispatcherQueue.GetForCurrentThread().CreateTimer();
        debounce.Interval = TimeSpan.FromMilliseconds(200);
        debounce.IsRepeating = false;
        debounce.Tick += (_, _) => _ = store.LoadAsync(state);
        search.TextChanged += (_, _) => { store.Filter = store.Filter with { Query = search.Text }; debounce.Stop(); debounce.Start(); };
        // No change signal on Windows yet (windows-parity §8.4): read when the window comes back to the front.
        void OnActivated(object sender, WindowActivatedEventArgs e)
        {
            if (e.WindowActivationState != WindowActivationState.Deactivated) _ = store.LoadAsync(state);
        }
        void OnChanged() => Draw();
        var root = UI.Column(Space.S12, header, UI.Row(Space.S12, filters, search), notices, host);
        root.Loaded += (_, _) => { store.Changed += OnChanged; shell.Activated += OnActivated; _ = store.LoadAsync(state); };
        root.Unloaded += (_, _) => { store.Changed -= OnChanged; shell.Activated -= OnActivated; debounce.Stop(); };
        Draw();
        return PageScaffold.Build(root, maxWidth: 1180);
    }

    static UIElement Body(AppState state, MainWindow shell)
    {
        var list = UI.Surface(SurfaceKind.Panel, TrayViews.List(store, "Nada en la Bandeja con estos filtros"), Space.S8);
        if (store.Selected is not { } item) return list;
        var detail = UI.Surface(SurfaceKind.Panel, TrayViews.Detail(state, shell, store, item), Space.S16);
        detail.Width = 340;
        var grid = UI.Columns((list, new GridLength(1, GridUnitType.Star)), (detail, GridLength.Auto));
        list.VerticalAlignment = VerticalAlignment.Top;
        detail.VerticalAlignment = VerticalAlignment.Top;
        return grid;
    }
}

/// <summary>The Bandeja's pieces, shared by Biblioteca → Bandeja and Inicio's Notas rápidas.</summary>
public static class TrayViews
{
    /// <summary>Kind, profile, project and whether done ones show.</summary>
    public static UIElement FilterBar(AppState state, TrayStore store)
    {
        void Set(TrayFilter filter) { store.Filter = filter; _ = store.LoadAsync(state); }
        var kinds = new List<(string Key, string Title)> { ("", "Todo") };
        foreach (var kind in Tray.Kinds)
        {
            var count = store.Page.Kinds.GetValueOrDefault(kind);
            kinds.Add((kind, count > 0 ? $"{Tray.KindsName(kind)} · {count}" : Tray.KindsName(kind)));
        }
        var picker = LibraryKit.Segmented("Tipo", kinds.ToArray(), store.Filter.Kind ?? "",
            key => Set(store.Filter with { Kind = key.Length == 0 ? null : key }));
        var profile = LibraryKit.MenuButton(store.Filter.ProfileLabel, "\uE77B", "Perfil", flyout =>
        {
            flyout.Items.Add(LibraryKit.Item("Todos los perfiles", () => Set(store.Filter with { Profile = null })));
            flyout.Items.Add(LibraryKit.Item("Sin perfil", () => Set(store.Filter with { Profile = "" })));
            if (store.Page.Profiles.Count > 0) flyout.Items.Add(new MenuFlyoutSeparator());
            foreach (var value in store.Page.Profiles) flyout.Items.Add(LibraryKit.Item(value, () => Set(store.Filter with { Profile = value })));
        });
        var project = LibraryKit.MenuButton(store.Filter.ProjectLabel, "\uE8B7", "Proyecto", flyout =>
        {
            flyout.Items.Add(LibraryKit.Item("Todos los proyectos", () => Set(store.Filter with { Project = null })));
            flyout.Items.Add(LibraryKit.Item("Sin proyecto", () => Set(store.Filter with { Project = "" })));
            if (store.Page.Projects.Count > 0) flyout.Items.Add(new MenuFlyoutSeparator());
            foreach (var value in store.Page.Projects) flyout.Items.Add(LibraryKit.Item(value, () => Set(store.Filter with { Project = value })));
        });
        var done = new CheckBox { Content = "Hechos", IsChecked = store.Filter.ShowDone };
        ToolTipService.SetToolTip(done, "Mostrar también lo marcado como hecho");
        done.Click += (_, _) => Set(store.Filter with { ShowDone = done.IsChecked == true });
        return UI.Row(Space.S8, picker, profile, project, done);
    }

    /// <summary>The rows; a click selects (or closes) an element.</summary>
    public static UIElement List(TrayStore store, string empty)
    {
        var column = UI.Column(Space.S2);
        if (store.Page.Items.Count == 0 && !store.Loading)
            column.Children.Add(EmptyState.Build("\uE7B8", empty));
        foreach (var item in store.Page.Items)
        {
            var row = Row(item);
            var toggle = new NuToggle { Content = row, IsChecked = store.SelectedId == item.Id, HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetName(toggle, $"{Tray.KindName(item.Kind)}: {Tray.Label(item)}");
            var id = item.Id;
            toggle.Click += (_, _) =>
            {
                store.SelectedId = store.SelectedId == id ? null : id;
                StoreChanged(store);
            };
            column.Children.Add(toggle);
        }
        return column;
    }

    /// <summary>A selection is local: the view draws again without asking the engine.</summary>
    static void StoreChanged(TrayStore store) => store.Notify();

    static UIElement Row(TrayItem item)
    {
        var label = UI.Text(Tray.Label(item));
        label.MaxLines = 2;
        label.TextTrimming = TextTrimming.CharacterEllipsis;
        if (item.Done)
        {
            label.TextDecorations = Windows.UI.Text.TextDecorations.Strikethrough;
            label.Foreground = ThemeService.Current.Brush("muted");
        }
        var origin = UI.Text(Tray.Origin(item), TextRole.Muted, 12);
        origin.TextWrapping = TextWrapping.NoWrap;
        origin.TextTrimming = TextTrimming.CharacterEllipsis;
        var text = UI.Column(Space.S2, label, origin);
        var tags = string.Join("  ", new[] { item.Project }.Concat(item.Tags.Select(t => $"#{t}")).Where(t => t.Length > 0));
        if (tags.Length > 0) text.Children.Add(UI.Text(tags, TextRole.Muted, 11));
        var marks = UI.Row(Space.S4);
        if (item.Pinned) marks.Children.Add(UI.Icon("\uE718", 12, "muted"));
        if (item.Done) marks.Children.Add(UI.Icon("\uE73E", 12, "success"));
        return UI.Columns(
            (UI.Icon(Tray.Glyph(item.Kind, item.Voice, item.Favorite), 14, item.Favorite ? "accentText" : "muted"), new GridLength(20)),
            (text, new GridLength(1, GridUnitType.Star)),
            (marks, GridLength.Auto));
    }

    static UIElement Field(string label, string value) =>
        UI.Columns((UI.Text(label, TextRole.Muted, 12), new GridLength(110)), (UI.Text(value, TextRole.Body, 12), new GridLength(1, GridUnitType.Star)));

    /// <summary>One element: where it came from, its text or transcript and audio, its URLs, and the actions.</summary>
    public static UIElement Detail(AppState state, MainWindow shell, TrayStore store, TrayItem item, UIElement? extra = null)
    {
        var column = UI.Column(Space.S12);
        column.Children.Add(UI.Columns(
            (UI.Row(Space.S8, UI.Icon(Tray.Glyph(item.Kind, item.Voice, item.Favorite), 14, "muted"), UI.Text(Tray.KindName(item.Kind), TextRole.Muted, 12)),
                new GridLength(1, GridUnitType.Star)),
            (LibraryKit.IconButton("\uE711", "Cerrar", () => { store.SelectedId = null; StoreChanged(store); }), GridLength.Auto)));
        var title = UI.Text(Tray.Label(item), TextRole.Heading, 15);
        title.IsTextSelectionEnabled = true;
        column.Children.Add(title);

        var origin = UI.Column(Space.S2, Field("App", Tray.Source(item)));
        if (item.Trigger.Length > 0)
            origin.Children.Add(Field("Disparador", item.Command.Length == 0 ? Tray.TriggerName(item.Trigger) : $"{Tray.TriggerName(item.Trigger)} · {item.Command}"));
        if (item.ShownAt.Length > 0) origin.Children.Add(Field(item.Mobile ? "Grabada" : "Hora", Timestamps.Label(item.ShownAt)));
        if (item.Mobile && item.CapturedAt.Length > 0 && item.CreatedAt.Length > 0)
            origin.Children.Add(Field("Llegó a este equipo", Timestamps.Label(item.CreatedAt)));
        if (item.Remote) origin.Children.Add(Field("Desde", item.RemoteName.Length == 0 ? "otro dispositivo" : item.RemoteName));
        if (item.ProfileId.Length > 0) origin.Children.Add(Field("Perfil", item.ProfileId));
        column.Children.Add(origin);

        if (item.Voice || item.AudioPath.Length > 0) column.Children.Add(Audio(item));

        if ((item.Text.Length > 0 && item.Text != item.Label) || (item.Voice && item.Text.Length > 0))
        {
            var text = UI.Text(item.Text, TextRole.Body, 13);
            text.IsTextSelectionEnabled = true;
            var section = UI.Column(Space.S4, SectionHeader.Build(item.Voice ? "Transcripción" : "Texto"), text);
            if (item.Voice && item.TranscriptModel.Length > 0)
                section.Children.Add(UI.Text(item.TranscriptModel + (item.TranscriptFinal == false ? " · provisional" : ""), TextRole.Muted, 11));
            column.Children.Add(section);
        }
        if (item.Urls.Count > 0)
        {
            var links = UI.Column(Space.S4, SectionHeader.Build("Enlaces", item.Urls.Count));
            foreach (var url in item.Urls)
            {
                var link = new HyperlinkButton { Content = url, Padding = new Thickness(0) };
                ToolTipService.SetToolTip(link, url);
                link.Click += (_, _) => { if (!LibraryKit.OpenUrl(url)) { store.Status = "No se pudo abrir ese enlace."; StoreChanged(store); } };
                links.Children.Add(link);
            }
            column.Children.Add(links);
        }
        column.Children.Add(Tags(state, store, item));
        column.Children.Add(ProjectField(state, store, item));
        if (extra is not null) column.Children.Add(extra);
        column.Children.Add(Actions(state, shell, store, item));
        if (!item.Own)
            column.Children.Add(UI.Text($"Es de {Tray.Source(item)}: nüün le agrega anotaciones y la app dueña lo edita o lo borra.", TextRole.Muted, 12));
        return column;
    }

    /// <summary>A voice note's audio: play and pause in place, or show it in the Explorer.</summary>
    static UIElement Audio(TrayItem item)
    {
        var exists = item.AudioPath.Length > 0 && File.Exists(item.AudioPath);
        var column = UI.Column(Space.S4);
        if (exists)
        {
            var player = new MediaPlayerElement
            {
                Source = Windows.Media.Core.MediaSource.CreateFromUri(new Uri(item.AudioPath)),
                AreTransportControlsEnabled = true, AutoPlay = false, Height = 64, HorizontalAlignment = HorizontalAlignment.Stretch,
            };
            player.TransportControls.IsCompact = true;
            AutomationProperties.SetName(player, "Escuchar la nota de voz");
            // Leaving the element stops it (the Mac's PlaybackRegistry).
            player.Unloaded += (_, _) => { player.MediaPlayer?.Pause(); player.Source = null; };
            column.Children.Add(player);
        }
        var line = UI.Row(Space.S8);
        if (item.Duration > 0) line.Children.Add(UI.Text(Timestamps.Duration(item.Duration), TextRole.Mono, 12));
        var reveal = LibraryKit.IconButton("\uE838", "Mostrar en el Explorador", () => LibraryKit.Reveal(item.AudioPath));
        reveal.IsEnabled = exists;
        line.Children.Add(reveal);
        if (!exists) line.Children.Add(UI.Text(item.AudioPath.Length == 0 ? "Esta nota no trae audio." : "El audio no está en este equipo.", TextRole.Muted, 12));
        column.Children.Add(line);
        return column;
    }

    static UIElement Tags(AppState state, TrayStore store, TrayItem item)
    {
        var column = UI.Column(Space.S4, SectionHeader.Build("Etiquetas", item.Tags.Count == 0 ? null : item.Tags.Count));
        if (item.Tags.Count > 0)
        {
            // Three chips per line: VariableSizedWrapGrid would give every chip the first one's width.
            var chips = UI.Column(0);
            StackPanel? line = null;
            foreach (var tag in item.Tags)
            {
                var remove = new Button { Content = UI.Icon("\uE711", 8), Padding = new Thickness(2), Background = null, BorderThickness = new Thickness(0) };
                AutomationProperties.SetName(remove, $"Quitar {tag}");
                remove.Click += (_, _) => _ = store.AnnotateAsync(state, item, new JsonObject { ["tags_remove"] = J.Array([tag]) });
                var chip = UI.Surface(SurfaceKind.Well, UI.Row(Space.S4, UI.Text(tag, TextRole.Body, 12), remove), Space.S4);
                chip.Margin = new Thickness(0, 0, Space.S4, Space.S4);
                if (line is null || line.Children.Count == 3) { line = UI.Row(0); chips.Children.Add(line); }
                line.Children.Add(chip);
            }
            column.Children.Add(chips);
        }
        var draft = new TextBox { PlaceholderText = "Agregar etiquetas", MinWidth = 160 };
        AutomationProperties.SetName(draft, "Agregar etiquetas");
        var add = UI.Button("Etiquetar");
        add.IsEnabled = false;
        void Commit()
        {
            if (Tray.TagsToAdd(draft.Text, item.Tags) is not { } tags || store.Busy) return;
            draft.Text = "";
            _ = store.AnnotateAsync(state, item, new JsonObject { ["tags_add"] = J.Array(tags) });
        }
        add.Click += (_, _) => Commit();
        draft.TextChanged += (_, _) => add.IsEnabled = !store.Busy && Tray.TagsToAdd(draft.Text, item.Tags) is not null;
        draft.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) { e.Handled = true; Commit(); } };
        column.Children.Add(UI.Columns((draft, new GridLength(1, GridUnitType.Star)), (add, GridLength.Auto)));
        return column;
    }

    static UIElement ProjectField(AppState state, TrayStore store, TrayItem item)
    {
        var draft = new TextBox { Text = item.Project, PlaceholderText = "Proyecto" };
        AutomationProperties.SetName(draft, "Proyecto");
        bool CanMove() => !store.Busy && draft.Text.Trim() is { Length: > 0 } name && name != item.Project;
        void Move()
        {
            if (!CanMove()) return;
            var name = draft.Text.Trim();
            _ = store.AnnotateAsync(state, item, new JsonObject { ["project"] = name.Length > 128 ? name[..128] : name });
        }
        var move = UI.Button("Mover a este proyecto", Move);
        move.IsEnabled = CanMove();
        draft.TextChanged += (_, _) => move.IsEnabled = CanMove();
        draft.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) { e.Handled = true; Move(); } };
        var buttons = UI.Row(Space.S8, move);
        if (item.Project.Length > 0)
        {
            var remove = UI.Button("Quitar del proyecto", () => _ = store.AnnotateAsync(state, item, new JsonObject { ["project"] = null }));
            remove.IsEnabled = !store.Busy;
            buttons.Children.Add(remove);
        }
        return UI.Column(Space.S4, SectionHeader.Build("Proyecto"), draft, buttons);
    }

    static UIElement Actions(AppState state, MainWindow shell, TrayStore store, TrayItem item)
    {
        var done = UI.Button(item.Done ? "Marcar pendiente" : "Marcar hecho",
            () => _ = store.AnnotateAsync(state, item, new JsonObject { ["done"] = !item.Done }),
            prominent: !item.Done, glyph: item.Done ? "\uE7A7" : "\uE73E");
        done.IsEnabled = !store.Busy;
        var pin = UI.Button(item.Pinned ? "Soltar" : "Fijar",
            () => _ = store.AnnotateAsync(state, item, new JsonObject { ["pinned"] = !item.Pinned }),
            glyph: item.Pinned ? "\uE77A" : "\uE718");
        pin.IsEnabled = !store.Busy;
        var left = UI.Row(Space.S8, done, pin);
        if (item.OpenTarget is { } target)
            left.Children.Add(UI.Button("Abrir", () => { if (!LibraryKit.OpenUrl(target)) { store.Status = "No se pudo abrir ese enlace."; StoreChanged(store); } }, glyph: "\uE8A7"));
        var right = UI.Row(Space.S8);
        if (item.Own)
        {
            var delete = UI.Button("Borrar", () => _ = ConfirmDeleteAsync(state, shell, store, item), glyph: "\uE74D", destructive: true);
            delete.IsEnabled = !store.Busy;
            right.Children.Add(delete);
        }
        return UI.Columns((left, new GridLength(1, GridUnitType.Star)), (right, GridLength.Auto));
    }

    static async Task ConfirmDeleteAsync(AppState state, MainWindow shell, TrayStore store, TrayItem item)
    {
        var sure = await LibraryKit.AskAsync(shell, $"¿Borrar «{item.Label}»?",
            UI.Text("Se borra de nüün y de su registro. No se puede deshacer.", TextRole.Body, 13), "Borrar", destructive: true);
        if (sure) await store.DeleteAsync(state, item);
    }
}
