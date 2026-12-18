using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Ingest;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages;

/// <summary>
/// Copiar: the run by phase and by destination while it copies, then its result (Mac `RunStep`, nu9ve-interaction-v1
/// §7 «Acciones largas»). A stop offers Reanudar, Volver a revisar and Abrir actividad; a finished run offers the card,
/// the library, the activity, Inicio and a new ingest.
/// </summary>
public sealed partial class IngestView
{
    // Parts updated in place while the engine reports progress.
    TextBlock? verb, file, numbers, log;
    ProgressBar? bar;
    TransferAnimation? animation;
    StackPanel? destinations;

    void ResetRunParts()
    {
        verb = file = numbers = log = null;
        bar = null;
        animation = null;
        destinations = null;
    }

    UIElement RunStep()
    {
        if (state.Busy && state.LastResult is null) return Running();
        if (state.LastResult is { } result) return Finished(result);
        return Stopped();
    }

    UIElement Running()
    {
        var title = UI.Text(Loc.T("Copiando y verificando"), TextRole.Heading, 20);
        verb = UI.Text("", TextRole.Body, 15);
        file = Trim(UI.Text("", TextRole.Muted, 13));
        animation = new TransferAnimation { Width = 320, HorizontalAlignment = HorizontalAlignment.Center, Running = true };
        bar = UI.Meter(0, Loc.T("Progreso total"), "info");
        bar.Height = 8;
        numbers = UI.Text("", TextRole.Mono);
        destinations = UI.Column(Space.S8);
        log = UI.Text("", TextRole.Mono);
        log.IsTextSelectionEnabled = true;
        var detail = new Expander
        {
            Header = UI.Text(Loc.T("Detalle")), IsExpanded = false, HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Background = Brush("surface"), Content = log,
        };
        var releases = state.Plan is { } plan && (plan.Raw is null ? plan.ReleasesSource : IngestText.Releases(plan.Raw));
        var note = Wrap(UI.Text(releases
            ? Loc.T("Cada archivo se copia y se verifica en cada destino; el origen se relee antes de retirarlo. Cancelar se detiene en un punto recuperable y lo verificado se conserva.")
            : Loc.T("Cada archivo se copia y se verifica en cada destino; el origen se conserva. Cancelar se detiene en un punto recuperable y lo verificado se conserva."),
            TextRole.Muted, 12));
        var navigate = Wrap(UI.Text(Loc.T("Puedes navegar mientras tanto; sólo esta ingesta queda bloqueada."), TextRole.Muted, 12));
        var column = UI.Column(Space.S12, title, verb, file, animation, bar, numbers, destinations, note, navigate, detail);
        column.Margin = new Thickness(0, Space.S16, 0, 0);
        return column;
    }

    public void UpdateProgress()
    {
        if (state.Progress is not { } progress || verb is null) return;
        verb.Text = progress.Verb.Length > 0 ? progress.Verb : progress.Finished ? Loc.T("Listo: respaldo verificado") : Loc.T("Preparando");
        if (file is not null)
            file.Text = progress.CurrentFile is null || progress.Finished ? Loc.F("{0} de {1} archivos", progress.FilesDone, progress.FilesTotal)
                : progress.From is null ? progress.CurrentFile : $"{progress.CurrentFile}  ·  {progress.From} → {progress.To}";
        if (bar is not null)
        {
            bar.Value = progress.Fraction;
            AutomationProperties.SetName(bar, Loc.F("Progreso total {0:P0}", progress.Fraction));
        }
        if (numbers is not null)
            numbers.Text = Loc.F("{0:P0} · {1} de {2} copiados y verificados · {3}/{4} archivos", progress.Fraction,
                Presentation.Bytes(progress.OverallDone), Presentation.Bytes(progress.OverallTotal), progress.FilesDone, progress.FilesTotal);
        if (log is not null) log.Text = progress.Log.Count == 0 ? Loc.T("Esperando el primer paso…") : string.Join("\n", progress.Log);
        if (animation is not null)
        {
            animation.Running = !progress.Finished && state.Busy;
            animation.Visibility = progress.Finished ? Visibility.Collapsed : Visibility.Visible;
        }
        if (destinations is not null)
        {
            // Per destination, as the engine counts it (never a percentage invented here).
            destinations.Children.Clear();
            foreach (var (name, done, total) in Jobs.Destinations(progress.Job))
            {
                var label = state.VolumeNamed(name)?.Name ?? name;
                var fraction = total <= 0 ? 0 : (double)done / total;
                var meter = UI.Meter(fraction, Loc.F("{0}: {1} de {2} archivos verificados", label, done, total), "accent");
                destinations.Children.Add(UI.Columns(
                    (Trim(UI.Text(label, TextRole.Body, 13)), new GridLength(160)),
                    (meter, new GridLength(1, GridUnitType.Star)),
                    (UI.Text($"{done}/{total}", TextRole.Mono), GridLength.Auto)));
            }
        }
    }

    // ---------- Resultado ----------

    UIElement Finished(System.Text.Json.Nodes.JsonNode result)
    {
        var column = UI.Column(Space.S12);
        var stateCode = Jobs.State(result);
        var success = stateCode is "completed" or "backup_verified" or "camera_action_required";
        column.Children.Add(UI.Row(Space.S8, UI.Icon(success ? "\uE930" : "\uE7BA", 22, success ? "success" : "warning"),
            Wrap(UI.Colored(Jobs.Label(result), success ? "success" : "warning", 18, true))));
        if (Jobs.Detail(result) is { Length: > 0 } detail) column.Children.Add(Wrap(UI.Text(detail, TextRole.Muted, 13)));
        if (stateCode == "camera_action_required" && Jobs.CleanupProfile(result) == "sony_clips_then_format")
            column.Children.Add(SonyFollowup(result));

        var media = UI.Row(Space.S8);
        if (state.SelectedCard is { } card)
        {
            var eject = UI.Button(Loc.T("Expulsar SD"), () => _ = state.EjectAsync(card), glyph: "\uF847", shortcut: "file.eject_sd");
            eject.IsEnabled = state.Ejecting is null && !state.Busy;
            media.Children.Add(eject);
        }
        media.Children.Add(UI.Button(Loc.T("Abrir biblioteca"), () => OpenFull(() => shell.Navigate("library")), glyph: "\uE8F1"));
        media.Children.Add(UI.Button(Loc.T("Abrir actividad"), () => OpenFull(() => shell.ShowLibrary("activity")), glyph: "\uE81C"));
        var navigation = UI.Row(Space.S8,
            UI.Button(Loc.T("Ir a Inicio"), Close, glyph: Glyphs.Home),
            UI.Button(Loc.T("Nueva ingesta"), state.NewIngest, glyph: Glyphs.Add, shortcut: "file.new_ingest"));
        column.Children.Add(Compact ? UI.Column(Space.S8, media, navigation) : UI.Row(Space.S16, media, navigation));
        column.Margin = new Thickness(0, Space.S16, 0, 0);
        column.IsHitTestVisible = !state.Busy;
        return column;
    }

    /// <summary>
    /// Sony: the clips were deleted after verifying; the card finishes with a format in the camera. The engine checks
    /// the card when it comes back (`reconcile_sony_cleanup`); the window never declares the format done by itself.
    /// </summary>
    UIElement SonyFollowup(System.Text.Json.Nodes.JsonNode result)
    {
        var column = UI.Column(Space.S8,
            Wrap(UI.Text(Loc.T("Formatea la tarjeta en la cámara. Nüün la comprobará cuando la vuelvas a conectar."), TextRole.Body, 13)));
        if (J.S(result, "sony_card_check") is { Length: > 0 } check && check != "ready")
            column.Children.Add(Wrap(UI.Text(check switch
            {
                "not_formatted" => Loc.T("La tarjeta todavía tiene los clips o sus índices: formatéala en la cámara y vuelve a conectarla."),
                "different_card" => Loc.T("La tarjeta conectada no es la de este ingreso."),
                _ => Loc.F("Última comprobación: {0}", check),
            }, TextRole.Muted, 12)));
        var verify = UI.Button(Loc.T("Comprobar la SD ahora"), () => _ = state.ReconcileSonyAsync(), glyph: Glyphs.Refresh);
        verify.IsEnabled = !state.Busy && state.Cards.Count > 0;
        ToolTipService.SetToolTip(verify, Loc.T("Lee la SD conectada y cierra el ingreso si ya se formateó en la cámara."));
        column.Children.Add(verify);
        return UI.Surface(SurfaceKind.Panel, column, Space.S12);
    }

    /// <summary>The run stopped: what was verified stays; resume from the journal, review again, or read the activity.</summary>
    UIElement Stopped()
    {
        var column = UI.Column(Space.S12,
            Wrap(UI.Text(state.Progress?.Verb is { Length: > 0 } stopped ? stopped : Loc.T("La operación se detuvo."), TextRole.Heading, 18)),
            Wrap(UI.Text(Loc.T("La operación se detuvo. Revisa el mensaje y el estado en Actividad."), TextRole.Muted, 13)));
        var actions = UI.Row(Space.S8);
        var job = state.Progress?.Job;
        if (state.PausedJob is { } paused && (job is null || Jobs.Resumable(job)))
            actions.Children.Add(UI.Button(Loc.T("Reanudar"), () => _ = state.ResumeAsync(paused), prominent: true, glyph: "\uE768"));
        if (state.Plan is not null || state.Source is not null)
            actions.Children.Add(UI.Button(Loc.T("Volver a revisar"), () => state.GoTo(IngestStage.Review)));
        actions.Children.Add(UI.Button(Loc.T("Abrir actividad"), () => OpenFull(() => shell.ShowLibrary("activity")), glyph: "\uE81C"));
        column.Children.Add(actions);
        if (state.Progress is { Log.Count: > 0 } progress)
        {
            var text = UI.Text(string.Join("\n", progress.Log), TextRole.Mono);
            text.IsTextSelectionEnabled = true;
            column.Children.Add(new Expander
            {
                Header = UI.Text(Loc.T("Detalle")), HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Stretch, Background = Brush("surface"), Content = text,
            });
        }
        column.Margin = new Thickness(0, Space.S16, 0, 0);
        return column;
    }

    /// <summary>The library and the activity live in the full window: the importer opens it first (Mac `changeMode(.full)`).</summary>
    void OpenFull(Action open)
    {
        if (state.Mode != WindowMode.Full) shell.SetMode(WindowMode.Full);
        open();
    }
}
