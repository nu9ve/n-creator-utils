using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Localization;
using Nuun.Core.Shell;
using Nuun.Pages.Library;
using Nuun.Settings;
using Nuun.Ui;

namespace Nuun.Pages;

/// <summary>
/// Biblioteca: six subtabs in the Mac's order (`LibrarySection`): Proyectos, Archivos, Bandeja, Discos, Controladores,
/// Actividad. The row of subtabs stays on top; each subpage brings its own header and scroll (PageScaffold), so this
/// container adds no title of its own. The last subtab is remembered between launches.
/// </summary>
public static class LibraryView
{
    public static readonly (string Id, string Label, string Glyph, string? Shortcut)[] Sections =
    [
        ("projects", "Proyectos", Glyphs.Library, null),
        ("files", "Archivos", Glyphs.Folder, "view.files"),
        ("tray", "Bandeja", "\uE7B8", null),
        ("disks", "Discos", Glyphs.Disk, "view.disks"),
        ("controllers", "Controladores", Glyphs.Controllers, null),
        ("activity", "Actividad", "\uE81C", "view.activity"),
    ];

    /// <summary>The subtab on screen. <see cref="MainWindow.ShowLibrary"/> sets it.</summary>
    public static string Section
    {
        get => Sections.Any(s => s.Id == AppPreferences.LibrarySection) ? AppPreferences.LibrarySection : "projects";
        set { if (Sections.Any(s => s.Id == value)) AppPreferences.LibrarySection = value; }
    }

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var section = Section;
        var tabs = UI.Row(Space.S4);
        AutomationProperties.SetName(tabs, Loc.T("Secciones de Biblioteca"));
        foreach (var (id, label, glyph, shortcut) in Sections)
        {
            var toggle = UI.Toggle(Loc.T(label), section == id, () => shell.ShowLibrary(id), glyph, shortcut);
            toggle.Tag = id;
            tabs.Children.Add(toggle);
        }
        var bar = new ScrollViewer
        {
            Content = tabs, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Enabled, VerticalScrollMode = ScrollMode.Disabled,
        };
        UIElement page = section switch
        {
            "files" => FilesPage.Build(state, shell),
            "tray" => TrayPage.Build(state, shell),
            "disks" => DisksPage.Build(state, shell),
            "controllers" => ControllersPage.Build(state, shell),
            "activity" => ActivityPage.Build(state, shell),
            _ => ProjectsPage.Build(state, shell),
        };
        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.Children.Add(bar);
        Grid.SetRow((FrameworkElement)page, 1);
        grid.Children.Add(page);
        grid.SizeChanged += (_, e) =>
        {
            var gutter = WindowLayout.Gutter(e.NewSize.Width);
            bar.Padding = new Thickness(gutter, Space.S8, gutter, Space.S4);
        };
        return grid;
    }
}
