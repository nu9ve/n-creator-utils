using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Nu9ve.Theme;

namespace Nu9ve.WinUI.Setup;

/// <summary>
/// A Setup dresses like the person's app (windows-app-v1 §9): it reads, never writes, the theme the app saved, and its
/// skin buttons only preview. <see cref="ThemeService.Update"/> saves <c>theme.json</c>, so a preview installs the theme
/// again with that choice as its defaults, after pointing <see cref="Storage"/> at a folder the Setup never creates:
/// <see cref="ThemeService.Install"/> then reads nothing and nothing is ever written.
/// <para>
/// This is the workaround a Setup needs until <c>ThemeService</c> has a <c>Preview(preferences)</c> that recomputes
/// without saving (proposed in docs/windows-setup-next.md). When that exists, <see cref="Apply"/> calls it and the
/// rest of this class stays as it is.
/// </para>
/// </summary>
public static class SetupThemePreview
{
    static ResourceDictionary? resources;
    static Func<ThemePreferences, bool, ThemeRoles>? roles;
    static IReadOnlyCollection<string>? appSkins;

    /// <summary>The choice on screen now.</summary>
    public static ThemePreferences Preferences { get; private set; } = ThemePreferences.For("#808080");

    /// <summary>
    /// Reads the app's saved choice (its <paramref name="appFolder"/> and QA variable, as the app configures
    /// <see cref="Storage"/>, in Release), then shows it, or <paramref name="skin"/> over it when given, without saving.
    /// <paramref name="withSkin"/> applies a skin id to a choice (the app's own skins included). Call in
    /// <c>OnLaunched</c>, before the first window.
    /// </summary>
    public static void Install(ResourceDictionary appResources, string appFolder, string qaVariable, ThemePreferences defaults,
        Func<ThemePreferences, bool, ThemeRoles>? appRoles, IReadOnlyCollection<string>? skins, string? skin,
        Func<ThemePreferences, string, ThemePreferences> withSkin)
    {
        resources = appResources;
        roles = appRoles;
        appSkins = skins;
        Storage.Configure(appFolder, qaVariable, developmentBuild: false);
        var saved = ThemePreferences.Parse(Storage.Read("theme.json"), defaults, skins);
        // From here on the theme service reads from a folder that does not exist, and nothing calls Update.
        Storage.Configure(appFolder + "-setup-sin-preferencias", qaVariable + "_SETUP_SIN_PREFERENCIAS", developmentBuild: false);
        Apply(skin is null ? saved : withSkin(saved, skin));
        ThemeService.Current.Follow(DispatcherQueue.GetForCurrentThread());
    }

    /// <summary>Shows <paramref name="preferences"/> without saving them. Install raises no change: the caller repaints.</summary>
    public static void Apply(ThemePreferences preferences)
    {
        if (resources is null) return;
        Preferences = preferences;
        ThemeService.Current.Install(resources, preferences, roles, appSkins);
    }
}
