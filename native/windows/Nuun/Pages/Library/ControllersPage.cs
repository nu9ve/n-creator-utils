using Microsoft.UI.Xaml;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// Biblioteca → Controladores (Mac `ControllersView`): the suite's controllers and their profiles come from the nu9ve
/// agent, which does not run on Windows yet. The page says so instead of showing an empty list that looks broken.
/// </summary>
public static class ControllersPage
{
    public static UIElement Build(AppState state, MainWindow shell)
    {
        var settings = UI.Button(Loc.T("Ver Suite en Ajustes"), () => shell.OpenSettings("suite"), glyph: Glyphs.Suite);
        settings.HorizontalAlignment = HorizontalAlignment.Center;
        var column = UI.Column(Space.S16,
            PageHeader.Build(Loc.T("Controladores"), Loc.T("Mandos y superficies de la suite nu9ve, con sus perfiles")),
            EmptyState.Build(Glyphs.Controllers,
                Loc.T("Los controladores llegan con el agente de la suite nu9ve, que todavía no corre en Windows. Cuando corra, aquí aparecen los mandos conectados y el perfil de cada uno.")),
            settings);
        return PageScaffold.Build(column, null, 860);
    }
}
