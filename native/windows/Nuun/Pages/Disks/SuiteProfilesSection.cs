using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Pages.Disks;

/// <summary>
/// «Perfiles en este PC» (AccumulationsView.swift `SuiteProfilesSection`): the profiles the suite knows on this computer
/// (`suite_profiles`, nu9ve-profile-v1) and in which apps each has a library. What is not nüün's is only shown;
/// «Registrar en este PC…» adds nüün's own entry after a confirmation (`suite_profiles_register {confirm: true}`).
/// </summary>
public static class SuiteProfilesSection
{
    public static UIElement Build(AppState state)
    {
        var host = new Border();
        JsonNode? data = null;
        var loaded = false;
        void Render() => host.Child = Compose(state, host, data, loaded, answer => { data = answer; Render(); });
        host.Loaded += async (_, _) =>
        {
            if (loaded || !state.Calls.IsLive) return;
            try { data = J.Copy(await state.Calls.ReadAsync("suite_profiles", new JsonObject())); }
            catch (EngineFailure) { data = null; }
            loaded = true;
            Render();
        };
        Render();
        return host;
    }

    static UIElement Compose(AppState state, Border host, JsonNode? data, bool loaded, Action<JsonNode?> registered)
    {
        var column = UI.Column(Space.S8, UI.Text(Loc.T("Perfiles en este PC"), TextRole.Heading, 14),
            Caption(Loc.T("Los perfiles que la suite conoce en esta computadora y en qué apps tienen biblioteca. Lo que no es de nüün sólo se muestra.")));
        if (!state.Calls.IsLive) return column;
        if (!loaded)
        {
            column.Children.Add(UI.Row(Space.S8, Library.LibraryKit.Spinner(), UI.Text(Loc.T("Leyendo perfiles…"), TextRole.Muted, 12)));
            return column;
        }
        var file = J.S(data, "file", "state");
        switch (file)
        {
            case "invalid":
                column.Children.Add(UI.Row(Space.S4, UI.Icon("\uE7BA", 12, "warning"),
                    UI.Colored(Loc.F("El archivo de perfiles no es válido ({0}); nüün no lo modifica.", J.S(data, "file", "problem")), "warning", 12)));
                break;
            case "missing":
                column.Children.Add(UI.Text(Loc.T("Aún no hay archivo de perfiles en este PC."), TextRole.Body, 12));
                break;
            case "unavailable":
                column.Children.Add(UI.Text(Loc.T("Sin archivo de perfiles en esta raíz de pruebas."), TextRole.Body, 12));
                break;
        }
        foreach (var profile in J.Arr(data, "profiles"))
        {
            var title = UI.Row(Space.S8, UI.Text(J.S(profile, "display_name")), UI.Text(J.S(profile, "profile_id"), TextRole.Muted, 12));
            if (J.Strings(profile, "aliases") is { Count: > 0 } aliases)
                title.Children.Add(UI.Text($"({string.Join(", ", aliases)})", TextRole.Muted, 12));
            var block = UI.Column(Space.S4, UI.Columns((title, new GridLength(1, GridUnitType.Star)),
                (UI.Text(Kind(J.S(profile, "kind")), TextRole.Muted, 12), GridLength.Auto)));
            foreach (var app in J.Arr(profile, "apps"))
            {
                var own = J.B(app, "own");
                var library = UI.Text(J.S(app, "library"), J.B(app, "library_present") ? TextRole.Body : TextRole.Muted, 12);
                library.IsTextSelectionEnabled = true;
                library.TextTrimming = TextTrimming.CharacterEllipsis;
                var line = UI.Columns(
                    (UI.Icon(own ? "\uE73E" : "\uE72E", 12, own ? "success" : "muted"), new GridLength(20)),
                    (UI.Text(J.S(app, "app"), TextRole.Body, 12), new GridLength(60)),
                    (library, new GridLength(1, GridUnitType.Star)),
                    (J.B(app, "default") ? UI.Text(Loc.T("predeterminado"), TextRole.Muted, 11) : (UIElement)new Border(), GridLength.Auto));
                block.Children.Add(line);
            }
            if (J.Arr(profile, "apps").Count == 0) block.Children.Add(UI.Text(Loc.T("Sin biblioteca en ninguna app"), TextRole.Muted, 12));
            column.Children.Add(block);
            column.Children.Add(UI.Rule());
        }
        var pending = J.Arr(data, "nuun").Where(p => !J.B(p, "registered") && J.B(p, "suite_id_ok")).Select(p => J.S(p, "id")).ToList();
        if (pending.Count > 0 && file != "invalid" && file != "unavailable")
        {
            var register = UI.Button(Loc.T("Registrar en este PC…"), () => _ = RegisterAsync(state, host, registered));
            register.IsEnabled = state.Operation is null;
            column.Children.Add(UI.Columns((UI.Text(Loc.F("Sin registrar: {0}", string.Join(", ", pending)), TextRole.Body, 12), new GridLength(1, GridUnitType.Star)),
                (register, GridLength.Auto)));
        }
        return column;
    }

    static async Task RegisterAsync(AppState state, Border host, Action<JsonNode?> registered)
    {
        if (host.XamlRoot is not { } root) return;
        if (!await SkinDialog.ConfirmAsync(root, Loc.T("¿Agregar los perfiles de nüün al archivo de perfiles de este PC?"),
                Loc.T("nüün agrega su entrada en cada perfil (y crea los que no existan). No cambia lo que otras apps guardan ni mueve bibliotecas."), Loc.T("Registrar")))
            return;
        JsonNode? answer = null;
        var problem = await state.OperateAsync(Loc.T("Registrando perfiles en la suite"),
            async () => answer = J.Copy(await state.Calls.WriteAsync("suite_profiles_register", new JsonObject { ["confirm"] = true })),
            Loc.T("Perfiles de nüün registrados en este PC; las entradas de otras apps no cambiaron"));
        if (problem is null) registered(answer);
    }

    static string Kind(string value) => value switch
    {
        "team" => Loc.T("Equipo"),
        "viewer" => Loc.T("Ver como"),
        _ => Loc.T("Persona"),
    };

    static TextBlock Caption(string text)
    {
        var block = UI.Text(text, TextRole.Muted, 12);
        block.TextWrapping = TextWrapping.Wrap;
        return block;
    }
}
