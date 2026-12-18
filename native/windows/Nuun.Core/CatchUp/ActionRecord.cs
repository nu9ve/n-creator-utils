using System.Globalization;
using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.CatchUp;

/// <summary>One line of an action's short log, as the engine wrote it.</summary>
public sealed record ActionLogLine(string Kind, string Name, string Target)
{
    /// <summary>What left a disk (released, removed, discarded) reads «−»; the rest «✓».</summary>
    public bool Removes => Kind is "released" or "removed" or "discarded";

    public string Text => $"{(Removes ? "−" : "✓")} {Name}{(Target.Length > 0 ? " → " + Target : "")}";
}

/// <summary>
/// A `nu9ve-action-v1` record (`action_progress {progress_id}`), as a view reads it: one measure for the whole action that
/// never goes back, the stage, the file in hand, a short log and whether it can be cancelled now. Lenient: what is
/// missing reads as empty, and `unknown` (before the first record) is «Preparando».
/// </summary>
public sealed record ActionRecord(string State, string Stage, long Done, long? Total, int? FilesDone, int? FilesTotal, string? Current,
    IReadOnlyList<ActionLogLine> Log, bool Cancellable, string? Error, string? Summary)
{
    public static readonly ActionRecord Unknown = new("unknown", "", 0, null, null, null, null, [], false, null, null);

    public bool Running => State == "running";
    public bool Finished => State is "complete" or "failed" or "cancelled";

    /// <summary>The fraction of the whole action, or null without a total (an indeterminate bar, still visible).</summary>
    public double? Fraction => Total is { } total && total > 0 ? Math.Clamp((double)Done / total, 0, 1) : null;

    /// <summary>Percentages truncate, never round (action §4): the bar and the text use the same number.</summary>
    public int? Percent => Fraction is { } fraction ? (int)Math.Floor(fraction * 100) : null;

    public static ActionRecord Parse(JsonNode? node)
    {
        if (node is null) return Unknown;
        long? total = J.At(node, "overall_total") is JsonValue ? (long)J.D(node, "overall_total") : null;
        int? filesTotal = J.At(node, "files_total") is JsonValue ? J.I(node, "files_total") : null;
        int? filesDone = J.At(node, "files_done") is JsonValue ? J.I(node, "files_done") : null;
        var current = J.S(node, "current", "name");
        var log = J.Arr(node, "log").Select(line => new ActionLogLine(J.S(line, "kind"), J.S(line, "name"), J.S(line, "target"))).ToList();
        var error = J.S(node, "error", "message");
        var summary = J.S(node, "outcome", "summary");
        var state = J.S(node, "state");
        return new(state.Length == 0 ? "unknown" : state, J.S(node, "stage"), (long)J.D(node, "overall_done"), total, filesDone, filesTotal,
            current.Length > 0 ? current : null, log, J.B(node, "cancellable"), error.Length > 0 ? error : null, summary.Length > 0 ? summary : null);
    }

    /// <summary>The stage in words (action §3.2); an app stage it does not know reads «Trabajando».</summary>
    public string StageText => State switch
    {
        "unknown" => Loc.T("Preparando"),
        "complete" => Loc.T("Terminado"),
        "failed" => Loc.T("Falló"),
        "cancelled" => Loc.T("Detenido"),
        _ => Stage switch
        {
            "preparing" => Loc.T("Preparando"),
            "listing" => Loc.T("Listando"),
            "scanning" => Loc.T("Leyendo"),
            "reviewing" => Loc.T("Revisando"),
            "copying" => Loc.T("Copiando"),
            "verifying" => Loc.T("Verificando"),
            "rendering" => Loc.T("Convirtiendo"),
            "analyzing" => Loc.T("Analizando"),
            "releasing" => Loc.T("Liberando tras verificar"),
            "writing" => Loc.T("Escribiendo"),
            "finishing" => Loc.T("Cerrando"),
            _ => Loc.T("Trabajando"),
        },
    };

    /// <summary>
    /// Under the bar: the percentage (the step's when <paramref name="ofStep"/>), the files and nothing invented.
    /// Without numbers, the stage in words.
    /// </summary>
    public string Line(bool ofStep)
    {
        var parts = new List<string>();
        if (Percent is { } percent) parts.Add(ofStep ? Loc.F("Paso {0}\u00A0%", percent) : $"{percent}\u00A0%");
        if (FilesTotal is { } files && files > 0) parts.Add(Loc.F("{0} de {1} archivos", (FilesDone ?? 0).ToString(CultureInfo.InvariantCulture), files.ToString(CultureInfo.InvariantCulture)));
        return parts.Count == 0 ? StageText : string.Join(" · ", parts);
    }
}

/// <summary>
/// A run of several steps shows one bar, the whole run's (action §4, `ActionRun` in Swift): the steps behind count
/// whole and the one in hand by its fraction, `min((paso − 1 + fracción) / pasos, 1)`. One step shows no total of its own.
/// </summary>
public static class ActionRun
{
    public static bool Shown(int position, int count) => count > 1 && position > 0;

    public static double Fraction(int position, int count, double? step)
    {
        var steps = Math.Max(count, position);
        if (steps <= 0) return 0;
        return Math.Min((Math.Max(0, position - 1) + Math.Clamp(step ?? 0, 0, 1)) / steps, 1);
    }

    public static int Percent(double fraction) => (int)Math.Floor(Math.Clamp(fraction, 0, 1) * 100);

    /// <summary>A `progress_id` that follows the action pattern (`^[a-z0-9][a-z0-9._:-]{0,127}$`).</summary>
    public static string NewProgressId(string prefix) => $"{prefix}-{Guid.NewGuid():N}";
}
