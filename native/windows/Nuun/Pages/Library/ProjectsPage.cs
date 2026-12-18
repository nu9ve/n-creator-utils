using System.Diagnostics;
using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// Biblioteca → Proyectos (ProjectsView.swift): what exists and where it stands, «Medios» from `capture_overview`
/// and «Código» from `code_projects`. References and counts, not files; finishing or pausing is the person's word and
/// deletes nothing. What Windows cannot do yet (complete and release, restore from Clipper, work here) is shown
/// disabled with its reason, never hidden.
/// </summary>
public static class ProjectsPage
{
    // ----- What the page keeps between visits (the Mac's @State and @AppStorage) -----
    static List<JsonNode?>? projects;
    static List<JsonNode?> profiles = [];
    static JsonNode? keys;
    static string? loadError;
    static bool loading;
    static string query = "";
    static string? expanded;
    static string? renaming;
    static string renameDraft = "";
    static string? choosingKey;
    static string keyDraft = "";
    static string linking = "";
    static bool busy;
    static (BannerTone Tone, string Text)? notice;
    static readonly Dictionary<string, ProjectDetail> details = [];
    /// <summary>`engine_info.writes`: «Completar y liberar…» is offered where the engine declares the closeout (Windows: without Clipper).</summary>
    static IReadOnlySet<string> writes = new HashSet<string>();

    sealed class ProjectDetail
    {
        public List<JsonNode?>? Sources;
        public string? SourcesError;
        public JsonNode? Clipper;
        public string? ClipperError;
        public bool LoadingSources;
        public bool LoadingClipper;
        public bool ShowingLocations;
        public bool ShowingClipper;
        public int Visible = 20;
    }

    sealed record View(AppState State, MainWindow Shell, Border Toolbar, Border Body, Border Notices, TextBox Search);
    static View? current;

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var search = new TextBox { PlaceholderText = Loc.T("Buscar proyecto"), Text = query, Width = 260 };
        AutomationProperties.SetName(search, Loc.T("Buscar proyecto"));
        search.TextChanged += (_, _) => { query = search.Text; RenderBody(); };
        var view = new View(state, shell, new Border(), new Border(), new Border(), search);
        current = view;
        var refresh = UI.Button(Loc.T("Actualizar"), () => _ = ReloadAsync(), glyph: "\uE72C");
        var column = UI.Column(Space.S12,
            PageHeader.Build(Loc.T("Proyectos"), Loc.T("Qué tienes, en qué estado y cuánto tiene ligado"), refresh),
            UI.Columns((view.Toolbar, GridLength.Auto), (search, GridLength.Auto), (new Border(), new GridLength(1, GridUnitType.Star)),
                (LayoutPicker(), GridLength.Auto)),
            view.Notices,
            view.Body);
        Render();
        if (projects is null && !loading && state.Calls.IsLive) _ = ReloadAsync();
        return PageScaffold.Build(column, maxWidth: 1180);
    }

    static LibraryPreferences Prefs => LibraryKit.Preferences;

    /// <summary>Opens the page on «Código» (Inicio's «Ver repos»).</summary>
    public static void ShowCode(MainWindow shell)
    {
        Prefs.ProjectsKind = "code";
        LibraryKit.SavePreferences();
        shell.ShowLibrary("projects");
    }

    /// <summary>
    /// Opens «Medios» searching <paramref name="text"/> with every state shown, so a finished or paused project is still
    /// found (Mac `projectsQuery` + `projectFilter = all`; `nuun://show?view=projects&amp;q=`). The text stays in the
    /// page's own search field, the way it keeps what the person types.
    /// </summary>
    public static void Search(MainWindow shell, string text)
    {
        Prefs.ProjectsKind = "media";
        Prefs.ProjectFilter = "all";
        Prefs.ProjectFacet = "";
        LibraryKit.SavePreferences();
        query = text;
        expanded = null;
        shell.ShowLibrary("projects");
        // The page may already be on screen (built before this call): its field and lists follow the new text.
        if (current is { } view)
        {
            if (view.Search.Text != text) view.Search.Text = text;
            Render();
        }
    }

    static void Render()
    {
        if (current is null) return;
        RenderToolbar();
        RenderBody();
    }

    static void RenderToolbar()
    {
        if (current is not { } view) return;
        var row = UI.Row(Space.S8);
        var showsCode = Prefs.ProjectsKind == "code";
        // «Código» is offered once there are repos (or it is the one chosen), as on Mac.
        if (CodeProjectsList.HasRepos || showsCode)
            row.Children.Add(LibraryKit.Segmented(Loc.T("Tipo de proyecto"), [("media", Loc.T("Medios")), ("code", Loc.T("Código"))], Prefs.ProjectsKind, key =>
            {
                Prefs.ProjectsKind = key;
                LibraryKit.SavePreferences();
                Render();
            }));
        view.Toolbar.Child = row;
    }

    static UIElement LayoutPicker()
    {
        var host = new Border();
        void Draw()
        {
            host.Child = UI.Row(Space.S4,
                LayoutToggle("list", "\uE8FD", Loc.T("Lista"), Draw),
                LayoutToggle("grid", "\uF0E2", Loc.T("Cuadrícula"), Draw));
        }
        Draw();
        AutomationProperties.SetName(host, Loc.T("Vista"));
        return host;
    }

    static NuToggle LayoutToggle(string key, string glyph, string name, Action redraw)
    {
        var toggle = new NuToggle { Content = UI.Icon(glyph, 14), IsChecked = Prefs.ProjectLayout == key };
        AutomationProperties.SetName(toggle, name);
        ToolTipService.SetToolTip(toggle, name);
        toggle.Click += (_, _) =>
        {
            Prefs.ProjectLayout = key;
            LibraryKit.SavePreferences();
            redraw();
            RenderBody();
        };
        return toggle;
    }

    static void RenderBody()
    {
        if (current is not { } view) return;
        view.Notices.Child = notice is { } n ? Banner.Build(n.Tone, n.Text, () => { notice = null; RenderBody(); }) : null;
        if (!view.State.Calls.IsLive)
        {
            view.Body.Child = EmptyState.Build("\uE946", LibraryKit.NoEngine);
            return;
        }
        if (Prefs.ProjectsKind == "code")
        {
            view.Body.Child = CodeProjectsList.Build(view.State, view.Shell, Prefs.ProjectLayout, query, RenderToolbar);
            return;
        }
        view.Body.Child = Media(view);
    }

    static string ProfileName(string id)
    {
        var name = profiles.FirstOrDefault(p => J.S(p, "id") == id) is { } profile ? J.S(profile, "name") : "";
        return name.Length == 0 ? id : name;
    }

    static UIElement Media(View view)
    {
        if (projects is null)
        {
            if (loadError is { } error) return Banner.Build(BannerTone.Danger, error);
            return UI.Row(Space.S8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, UI.Text(Loc.T("Leyendo proyectos…"), TextRole.Muted, 12));
        }
        var all = projects;
        var rows = ProjectIndex.Rows(all, Prefs.ProjectFilter, Prefs.ProjectFacet, query, ProfileName);
        var column = UI.Column(Space.S12);
        column.Children.Add(Filters(all));
        if (rows.Count == 0)
        {
            column.Children.Add(all.Count == 0
                ? UI.Column(Space.S8, EmptyState.Build("\uE8B7", Loc.T("Nombra una sesión en Inicio o respalda algo desde Ingreso.")),
                    UI.Button(Loc.T("Inicio"), () => view.Shell.Navigate("home")))
                : UI.Column(Space.S8, EmptyState.Build("\uE71C", Loc.T("Ningún proyecto coincide con este filtro.")),
                    UI.Button(Loc.T("Quitar filtros"), () =>
                    {
                        Prefs.ProjectFilter = "all"; Prefs.ProjectFacet = ""; query = "";
                        LibraryKit.SavePreferences();
                        // Clearing the box renders the list again (its TextChanged).
                        if (view.Search.Text.Length > 0) view.Search.Text = "";
                        else RenderBody();
                    })));
            return column;
        }
        if (Prefs.ProjectLayout == "grid")
        {
            var grid = PageScaffold.Cards(260);
            foreach (var item in rows) grid.Children.Add(Card(view, item));
            column.Children.Add(grid);
            // A card opens the same detail and actions as the list, under the grid (the Mac's popover).
            if (rows.FirstOrDefault(r => ProjectIndex.Key(r) == expanded) is { } open)
                column.Children.Add(UI.Surface(SurfaceKind.Panel, Row(view, open, alwaysOpen: true), Space.S12));
        }
        else
        {
            var list = UI.Column(0);
            foreach (var item in rows)
            {
                list.Children.Add(Row(view, item, alwaysOpen: false));
                list.Children.Add(UI.Rule());
            }
            column.Children.Add(list);
        }
        return column;
    }

    /// <summary>State filters with their count, hidden at zero, and the kinds menu with only what some project has.</summary>
    static UIElement Filters(IReadOnlyList<JsonNode?> all)
    {
        var shown = ProjectIndex.ShownFilters(all, Prefs.ProjectFilter, Prefs.ProjectFacet);
        var states = LibraryKit.Segmented(Loc.T("Estado"), shown.Select(f => (f.Key, $"{ProjectIndex.FilterTitle(f.Key)} {f.Count}")).ToArray(),
            Prefs.ProjectFilter, key => { Prefs.ProjectFilter = key; LibraryKit.SavePreferences(); RenderBody(); });
        var facets = ProjectIndex.Facets(all);
        var chosen = facets.FirstOrDefault(f => f.Id == Prefs.ProjectFacet);
        var label = chosen is null ? Loc.T("Tipo") : FacetLabel(chosen);
        var menu = LibraryKit.MenuButton(label, "\uE71C", Loc.T("Filtrar por tipo"), flyout =>
        {
            flyout.Items.Add(LibraryKit.Item(Loc.T("Todos los tipos"), () => SetFacet("")));
            foreach (var group in Enum.GetValues<ProjectIndex.FacetGroup>())
            {
                var inGroup = facets.Where(f => f.Group == group).ToList();
                if (inGroup.Count == 0) continue;
                flyout.Items.Add(new MenuFlyoutSeparator());
                flyout.Items.Add(LibraryKit.Item(ProjectIndex.GroupTitle(group), null, enabled: false));
                foreach (var facet in inGroup)
                {
                    var toggle = new ToggleMenuFlyoutItem { Text = $"{FacetLabel(facet)} · {facet.Count}", IsChecked = facet.Id == Prefs.ProjectFacet };
                    toggle.Click += (_, _) => SetFacet(facet.Id == Prefs.ProjectFacet ? "" : facet.Id);
                    flyout.Items.Add(toggle);
                }
            }
        });
        menu.IsEnabled = facets.Count > 0;
        return UI.Row(Space.S8, states, menu);
    }

    static void SetFacet(string id)
    {
        Prefs.ProjectFacet = id;
        LibraryKit.SavePreferences();
        RenderBody();
    }

    static string FacetLabel(ProjectIndex.Facet facet) => facet.Group switch
    {
        ProjectIndex.FacetGroup.Profile => ProfileName(facet.Value),
        ProjectIndex.FacetGroup.Kind => ProjectIndex.KindLabel(facet.Value),
        _ => LibraryKit.FamilyLabel(facet.Value),
    };

    static UIElement StageBadge(JsonNode? item)
    {
        var (text, info) = ProjectIndex.StageBadge(item);
        var badge = UI.Badge(text, SurfaceKind.Well);
        if (info && badge.Child is TextBlock block) block.Foreground = ThemeService.Current.Brush("info");
        return badge;
    }

    // ----- A project as a row -----

    static UIElement Row(View view, JsonNode? item, bool alwaysOpen)
    {
        var key = ProjectIndex.Key(item);
        var isOpen = alwaysOpen || expanded == key;
        var title = UI.Row(Space.S8);
        if (ProjectIndex.Pinned(item))
        {
            var pin = UI.Icon("\uE718", 12, "accentText");
            ToolTipService.SetToolTip(pin, Loc.T("Fijado: aparece primero al escribir un proyecto"));
            title.Children.Add(pin);
        }
        var name = UI.Text(ProjectIndex.Title(item));
        name.FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        name.TextWrapping = TextWrapping.NoWrap;
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        title.Children.Add(name);
        title.Children.Add(StageBadge(item));
        var summary = UI.Text(ProjectIndex.Summary(item, ProfileName), TextRole.Muted, 12);
        summary.TextWrapping = TextWrapping.NoWrap;
        summary.TextTrimming = TextTrimming.CharacterEllipsis;
        var updated = UI.Text(Timestamps.Label(J.S(item, "updated_at")), TextRole.Muted, 12);
        updated.VerticalAlignment = VerticalAlignment.Center;
        var head = UI.Columns(
            (UI.Icon(ProjectIndex.Glyph(item), 20, "accentText"), new GridLength(28)),
            (UI.Column(Space.S2, title, summary), new GridLength(1, GridUnitType.Star)),
            (updated, GridLength.Auto));
        var toggle = new Button
        {
            Content = head, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Background = null, BorderThickness = new Thickness(0), Padding = new Thickness(0),
        };
        AutomationProperties.SetName(toggle, ProjectIndex.Title(item));
        AutomationProperties.SetHelpText(toggle, isOpen ? Loc.T("Ocultar detalle") : Loc.T("Mostrar detalle"));
        toggle.Click += (_, _) => { expanded = expanded == key ? null : key; RenderBody(); };
        var column = UI.Column(Space.S8, UI.Columns((toggle, new GridLength(1, GridUnitType.Star)), (Menu(view, item), GridLength.Auto)));
        if (isOpen) column.Children.Add(Expanded(view, item));
        column.Padding = new Thickness(0, Space.S8, 0, Space.S8);
        return column;
    }

    /// <summary>A project as a card (U10): symbol, name and stage, what it has as badges, and when it changed.</summary>
    static UIElement Card(View view, JsonNode? item)
    {
        var key = ProjectIndex.Key(item);
        var badges = UI.Row(Space.S12);
        foreach (var (glyph, label, count) in ProjectIndex.Kinds(item))
        {
            var badge = UI.Row(Space.S4, UI.Icon(glyph, 12, "muted"), UI.Text(count.ToString(), TextRole.Muted, 12));
            ToolTipService.SetToolTip(badge, label);
            badges.Children.Add(badge);
        }
        if (J.I(item, "pending_sessions") > 0)
        {
            var pending = UI.Row(Space.S4, UI.Icon("\uE896", 12, "warning"), UI.Colored(J.I(item, "pending_sessions").ToString(), "warning", 12));
            ToolTipService.SetToolTip(pending, Loc.T("Sesiones por respaldar"));
            badges.Children.Add(pending);
        }
        var title = UI.Row(Space.S8);
        if (ProjectIndex.Pinned(item)) title.Children.Add(UI.Icon("\uE718", 12, "accentText"));
        var name = UI.Text(ProjectIndex.Title(item));
        name.TextTrimming = TextTrimming.CharacterEllipsis;
        name.TextWrapping = TextWrapping.NoWrap;
        name.MaxWidth = 150;
        title.Children.Add(name);
        title.Children.Add(StageBadge(item));
        var profile = J.S(item, "profile");
        var content = UI.Column(Space.S8,
            UI.Icon(ProjectIndex.Glyph(item), 28, "accentText"),
            title, badges,
            UI.Columns((UI.Text(profile.Length == 0 ? "" : ProfileName(profile), TextRole.Muted, 12), new GridLength(1, GridUnitType.Star)),
                (UI.Text(Timestamps.Label(J.S(item, "updated_at")), TextRole.Muted, 12), GridLength.Auto)));
        var card = new NuToggle { Card = true, Content = content, IsChecked = expanded == key, Margin = new Thickness(0, 0, Space.S12, Space.S12),
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Width = 248 };
        AutomationProperties.SetName(card, ProjectIndex.Title(item));
        card.Click += (_, _) => { expanded = expanded == key ? null : key; RenderBody(); };
        return card;
    }

    // ----- The project's menu: only what Windows can do is enabled -----

    static Button Menu(View view, JsonNode? item)
    {
        var button = LibraryKit.MenuButton(null, "\uE712", Loc.T("Acciones del proyecto"), flyout =>
        {
            var title = ProjectIndex.Title(item);
            var key = ProjectIndex.Key(item);
            var finished = ProjectIndex.Stage(item) == "finished";
            flyout.Items.Add(LibraryKit.Item(Loc.T("Usar en Ingreso"), () => { view.State.Project = title; view.Shell.Navigate("ingest"); }, "\uE7F1", enabled: !finished));
            if (ProjectIndex.Pinned(item))
                flyout.Items.Add(LibraryKit.Item(Loc.T("Quitar de fijados"), () => _ = PinAsync(item, false), "\uE77A"));
            else
                flyout.Items.Add(LibraryKit.Item(Loc.T("Fijar arriba"), () => _ = PinAsync(item, true), "\uE718", enabled: ProjectIndex.State(item) != "finished"));
            flyout.Items.Add(LibraryKit.Item(Loc.T("Subir a recientes"), () => _ = TouchAsync(item), "\uE74A"));
            flyout.Items.Add(LibraryKit.Item(Loc.T("Renombrar…"), () =>
            {
                renaming = key; renameDraft = title; choosingKey = null; expanded = key; RenderBody();
            }, "\uE8AC", enabled: !busy));
            if (!ProjectIndex.HasId(item)) return;
            flyout.Items.Add(LibraryKit.Item(Loc.T("Clave para la suite…"), () =>
            {
                var info = KeyInfo(item);
                keyDraft = J.B(info, "chosen") ? J.S(info, "key") : J.S(info, "suggested");
                choosingKey = key; renaming = null; expanded = key; RenderBody();
            }, "\uE192", enabled: !busy));
            flyout.Items.Add(new MenuFlyoutSeparator());
            flyout.Items.Add(LibraryKit.Item(Loc.T("Ver archivos"), () => FilesPage.ShowProject(view.Shell, title), "\uE8B7"));
            if (!ProjectIndex.IsFinals(item))
            {
                flyout.Items.Add(ClosureHere
                    ? LibraryKit.Item(Loc.T("Completar y liberar…"), () => Close(view, item), "\uE73E", enabled: !busy && !view.State.Busy)
                    : LibraryKit.Unavailable(Loc.T("Completar y liberar…"), "\uE73E", LibraryKit.ClosureNotOnWindows));
                flyout.Items.Add(LinkMenu(item));
            }
            flyout.Items.Add(new MenuFlyoutSeparator());
            // exchange §7.1 goes through the suite agent, which does not run on Windows yet (W6).
            flyout.Items.Add(LibraryKit.Unavailable(Loc.T("Trabajar aquí"), "\uE7F4", Loc.T("Necesita el agente de la suite")));
            flyout.Items.Add(new MenuFlyoutSeparator());
            if (ProjectIndex.State(item) == "active")
            {
                flyout.Items.Add(LibraryKit.Item(Loc.T("Pausar"), () => _ = SetStateAsync(item, "paused"), "\uE769"));
                flyout.Items.Add(LibraryKit.Item(Loc.T("Marcar terminado"), () => _ = SetStateAsync(item, "finished"), "\uE73E"));
            }
            else
                flyout.Items.Add(LibraryKit.Item(Loc.T("Reabrir"), () => _ = SetStateAsync(item, "active"), "\uE7A7"));
        });
        return button;
    }

    /// <summary>Link a re-recording of the same work. The engine suggests by name; choosing one is the confirmation.</summary>
    static MenuFlyoutItemBase LinkMenu(JsonNode? item)
    {
        var sub = new MenuFlyoutSubItem { Text = Loc.T("Vincular con otro proyecto…"), Icon = new FontIcon { Glyph = "\uE71B" } };
        var candidates = ProjectIndex.LinkCandidates(item, projects ?? []);
        var related = J.Arr(item, "related");
        if (candidates.Count > 0)
        {
            sub.Items.Add(LibraryKit.Item(Loc.T("Es una regrabación del mismo trabajo"), null, enabled: false));
            foreach (var (other, suggested) in candidates)
            {
                var otherId = ProjectIndex.ProjectId(other);
                sub.Items.Add(LibraryKit.Item(suggested ? Loc.F("{0} · sugerido", ProjectIndex.Title(other)) : ProjectIndex.Title(other),
                    () => _ = LinkAsync(item, otherId, true)));
            }
        }
        if (related.Count > 0)
        {
            if (candidates.Count > 0) sub.Items.Add(new MenuFlyoutSeparator());
            sub.Items.Add(LibraryKit.Item(Loc.T("Desvincular"), null, enabled: false));
            foreach (var other in related)
            {
                var otherId = J.S(other, "id");
                sub.Items.Add(LibraryKit.Item(J.S(other, "title"), () => _ = LinkAsync(item, otherId, false)));
            }
        }
        sub.IsEnabled = !busy && (candidates.Count > 0 || related.Count > 0);
        return sub;
    }

    static JsonNode? KeyInfo(JsonNode? item) => J.At(keys, "projects", ProjectIndex.ProjectId(item));

    static bool ClosureHere => Nuun.Core.CatchUp.CatchUpItems.ClosureDeclared(writes);

    /// <summary>
    /// «Completar y liberar…» (Mac openProjectClosure): the project's closeout as a one-step run in the main window,
    /// planned and reviewed there, applied with the `processing` window and ended with its receipt.
    /// </summary>
    static void Close(View view, JsonNode? item)
    {
        if (item is null) return;
        Nuun.Pages.FlowRun.CatchUpState.StartClosure(view.State, view.Shell, item, ProjectIndex.Title(item));
    }

    // ----- The expanded row -----

    static UIElement Expanded(View view, JsonNode? item)
    {
        var key = ProjectIndex.Key(item);
        var column = UI.Column(Space.S8);
        column.Margin = new Thickness(38, 0, 0, 0);
        UIElement Line(string glyph, string text)
        {
            var block = UI.Text(text, TextRole.Muted, 12);
            return UI.Row(Space.S8, UI.Icon(glyph, 12, "muted"), block);
        }
        if (ProjectIndex.HasId(item) && !ProjectIndex.IsFinals(item))
        {
            column.Children.Add(Details(view, item));
            var closure = UI.Button(Loc.T("Completar y liberar…"), () => Close(view, item), glyph: "\uE73E");
            closure.IsEnabled = ClosureHere && !busy && !view.State.Busy;
            if (ClosureHere) column.Children.Add(closure);
            else column.Children.Add(UI.Row(Space.S8, closure, UI.Text(LibraryKit.ClosureNotOnWindowsLong, TextRole.Muted, 12)));
            foreach (var other in (projects ?? []).Where(p => J.Strings(item, "link_suggestions").Contains(ProjectIndex.ProjectId(p))))
            {
                var otherId = ProjectIndex.ProjectId(other);
                UIElement action = linking == otherId
                    ? UI.Row(Space.S4, new ProgressRing { IsActive = true, Width = 14, Height = 14 }, UI.Text(Loc.T("Vinculando…"), TextRole.Muted, 12))
                    : UI.Button(Loc.T("Vincular"), () => _ = LinkAsync(item, otherId, true));
                if (action is Control control) control.IsEnabled = !busy;
                column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE71B", 12, "muted"),
                    UI.Text(Loc.F("¿«{0}» es una regrabación de este trabajo?", ProjectIndex.Title(other)), TextRole.Body, 12), action));
            }
        }
        if (renaming == key) column.Children.Add(RenameEditor(item));
        if (choosingKey == key) column.Children.Add(KeyEditor(item));
        var info = KeyInfo(item);
        if (J.B(info, "chosen")) column.Children.Add(Line("\uE192", Loc.F("Clave de la suite: {0}", J.S(info, "key"))));
        var kinds = ProjectIndex.Kinds(item);
        if (kinds.Count > 0)
        {
            var row = UI.Row(Space.S12);
            foreach (var (glyph, label, count) in kinds) row.Children.Add(Line(glyph, $"{label} · {count}"));
            column.Children.Add(row);
        }
        if (J.Strings(item, "deliveries", "awaiting_names") is { Count: > 0 } awaiting)
            column.Children.Add(Line("\uE8B2", Loc.F("Esperando publicación: {0}", string.Join(", ", awaiting))));
        if (J.D(item, "assets") > 0)
            column.Children.Add(Line("\uEDA2", Loc.F("Copias para editar: {0} listas · {1} pendientes · {2} omitidas", J.I(item, "work_ready"), J.I(item, "work_pending"), J.I(item, "work_skipped"))));
        if (J.Strings(item, "cameras") is { Count: > 0 } cameras) column.Children.Add(Line("\uE722", string.Join(", ", cameras)));
        if (J.Strings(item, "places") is { Count: > 0 } places) column.Children.Add(Line("\uE707", string.Join(", ", places)));
        if (J.Strings(item, "aliases") is { Count: > 0 } aliases) column.Children.Add(Line("\uE81C", Loc.F("Antes: {0}", string.Join(", ", aliases))));
        if (J.D(item, "assets") == 0) column.Children.Add(UI.Text(Loc.T("Todavía sin respaldo: sólo existe como nombre en sus sesiones."), TextRole.Muted, 12));
        return column;
    }

    static UIElement RenameEditor(JsonNode? item)
    {
        var title = ProjectIndex.Title(item);
        var box = new TextBox { Text = renameDraft, PlaceholderText = Loc.T("Nuevo nombre"), Width = 260 };
        AutomationProperties.SetName(box, Loc.T("Nuevo nombre"));
        bool CanRename() => box.Text.Trim() is { Length: > 0 } t && t != title && !busy;
        void Commit()
        {
            if (!CanRename()) return;
            var target = box.Text.Trim();
            renaming = null;
            _ = RenameAsync(item, target);
        }
        var commit = UI.Button(Loc.T("Renombrar"), Commit);
        commit.IsEnabled = CanRename();
        box.TextChanged += (_, _) => { renameDraft = box.Text; commit.IsEnabled = CanRename(); };
        box.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) { e.Handled = true; Commit(); } };
        return UI.Column(Space.S4,
            UI.Row(Space.S8, box, commit, UI.Button(Loc.T("Cancelar"), () => { renaming = null; RenderBody(); })),
            UI.Text(Loc.T("Biblioteca, sesiones y próximas copias usan el nuevo nombre. Las carpetas ya copiadas conservan el suyo."), TextRole.Muted, 12));
    }

    /// <summary>nu9ve-data-v1 §2: the person chooses the key once; nüün offers the title's slug and never pairs on its own.</summary>
    static UIElement KeyEditor(JsonNode? item)
    {
        var info = KeyInfo(item);
        var box = new TextBox { Text = keyDraft, PlaceholderText = Loc.T("clave-del-proyecto"), Width = 260, FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas") };
        AutomationProperties.SetName(box, Loc.T("Clave del proyecto"));
        bool CanSave() => ProjectIndex.ValidKey(box.Text.Trim()) && !busy && !(J.B(info, "chosen") && box.Text.Trim() == J.S(info, "key"));
        var save = UI.Button(Loc.T("Guardar clave"));
        void Commit()
        {
            if (!CanSave()) return;
            var value = box.Text.Trim();
            choosingKey = null;
            _ = SetKeyAsync(item, value);
        }
        save.Click += (_, _) => Commit();
        save.IsEnabled = CanSave();
        box.TextChanged += (_, _) => { keyDraft = box.Text; save.IsEnabled = CanSave(); };
        box.KeyDown += (_, e) => { if (e.Key == Windows.System.VirtualKey.Enter) { e.Handled = true; Commit(); } };
        return UI.Column(Space.S4,
            UI.Row(Space.S8, box, save, UI.Button(Loc.T("Cancelar"), () => { choosingKey = null; RenderBody(); })),
            UI.Text(Loc.T("La misma clave en otra app de la suite es el mismo proyecto: escríbela igual en nove o Clipper. Minúsculas, números y guiones. Cambiarla después es un proyecto nuevo para las demás apps, y una clave usada no vuelve a servir para otro proyecto."), TextRole.Muted, 12));
    }

    // ----- Material and deliveries: locations (`sources`) and Clipper (`clipper_project_status`) -----

    static ProjectDetail Detail(JsonNode? item)
    {
        var id = ProjectIndex.ProjectId(item);
        if (!details.TryGetValue(id, out var detail)) details[id] = detail = new ProjectDetail();
        return detail;
    }

    static UIElement Details(View view, JsonNode? item)
    {
        var detail = Detail(item);
        if (detail.Sources is null && detail.SourcesError is null && !detail.LoadingSources) _ = LoadSourcesAsync(view, item);
        var reload = UI.Button(Loc.T("Actualizar"), () =>
        {
            details.Remove(ProjectIndex.ProjectId(item));
            RenderBody();
        }, glyph: "\uE72C");
        var column = UI.Column(Space.S8,
            UI.Columns((UI.Text(Loc.T("Material y entregas"), TextRole.Label, 12), new GridLength(1, GridUnitType.Star)), (reload, GridLength.Auto)));

        // Clipper's dependencies, read only on demand (it may start Clipper's own reader).
        var clipper = new Expander
        {
            Header = Loc.T("Dependencias de Clipper"), IsExpanded = detail.ShowingClipper,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
        };
        clipper.Expanding += (_, _) =>
        {
            detail.ShowingClipper = true;
            if (detail.Clipper is null && detail.ClipperError is null && !detail.LoadingClipper) _ = LoadClipperAsync(item);
        };
        clipper.Collapsed += (_, _) => detail.ShowingClipper = false;
        clipper.Content = ClipperDetails(detail);
        column.Children.Add(clipper);

        if (detail.SourcesError is { } error)
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE7BA", 12, "warning"), UI.Text(error, TextRole.Muted, 12)));
        else if (detail.Sources is null)
            column.Children.Add(UI.Row(Space.S8, new ProgressRing { IsActive = true, Width = 14, Height = 14 }, UI.Text(Loc.T("Consultando ubicaciones…"), TextRole.Muted, 12)));
        else if (detail.Sources.Count == 0)
            column.Children.Add(UI.Text(Loc.T("Sin ubicaciones de media en el catálogo."), TextRole.Muted, 12));
        else
        {
            var locations = new Expander
            {
                Header = Loc.F("Ubicaciones de media ({0})", detail.Sources.Count), IsExpanded = detail.ShowingLocations,
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            };
            locations.Expanding += (_, _) => detail.ShowingLocations = true;
            locations.Collapsed += (_, _) => detail.ShowingLocations = false;
            var list = UI.Column(Space.S8);
            foreach (var source in detail.Sources.Take(detail.Visible))
            {
                var entry = UI.Column(Space.S2, UI.Text(J.S(source, "name")));
                if (J.S(source, "mission_association", "mission", "plan_name") is { Length: > 0 } mission)
                    entry.Children.Add(UI.Row(Space.S4, UI.Icon("\uE709", 12, "muted"), UI.Text(mission, TextRole.Muted, 12)));
                if (J.S(source, "path").Length > 0) entry.Children.Add(Location(source, missing: false));
                foreach (var alternative in J.Arr(source, "alternatives")) entry.Children.Add(Location(alternative, missing: false));
                foreach (var gone in J.Arr(source, "missing")) entry.Children.Add(Location(gone, missing: true));
                list.Children.Add(entry);
            }
            if (detail.Visible < detail.Sources.Count)
                list.Children.Add(UI.Button(Loc.T("Mostrar más ubicaciones"), () => { detail.Visible += 20; RenderBody(); }));
            locations.Content = list;
            column.Children.Add(locations);
        }
        return UI.Surface(SurfaceKind.Well, column, Space.S12);
    }

    static UIElement Location(JsonNode? value, bool missing)
    {
        var role = J.S(value, "role") == "archive" ? Loc.T("Respaldo") : Loc.T("Copia para editar");
        var path = J.S(value, "path");
        var head = UI.Row(Space.S8, UI.Text($"{role} · {J.S(value, "volume")}", TextRole.Body, 12));
        if (missing) head.Children.Add(UI.Text(Loc.T("No encontrada"), TextRole.Muted, 12));
        else if (!J.B(value, "online")) head.Children.Add(UI.Text(Loc.T("Desconectado"), TextRole.Muted, 12));
        else head.Children.Add(LibraryKit.IconButton("\uE838", Loc.T("Mostrar en el Explorador"), () => LibraryKit.Reveal(path)));
        return UI.Column(0, head, UI.Text(path, TextRole.Mono, 11));
    }

    static UIElement ClipperDetails(ProjectDetail detail)
    {
        var column = UI.Column(Space.S4);
        if (detail.ClipperError is { } error)
        {
            column.Children.Add(UI.Row(Space.S8, UI.Icon("\uE7BA", 12, "warning"), UI.Text(error, TextRole.Muted, 12)));
            return column;
        }
        if (detail.Clipper is not { } status)
        {
            column.Children.Add(detail.ShowingClipper ? (UIElement)LibraryKit.Spinner() : UI.Text(Loc.T("Se consulta al abrir."), TextRole.Muted, 12));
            return column;
        }
        UIElement Line(string glyph, string text, string role = "muted") =>
            UI.Row(Space.S8, UI.Icon(glyph, 12, role), UI.Text(text, TextRole.Body, 12));
        if (J.D(status, "queued_assets") > 0)
        {
            column.Children.Add(Line("\uE823", Loc.T("Clipper tiene exportaciones en cola"), "warning"));
            foreach (var export in J.Strings(status, "queued_exports")) column.Children.Add(UI.Text(export, TextRole.Mono, 11));
            column.Children.Add(UI.Text(Loc.T("Termina o retira esas exportaciones en Clipper antes de liberar los raws."), TextRole.Muted, 12));
        }
        if (J.D(status, "used_assets") > 0) column.Children.Add(Line("\uE71B", Loc.F("{0} fuentes en uso", J.I(status, "used_assets"))));
        if (J.D(status, "missing_work_assets") > 0)
        {
            column.Children.Add(Line("\uE9CE", Loc.F("{0} rutas de edición ausentes", J.I(status, "missing_work_assets")), "warning"));
            foreach (var row in J.Arr(status, "missing"))
            {
                var restore = UI.Button(Loc.T("Revisar restauración…"));
                restore.IsEnabled = false;
                ToolTipService.SetToolTip(restore, Loc.T("Restaurar para Clipper todavía no existe en Windows"));
                var name = UI.Text(Path.GetFileName(J.S(row, "path")), TextRole.Body, 12);
                name.TextTrimming = TextTrimming.CharacterEllipsis;
                column.Children.Add(UI.Columns((name, new GridLength(1, GridUnitType.Star)), (restore, GridLength.Auto)));
            }
            column.Children.Add(UI.Text(Loc.T("Restaurar desde el respaldo para Clipper todavía no existe en Windows: hazlo desde la Mac o restaura el archivo en Archivos."), TextRole.Muted, 12));
        }
        if (J.D(status, "retired") > 0) column.Children.Add(Line("\uE7B8", Loc.T("Retiro editorial registrado")));
        if (J.D(status, "offline_projects") > 0) column.Children.Add(Line("\uE7BA", Loc.T("Hay proyectos Clipper desconectados"), "warning"));
        if (J.D(status, "active") == 0 && J.D(status, "retired") == 0)
            column.Children.Add(UI.Text(J.B(status, "available") ? Loc.T("Sin vínculo registrado en Clipper") : Loc.T("Clipper sin configurar"), TextRole.Muted, 12));
        return column;
    }

    // ----- Reads -----

    public static async Task ReloadAsync()
    {
        if (current is not { } view || loading) return;
        if (!view.State.Calls.IsLive) { RenderBody(); return; }
        loading = true;
        loadError = null;
        try
        {
            var overview = await view.State.Calls.ReadAsync("capture_overview");
            projects = J.Arr(overview, "projects").Select(J.Copy).ToList();
            if (await LibraryKit.TryReadAsync(view.State, "profiles") is JsonArray list) profiles = list.Select(J.Copy).ToList();
            keys = await LibraryKit.TryReadAsync(view.State, "project_keys");
            writes = await Nuun.Pages.Disks.DisksModel.WritesAsync(view.State);
        }
        catch (EngineFailure failure)
        {
            projects = null;
            loadError = ProjectIndex.Explain(failure.Code, failure.Message);
        }
        finally { loading = false; }
        // Local only (no network): it decides whether «Código» is offered.
        await CodeProjectsList.EnsureLoadedAsync(view.State);
        Render();
    }

    static async Task LoadSourcesAsync(View view, JsonNode? item)
    {
        var detail = Detail(item);
        detail.Sources = null;
        detail.SourcesError = null;
        detail.LoadingSources = true;
        var id = ProjectIndex.ProjectId(item);
        try
        {
            var data = await view.State.Calls.ReadAsync("sources", new JsonObject { ["project"] = ProjectIndex.Title(item), ["purpose"] = "archive" });
            // `sources` matches titles by substring: keep only this project's own assets.
            var assets = await view.State.Calls.ReadAsync("library", new JsonObject { ["project"] = ProjectIndex.Title(item) });
            var ids = J.Arr(assets).Where(a => J.S(a, "project_id") == id || J.Arr(a, "projects").Any(p => J.S(p, "id") == id))
                .Select(a => J.S(a, "id")).ToHashSet();
            detail.Sources = J.Arr(data, "sources").Concat(J.Arr(data, "offline"))
                .Where(s => ids.Contains(J.S(s, "asset_id"))).Select(J.Copy).ToList();
        }
        catch (EngineFailure failure) when (failure.Code == "unknown_project") { detail.Sources = []; }
        catch (EngineFailure failure) { detail.SourcesError = LibraryKit.Explain(failure); }
        finally { detail.LoadingSources = false; }
        RenderBody();
    }

    static async Task LoadClipperAsync(JsonNode? item)
    {
        if (current is not { } view) return;
        var detail = Detail(item);
        detail.LoadingClipper = true;
        try
        {
            detail.Clipper = J.Copy(await view.State.Calls.ReadAsync("clipper_project_status", new JsonObject { ["project_id"] = ProjectIndex.ProjectId(item) }));
        }
        catch (EngineFailure failure) { detail.ClipperError = LibraryKit.Explain(failure); }
        finally { detail.LoadingClipper = false; }
        RenderBody();
    }

    // ----- Writes: one engine call, then the list again -----

    static async Task<bool> WriteAsync(string method, JsonObject parameters, string? done = null)
    {
        if (current is not { } view) return false;
        busy = true;
        try
        {
            await view.State.Calls.WriteAsync(method, parameters);
            if (done is not null) notice = (BannerTone.Success, done);
            return true;
        }
        catch (EngineFailure failure)
        {
            notice = (BannerTone.Danger, ProjectIndex.Explain(failure.Code, failure.Message));
            return false;
        }
        finally
        {
            busy = false;
            await ReloadAsync();
        }
    }

    static Task PinAsync(JsonNode? item, bool pinned) =>
        WriteAsync("pin_project", new JsonObject { ["key"] = ProjectIndex.Key(item), ["pinned"] = pinned },
            pinned ? Loc.T("Fijado: aparecerá primero al escribir un proyecto") : Loc.T("Ya no está fijado"));

    static Task TouchAsync(JsonNode? item) => WriteAsync("touch_project", new JsonObject { ["key"] = ProjectIndex.Key(item) });

    static async Task RenameAsync(JsonNode? item, string title)
    {
        var previous = ProjectIndex.Title(item);
        if (await WriteAsync("rename_project", new JsonObject { ["key"] = ProjectIndex.Key(item), ["title"] = title },
                Loc.T("Proyecto renombrado; las copias anteriores conservan sus carpetas"))
            && current is { } view && view.State.Project == previous)
            view.State.Project = title;
    }

    static Task SetKeyAsync(JsonNode? item, string key) =>
        WriteAsync("project_key_set", new JsonObject { ["project_id"] = ProjectIndex.ProjectId(item), ["key"] = key }, Loc.F("Clave de la suite: {0}", key));

    static Task SetStateAsync(JsonNode? item, string state) =>
        WriteAsync("set_project_state", new JsonObject { ["project_id"] = ProjectIndex.ProjectId(item), ["state"] = state });

    /// <summary>The person confirms two projects are one work (a re-recording); it moves no media.</summary>
    static async Task LinkAsync(JsonNode? item, string otherId, bool linked)
    {
        linking = otherId;
        RenderBody();
        try
        {
            await WriteAsync("closure_link", new JsonObject { ["project_id"] = ProjectIndex.ProjectId(item), ["other_id"] = otherId, ["linked"] = linked },
                linked ? Loc.T("Proyectos vinculados; no se movió media") : Loc.T("Proyectos desvinculados; no se movió media"));
        }
        finally { linking = ""; RenderBody(); }
    }
}

/// <summary>
/// Small pieces Biblioteca's pages share: the remembered preferences, menus, segmented pickers, dialogs and the
/// Explorer. Everything visual comes from Nu9ve.WinUI and Nuun.Ui; these only assemble them.
/// </summary>
static class LibraryKit
{
    public static string NoEngine => Loc.T("Sin el motor de nüün no hay nada que mostrar aquí: Biblioteca lee el catálogo de este equipo, nunca datos de ejemplo.");
    public static string ClosureNotOnWindows => Loc.T("No en este PC: el motor no declara el cierre (con Clipper configurado, sólo en macOS)");
    public static string ClosureNotOnWindowsLong => Loc.T("Completar y liberar no está disponible en este PC: el motor de Windows sólo cierra proyectos sin Clipper configurado, porque la exclusión de Clipper existe sólo en macOS (windows-parity §8).");

    static LibraryPreferences? preferences;
    public static LibraryPreferences Preferences => preferences ??= LibraryPreferences.Parse(Storage.Read(LibraryPreferences.FileName));
    public static void SavePreferences() => Storage.Write(LibraryPreferences.FileName, Preferences.Serialize());

    public static string Explain(EngineFailure failure) => EngineWrites.Explain(failure);

    /// <summary>A read whose failure only leaves a piece out (names, keys): null instead of an error.</summary>
    public static async Task<JsonNode?> TryReadAsync(AppState state, string method, JsonObject? parameters = null)
    {
        try { return J.Copy(await state.Calls.ReadAsync(method, parameters)); }
        catch (EngineFailure) { return null; }
    }

    public static string FamilyLabel(string raw) => raw switch
    {
        "sony" => "Sony", "h6" => "Zoom H6", "gopro" => "GoPro", "dji" => "DJI", "insta360" => "Insta360", "canon" => "Canon", "stalker" => "Stalker",
        _ => raw,
    };

    /// <summary>A segmented choice: one pill per option, the chosen one selected.</summary>
    public static StackPanel Segmented(string name, (string Key, string Title)[] options, string chosen, Action<string> choose)
    {
        var row = UI.Row(Space.S4);
        foreach (var (key, title) in options) row.Children.Add(UI.Toggle(title, key == chosen, () => choose(key)));
        AutomationProperties.SetName(row, name);
        return row;
    }

    /// <summary>A button with a menu built when it opens, so it always reflects the current state.</summary>
    public static NuButton MenuButton(string? text, string glyph, string name, Action<MenuFlyout> fill)
    {
        var button = text is null ? new NuButton { Content = UI.Icon(glyph, 14) } : UI.Button(text, glyph: glyph);
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        var flyout = new MenuFlyout();
        flyout.Opening += (_, _) => { flyout.Items.Clear(); fill(flyout); };
        // A placeholder, so the flyout opens; Opening replaces it.
        flyout.Items.Add(new MenuFlyoutItem { Text = name });
        button.Flyout = flyout;
        return button;
    }

    public static MenuFlyoutItem Item(string text, Action? click, string? glyph = null, bool enabled = true)
    {
        var item = new MenuFlyoutItem { Text = text, IsEnabled = enabled && click is not null };
        if (glyph is not null) item.Icon = new FontIcon { Glyph = glyph };
        if (click is not null) item.Click += (_, _) => click();
        return item;
    }

    /// <summary>What Windows cannot do yet: disabled, with the reason where the shortcut text goes.</summary>
    public static MenuFlyoutItem Unavailable(string text, string glyph, string reason)
    {
        var item = Item(text, null, glyph, enabled: false);
        item.KeyboardAcceleratorTextOverride = reason;
        AutomationProperties.SetHelpText(item, reason);
        return item;
    }

    public static NuButton IconButton(string glyph, string name, Action click)
    {
        var button = new NuButton { Content = UI.Icon(glyph, 14) };
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        button.Click += (_, _) => click();
        return button;
    }

    /// <summary>«Mostrar en el Explorador»: the file or folder selected in its parent.</summary>
    public static void Reveal(string path)
    {
        if (string.IsNullOrEmpty(path)) return;
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = false }); }
        catch (System.ComponentModel.Win32Exception) { }
    }

    /// <summary>Opens an http(s) URL in the default browser; anything else is refused.</summary>
    public static bool OpenUrl(string url)
    {
        if (!Tray.IsWebUrl(url)) return false;
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); return true; }
        catch (System.ComponentModel.Win32Exception) { return false; }
    }

    /// <summary>A dialog with the app's theme. True when the primary button was chosen.</summary>
    public static async Task<bool> AskAsync(MainWindow shell, string title, UIElement content, string primary, string? close = null,
        bool destructive = false, Func<bool>? canPrimary = null)
    {
        var dialog = new SkinDialog(shell.Content.XamlRoot)
        {
            Title = title, Content = content, PrimaryButtonText = primary, CloseButtonText = close ?? Loc.T("Cancelar"),
            // A destructive action is never the default: Enter does not confirm it (SkinDialog.ConfirmAsync).
            DefaultButton = destructive ? ContentDialogButton.Close : ContentDialogButton.Primary,
        };
        if (destructive)
        {
            var style = new Style(typeof(Button));
            style.Setters.Add(new Setter(Control.ForegroundProperty, ThemeService.Current.Brush("danger")));
            dialog.PrimaryButtonStyle = style;
        }
        if (canPrimary is not null) dialog.IsPrimaryButtonEnabled = canPrimary();
        // Only one dialog at a time: a second one answers None.
        try { return await dialog.ShowSafelyAsync() == ContentDialogResult.Primary; }
        catch (System.Runtime.InteropServices.COMException) { return false; }
    }

    /// <summary>The picker owner for an unpackaged WinUI window.</summary>
    public static void Own(object picker, MainWindow shell) =>
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(shell));

    public static ProgressRing Spinner(double size = 14) => new() { IsActive = true, Width = size, Height = size };

    /// <summary>
    /// A page that scrolls, with an <see cref="ActionFooter"/> fixed under it. The footer draws its own floating
    /// surface, so it does not go through PageScaffold's footer panel (that would be a panel inside a panel).
    /// </summary>
    public static Grid Page(UIElement content, UIElement footer)
    {
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var page = PageScaffold.Build(content, maxWidth: 1180);
        grid.Children.Add(page);
        Grid.SetRow((FrameworkElement)footer, 1);
        grid.Children.Add(footer);
        return grid;
    }
}
