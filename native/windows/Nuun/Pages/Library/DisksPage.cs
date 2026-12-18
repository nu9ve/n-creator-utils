using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Shell;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Shell;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// Biblioteca → Discos (Mac `StorageView`): what fills each registered disk, folder by folder, from the engine's own
/// analysis (`storage_overview`, `storage_tree`). A disk nobody analyzed yet shows only what the file system says —
/// used and free — and never invented shares. «Registrar destino…» adds a disk to the catalog.
/// </summary>
public static class DisksPage
{
    static string? target;
    static string? path;
    static IReadOnlyList<StorageTarget>? overview;

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var body = UI.Column(Space.S12);
        var refresh = UI.Button("Actualizar", () => _ = LoadAsync(state, shell, body, reload: true), glyph: Glyphs.Refresh);
        var register = UI.Button("Registrar destino…", () => _ = RegisterAsync(state, shell), glyph: Glyphs.Add);
        register.IsEnabled = state.RustBinary is not null;
        if (!register.IsEnabled) ToolTipService.SetToolTip(register, "Hace falta el motor junto a la app para registrar un disco");
        var column = UI.Column(Space.S12, PageHeader.Build("Discos", "Qué ocupa cada disco y cada carpeta", refresh, register), body);
        if (!state.Calls.IsLive) Fixture(state, body);
        else _ = LoadAsync(state, shell, body, reload: overview is null);
        return PageScaffold.Build(column, null, 1180);
    }

    /// <summary>The maqueta has no analysis: the disks and their totals, and why there is no map.</summary>
    static void Fixture(AppState state, StackPanel body)
    {
        body.Children.Clear();
        body.Children.Add(Banner.Build(BannerTone.Info, "La maqueta no analiza discos: el mapa de lo que ocupa cada carpeta sale del motor."));
        foreach (var volume in state.Snapshot.Volumes) body.Children.Add(HomeView.Disk(volume));
        if (state.Snapshot.Volumes.Count == 0) body.Children.Add(EmptyState.Build(Glyphs.Disk, "Sin discos registrados."));
    }

    static async Task LoadAsync(AppState state, MainWindow shell, StackPanel body, bool reload)
    {
        if (reload || overview is null)
        {
            body.Children.Clear();
            body.Children.Add(Loading("Leyendo los discos…"));
            try { overview = StorageTarget.ParseOverview(await state.Calls.ReadAsync("storage_overview")); }
            catch (EngineFailure failure)
            {
                body.Children.Clear();
                body.Children.Add(Banner.Build(BannerTone.Danger, EngineWrites.Explain(failure)));
                return;
            }
        }
        var targets = overview ?? [];
        if (target is null || targets.All(t => t.Id != target))
        {
            target = (targets.FirstOrDefault(t => t.Online && t.Indexed) ?? targets.FirstOrDefault(t => t.Online) ?? targets.FirstOrDefault())?.Id;
            path = null;
        }
        body.Children.Clear();
        if (targets.Count == 0)
        {
            body.Children.Add(EmptyState.Build(Glyphs.Disk, "Sin discos registrados. «Registrar destino…» agrega uno al catálogo de este equipo."));
            return;
        }
        var picker = UI.Row(Space.S4);
        AutomationProperties.SetName(picker, "Discos");
        foreach (var item in targets)
        {
            var id = item.Id;
            var toggle = UI.Toggle(item.Name, id == target, () => { target = id; path = null; _ = LoadAsync(state, shell, body, reload: false); },
                item.Online ? Glyphs.Disk : Glyphs.DiskOff);
            ToolTipService.SetToolTip(toggle, $"{Role(item.Role)} · {(item.Online ? item.Root : "desconectado")}");
            picker.Children.Add(toggle);
        }
        body.Children.Add(new ScrollViewer { Content = picker, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollMode = ScrollMode.Disabled });

        var selected = targets.First(t => t.Id == target);
        var detail = UI.Column(Space.S12);
        body.Children.Add(detail);
        await Show(state, shell, body, detail, selected);
    }

    static async Task Show(AppState state, MainWindow shell, StackPanel body, StackPanel detail, StorageTarget disk)
    {
        detail.Children.Clear();
        detail.Children.Add(Summary(disk));
        if (!disk.Online)
        {
            detail.Children.Add(EmptyState.Build(Glyphs.DiskOff, $"{disk.Name} no está conectado. Conéctalo para ver qué ocupa."));
            return;
        }
        if (!disk.Indexed)
        {
            detail.Children.Add(SectionHeader.Build("Sin analizar"));
            var parts = new List<(string Name, double Bytes, string Role, string? Path)>();
            if (disk.FsUsed is { } used) parts.Add(("usado", used, "accent", null));
            if (disk.FsFree is { } free) parts.Add(("libre", free, "raised", null));
            if (parts.Count > 0) detail.Children.Add(Map(parts, _ => { }));
            detail.Children.Add(UI.Text("El sistema dice cuánto está usado y cuánto libre. Qué carpetas lo ocupan se sabe al analizar el disco: se lee cada carpeta, no se escribe nada.", TextRole.Muted, 12));
            detail.Children.Add(Analyze(state, shell, body, disk));
            return;
        }
        detail.Children.Add(Loading("Leyendo las carpetas…"));
        StorageTree tree;
        try
        {
            var parameters = new JsonObject { ["target"] = disk.Id };
            if (path is { Length: > 0 }) parameters["path"] = path;
            tree = StorageTree.Parse(await state.Calls.ReadAsync("storage_tree", parameters));
        }
        catch (EngineFailure failure) when (failure.Code == "unknown_path" && path is not null)
        {
            // The folder left the index (a new analysis): back to the disk's root.
            path = null;
            await Show(state, shell, body, detail, disk);
            return;
        }
        catch (EngineFailure failure)
        {
            detail.Children.RemoveAt(detail.Children.Count - 1);
            detail.Children.Add(Banner.Build(BannerTone.Danger, EngineWrites.Explain(failure)));
            return;
        }
        detail.Children.RemoveAt(detail.Children.Count - 1);

        var up = UI.Button("Subir", () => { path = tree.Parent; _ = Show(state, shell, body, detail, disk); }, glyph: Glyphs.Up);
        up.IsEnabled = tree.Parent is not null;
        var where = UI.Text(tree.Path.Length == 0 ? disk.Root : tree.Path, TextRole.Mono);
        where.TextTrimming = TextTrimming.CharacterEllipsis;
        where.VerticalAlignment = VerticalAlignment.Center;
        var crumbs = UI.Columns((up, GridLength.Auto), (where, new GridLength(1, GridUnitType.Star)),
            (UI.Text(Presentation.Bytes(tree.Allocated), TextRole.Muted, 12), GridLength.Auto));
        crumbs.ColumnSpacing = Space.S8;
        detail.Children.Add(crumbs);

        var shown = tree.Entries.Take(24).ToList();
        var parts2 = shown.Select(e => (e.Name, (double)e.Allocated, e.Folder ? RoleFor(e.Kind) : "raised", e.Folder ? e.Path : (string?)null)).ToList();
        var rest = tree.Rest + tree.Entries.Skip(24).Sum(e => e.Allocated);
        if (rest > 0) parts2.Add(("resto", rest, "raised", null));
        if (parts2.Count == 0)
        {
            detail.Children.Add(EmptyState.Build(Glyphs.Folder, "Carpeta vacía."));
            return;
        }
        detail.Children.Add(Map(parts2, folder => { path = folder; _ = Show(state, shell, body, detail, disk); }));
        detail.Children.Add(SectionHeader.Build("Contenido", tree.Entries.Count));
        var list = UI.Column(Space.S4);
        foreach (var entry in shown)
        {
            var name = UI.Text(entry.Name);
            name.TextTrimming = TextTrimming.CharacterEllipsis;
            var row = UI.Columns(
                (UI.Icon(entry.Folder ? Glyphs.Folder : "\uE7C3", 14, entry.Folder ? "accentText" : "muted"), new GridLength(22)),
                (name, new GridLength(1, GridUnitType.Star)),
                (UI.Text(FileState(entry.State), TextRole.Muted, 12), GridLength.Auto),
                (UI.Text(Presentation.Bytes(entry.Allocated), TextRole.Mono), new GridLength(90)));
            row.ColumnSpacing = Space.S8;
            if (entry.Folder)
            {
                var open = new NuButton { Content = row, HorizontalContentAlignment = HorizontalAlignment.Stretch, Padding = Space.Pad(Space.S8, Space.S4) };
                AutomationProperties.SetName(open, $"{entry.Name}, {Presentation.Bytes(entry.Allocated)}. Abrir carpeta");
                var folder = entry.Path;
                open.Click += (_, _) => { path = folder; _ = Show(state, shell, body, detail, disk); };
                list.Children.Add(open);
            }
            else
            {
                row.Padding = Space.Pad(Space.S8, Space.S4);
                list.Children.Add(row);
            }
        }
        detail.Children.Add(list);
        detail.Children.Add(Analyze(state, shell, body, disk));
    }

    static UIElement Summary(StorageTarget disk)
    {
        var facts = new List<string> { Role(disk.Role) };
        if (disk.FsTotal is { } total) facts.Add($"{Presentation.Bytes(total)} en total");
        if (disk.FsFree is { } free) facts.Add($"{Presentation.Bytes(free)} libres");
        if (disk.Indexed && disk.IndexedAt is { } at) facts.Add($"analizado {at[..Math.Min(16, at.Length)].Replace('T', ' ')}");
        return UI.Column(0, UI.Text(disk.Name, TextRole.Heading, 17), UI.Text(string.Join(" · ", facts), TextRole.Muted, 12));
    }

    /// <summary>
    /// «Analizar» (`storage_scan`): the engine walks the disk and keeps the index. Where this engine cannot yet (it says
    /// `not_ported` / `platform_unavailable`), the banner says so in words.
    /// </summary>
    static UIElement Analyze(AppState state, MainWindow shell, StackPanel body, StorageTarget disk)
    {
        var button = UI.Button(disk.Indexed ? "Analizar de nuevo" : "Analizar", null, prominent: !disk.Indexed, glyph: Glyphs.Refresh);
        button.HorizontalAlignment = HorizontalAlignment.Left;
        button.IsEnabled = state.Calls.IsLive && state.Operation is null;
        button.Click += async (_, _) =>
        {
            button.IsEnabled = false;
            var problem = await state.OperateAsync($"Analizando {disk.Name}…",
                () => state.Calls.WriteAsync("storage_scan", new JsonObject { ["target"] = disk.Id }), $"{disk.Name} analizado");
            if (problem is not null) state.Report(problem);
            else { path = null; await LoadAsync(state, shell, body, reload: true); }
            button.IsEnabled = true;
        };
        return button;
    }

    /// <summary>A file's copy state as the Mac list says it; an unknown state is shown as the engine wrote it.</summary>
    static string FileState(string? state) => state switch
    {
        null => "", "verified" => "verificado", "backed_up" or "backup" => "respaldado", "pending" => "pendiente", "copied" => "copiado", _ => state,
    };

    static StackPanel Loading(string text)
    {
        var ring = new ProgressRing { IsActive = true, Width = 16, Height = 16 };
        return UI.Row(Space.S8, ring, UI.Text(text, TextRole.Muted, 12));
    }

    static string Role(string role) => role switch
    {
        "archive" => "Respaldo", "work" => "Edición", "sound" => "Sonido", "builtin" or "system" => "Este equipo", _ => role,
    };

    /// <summary>A tile's role by what the folder holds; unknown kinds share the accent.</summary>
    static string RoleFor(string kind) => kind switch
    {
        "video" => "accent", "photo" or "image" => "info", "audio" => "success", "project" or "document" => "warning", _ => "accent",
    };

    /// <summary>Squarified treemap (Nu9ve.Shell.Treemap, ported from Swift). Tiles carry name and size for Narrator; folders open.</summary>
    static UIElement Map(IReadOnlyList<(string Name, double Bytes, string Role, string? Path)> parts, Action<string> open)
    {
        const double height = 200;
        var canvas = new Canvas { Height = height };
        AutomationProperties.SetName(canvas, "Mapa de lo que ocupa");
        void Draw(double width)
        {
            canvas.Children.Clear();
            if (width <= 0) return;
            var rects = Treemap.Layout(parts.Select(p => Math.Max(p.Bytes, 0)).ToArray(), new Treemap.Rect(0, 0, width, height));
            for (var i = 0; i < parts.Count; i++)
            {
                var r = rects[i];
                if (r.Width < 1 || r.Height < 1) continue;
                var part = parts[i];
                var tile = new Border
                {
                    Width = Math.Max(0, r.Width - 2), Height = Math.Max(0, r.Height - 2),
                    Background = ThemeService.Current.Brush(part.Role),
                    CornerRadius = new CornerRadius(Math.Min(4, ThemeService.Current.Roles.Skin.ControlRadius())),
                    Padding = new Thickness(6, 4, 6, 4),
                };
                if (r.Width > 70 && r.Height > 34)
                {
                    // Black or white, whichever reads on this tile's fill (theme §3 step 5).
                    var fill = ThemeService.Current.Roles.ByName()[part.Role];
                    var ink = ThemeService.NewBrush(fill.OnColor);
                    tile.Child = UI.Column(0,
                        new TextBlock { Text = part.Name, Foreground = ink, FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis },
                        new TextBlock { Text = Presentation.Bytes((long)part.Bytes), Foreground = ink, FontSize = 11 });
                }
                AutomationProperties.SetName(tile, $"{part.Name}: {Presentation.Bytes((long)part.Bytes)}");
                ToolTipService.SetToolTip(tile, $"{part.Name} · {Presentation.Bytes((long)part.Bytes)}");
                if (part.Path is { } folder)
                {
                    tile.IsTabStop = false;
                    tile.Tapped += (_, _) => open(folder);
                    tile.PointerEntered += (_, _) => tile.Opacity = 0.85;
                    tile.PointerExited += (_, _) => tile.Opacity = 1;
                }
                Canvas.SetLeft(tile, r.X);
                Canvas.SetTop(tile, r.Y);
                canvas.Children.Add(tile);
            }
        }
        canvas.SizeChanged += (_, e) => Draw(e.NewSize.Width);
        return canvas;
    }

    /// <summary>
    /// Registers a disk or folder as a destination on this PC (`register_volume`). Configuration only (the catalog):
    /// nothing on the disk is read or written. External disks by default; an internal folder needs an explicit check.
    /// </summary>
    public static async Task RegisterAsync(AppState state, MainWindow shell)
    {
        var root = new TextBox { PlaceholderText = "E:\\", Width = 260 };
        AutomationProperties.SetName(root, "Carpeta raíz del destino");
        var pick = UI.Button("Elegir…", () => _ = PickFolderAsync(shell, root), glyph: Glyphs.Folder);
        var name = new TextBox { PlaceholderText = "MEDIA9", Width = 260, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(name, "Nombre del destino");
        var role = new ComboBox { Width = 260, HorizontalAlignment = HorizontalAlignment.Left, Items = { "Archivo (respaldo)", "Trabajo (copia para editar)" } };
        role.SelectedIndex = 0;
        AutomationProperties.SetName(role, "Papel del destino");
        var prefix = new TextBox { PlaceholderText = "001_raw · 001_proyectos", Width = 260, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(prefix, "Carpeta dentro del disco");
        var local = new CheckBox { Content = "Es una carpeta interna (no un disco externo)" };
        var message = UI.Colored("", "danger", 12);
        var form = UI.Column(Space.S8,
            UI.Text("Sólo se guarda en el catálogo de este equipo: no se lee ni se escribe nada en el disco.", TextRole.Muted, 12),
            UI.Row(Space.S8, root, pick), name, role, prefix, local, message);
        var dialog = new SkinDialog(shell.Content.XamlRoot) { Title = "Registrar destino", Content = form, PrimaryButtonText = "Registrar" };
        dialog.PrimaryButtonClick += async (_, e) =>
        {
            var deferral = e.GetDeferral();
            try
            {
                var problem = await state.RegisterDestinationAsync(name.Text.Trim(), role.SelectedIndex == 1 ? "work" : "archive",
                    root.Text.Trim(), prefix.Text, local.IsChecked == true);
                if (problem is not null) { message.Text = problem; e.Cancel = true; }
            }
            finally { deferral.Complete(); }
        };
        if (await dialog.ShowSafelyAsync() == ContentDialogResult.Primary)
        {
            overview = null;
            shell.ShowLibrary("disks");
        }
    }

    static async Task PickFolderAsync(Window owner, TextBox target)
    {
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add("*");
        // Unpackaged WinUI: the picker needs its owner window.
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(owner));
        if (await picker.PickSingleFolderAsync() is { } folder) target.Text = folder.Path;
    }
}
