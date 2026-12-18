using System.ComponentModel;
using System.Diagnostics;
using System.Text.Json.Nodes;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Disks;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Pages.Disks;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// Biblioteca → Proyectos → Código (C1–C4, CodeProjectsView.swift). The state is what git knew at the last fetch;
/// while the list is open, what is older than 15 minutes is fetched. Pull is fast-forward only and push never forces,
/// each from a click. What nüün cannot settle (diverged, a conflict, a password) opens Windows Terminal or the editor.
/// </summary>
public static class CodeProjectsList
{
    static JsonNode? inventory;
    static bool loading;
    static string? loadError;
    static (int Done, int Total)? fetchProgress;
    /// <summary>Repos with an action running.</summary>
    internal static readonly HashSet<string> Busy = [];
    /// <summary>What git said the last time an action on a repo did not go through, by path.</summary>
    static readonly Dictionary<string, JsonNode?> notes = [];

    /// <summary>Raised when the inventory or a repo changes: the list and Inicio's panel draw again.</summary>
    public static event Action? Changed;

    sealed record View(AppState State, MainWindow Shell, string Layout, string Query, Border Host);
    static View? current;

    public static bool Loaded => inventory is not null;
    public static bool HasRepos => Repos.Count > 0;
    public static IReadOnlyList<JsonNode?> Repos => J.Arr(inventory, "repos");
    static IReadOnlyList<JsonNode?> Groups => J.Arr(inventory, "groups");
    internal static IReadOnlyList<JsonNode?> GroupList => Groups;
    static LibraryPreferences Prefs => LibraryKit.Preferences;

    public static UIElement Build(AppState state, MainWindow shell, string layout, string query, Action inventoryChanged)
    {
        var host = new Border();
        var view = new View(state, shell, layout, query, host);
        current = view;
        void OnChanged() { if (current == view) { Render(); inventoryChanged(); } }
        // While the list is open: what was not fetched in 15 minutes, now and every 15 minutes (decided 17 dic).
        DispatcherQueueTimer? timer = null;
        host.Loaded += (_, _) =>
        {
            Changed += OnChanged;
            timer = host.DispatcherQueue.CreateTimer();
            timer.Interval = TimeSpan.FromMinutes(15);
            timer.Tick += (_, _) => _ = FetchAsync(state, staleOnly: true);
            timer.Start();
            _ = OpenAsync(state);
        };
        host.Unloaded += (_, _) =>
        {
            Changed -= OnChanged;
            timer?.Stop();
            if (current == view) current = null;
        };
        Render();
        return host;
    }

    static async Task OpenAsync(AppState state)
    {
        await EnsureLoadedAsync(state);
        await FetchAsync(state, staleOnly: true);
    }

    /// <summary>`code_projects`: local only (no network). Once, unless <paramref name="force"/>.</summary>
    public static async Task EnsureLoadedAsync(AppState state, bool force = false)
    {
        if (!state.Calls.IsLive || loading || (inventory is not null && !force)) return;
        loading = true;
        Notify();
        try
        {
            inventory = J.Copy(await state.Calls.ReadAsync("code_projects"));
            loadError = null;
        }
        catch (EngineFailure failure) { loadError = LibraryKit.Explain(failure); }
        finally { loading = false; }
        Notify();
        if (accumulations is null) await LoadAccumulationsAsync(state);
    }

    /// <summary>
    /// What piles up per repo, from the last Acumulados scan (`code_projects_accumulations`, Mac 46ccdfa). Read-only;
    /// without a scan, or with an engine that does not have it, the cards simply show no piles.
    /// </summary>
    static JsonNode? accumulations;

    public static JsonNode? CodeAccumulations => accumulations;

    /// <summary>Reads the piles again: on opening Código and after every Acumulados scan or release.</summary>
    public static async Task LoadAccumulationsAsync(AppState state)
    {
        if (!state.Calls.IsLive) return;
        try { accumulations = J.Copy(await state.Calls.ReadAsync("code_projects_accumulations")); }
        catch (EngineFailure) { return; }
        Notify();
    }

    static void Notify() => Changed?.Invoke();

    /// <summary>The scan the piles come from, and the way to Acumulados to scan again.</summary>
    static UIElement PilesCaption(View view)
    {
        var at = Timestamps.Parse(J.S(accumulations, "scanned_at"));
        var text = at is { } scanned
            ? Loc.F("Builds y acumulados del escaneo {0}", Timestamps.Ago(scanned.ToUnixTimeSeconds()))
            : Loc.T("Para ver builds viejas y acumulados por repo, escanea en Acumulados.");
        var link = new HyperlinkButton { Content = Loc.T("Acumulados…"), Padding = new Thickness(0), FontSize = 12 };
        link.Click += (_, _) => DisksPage.Show(view.Shell, DisksScreen.Accumulations);
        var caption = UI.Text(text, TextRole.Muted, 12);
        caption.VerticalAlignment = VerticalAlignment.Center;
        return UI.Row(Space.S8, UI.Icon("\uE7B8", 12, "muted"), caption, link);
    }

    /// <summary>
    /// What piles up in a repo, apart from its git state (CodeRepoPilesView): the old builds with their one action
    /// («Limpiar builds viejas…»: every build of a folder but the newest, reviewed in Acumulados before anything moves),
    /// then the rest only named. Null when nothing piles up.
    /// </summary>
    static UIElement? Piles(View view, JsonNode? repo)
    {
        var piles = CodeRepoPiles.Of(repo, accumulations);
        if (piles.IsEmpty) return null;
        var row = UI.Row(Space.S12);
        if (piles.OldBuildIds.Count > 0)
        {
            var ids = piles.OldBuildIds;
            var clean = new HyperlinkButton
            {
                Content = UI.Row(Space.S4, UI.Icon("\uE7B8", 12, "warning"),
                    UI.Colored(Loc.F("{0} builds viejas · {1}", ids.Count, DiskTargets.Bytes(piles.OldBuildBytes)), "warning", 12)),
                Padding = new Thickness(0),
                IsEnabled = view.State.Operation is null,
            };
            clean.Click += (_, _) => DisksPage.ReviewOldBuilds(view.State, view.Shell, ids);
            var help = Loc.T("Limpiar builds viejas…: revisa las builds de este repo menos la más reciente de cada carpeta y las manda a la Papelera de reciclaje");
            AutomationProperties.SetName(clean, Loc.F("Limpiar {0} builds viejas", ids.Count));
            ToolTipService.SetToolTip(clean, help);
            row.Children.Add(clean);
        }
        if (piles.Others.Count > 0)
        {
            var other = UI.Row(Space.S4, UI.Icon("\uE7B8", 11, "muted"), UI.Text(DiskTargets.Bytes(piles.OtherBytes), TextRole.Muted, 12));
            ToolTipService.SetToolTip(other, string.Join("\n", piles.Others.Select(o =>
                o.InUse ? Loc.F("{0} · {1} · en uso", o.Label, DiskTargets.Bytes(o.Bytes)) : $"{o.Label} · {DiskTargets.Bytes(o.Bytes)}")));
            row.Children.Add(other);
        }
        if (piles.LocalBranches.Count > 0)
        {
            var branches = UI.Row(Space.S4, UI.Icon("\uE8AD", 11, "muted"), UI.Text(piles.LocalBranches.Count.ToString(), TextRole.Muted, 12));
            ToolTipService.SetToolTip(branches, Loc.F("Ramas sólo en este PC: {0}", string.Join(", ", piles.LocalBranches)));
            row.Children.Add(branches);
        }
        if (piles.ExtraWorktrees > 0)
        {
            var worktrees = UI.Row(Space.S4, UI.Icon("\uF156", 11, "muted"), UI.Text(piles.ExtraWorktrees.ToString(), TextRole.Muted, 12));
            ToolTipService.SetToolTip(worktrees, piles.PrunableWorktrees > 0
                ? Loc.F("{0} worktrees aparte; {1} ya sin carpeta (git worktree prune)", piles.ExtraWorktrees, piles.PrunableWorktrees)
                : Loc.F("{0} worktrees aparte", piles.ExtraWorktrees));
            row.Children.Add(worktrees);
        }
        return row;
    }

    static void Render()
    {
        if (current is not { } view) return;
        view.Host.Child = Compose(view);
    }

    static UIElement Compose(View view)
    {
        var column = UI.Column(Space.S12);
        var repos = Repos;
        var filter = Prefs.CodeFilter;
        var rows = CodeProjects.Sorted(repos.Where(r => CodeProjects.Matches(r, filter) && CodeProjects.MatchesQuery(r, view.Query)), Prefs.CodeOrder);

        // Toolbar: state filters with counts, the order, progress and the list's own actions.
        var filters = LibraryKit.Segmented(Loc.T("Estado"),
            CodeProjects.Offered(repos, filter).Select(f => (f.Filter, $"{CodeProjects.FilterTitle(f.Filter)} {f.Count}")).ToArray(),
            filter, key => { Prefs.CodeFilter = key; LibraryKit.SavePreferences(); Render(); });
        var order = new ComboBox { MinWidth = 170 };
        foreach (var (_, title) in CodeProjects.Orders) order.Items.Add(title);
        order.SelectedIndex = Math.Max(0, Array.FindIndex(CodeProjects.Orders, o => o.Key == Prefs.CodeOrder));
        AutomationProperties.SetName(order, Loc.T("Orden"));
        ToolTipService.SetToolTip(order, Loc.T("Ordenar los repos"));
        order.SelectionChanged += (_, _) =>
        {
            if (order.SelectedIndex < 0) return;
            Prefs.CodeOrder = CodeProjects.Orders[order.SelectedIndex].Key;
            LibraryKit.SavePreferences();
            Render();
        };
        var status = UI.Row(Space.S8);
        if (fetchProgress is { } progress)
        {
            status.Children.Add(LibraryKit.Spinner());
            status.Children.Add(UI.Text(Loc.F("Trayendo {0} de {1}", progress.Done, progress.Total), TextRole.Muted, 12));
        }
        else if (loading) status.Children.Add(LibraryKit.Spinner());
        var newGroup = UI.Button(Loc.T("Nuevo grupo…"), () => _ = CodeProjectsDialogs.NewGroupAsync(view.State, view.Shell, []), glyph: "\uE8F4");
        newGroup.IsEnabled = repos.Count > 0;
        var fetchAll = UI.Button(Loc.T("Actualizar todo"), () => _ = FetchAsync(view.State, staleOnly: false), glyph: "\uE895");
        fetchAll.IsEnabled = !loading && fetchProgress is null;
        ToolTipService.SetToolTip(fetchAll, Loc.T("Pregunta a cada remoto qué hay de nuevo (fetch). No baja ni sube nada."));
        column.Children.Add(UI.Columns(
            (UI.Row(Space.S8, filters, order), new GridLength(1, GridUnitType.Star)),
            (UI.Row(Space.S8, status, newGroup, fetchAll, FoldersMenu(view)), GridLength.Auto)));
        column.Children.Add(UI.Text(Loc.T("Con la vista abierta, cada 15 minutos se pregunta a los remotos. Bajar es sólo fast-forward y subir nunca fuerza; lo que no se resuelve aquí se abre en Windows Terminal o el editor."), TextRole.Muted, 12));
        column.Children.Add(PilesCaption(view));

        if (loadError is { } error) column.Children.Add(Banner.Build(BannerTone.Danger, error, () => { loadError = null; Render(); }));
        if (inventory is null)
        {
            if (loading) column.Children.Add(UI.Row(Space.S8, LibraryKit.Spinner(), UI.Text(Loc.T("Leyendo repos…"), TextRole.Muted, 12)));
            return column;
        }
        if (repos.Count == 0)
        {
            column.Children.Add(EmptyState.Build("\uE943", Loc.T("No hay repos de git en estas carpetas. Elige dónde tienes tu código.")));
            column.Children.Add(UI.Button(Loc.T("Elegir carpetas…"), () => _ = ChooseRootsAsync(view, replace: true)));
            return column;
        }
        if (rows.Count == 0)
        {
            column.Children.Add(EmptyState.Build("\uE721", Loc.T("Ningún repo coincide con la búsqueda.")));
            return column;
        }
        // C3: the person's groups in their order, then what is in none. An empty group shows only with no filter or
        // search, so a filter never leads to empty headers.
        foreach (var group in Groups)
        {
            var id = J.S(group, "id");
            var inGroup = rows.Where(r => J.S(r, "group") == id).ToList();
            if (inGroup.Count > 0 || (filter == "all" && string.IsNullOrWhiteSpace(view.Query)))
                column.Children.Add(Section(view, inGroup, group));
        }
        var loose = rows.Where(r => J.IsNull(r, "group")).ToList();
        if (loose.Count > 0) column.Children.Add(Section(view, loose, null));
        return column;
    }

    static UIElement Section(View view, List<JsonNode?> repos, JsonNode? group)
    {
        var header = UI.Row(Space.S8,
            SectionHeader.Build(group is null ? Loc.T("Sin grupo") : J.S(group, "name")),
            UI.Text(CodeProjects.SummaryText(repos), TextRole.Muted, 12));
        UIElement head = header;
        if (group is not null)
        {
            var id = J.S(group, "id");
            var menu = LibraryKit.MenuButton(null, "\uE712", Loc.T("Acciones del grupo"), flyout =>
            {
                flyout.Items.Add(LibraryKit.Item(Loc.T("Renombrar…"), () => _ = CodeProjectsDialogs.RenameGroupAsync(view.State, view.Shell, group)));
                flyout.Items.Add(LibraryKit.Item(Loc.T("Borrar el grupo"), () => _ = GroupsAsync(view.State, "delete", new JsonObject { ["id"] = id }), "\uE74D"));
            });
            head = UI.Columns((header, new GridLength(1, GridUnitType.Star)), (menu, GridLength.Auto));
        }
        var column = UI.Column(Space.S8, head);
        if (repos.Count == 0)
            column.Children.Add(UI.Text(Loc.T("Vacío: mueve repos aquí desde su menú."), TextRole.Muted, 12));
        else if (view.Layout == "grid")
        {
            var grid = PageScaffold.Cards(260);
            foreach (var repo in repos) grid.Children.Add(WithMenu(view, Card(view, repo), repo));
            column.Children.Add(grid);
        }
        else
        {
            var list = UI.Column(0);
            foreach (var repo in repos)
            {
                list.Children.Add(WithMenu(view, Row(view, repo), repo));
                list.Children.Add(UI.Rule());
            }
            column.Children.Add(list);
        }
        return column;
    }

    static UIElement Badges(JsonNode? repo)
    {
        var row = UI.Row(Space.S8);
        if (CodeProjects.StateBadge(repo) is { } state)
        {
            var badge = UI.Colored(state.Text, state.Role, 12);
            if (CodeProjects.State(repo) == "error") ToolTipService.SetToolTip(badge, J.S(repo, "error"));
            row.Children.Add(badge);
        }
        if (CodeProjects.ToPull(repo) is > 0 and var pull)
        {
            var text = UI.Colored($"↓{pull}", "warning", 12);
            ToolTipService.SetToolTip(text, Loc.T("Commits por bajar"));
            row.Children.Add(text);
        }
        if (CodeProjects.ToPush(repo) is > 0 and var push)
        {
            var text = UI.Colored($"↑{push}", "accentText", 12);
            ToolTipService.SetToolTip(text, Loc.T("Commits por subir"));
            row.Children.Add(text);
        }
        if (CodeProjects.Changes(repo) is > 0 and var changes)
        {
            var text = UI.Row(Space.S2, UI.Icon("\uE70F", 11, "muted"), UI.Text(changes.ToString(), TextRole.Muted, 12));
            ToolTipService.SetToolTip(text, Loc.T("Cambios sin commit (preparados, sin preparar y sin rastrear)"));
            row.Children.Add(text);
        }
        return row;
    }

    static UIElement Row(View view, JsonNode? repo)
    {
        var title = UI.Row(Space.S8, UI.Text(J.S(repo, "name")));
        if (J.S(repo, "branch") is { Length: > 0 } branch) title.Children.Add(UI.Text(branch, TextRole.Mono, 11));
        title.Children.Add(Badges(repo));
        var line = UI.Text(string.Join(" · ", new[] { CodeProjects.Service(repo), J.S(repo, "last_commit", "subject") }.Where(p => p.Length > 0)), TextRole.Muted, 12);
        line.TextWrapping = TextWrapping.NoWrap;
        line.TextTrimming = TextTrimming.CharacterEllipsis;
        var fetched = UI.Text(CodeProjects.Fetched(repo), TextRole.Muted, 12);
        fetched.VerticalAlignment = VerticalAlignment.Center;
        var head = UI.Columns(
            (UI.Icon("\uE943", 20, "accentText"), new GridLength(28)),
            (UI.Column(Space.S2, title, line), new GridLength(1, GridUnitType.Star)),
            (fetched, GridLength.Auto),
            (Actions(view, repo), GridLength.Auto));
        ToolTipService.SetToolTip(head, J.S(repo, "path"));
        var column = UI.Column(Space.S4, head);
        if (Note(repo) is { } note)
        {
            if (note is FrameworkElement element) element.Margin = new Thickness(38, 0, 0, 0);
            column.Children.Add(note);
        }
        if (Piles(view, repo) is FrameworkElement piles) { piles.Margin = new Thickness(38, 0, 0, 0); column.Children.Add(piles); }
        column.Padding = new Thickness(0, Space.S8, 0, Space.S8);
        return column;
    }

    static UIElement Card(View view, JsonNode? repo)
    {
        var name = UI.Text(J.S(repo, "name"));
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.TextWrapping = TextWrapping.NoWrap;
        var subject = UI.Text(J.S(repo, "last_commit", "subject"), TextRole.Body, 12);
        subject.MaxLines = 2;
        subject.TextTrimming = TextTrimming.CharacterEllipsis;
        var meta = UI.Row(Space.S8, UI.Text(CodeProjects.Service(repo), TextRole.Muted, 12));
        if (J.S(repo, "branch") is { Length: > 0 } branch) meta.Children.Add(UI.Text(branch, TextRole.Mono, 11));
        var content = UI.Column(Space.S8,
            UI.Columns((UI.Row(Space.S8, UI.Icon("\uE943", 14, "accentText"), name), new GridLength(1, GridUnitType.Star)), (Actions(view, repo), GridLength.Auto)),
            meta, Badges(repo), subject,
            UI.Columns((UI.Text(Timestamps.Ago(CodeProjects.LastCommit(repo)), TextRole.Muted, 12), new GridLength(1, GridUnitType.Star)),
                (UI.Text(CodeProjects.Fetched(repo), TextRole.Muted, 12), GridLength.Auto)),
            Piles(view, repo), Note(repo));
        var card = UI.Surface(SurfaceKind.Panel, content, Space.S12);
        card.Width = 248;
        card.Margin = new Thickness(0, 0, Space.S12, Space.S12);
        ToolTipService.SetToolTip(card, J.S(repo, "path"));
        return card;
    }

    /// <summary>
    /// A repo's actions: «Commit…» first when there are changes (pushing would leave them out), ↓ pull only when it
    /// is a fast-forward, ↑ push only when nothing is to pull, publish a branch with no upstream, fetch, and the
    /// Explorer. Diverged or in conflict, Windows Terminal and the editor instead.
    /// </summary>
    static UIElement Actions(View view, JsonNode? repo)
    {
        var path = J.S(repo, "path");
        var busy = Busy.Contains(path);
        var state = CodeProjects.State(repo);
        var reason = J.S(notes.GetValueOrDefault(path), "reason");
        var row = UI.Row(Space.S4);
        if (busy) row.Children.Add(LibraryKit.Spinner());
        NuButton Step(string glyph, string name, Func<Task> run)
        {
            var button = LibraryKit.IconButton(glyph, name, () => _ = run());
            button.IsEnabled = !busy;
            return button;
        }
        if (CodeProjects.Changes(repo) > 0 && state != "conflict")
        {
            var commit = UI.Button(Loc.T("Commit…"), () => _ = CodeProjectsDialogs.CommitAsync(view.State, view.Shell, repo), glyph: "\uE73E");
            commit.IsEnabled = !busy;
            AutomationProperties.SetName(commit, Loc.T("Hacer commit…"));
            row.Children.Add(commit);
        }
        if (CodeProjects.ToPull(repo) > 0 && CodeProjects.ToPush(repo) == 0 && state != "conflict")
            row.Children.Add(Step("\uE74B", Loc.T("Bajar (sólo fast-forward)"), () => RunAsync(view.State, "code_project_pull", repo)));
        if (CodeProjects.ToPush(repo) > 0 && CodeProjects.ToPull(repo) == 0 && state != "no_upstream")
            row.Children.Add(Step("\uE74A", Loc.T("Subir"), () => RunAsync(view.State, "code_project_push", repo)));
        if (state == "no_upstream" && J.S(repo, "branch").Length > 0)
            row.Children.Add(Step("\uE898", Loc.T("Publicar la rama en el remoto"), () => RunAsync(view.State, "code_project_push", repo, publish: true)));
        if (CodeProjects.HasRemote(repo))
            row.Children.Add(Step("\uE895", Loc.T("Traer del remoto (fetch)"), () => RunAsync(view.State, "code_project_fetch", repo)));
        if (CodeProjects.OffersTerminal(repo, reason))
            row.Children.Add(LibraryKit.IconButton("\uE756", Loc.T("Abrir en Windows Terminal"), () => OpenInTerminal(path)));
        if (CodeProjects.OffersEditor(repo, reason))
            row.Children.Add(LibraryKit.IconButton("\uE70F", Loc.T("Abrir en el editor"), () => _ = OpenInEditorAsync(view.Shell, path)));
        row.Children.Add(LibraryKit.IconButton("\uE838", Loc.T("Mostrar en el Explorador"), () => LibraryKit.Reveal(path)));
        return row;
    }

    /// <summary>What git said, in a line, with its words on hover, and «Descartar».</summary>
    static UIElement? Note(JsonNode? repo)
    {
        var path = J.S(repo, "path");
        if (!notes.TryGetValue(path, out var note)) return null;
        var line = UI.Row(Space.S8, UI.Icon("\uE7BA", 12, "warning"), UI.Colored(CodeProjects.NoteTitle(J.S(note, "reason")), "warning", 12),
            UI.Button(Loc.T("Descartar"), () => { notes.Remove(path); Notify(); }));
        ToolTipService.SetToolTip(line, J.S(note, "message"));
        return line;
    }

    /// <summary>A repo's menu: move it to a group, make a group with it, or take it out (C3).</summary>
    static UIElement WithMenu(View view, UIElement element, JsonNode? repo)
    {
        var flyout = new MenuFlyout();
        flyout.Opening += (_, _) =>
        {
            flyout.Items.Clear();
            var key = J.S(repo, "key");
            var move = new MenuFlyoutSubItem { Text = Loc.T("Mover a") };
            var others = Groups.Where(g => J.S(g, "id") != J.S(repo, "group")).ToList();
            foreach (var group in others)
            {
                var id = J.S(group, "id");
                move.Items.Add(LibraryKit.Item(J.S(group, "name"), () => _ = GroupsAsync(view.State, "assign", new JsonObject { ["key"] = key, ["group"] = id })));
            }
            if (others.Count > 0) move.Items.Add(new MenuFlyoutSeparator());
            move.Items.Add(LibraryKit.Item(Loc.T("Nuevo grupo…"), () => _ = CodeProjectsDialogs.NewGroupAsync(view.State, view.Shell, (string[])[key])));
            flyout.Items.Add(move);
            if (!J.IsNull(repo, "group"))
                flyout.Items.Add(LibraryKit.Item(Loc.T("Quitar del grupo"), () => _ = GroupsAsync(view.State, "assign", new JsonObject { ["key"] = key, ["group"] = null })));
            flyout.Items.Add(new MenuFlyoutSeparator());
            flyout.Items.Add(LibraryKit.Item(Loc.T("Mostrar en el Explorador"), () => LibraryKit.Reveal(J.S(repo, "path")), "\uE838"));
        };
        flyout.Items.Add(new MenuFlyoutItem { Text = Loc.T("Mover a") });
        if (element is FrameworkElement framework) framework.ContextFlyout = flyout;
        return element;
    }

    /// <summary>Which folders are read: the chosen roots (or the usual ones), the loose repos, and the editor.</summary>
    static UIElement FoldersMenu(View view) => LibraryKit.MenuButton(Loc.T("Carpetas"), "\uE8B7", Loc.T("Carpetas"), flyout =>
    {
        var chosen = J.B(inventory, "chosen_roots");
        flyout.Items.Add(LibraryKit.Item(chosen ? Loc.T("Carpetas elegidas") : Loc.T("Carpetas de siempre"), null, enabled: false));
        foreach (var root in J.Strings(inventory, "roots")) flyout.Items.Add(LibraryKit.Item(root, null, enabled: false));
        flyout.Items.Add(LibraryKit.Item(Loc.T("Elegir carpetas…"), () => _ = ChooseRootsAsync(view, replace: true)));
        if (chosen)
        {
            flyout.Items.Add(LibraryKit.Item(Loc.T("Agregar otra carpeta…"), () => _ = ChooseRootsAsync(view, replace: false)));
            flyout.Items.Add(LibraryKit.Item(Loc.T("Volver a las de siempre"), () => _ = SettingsAsync(view.State, new JsonObject { ["roots"] = null })));
        }
        flyout.Items.Add(new MenuFlyoutSeparator());
        var loose = J.Strings(inventory, "loose");
        if (loose.Count > 0)
        {
            flyout.Items.Add(LibraryKit.Item(Loc.T("Repos sueltos"), null, enabled: false));
            foreach (var path in loose)
                flyout.Items.Add(LibraryKit.Item(path, () => _ = SettingsAsync(view.State, new JsonObject { ["repos"] = J.Array(loose.Where(p => p != path)) }), "\uE738"));
        }
        flyout.Items.Add(LibraryKit.Item(Loc.T("Agregar un repo suelto…"), () => _ = AddLooseAsync(view)));
        flyout.Items.Add(new MenuFlyoutSeparator());
        var editor = Prefs.CodeEditor.Length == 0 ? Loc.T("sin elegir") : Path.GetFileNameWithoutExtension(Prefs.CodeEditor);
        flyout.Items.Add(LibraryKit.Item(Loc.F("Editor: {0}…", editor), () => _ = ChooseEditorAsync(view.Shell)));
        flyout.Items.Add(LibraryKit.Item(Loc.T("Terminal: Windows Terminal"), null, enabled: false));
    });

    // ----- Engine calls -----

    /// <summary>`code_project_fetch`, `_pull` or `_push` for one repo; the reply's repo replaces the card.</summary>
    public static async Task RunAsync(AppState state, string method, JsonNode? repo, bool publish = false)
    {
        var path = J.S(repo, "path");
        if (!Busy.Add(path)) return;
        Notify();
        try
        {
            var parameters = new JsonObject { ["path"] = path };
            if (publish) parameters["publish"] = true;
            var reply = await state.Calls.WriteAsync(method, parameters);
            Apply(reply);
        }
        catch (EngineFailure failure)
        {
            notes[path] = new JsonObject { ["reason"] = "failed", ["message"] = LibraryKit.Explain(failure) };
        }
        finally { Busy.Remove(path); }
        Notify();
    }

    /// <summary>A reply `{ok, reason?, message?, repo}`: the repo replaces its card, and a failure stays on it.</summary>
    internal static void Apply(JsonNode? reply)
    {
        if (J.At(reply, "repo") is JsonObject repo) Replace(repo);
        var path = J.S(reply, "repo", "path");
        if (path.Length == 0) return;
        if (J.B(reply, "ok")) notes.Remove(path);
        else notes[path] = J.Copy(reply);
    }

    static void Replace(JsonNode repo)
    {
        if (J.At(inventory, "repos") is not JsonArray repos) return;
        var path = J.S(repo, "path");
        for (var i = 0; i < repos.Count; i++)
            if (J.S(repos[i], "path") == path) { repos[i] = J.Copy(repo); return; }
    }

    /// <summary>Fetches the repos with a remote, four at a time, with progress. Only the stale ones (15 min) if asked.</summary>
    public static async Task FetchAsync(AppState state, bool staleOnly)
    {
        if (fetchProgress is not null || !state.Calls.IsLive) return;
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var repos = Repos.Where(r => CodeProjects.HasRemote(r) && (!staleOnly || now - J.D(r, "last_fetch") > 15 * 60)).Select(J.Copy).ToList();
        if (repos.Count == 0) return;
        fetchProgress = (0, repos.Count);
        Notify();
        var queue = new Queue<JsonNode?>(repos);
        async Task Worker()
        {
            while (queue.Count > 0)
            {
                var repo = queue.Dequeue();
                await RunAsync(state, "code_project_fetch", repo);
                if (fetchProgress is { } p) fetchProgress = (p.Done + 1, p.Total);
                Notify();
            }
        }
        try { await Task.WhenAll(Enumerable.Range(0, 4).Select(_ => Worker())); }
        finally { fetchProgress = null; Notify(); }
    }

    /// <summary>`code_project_groups` (C3), then the inventory again: it is local and says each repo's group.</summary>
    internal static async Task GroupsAsync(AppState state, string action, JsonObject parameters)
    {
        parameters["action"] = action;
        try { await state.Calls.WriteAsync("code_project_groups", parameters); }
        catch (EngineFailure failure) { loadError = LibraryKit.Explain(failure); Notify(); return; }
        await EnsureLoadedAsync(state, force: true);
    }

    static async Task SettingsAsync(AppState state, JsonObject parameters)
    {
        try { await state.Calls.WriteAsync("code_projects_settings", parameters); }
        catch (EngineFailure failure) { loadError = LibraryKit.Explain(failure); Notify(); return; }
        await EnsureLoadedAsync(state, force: true);
    }

    // ----- Folders, terminal and editor -----

    static async Task<string?> PickFolderAsync(MainWindow shell)
    {
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary };
        picker.FileTypeFilter.Add("*");
        LibraryKit.Own(picker, shell);
        return (await picker.PickSingleFolderAsync())?.Path;
    }

    /// <summary>The roots are replaced by the folder the person picks, or it is added to those already chosen.</summary>
    static async Task ChooseRootsAsync(View view, bool replace)
    {
        if (await PickFolderAsync(view.Shell) is not { } folder) return;
        var roots = replace ? new List<string>() : J.Strings(inventory, "roots").ToList();
        if (!roots.Contains(folder, StringComparer.OrdinalIgnoreCase)) roots.Add(folder);
        await SettingsAsync(view.State, new JsonObject { ["roots"] = J.Array(roots) });
    }

    static async Task AddLooseAsync(View view)
    {
        if (await PickFolderAsync(view.Shell) is not { } folder) return;
        var loose = J.Strings(inventory, "loose").ToList();
        if (!loose.Contains(folder, StringComparer.OrdinalIgnoreCase)) loose.Add(folder);
        await SettingsAsync(view.State, new JsonObject { ["repos"] = J.Array(loose) });
    }

    /// <summary>Windows Terminal in the repo (`wt -d`); without it, a console in the same folder.</summary>
    internal static void OpenInTerminal(string path)
    {
        try
        {
            var terminal = new ProcessStartInfo("wt.exe") { UseShellExecute = false };
            terminal.ArgumentList.Add("-d");
            terminal.ArgumentList.Add(path);
            Process.Start(terminal);
        }
        catch (Win32Exception)
        {
            try { Process.Start(new ProcessStartInfo("cmd.exe") { WorkingDirectory = path, UseShellExecute = true }); }
            catch (Win32Exception) { }
        }
    }

    static async Task<bool> ChooseEditorAsync(MainWindow shell)
    {
        var picker = new Windows.Storage.Pickers.FileOpenPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add(".exe");
        picker.FileTypeFilter.Add(".cmd");
        LibraryKit.Own(picker, shell);
        if (await picker.PickSingleFileAsync() is not { } file) return false;
        Prefs.CodeEditor = file.Path;
        LibraryKit.SavePreferences();
        return true;
    }

    /// <summary>The editor the person chose, asked for the first time it is needed.</summary>
    internal static async Task OpenInEditorAsync(MainWindow shell, string path)
    {
        if (Prefs.CodeEditor.Length == 0 && !await ChooseEditorAsync(shell)) return;
        try
        {
            var editor = new ProcessStartInfo(Prefs.CodeEditor) { UseShellExecute = Prefs.CodeEditor.EndsWith(".cmd", StringComparison.OrdinalIgnoreCase) };
            editor.ArgumentList.Add(path);
            Process.Start(editor);
        }
        catch (Win32Exception error)
        {
            loadError = Loc.F("No se pudo abrir el editor: {0}", error.Message);
            Notify();
        }
    }
}
