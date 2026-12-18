using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Disks;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Core.Shell;
using Nuun.Pages.Disks;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// Biblioteca → Discos (DisksView.swift): what fills each disk and what already has a copy, by Seguridad or Contenido,
/// from the engine's own analysis (`storage_overview`, `storage_tree`). The page only reads; its sheets — Acumulados,
/// Copiar al otro disco and Revisar liberación — open over it, each with its own review before anything moves.
/// </summary>
public static class DisksPage
{
    sealed record View(AppState State, MainWindow Shell, Border Content, Border Footer);
    static View? current;

    public static UIElement Build(AppState state, MainWindow shell)
    {
        // A `nuun://show?view=disks&target=…` opens on the disk and folder it asked for, once.
        if (shell.TakeDiskRequest() is { } asked) DisksModel.Open(asked.Target, asked.Path, state);
        var content = new Border();
        var footer = new Border();
        var view = new View(state, shell, content, footer);
        var grid = Frame(content, footer);
        void OnChanged() { if (current == view) Render(); }
        void OnRun() { if (current == view && DisksModel.Screen == DisksScreen.Map) view.Footer.Child = Footer(view); }
        grid.Loaded += (_, _) =>
        {
            current = view;
            DisksModel.Changed += OnChanged;
            DisksModel.RunChanged += OnRun;
            Render();
            if (state.Calls.IsLive && !DisksModel.Loaded) _ = DisksModel.LoadAsync(state);
            else if (state.Calls.IsLive && DisksModel.Screen == DisksScreen.Map) _ = DisksModel.LoadAsync(state);
        };
        grid.Unloaded += (_, _) =>
        {
            DisksModel.Changed -= OnChanged;
            DisksModel.RunChanged -= OnRun;
            if (current == view) current = null;
        };
        current = view;
        Render();
        return grid;
    }

    /// <summary>A page that scrolls with its footer fixed under it; the content and the footer are drawn again in place.</summary>
    static Grid Frame(Border content, Border footer)
    {
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var column = new Border { Child = content, MaxWidth = 1180, HorizontalAlignment = HorizontalAlignment.Left };
        var scroll = new ScrollViewer { Content = column, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        grid.Children.Add(scroll);
        Grid.SetRow(footer, 1);
        grid.Children.Add(footer);
        grid.SizeChanged += (_, e) =>
        {
            var gutter = WindowLayout.Gutter(e.NewSize.Width);
            column.Padding = new Thickness(gutter, Space.S8, gutter, Space.S24);
            column.Width = Math.Min(1180, Math.Max(0, e.NewSize.Width));
            footer.Padding = new Thickness(gutter * 0.5, 0, gutter * 0.5, gutter * 0.5);
        };
        return grid;
    }

    static void Render()
    {
        if (current is not { } view) return;
        var (content, footer) = DisksModel.Screen switch
        {
            DisksScreen.Accumulations => AccumulationsView.Build(view.State, view.Shell),
            DisksScreen.Copy => WorkCopyView.Build(view.State, view.Shell),
            DisksScreen.Release => ReleaseView.Build(view.State, view.Shell),
            _ => Map(view),
        };
        view.Content.Child = content;
        view.Footer.Child = footer;
    }

    /// <summary>Opens a sheet of Discos over the map (from Código, Inicio or the map itself).</summary>
    public static void Show(MainWindow shell, DisksScreen screen)
    {
        DisksModel.Screen = screen;
        shell.ShowLibrary("disks");
        DisksModel.Notify();
    }

    /// <summary>
    /// Código's «Limpiar builds viejas…» (46ccdfa): the same reviewed plan as Acumulados, with only this repo's old builds
    /// (every build of a folder but the newest). The review opens in Acumulados; nothing moves before it.
    /// </summary>
    public static void ReviewOldBuilds(AppState state, MainWindow shell, IReadOnlyList<string> ids)
    {
        if (ids.Count == 0) return;
        Show(shell, DisksScreen.Accumulations);
        _ = AccumulationsView.PlanAsync(state, shell, "previous_builds", ids);
    }

    // ----- The map -----

    static (UIElement Content, UIElement? Footer) Map(View view)
    {
        var state = view.State;
        var shell = view.Shell;
        var copy = UI.Button(Loc.T("Copiar al otro disco…"), () => Show(shell, DisksScreen.Copy), glyph: "\uE8C8");
        ToolTipService.SetToolTip(copy, Loc.T("Copia verificada entre dos discos de trabajo, con recibo. No borra nada."));
        var add = UI.Button(Loc.T("Añadir carpeta…"), () => _ = DisksModel.AddFolderAsync(state, shell), glyph: "\uE8F4");
        ToolTipService.SetToolTip(add, Loc.T("Una carpeta o un disco para ver qué ocupa. Nunca se usa como destino."));
        var piles = UI.Button(Loc.T("Acumulados…"), () => Show(shell, DisksScreen.Accumulations), glyph: "\uE7B8");
        ToolTipService.SetToolTip(piles, Loc.T("Builds, dependencias, cachés y respaldos que se acumulan. Sólo lee."));
        foreach (var button in new[] { copy, add, piles }) button.IsEnabled = state.Calls.IsLive;
        var column = UI.Column(Space.S12,
            PageHeader.Build(Loc.T("Discos"), Loc.T("Qué ocupa cada disco y qué ya tiene copia. Esta vista sólo lee: no borra ni mueve nada."), copy, add, piles));

        if (!state.Calls.IsLive)
        {
            column.Children.Add(Banner.Build(BannerTone.Info, Loc.T("La maqueta no analiza discos: el mapa de lo que ocupa cada carpeta sale del motor.")));
            foreach (var volume in state.Snapshot.Volumes) column.Children.Add(HomeView.Disk(volume));
            if (state.Snapshot.Volumes.Count == 0) column.Children.Add(EmptyState.Build(Glyphs.Disk, Loc.T("Sin discos registrados.")));
            return (column, null);
        }
        if (DisksModel.Error.Length > 0)
            column.Children.Add(Banner.Build(BannerTone.Warning, DisksModel.Error, () => { DisksModel.Error = ""; DisksModel.Notify(); }));
        if (!DisksModel.Loaded)
        {
            column.Children.Add(Loading(Loc.T("Leyendo los discos…")));
            return (column, null);
        }
        var targets = DisksModel.Targets;
        if (targets.Count == 0 || DisksModel.Target is not { } target)
        {
            var settings = UI.Button(Loc.T("Ajustes"), () => shell.OpenSettings("disks"));
            settings.HorizontalAlignment = HorizontalAlignment.Center;
            column.Children.Add(UI.Column(0, EmptyState.Build(Glyphs.Disk, Loc.T("Registra tus discos en Ajustes o añade una carpeta para ver qué ocupa.")), settings));
            return (column, Footer(view));
        }

        column.Children.Add(DiskViews.TargetStrip(targets, DisksModel.TargetId, id => DisksModel.Select(id, reload: true, state)));
        if (DiskTargets.Indexed(target) && DisksModel.Tree is { } tree)
        {
            var lens = DisksModel.Lens;
            column.Children.Add(DiskViews.Summary(target, lens));
            if (DiskTargets.Role(target) != "archive" && !DiskTargets.ArchiveReady(targets))
                column.Children.Add(UI.Row(Space.S4, UI.Icon("\uE9CE", 12, "muted"),
                    UI.Text(Loc.T("Conecta y analiza tu disco de respaldo para saber qué ya tiene copia."), TextRole.Muted, 12)));
            column.Children.Add(Navigation(view, target));

            var rows = DiskRow.Of(tree);
            var detail = new Border();
            var accumulations = DisksModel.Accumulations;
            void Focus(DiskRow? row)
            {
                DisksModel.Selection = row?.Id;
                detail.Child = DiskViews.Detail(target, tree, row, DisksModel.FolderPath, accumulations, () => Show(shell, DisksScreen.Accumulations));
                view.Footer.Child = Footer(view);
            }
            void Act(DiskRow row)
            {
                if (row.IsFolder && !row.Opaque) DisksModel.Open(state, row.Id);
                else { Focus(row); DisksModel.Notify(); }
            }
            var map = DiskViews.Treemap(rows, J.D(tree, "rest"), lens, DisksModel.Selection,
                row => row.IsFolder ? DiskTargets.Accumulated(target, accumulations, row.Id).Bytes : 0, Act);
            var table = DiskViews.Table(rows, DisksModel.Selection, Focus, row => DisksModel.Open(state, row.Id), () => DisksModel.Notify());
            column.Children.Add(map);
            column.Children.Add(table);
            detail.Child = DiskViews.Detail(target, tree, rows.FirstOrDefault(r => r.Id == DisksModel.Selection), DisksModel.FolderPath, accumulations,
                () => Show(shell, DisksScreen.Accumulations));
            column.Children.Add(detail);
        }
        else if (DiskTargets.Indexed(target))
        {
            column.Children.Add(Loading(Loc.T("Leyendo las carpetas…")));
        }
        else
        {
            column.Children.Add(NotIndexed(view, target));
        }
        return (column, Footer(view));
    }

    /// <summary>A disk nobody analyzed, or away: what analyzing reads, and the button when it is here.</summary>
    static UIElement NotIndexed(View view, JsonNode target)
    {
        var name = DiskTargets.Name(target);
        var online = DiskTargets.Online(target);
        var title = online ? Loc.F("{0} aún no se ha analizado", name) : Loc.F("{0} está desconectado", name);
        var detail = J.B(target, "builtin")
            ? Loc.T("Se leen sólo nombres, tamaños y fechas. No se abre ningún archivo. Puede tardar varios minutos.")
            : online ? Loc.T("Se leen sólo nombres, tamaños y fechas. No se abre ningún archivo.")
            : Loc.T("Conéctalo para analizarlo. Después podrás consultarlo aunque esté guardado.");
        var column = UI.Column(0, EmptyState.Build(Glyphs.Disk, $"{title}. {detail}"));
        if (online)
        {
            var analyze = UI.Button(Loc.T("Analizar"), () => DisksModel.Analyze(view.State, view.Shell), prominent: true, glyph: Glyphs.Refresh);
            analyze.HorizontalAlignment = HorizontalAlignment.Center;
            analyze.IsEnabled = !DisksModel.StorageRunning && !DisksModel.AnalysisRunning;
            column.Children.Add(analyze);
        }
        return column;
    }

    /// <summary>The crumbs from the disk to the folder on screen, and «Ver por».</summary>
    static UIElement Navigation(View view, JsonNode target)
    {
        var state = view.State;
        var crumbs = UI.Row(Space.S4);
        crumbs.Children.Add(Link(DiskTargets.Name(target), () => DisksModel.Open(state, "")));
        foreach (var (name, path) in DiskTargets.Crumbs(DisksModel.FolderPath))
        {
            crumbs.Children.Add(UI.Icon("\uE76C", 10, "muted"));
            crumbs.Children.Add(Link(name, () => DisksModel.Open(state, path)));
        }
        var scroll = new ScrollViewer
        {
            Content = crumbs, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled,
        };
        var lens = LibraryKit.Segmented(Loc.T("Ver por"),
            [(DiskClasses.Safety, DiskClasses.LensTitle(DiskClasses.Safety)), (DiskClasses.Content, DiskClasses.LensTitle(DiskClasses.Content))],
            DisksModel.Lens, key => DisksModel.Lens = key);
        ToolTipService.SetToolTip(lens, Loc.T("Ver por"));
        return UI.Columns((scroll, new GridLength(1, GridUnitType.Star)), (lens, GridLength.Auto));
    }

    static HyperlinkButton Link(string text, Action click)
    {
        var link = new HyperlinkButton { Content = text, Padding = new Thickness(2, 0, 2, 0) };
        link.Click += (_, _) => click();
        return link;
    }

    /// <summary>
    /// The footer (`DisksView.footer`): the run with its Cancelar; otherwise Olvidar carpeta, Analizar and Mostrar en el
    /// Explorador; Respaldar… and Revisar liberación… on a work disk's folder; Comprobar against the backup.
    /// </summary>
    static UIElement? Footer(View view)
    {
        var state = view.State;
        var shell = view.Shell;
        if (!state.Calls.IsLive) return null;
        var target = DisksModel.Target;
        var online = DiskTargets.Online(target);
        var indexed = DiskTargets.Indexed(target);
        var role = DiskTargets.Role(target);
        var path = DisksModel.ActionPath;
        var left = UI.Row(Space.S8);
        var right = UI.Row(Space.S8);
        if (DisksModel.Run is { } run)
        {
            left.Children.Add(LibraryKit.Spinner());
            var label = UI.Text(DiskTargets.RunLabel(run, DisksModel.Targets), TextRole.Muted, 12);
            label.TextTrimming = TextTrimming.CharacterEllipsis;
            left.Children.Add(label);
            if (DisksModel.OwnsRun) left.Children.Add(UI.Button(Loc.T("Cancelar"), DisksModel.Cancel));
        }
        else if (DisksModel.AccumulationsRunning)
        {
            left.Children.Add(LibraryKit.Spinner());
            left.Children.Add(UI.Text(Loc.T("Buscando acumulados…"), TextRole.Muted, 12));
        }
        else if (target is { } shown)
        {
            if (J.B(shown, "observed") && !J.B(shown, "builtin"))
            {
                var id = DiskTargets.Id(shown);
                left.Children.Add(UI.Button(Loc.T("Olvidar carpeta"), () => _ = ForgetAsync(state, shell, shown, id)));
            }
            // Not indexed and online, the page itself offers «Analizar».
            if (indexed || !online)
            {
                var analyze = UI.Button(Loc.T("Analizar"), () => DisksModel.Analyze(state, shell), glyph: Glyphs.Refresh);
                ToolTipService.SetToolTip(analyze, online
                    ? Loc.T("Vuelve a medir este disco y busca acumulados. Sólo lee nombres, tamaños y fechas; no abre archivos.")
                    : Loc.T("Busca acumulados. El disco está desconectado: su mapa queda como está."));
                left.Children.Add(analyze);
            }
            if (indexed)
            {
                var reveal = UI.Button(Loc.T("Mostrar en el Explorador"), () => DisksModel.Reveal(path), glyph: Glyphs.Folder);
                reveal.IsEnabled = online;
                left.Children.Add(reveal);
            }
        }
        if (target is { } work && role == "work" && path.Length > 0 && indexed)
        {
            var backup = UI.Button(Loc.T("Respaldar…"), () => Backup(state, shell, work, path));
            var release = UI.Button(Loc.T("Revisar liberación…"), () => ReleaseView.Open(state, shell, work, path));
            backup.IsEnabled = release.IsEnabled = online && !state.Busy;
            ToolTipService.SetToolTip(backup, Loc.T("Abre Ingreso con esta carpeta como fuente: se respalda y se conserva."));
            right.Children.Add(backup);
            right.Children.Add(release);
        }
        if (target is not null && indexed && role != "archive")
        {
            var ready = DiskTargets.ArchiveReady(DisksModel.Targets);
            var compare = UI.Button(Loc.T("Comprobar"), () => DisksModel.Compare(state, shell), prominent: true, glyph: "\uEA18");
            compare.IsEnabled = online && !DisksModel.StorageRunning && !state.Busy && ready;
            ToolTipService.SetToolTip(compare, ready
                ? Loc.T("Lee el contenido y lo compara con el respaldo; en una carpeta grande puede tardar horas. No modifica nada.")
                : Loc.T("Conecta y analiza el disco de respaldo para comparar."));
            right.Children.Add(compare);
        }
        if (left.Children.Count == 0 && right.Children.Count == 0) return null;
        var row = UI.Columns((left, new GridLength(1, GridUnitType.Star)), (right, GridLength.Auto));
        return UI.Surface(SurfaceKind.Panel, row, Space.S12);
    }

    static async Task ForgetAsync(AppState state, MainWindow shell, JsonNode target, string id)
    {
        if (!await SkinDialog.ConfirmAsync(shell.Content.XamlRoot, Loc.T("Olvidar carpeta"),
                Loc.F("{0} deja de aparecer en Discos y su análisis se descarta. No se borra nada de la carpeta.", DiskTargets.Name(target)), Loc.T("Olvidar")))
            return;
        await DisksModel.ForgetFolderAsync(state, id);
    }

    /// <summary>
    /// «Respaldar…» (`archiveAuditFolder`): the folder of the work disk as an ingest source, with its name as the project,
    /// without cleanup and without another copy for editing. The plan is reviewed in Ingreso, as always.
    /// </summary>
    static void Backup(AppState state, MainWindow shell, JsonNode target, string path)
    {
        var full = DiskTargets.FullPath(target, path);
        state.UseFolder(full);
        if (state.Source is null) return;
        state.Project = DiskTargets.LastPart(path);
        state.SetCopyChoice("none");
        shell.Navigate("ingest");
    }

    static StackPanel Loading(string text) => UI.Row(Space.S8, LibraryKit.Spinner(16), UI.Text(text, TextRole.Muted, 12));
}
