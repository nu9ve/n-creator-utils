using System.Globalization;
using Nu9ve.Format;

namespace Nu9ve.ActionProgress;

/// <summary>
/// The words of the common view of a long action (nu9ve-interaction-v1 §7), the same Spanish as ActionText in
/// swift/Sources/Nu9veActionProgress, so every app and every system says the same. Numbers truncate and the bar and the
/// text use the same one (nu9ve-action-v1 §4). An app in another language translates these texts in its own layer.
/// </summary>
public static class ActionTexts
{
    const string Nbsp = "\u00A0";

    /// <summary>What the stage says: «Copiando», «Verificando»… and «Trabajando» for an app's own stage.</summary>
    public static string Stage(ActionRecord record) => record.CommonStage switch
    {
        ActionStage.Preparing => "Preparando",
        ActionStage.Listing => "Contando qué hay que hacer",
        ActionStage.Scanning => "Escaneando",
        ActionStage.Reviewing => "Revisando lo que ya está en el destino",
        ActionStage.Copying => "Copiando",
        ActionStage.Verifying => "Verificando",
        ActionStage.Rendering => "Renderizando",
        ActionStage.Analyzing => "Analizando",
        ActionStage.Releasing => "Liberando originales",
        ActionStage.Writing => "Escribiendo el resultado",
        ActionStage.Finishing => "Cerrando",
        _ => "Trabajando",
    };

    /// <summary>
    /// The status line: the stage, the phase and the step, or why the numbers are not moving
    /// («Sin señal de la acción desde hace N s»).
    /// </summary>
    public static string Status(ActionSnapshot snapshot)
    {
        if (snapshot.Display == ActionDisplay.NoSignal)
            return $"Sin señal de la acción desde hace {(int)(snapshot.SilentSeconds ?? 0)} s";
        if (snapshot.Record is not { } record || record.State == ActionState.Unknown) return "Preparando";
        var parts = new List<string> { Stage(record) };
        if (record.Phase is { } phase) parts.Add($"{phase.Index}/{phase.Count} {phase.Label}");
        if (record.Step is { } step)
            parts.Add(step.Label + (step.Fraction is { } f ? $" {(int)(f * 100)} %" : ""));
        return string.Join(" · ", parts);
    }

    /// <summary>The amounts in one line: percent, measure, files and time left.</summary>
    public static string Summary(ActionSnapshot snapshot)
    {
        var parts = new List<string>();
        if (snapshot.Percent is { } percent) parts.Add($"{percent}{Nbsp}%");
        if (snapshot.Record is { State: not ActionState.Unknown } record)
        {
            if (record.OverallTotal is { } total && total > 0)
                parts.Add($"{Amount(record.OverallDone, record.Unit)} de {Amount(total, record.Unit)}");
            else if (record.OverallDone > 0)
                parts.Add(Amount(record.OverallDone, record.Unit));
            if (record.FilesTotal is { } filesTotal && filesTotal > 0 && record.Unit != ActionUnit.Files)
                parts.Add($"{record.FilesDone ?? 0} de {filesTotal} archivos");
        }
        switch (snapshot.Eta)
        {
            case ActionEta.Shown when snapshot.SecondsLeft is { } left:
                var minutes = (int)Math.Ceiling(left / 60);
                parts.Add(minutes <= 1 ? "queda menos de un minuto" : $"quedan ~{minutes} min");
                break;
            case ActionEta.Pending:
                parts.Add("ETA pendiente");
                break;
        }
        return string.Join(" · ", parts);
    }

    /// <summary>An amount in its unit: bytes as the suite writes them, files, items, media time or plain work.</summary>
    public static string Amount(long value, ActionUnit unit) => unit switch
    {
        ActionUnit.Bytes => NumberText.Bytes(value, CultureInfo.CurrentCulture.NumberFormat.NumberDecimalSeparator),
        ActionUnit.Files => $"{value} archivos",
        ActionUnit.Items => $"{value} elementos",
        ActionUnit.Seconds => Timecode.Format(value),
        _ => value.ToString(CultureInfo.InvariantCulture),
    };

    /// <summary>The verb of a log line, unless the engine wrote its own <c>text</c>.</summary>
    public static string Verb(ActionLogEntry entry) => entry.Text ?? entry.Kind switch
    {
        "copied" => "copiado y verificado",
        "verified" => "verificado",
        "released" => "liberado",
        "cleaned" or "removed" => "retirado",
        "written" => "escrito",
        _ => entry.Kind,
    };

    /// <summary>Whether a log kind takes something away (it is written with «·» and «−»).</summary>
    public static bool Removes(string kind) => kind is "released" or "cleaned" or "removed";

    /// <summary>The mark of a log line: ✓ done, − taken away, × failed.</summary>
    public static string Mark(string kind) => Removes(kind) ? "−" : kind == "failed" ? "×" : "✓";

    /// <summary>A log line as the detail shows it: «✓ copiado y verificado C0211.MP4 → MEDIA502».</summary>
    public static string Line(ActionLogEntry entry) =>
        $"{Mark(entry.Kind)} {Verb(entry)} {entry.Name}" + (entry.Target.Length == 0 ? "" : (Removes(entry.Kind) ? " · " : " → ") + entry.Target);

    /// <summary>«A → B», or the one that is there.</summary>
    public static string Route(string from, string to) => to.Length == 0 ? from : from.Length == 0 ? to : from + " → " + to;

    /// <summary>
    /// The theme role of a log kind or of the file in hand's action (interaction §7): <c>info</c> copies, <c>warning</c>
    /// releases, <c>success</c> is done, <c>danger</c> discards, <c>muted</c> otherwise.
    /// </summary>
    public static string Role(string kind) => kind switch
    {
        "copy" or "copied" or "ingest" or "ingested" => "info",
        "release" or "released" or "cleaned" or "removed" => "warning",
        "failed" or "discarded" => "danger",
        "verified" or "done" or "written" => "success",
        _ => "muted",
    };

    /// <summary>«Paso 2 de 6 · este paso 25 % · total 20 %»: the step's own percent only when it has a total (§4.1).</summary>
    public static string RunLine(ActionRun run, ActionSnapshot snapshot)
    {
        var parts = new List<string> { $"Paso {Math.Min(Math.Max(run.Position, 1), run.Steps)} de {run.Steps}" };
        if (snapshot.Fraction is { } step) parts.Add($"este paso {(int)(Math.Min(Math.Max(step, 0), 1) * 100)}{Nbsp}%");
        parts.Add($"total {run.Percent(snapshot.Fraction)}{Nbsp}%");
        return string.Join(" · ", parts);
    }

    /// <summary>The headline while it runs: the app's verb, the record's <c>label</c> or «Preparando».</summary>
    public static string Headline(ActionSnapshot snapshot, string? title = null) =>
        title ?? snapshot.Record?.Label ?? "Preparando";

    /// <summary>The headline of the closing.</summary>
    public static string ClosingHeadline(ActionSnapshot snapshot) => snapshot.Display switch
    {
        ActionDisplay.Complete => snapshot.Record?.Outcome?.Summary ?? "Listo",
        ActionDisplay.CompleteWithWarnings => "Hecho, con avisos",
        ActionDisplay.Failed => "No se pudo terminar",
        ActionDisplay.Cancelled => "Cancelado",
        ActionDisplay.Gone => "La acción terminó; su resultado ya no está disponible",
        _ => "Trabajando",
    };

    /// <summary>The closing in one word or two, for the compact row and the indicator.</summary>
    public static string ClosingLine(ActionSnapshot snapshot) => snapshot.Display switch
    {
        ActionDisplay.Complete => "Listo",
        ActionDisplay.CompleteWithWarnings => "Hecho, con avisos",
        ActionDisplay.Failed => "No se pudo terminar",
        ActionDisplay.Cancelled => "Cancelado",
        _ => "Terminó",
    };

    /// <summary>The theme role of the closing: <c>success</c>, <c>warning</c>, <c>danger</c> or <c>muted</c>.</summary>
    public static string ClosingRole(ActionSnapshot snapshot) => snapshot.Display switch
    {
        ActionDisplay.Complete => "success",
        ActionDisplay.CompleteWithWarnings => "warning",
        ActionDisplay.Failed => "danger",
        _ => "muted",
    };

    /// <summary>What the closing says it offers after an error or a cancel, or null.</summary>
    public static string? ResumeHint(ActionSnapshot snapshot) => snapshot.OffersResume switch
    {
        true => "Puedes reanudar desde donde quedó.",
        false => "Puedes volver a intentarlo.",
        null => null,
    };

    /// <summary>The terminal skin's mark of the closing: <c>[ OK ]</c>, <c>[WARN]</c>, <c>[FAIL]</c>, <c>[STOP]</c>.</summary>
    public static string TerminalMark(ActionSnapshot snapshot) => snapshot.Display switch
    {
        ActionDisplay.Complete => "[ OK ]",
        ActionDisplay.CompleteWithWarnings => "[WARN]",
        ActionDisplay.Failed => "[FAIL]",
        ActionDisplay.Cancelled => "[STOP]",
        _ => "[ ?? ]",
    };

    /// <summary>A bar drawn with text, for the terminal skin: <c>[████░░░░]</c> with <paramref name="cells"/> cells.</summary>
    public static string TextBar(double? fraction, int cells = 32)
    {
        var filled = (int)(Math.Clamp(fraction ?? 0, 0, 1) * cells);
        return "[" + new string('█', filled) + new string('░', cells - filled) + "]";
    }

    /// <summary>What the indicator chip says: the percent, «N acciones» or a mark.</summary>
    public static string IndicatorCaption(IReadOnlyList<ActionSnapshot> actions)
    {
        var running = actions.Where(action => !action.Display.IsFinished()).ToArray();
        if (running.Length > 1) return $"{running.Length} acciones";
        if (actions.Count == 0) return "";
        var lead = running.Length > 0 ? running[0] : actions[0];
        if (lead.Percent is { } percent) return $"{percent} %";
        return lead.Display.IsFinished() ? "✓" : "…";
    }
}
