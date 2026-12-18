using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Library;
using Nuun.Pages.FlowRun;
using Nuun.Pages.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Home;

/// <summary>
/// The conversations from the main window (SuiteFlowsView.swift, flow runner fase 4b): «Respaldar ahora» and
/// «Exportar historial…» open the run as one step, reviewed at Revisar and applied with the common progress and the
/// `processing` window. Ajustes only configures; these are the same runs it can start.
/// </summary>
public static class ConversationsRun
{
    /// <summary>«Respaldar ahora»: possible once the archive disk is chosen (Mac disables it without one).</summary>
    public static bool CanBackUp(AppState state) =>
        state.Calls.IsLive && J.S(CatchUpState.Conversations, "settings", "archive").Length > 0
        && CatchUpState.Run is not { Stage: RunStage.Applying };

    public static void BackUp(AppState state, MainWindow shell)
    {
        if (!CanBackUp(state)) { state.Report(Loc.T("Elige primero el disco de respaldo de las conversaciones en Ajustes → Conversaciones.")); return; }
        CatchUpState.StartConversationsBackup(state, shell);
    }

    /// <summary>
    /// «Exportar historial…»: which collections, then the root of a work SSD, then the person's yes (their
    /// conversations are personal), then the run. Nothing is copied before «Aplicar».
    /// </summary>
    public static async Task ExportAsync(AppState state, MainWindow shell)
    {
        var present = J.Arr(CatchUpState.Conversations, "collections").Where(c => J.B(c, "present")).ToList();
        if (present.Count == 0) { state.Report(Loc.T("No hay colecciones de conversaciones en este equipo para exportar.")); return; }
        var chosen = new HashSet<string>(StringComparer.Ordinal);
        var list = UI.Column(Space.S4);
        var help = UI.Text(Loc.T("Crea una copia verificable para consultar en otro equipo. Vuelve a exportar cuando quieras actualizarla."), TextRole.Muted, 12);
        help.TextWrapping = TextWrapping.Wrap;
        list.Children.Add(help);
        foreach (var collection in present)
        {
            var id = J.S(collection, "id");
            var box = new CheckBox { Content = J.S(collection, "title") is { Length: > 0 } title ? title : id };
            box.Checked += (_, _) => chosen.Add(id);
            box.Unchecked += (_, _) => chosen.Remove(id);
            list.Children.Add(box);
        }
        if (!await LibraryKit.AskAsync(shell, Loc.T("Exportar historial a un SSD de trabajo"), list, Loc.T("Elegir SSD…"))) return;
        if (chosen.Count == 0) { state.Report(Loc.T("Elige al menos una colección para exportar.")); return; }

        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add("*");
        LibraryKit.Own(picker, shell);
        if (await picker.PickSingleFolderAsync() is not { } folder) return;

        var name = Path.GetFileName(folder.Path.TrimEnd('\\', '/')) is { Length: > 0 } leaf ? leaf : folder.Path;
        var warning = UI.Text(Loc.T("Los historiales elegidos son personales. Se copiarán en una carpeta de este dispositivo. Puedes actualizar la copia cuando lo decidas."));
        warning.TextWrapping = TextWrapping.Wrap;
        if (!await LibraryKit.AskAsync(shell, Loc.F("¿Exportar el historial a {0}?", name), warning, Loc.T("Sí, exportar"))) return;
        CatchUpState.StartConversationsExport(state, shell, folder.Path, chosen.Order(StringComparer.Ordinal).ToList());
    }
}
