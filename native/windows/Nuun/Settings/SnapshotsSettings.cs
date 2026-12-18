using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Shell;
using Nuun.Core.Localization;
using Nuun.Ui;
using static Nuun.Settings.SettingsKit;

namespace Nuun.Settings;

/// <summary>
/// Respaldos del catálogo (Mac `CatalogSnapshotsSettings`): the catalog copies on a backup disk (`catalog_snapshots`),
/// verifying one (`catalog_snapshot_verify`) and restoring one whole (`catalog_snapshot_restore`) after a destructive
/// confirmation. The engine verifies it and sets the current catalog aside first; this view only lists, asks and reports.
/// </summary>
static class SnapshotsSettings
{
    static string? archive;

    public static UIElement Build(SettingsContext context)
    {
        var state = context.State;
        var archives = state.Snapshot.Volumes.Where(v => v.Role == VolumeRole.Archive).ToList();
        if (archive is null || archives.All(v => v.Name != archive))
            archive = (archives.FirstOrDefault(v => v.Online) ?? archives.FirstOrDefault())?.Name;

        var policy = Caption(Policy(10, 30, 52));
        var list = UI.Column(Space.S8);
        var picker = new ComboBox { Header = Loc.T("Disco de respaldo"), MinWidth = 220 };
        foreach (var volume in archives)
            picker.Items.Add(new ComboBoxItem { Content = volume.Online ? volume.Name : Loc.F("{0} (ausente)", volume.Name), Tag = volume.Name });
        picker.SelectedItem = picker.Items.OfType<ComboBoxItem>().FirstOrDefault(i => (string)i.Tag == archive);
        AutomationProperties.SetName(picker, Loc.T("Disco de respaldo"));
        var refresh = UI.Button(Loc.T("Actualizar"), () => _ = LoadAsync(context, list, policy), glyph: Glyphs.Refresh);
        refresh.VerticalAlignment = VerticalAlignment.Bottom;
        refresh.IsEnabled = state.Calls.IsLive && archive is not null;
        picker.SelectionChanged += (_, _) =>
        {
            archive = (picker.SelectedItem as ComboBoxItem)?.Tag as string;
            _ = LoadAsync(context, list, policy);
        };

        var column = UI.Column(Space.S12,
            Heading(Glyphs.Snapshots, Loc.T("Respaldos del catálogo")),
            policy,
            NoEngine(state),
            UI.Row(Space.S8, picker, refresh),
            list);
        _ = LoadAsync(context, list, policy);
        return column;
    }

    static string Policy(int keepLast, int dailyDays, int weeklyWeeks) =>
        Loc.F("Copias completas del catálogo (proyectos, etiquetas, decisiones y journals) en el disco de respaldo. Se guardan las últimas {0}, una por día durante {1} días y una por semana durante {2} semanas.", keepLast, dailyDays, weeklyWeeks);

    static async Task LoadAsync(SettingsContext context, StackPanel list, TextBlock policy)
    {
        var state = context.State;
        list.Children.Clear();
        if (archive is null)
        {
            list.Children.Add(Caption(Loc.T("Registra un disco de respaldo para ver sus copias del catálogo.")));
            return;
        }
        if (!state.Calls.IsLive) return;
        list.Children.Add(new ProgressRing { IsActive = true, Width = 16, Height = 16, HorizontalAlignment = HorizontalAlignment.Left });
        var chosen = archive;
        (IReadOnlyList<CatalogSnapshot> Snapshots, int KeepLast, int DailyDays, int WeeklyWeeks) listing;
        try { listing = CatalogSnapshot.ParseListing(await state.Calls.ReadAsync("catalog_snapshots", new JsonObject { ["archive"] = chosen })); }
        catch (EngineFailure failure)
        {
            list.Children.Clear();
            list.Children.Add(Banner.Build(BannerTone.Danger, EngineWrites.Explain(failure)));
            return;
        }
        if (chosen != archive) return;
        list.Children.Clear();
        policy.Text = Policy(listing.KeepLast, listing.DailyDays, listing.WeeklyWeeks);
        if (listing.Snapshots.Count == 0)
        {
            list.Children.Add(Caption(Loc.T("Este disco aún no tiene copias del catálogo.")));
            return;
        }
        foreach (var snapshot in listing.Snapshots)
        {
            var when = UI.Text(snapshot.CreatedAt, snapshot.Last ? TextRole.Heading : TextRole.Body, 14);
            var file = UI.Text(Path.GetFileName(snapshot.Path) + (snapshot.Size > 0 ? " · " + Presentation.Bytes(snapshot.Size) : ""), TextRole.Muted, 12);
            file.IsTextSelectionEnabled = true;
            var verify = UI.Button(Loc.T("Verificar"), () => _ = context.RunAsync(Loc.T("Verificando la copia del catálogo"),
                () => state.Calls.WriteAsync("catalog_snapshot_verify", new JsonObject { ["archive"] = chosen, ["path"] = snapshot.Path }),
                Loc.T("Copia verificada: SHA-256 e integridad de SQLite correctos")));
            var restore = UI.Button(Loc.T("Restaurar…"), () => _ = RestoreAsync(context, chosen, snapshot, list, policy), destructive: true);
            AutomationProperties.SetName(verify, Loc.F("Verificar la copia del {0}", snapshot.CreatedAt));
            AutomationProperties.SetName(restore, Loc.F("Restaurar el catálogo del {0}", snapshot.CreatedAt));
            var row = UI.Columns(
                (UI.Icon("\uE7B8", 16), new GridLength(24)),
                (UI.Column(0, when, file), new GridLength(1, GridUnitType.Star)),
                (snapshot.Last ? UI.Text(Loc.T("Más reciente"), TextRole.Muted, 12) : new Border(), GridLength.Auto),
                (verify, GridLength.Auto),
                (restore, GridLength.Auto));
            row.ColumnSpacing = Space.S8;
            list.Children.Add(row);
            list.Children.Add(UI.Rule());
        }
    }

    /// <summary>The Mac's alert, word for word: a destructive action whose default button is Cancelar.</summary>
    static async Task RestoreAsync(SettingsContext context, string chosen, CatalogSnapshot snapshot, StackPanel list, TextBlock policy)
    {
        if (!await SkinDialog.ConfirmAsync(context.XamlRoot, Loc.F("¿Restaurar el catálogo de {0}?", snapshot.CreatedAt),
                Loc.T("Todo el catálogo vuelve a ese momento: proyectos, etiquetas, jobs y ajustes posteriores dejan de verse. El catálogo actual no se borra: se aparta en la carpeta de estado antes de restaurar."),
                Loc.T("Restaurar"), destructive: true))
            return;
        JsonNode? answer = null;
        if (await context.RunAsync(Loc.T("Restaurando el catálogo"), async () => answer = await context.State.Calls.WriteAsync("catalog_snapshot_restore",
                new JsonObject { ["archive"] = chosen, ["path"] = snapshot.Path, ["confirm"] = true })))
        {
            context.State.Notify(Loc.F("Catálogo restaurado; el anterior quedó en {0}", EngineValues.Text(answer, "set_aside")));
            await context.State.RefreshAsync();
            await LoadAsync(context, list, policy);
        }
    }
}
