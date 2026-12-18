using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Settings;

/// <summary>
/// «Registrar en la suite» for a disk (Model.swift `registerSuiteVolume`). When the engine answers `suspect` (the serial
/// changed) or `duplicate` (two disks with the same identity), the disk is observed (`suite_observe_volume`) and the
/// person decides on screen: «Registrar como copia» (`copy`) or, only when suspect, «Es el mismo disco» (`same`), then
/// `suite_resolve_volume`. A `suggested_device_name` (an identity copied from another machine) asks for this device's
/// name before `suite_device`. Cancelling leaves the identity pending, and says so.
/// </summary>
static class SuiteVolumeReview
{
    public static async Task RegisterAsync(SettingsContext context, Volume volume)
    {
        var state = context.State;
        if (state.Operation is not null) return;
        var parameters = new JsonObject
        {
            ["root"] = volume.Root, ["role"] = volume.Role == VolumeRole.Archive ? "archive" : "work", ["label"] = volume.Name,
        };
        JsonNode? result = null;
        EngineFailure? identity = null;
        var ok = await context.RunAsync(Loc.T("Registrando disco en la suite"), async () =>
        {
            try { result = J.Copy(await state.Calls.WriteAsync("suite_register_volume", parameters)); }
            catch (EngineFailure failure) when (failure.Code is "suspect" or "duplicate") { identity = failure; }
        });
        if (!ok) return;

        if (identity is not null)
        {
            JsonNode? observed = null;
            if (!await context.RunAsync(Loc.T("Revisando la identidad del disco"), async () =>
                    observed = J.Copy(await state.Calls.WriteAsync("suite_observe_volume", new JsonObject { ["root"] = volume.Root }))))
                return;
            if (await DecideAsync(context.XamlRoot, volume, observed) is not { } decision)
            {
                state.Notify(Loc.T("Identidad del disco pendiente de revisar"));
                return;
            }
            var resolve = new JsonObject
            {
                ["root"] = volume.Root,
                ["volume_id"] = J.Copy(J.At(observed, "marker", "volume_id")),
                ["serial"] = J.Copy(J.At(observed, "current_fs", "serial")),
                ["decision"] = decision,
            };
            if (!await context.RunAsync(Loc.T("Registrando disco en la suite"),
                    async () => result = J.Copy(await state.Calls.WriteAsync("suite_resolve_volume", resolve))))
                return;
        }

        var suggested = J.S(result, "suggested_device_name");
        if (suggested.Length > 0 && await DeviceNameAsync(context.XamlRoot, suggested) is { Length: > 0 } chosen)
        {
            var named = await context.RunAsync(Loc.T("Guardando el nombre de este dispositivo"), async () =>
            {
                var device = await state.Calls.WriteAsync("suite_device", new JsonObject { ["name"] = chosen });
                if (J.S(device, "state") != "ok")
                    throw new EngineFailure("device_unavailable", J.S(device, "message") is { Length: > 0 } message ? message : Loc.T("La suite no aceptó el nombre."));
            });
            if (!named) return;
        }
        state.Notify(J.S(result, "state") == "unverified" ? Loc.T("Identidad del disco sin segundo factor") : Loc.T("Identidad de disco verificada"));
    }

    /// <summary>`copy`, `same` (only when suspect) or null to leave it pending.</summary>
    static async Task<string?> DecideAsync(XamlRoot root, Volume volume, JsonNode? observed)
    {
        var observedState = J.S(observed, "state");
        var suspect = observedState == "suspect";
        if (!suspect && observedState != "duplicate") return null;
        var serial = J.S(observed, "current_fs", "serial");
        var explanation = suspect
            ? Loc.F("{0} tiene la identidad de un disco registrado, pero su serial no coincide. Si es el mismo disco (por ejemplo, se formateó o cambió de lector), confírmalo; si es otro disco con una copia de su identidad, regístralo como copia.", volume.Name)
            : Loc.F("{0} y otro disco registrado tienen la misma identidad. Registrar éste como copia le da una identidad propia y conserva la del original.", volume.Name);
        var serialLine = UI.Text(Loc.F("Serial actual · {0}", serial.Length > 0 ? serial : Loc.T("sin serial")), TextRole.Mono);
        serialLine.IsTextSelectionEnabled = true;
        var text = UI.Text(explanation);
        text.TextWrapping = TextWrapping.Wrap;
        text.MaxWidth = 460;
        var dialog = new SkinDialog(root)
        {
            Title = suspect ? Loc.T("Cambió el serial del disco") : Loc.T("Dos discos tienen la misma identidad"),
            Content = UI.Column(Space.S8, text, serialLine),
            PrimaryButtonText = Loc.T("Registrar como copia"),
            DefaultButton = ContentDialogButton.Close,
        };
        if (suspect) dialog.SecondaryButtonText = Loc.T("Es el mismo disco");
        return await dialog.ShowSafelyAsync() switch
        {
            ContentDialogResult.Primary => "copy",
            ContentDialogResult.Secondary => "same",
            _ => null,
        };
    }

    static async Task<string?> DeviceNameAsync(XamlRoot root, string suggestion)
    {
        var name = new TextBox { Text = suggestion, Width = 260, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(name, Loc.T("Nombre de este dispositivo"));
        var text = UI.Text(Loc.T("Se encontró una identidad copiada de otra máquina. Confirma o cambia el nombre de ésta."));
        text.TextWrapping = TextWrapping.Wrap;
        text.MaxWidth = 460;
        var dialog = new SkinDialog(root)
        {
            Title = Loc.T("Nombre de este dispositivo"),
            Content = UI.Column(Space.S8, text, name),
            PrimaryButtonText = Loc.T("Guardar nombre"),
            CloseButtonText = Loc.T("Más tarde"),
        };
        return await dialog.ShowSafelyAsync() == ContentDialogResult.Primary ? name.Text.Trim() : null;
    }
}
