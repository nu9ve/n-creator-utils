using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.Ingest;

/// <summary>
/// The mission registry (Atlas) as Ingreso shows it (the Mac's `Missions.swift`): the export inbox against the
/// archive's registry, the plan's mission split and the review of photos already archived. Incorporating exports
/// (`missions_incorporate`) is macOS-only in the engine: here it is shown, explained and disabled.
/// </summary>
public static class MissionViews
{
    static string NotOnWindows => Loc.T("Incorporar exports de misiones todavía no existe en el motor de Windows: hazlo desde la Mac o con la CLI y vuelve a leer la tarjeta.");

    /// <summary>A compact status of the photos that wait for a mission export; null when none wait.</summary>
    public static UIElement? ContentBanner(AppState state)
    {
        var waiting = state.Draft.Units.Count(u => !u.Discard && u.MissionState == "pending_export");
        if (waiting == 0) return null;
        var exports = state.PendingMissionExports.Count;
        var detail = exports == 0 ? UI.Text(Loc.T("Envía el export desde la app de vuelo."), TextRole.Muted, 12)
            : !state.MissionArchiveOnline ? UI.Colored(Loc.T("Conecta el disco de respaldo para incorporarlos al registro."), "warning", 12)
            : UI.Text(Loc.F("{0} en Descargas", exports), TextRole.Muted, 12);
        var column = UI.Column(Space.S4,
            UI.Row(Space.S8, UI.Icon("\uE823", 14, "warning"), UI.Colored(Loc.F("{0} fotos esperan el export de misión", waiting), "warning", 12, true)),
            detail);
        if (exports > 0) column.Children.Add(Incorporate());
        return new Border
        {
            Child = column, Padding = Space.All(Space.S8), CornerRadius = Space.Control,
            Background = ThemeService.Current.Brush("warningSoft"), HorizontalAlignment = HorizontalAlignment.Stretch,
        };
    }

    /// <summary>«Incorporar export y revisar de nuevo», disabled on Windows with its reason.</summary>
    static UIElement Incorporate()
    {
        var button = UI.Button(Loc.T("Incorporar export y revisar de nuevo"), glyph: "\uE896");
        button.IsEnabled = false;
        ToolTipService.SetToolTip(button, NotOnWindows);
        return UI.Column(Space.S2, button, Wrapped(UI.Text(NotOnWindows, TextRole.Muted, 12)));
    }

    /// <summary>Plan review: which drone stills belong to a mission, which do not, and which wait for an export.</summary>
    public static UIElement? PlanSplit(AppState state, JsonNode? plan)
    {
        var flows = J.Obj(plan, "missions");
        if (flows.Count == 0) return null;
        var column = UI.Column(Space.S8);
        foreach (var (_, value) in flows.OrderBy(f => f.Key, StringComparer.Ordinal))
        {
            var matched = J.I(value, "units", "matched");
            var none = J.I(value, "units", "none");
            var waiting = J.I(value, "units", "pending_export");
            var likely = J.I(value, "likely");
            var existing = J.I(value, "work_existing");
            var block = UI.Column(Space.S4,
                UI.Row(Space.S8, UI.Icon("\uE709", 14),
                    Wrapped(UI.Text(Loc.F("Fotos de dron · {0} de misión ({1}) · {2} sin misión · {3} esperan export", matched, J.S(value, "project").ToUpperInvariant(), none, waiting), TextRole.Body, 13))));
            if (existing > 0)
                block.Children.Add(Wrapped(UI.Text(Loc.F("{0} ya están en el SSD de trabajo: no se copian otra vez; el mapa apunta a esa copia.", existing), TextRole.Muted, 12)));
            if (waiting > 0)
            {
                block.Children.Add(Wrapped(UI.Colored(Loc.T("Manda el JSON de la app de vuelo a Descargas antes de aplicar: nüün lo detecta y vuelve a revisar el plan. Si sigues sin él, se archivan en fotos/ y la copia para editar queda pendiente."), "warning", 12)));
                if (likely > 0) block.Children.Add(UI.Text(Loc.F("{0} parecen de misión: nadir a altura de vuelo.", likely), TextRole.Muted, 12));
                if (state.PendingMissionExports.Count > 0) block.Children.Add(Incorporate());
            }
            column.Children.Add(block);
        }
        return column;
    }

    /// <summary>
    /// «Revisar fotos ya archivadas…» (`missions_archived_review`, then `missions_archived_apply` with the reviewed
    /// digest). On the Mac it lives in Flujos → dron; here it is ready for whichever page hosts it.
    /// </summary>
    public static UIElement ArchivedReview(AppState state)
    {
        var column = UI.Column(Space.S4);
        var results = UI.Column(Space.S4);
        var review = UI.Button(Loc.T("Revisar fotos ya archivadas…"));
        review.IsEnabled = state.MissionArchiveOnline && !state.Busy && state.Calls.IsLive;
        review.Click += async (_, _) =>
        {
            review.IsEnabled = false;
            results.Children.Clear();
            results.Children.Add(new ProgressRing { IsActive = true, Width = 16, Height = 16, HorizontalAlignment = HorizontalAlignment.Left });
            try
            {
                var found = await state.Calls.ReadAsync("missions_archived_review", new JsonObject { ["archive"] = state.Archive ?? "" });
                Show(found);
            }
            catch (EngineFailure failure)
            {
                results.Children.Clear();
                results.Children.Add(Wrapped(UI.Colored(EngineWrites.Explain(failure), "warning", 12)));
            }
            finally { review.IsEnabled = state.MissionArchiveOnline && !state.Busy; }
        };
        column.Children.Add(review);
        column.Children.Add(results);
        return column;

        void Show(JsonNode? found)
        {
            results.Children.Clear();
            var matched = J.I(found, "matched");
            results.Children.Add(UI.Text(Loc.F("{0} por asociar · {1} siguen esperando · {2} sin misión", matched, J.I(found, "waiting"), J.I(found, "no_mission")), TextRole.Body, 12));
            if (J.I(found, "recorded") > 0) results.Children.Add(UI.Text(Loc.F("{0} asociaciones guardadas", J.I(found, "recorded")), TextRole.Muted, 12));
            if (J.I(found, "incomplete") > 0) results.Children.Add(UI.Text(Loc.F("{0} copias o datos por comprobar", J.I(found, "incomplete")), TextRole.Muted, 12));
            if (matched == 0) return;
            results.Children.Add(Wrapped(UI.Text(Loc.T("Se verifica el respaldo y se guarda la misión en el catálogo. Las fotos conservan sus rutas."), TextRole.Muted, 12)));
            var apply = UI.Button(Loc.T("Guardar asociaciones verificadas"), prominent: true);
            apply.Click += async (_, _) =>
            {
                apply.IsEnabled = false;
                JsonNode? saved = null;
                var error = await state.OperateAsync(Loc.T("Verificando fotos archivadas"), async () =>
                {
                    saved = await state.Calls.WriteAsync("missions_archived_apply", new JsonObject
                    {
                        ["archive"] = J.Copy(J.At(found, "archive")), ["flow_id"] = J.Copy(J.At(found, "flow_id")),
                        ["digest"] = J.Copy(J.At(found, "digest")),
                    });
                });
                results.Children.Clear();
                if (error is not null) { results.Children.Add(Wrapped(UI.Colored(error, "warning", 12))); return; }
                results.Children.Add(UI.Text(Loc.F("{0} asociaciones guardadas", J.I(saved, "associated")), TextRole.Body, 12));
                if (J.S(saved, "metadata_backup_error").Length > 0)
                    results.Children.Add(UI.Colored(Loc.T("Asociaciones guardadas. Falta respaldar el catálogo."), "warning", 12));
            };
            results.Children.Add(apply);
        }
    }

    static TextBlock Wrapped(TextBlock text)
    {
        text.TextWrapping = TextWrapping.Wrap;
        return text;
    }
}
