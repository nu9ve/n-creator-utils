using System.Globalization;
using System.Text.Json.Nodes;
using Nuun.Core.Localization;

namespace Nuun.Core.Library;

/// <summary>
/// Biblioteca → Actividad: how a person reads a job of `jobs`/`job` (the Mac's Model.jobLabel, stateLabel,
/// progressLabel and NuunCore/JobResume). The job is the engine's JSON; nothing here decides what is safe.
/// </summary>
public static class Jobs
{
    /// <summary>Engine error codes of a plan that no longer matches its origin: resuming fails the same way.</summary>
    public static readonly HashSet<string> Repeating = ["source_changed", "source_replaced", "plan_changed"];
    /// <summary>States «Reanudar» offers, before the checks of <see cref="Resumable"/>.</summary>
    public static readonly HashSet<string> ResumableStates = ["failed", "paused", "interrupted", "copying", "cleaning_source", "backup_verified"];
    /// <summary>States that ask for the person: the job stopped and waits for «Reanudar» or the camera.</summary>
    public static readonly HashSet<string> AttentionStates = ["failed", "paused", "interrupted", "camera_action_required"];

    static readonly CultureInfo Spanish = CultureInfo.GetCultureInfo("es-MX");

    public static string Id(JsonNode? job) => J.S(job, "id");
    public static string State(JsonNode? job) => J.S(job, "state");

    public static bool RepeatsOnResume(JsonNode? job) => State(job) == "failed" && Repeating.Contains(J.S(job, "error"));

    public static string CleanupProfile(JsonNode? job) =>
        J.S(job, "cleanup_profile") is { Length: > 0 } profile ? profile : J.S(job, "plan", "cleanup_profile");

    public static bool SonyCardFollowup(JsonNode? job) =>
        J.B(job, "sony_removal_recorded") || State(job) == "camera_action_required" && CleanupProfile(job) == "sony_clips_then_format";

    public static bool Resumable(JsonNode? job)
    {
        if (J.B(job, "sony_removal_recorded") || RepeatsOnResume(job)) return false;
        return ResumableStates.Contains(State(job)) || State(job) == "source_retained" && J.B(job, "release_stalker_source");
    }

    public static bool NeedsAttention(JsonNode? job)
    {
        if (J.S(job, "sony_stage") == "originals_reappeared") return true;
        if (SonyCardFollowup(job)) return false;
        return AttentionStates.Contains(State(job)) || State(job) == "source_retained" && J.B(job, "release_stalker_source");
    }

    /// <summary>Jobs that still remind in Inicio: attention, not dismissed.</summary>
    public static int Reminding(IEnumerable<JsonNode?> jobs) => jobs.Count(job => NeedsAttention(job) && !J.B(job, "dismissed"));

    public static string StateLabel(string state, string kind = "")
    {
        var stalker = kind == "stalker";
        var delivery = kind == "delivery";
        return state switch
        {
            "copying" => Loc.T("Copiando y verificando destinos"),
            "backup_verified" => Loc.T("Archivo verificado"),
            "cleaning_source" => delivery ? Loc.T("Liberando el disco de edición") : Loc.T("Limpiando SD"),
            "completed" when delivery => Loc.T("Respaldo verificado · liberado del disco de edición"),
            "source_has_new_material" when delivery => Loc.T("Respaldo verificado · llegaron archivos nuevos a la carpeta; no están respaldados"),
            "completed" => stalker ? Loc.T("Respaldo verificado · original Stalker liberado") : Loc.T("Respaldo verificado · retiro completado"),
            "camera_action_required" => Loc.T("Respaldo verificado · libera la tarjeta desde la cámara"),
            "source_retained" => stalker ? Loc.T("Respaldo verificado · original Stalker conservado") : Loc.T("Respaldo verificado · origen conservado"),
            "source_has_new_material" => Loc.T("Respaldo verificado · aparecieron archivos nuevos en la SD; no están respaldados"),
            "paused" => Loc.T("Pausado; se puede reanudar"),
            "interrupted" => Loc.T("Interrumpido; se puede reanudar"),
            "failed" => Loc.T("Fallo; revisa el job antes de reanudar"),
            "stale" => Loc.T("Sin aplicar: la carpeta cambió desde su plan"),
            _ => state,
        };
    }

    /// <summary>The job's title in Actividad.</summary>
    public static string Label(JsonNode? job)
    {
        var kind = J.S(job, "source_kind") is { Length: > 0 } listed ? listed : J.S(job, "plan", "source_kind");
        if (State(job) == "completed" && J.Obj(job, "plan", "retained").Count > 0)
            return Loc.T("Respaldo verificado · otros archivos siguen en la SD");
        switch (J.S(job, "sony_stage"))
        {
            case "formatted": return Loc.T("Formato observado · SD lista para grabar");
            case "originals_reappeared":
                return Loc.F("Reaparecieron {0} archivos respaldados en la SD · vuelve a revisarla", Math.Max(1, J.Arr(job, "sony_reappeared").Count));
            case "removal_durable": return Loc.T("Retiro comprobado al reconectar · falta formatear en la cámara");
            case "removal_observed": return Loc.T("Retiro observado · formatea en la cámara y vuelve a conectar la SD");
            case "removal_recorded": return Loc.T("Retiro de clips registrado · falta comprobar la SD");
        }
        if (State(job) == "camera_action_required" && CleanupProfile(job) == "files")
            return Loc.T("Respaldo verificado · las sesiones Stalker se conservan en el origen");
        if (State(job) == "camera_action_required" && CleanupProfile(job) == "sony_clips_then_format")
            return Loc.T("Respaldo verificado · clips borrados de la SD · formatéala en la cámara");
        return StateLabel(State(job), kind);
    }

    /// <summary>Why it stopped: the reasons Stalker's original was kept, else the engine's error.</summary>
    public static string Detail(JsonNode? job)
    {
        var reasons = J.Arr(job, "stalker_release", "retained").Select(entry => J.S(entry, "reason")).Where(r => r.Length > 0).ToList();
        return reasons.Count > 0 ? string.Join(" · ", reasons) : J.S(job, "error");
    }

    /// <summary>The glyph and role of a job's state (JobStatusIcon).</summary>
    public static (string Glyph, string Role) Icon(JsonNode? job)
    {
        if (SonyCardFollowup(job)) return ("\uE7BA", "info");
        return State(job) switch
        {
            "completed" or "backup_verified" or "source_retained" => ("\uE73E", "success"),
            "copying" or "cleaning_source" => ("\uE895", "accentText"),
            "failed" => ("\uEA39", "danger"),
            "paused" or "interrupted" => ("\uE769", "warning"),
            "camera_action_required" or "source_has_new_material" or "stale" => ("\uE7BA", "warning"),
            _ => ("\uE823", "muted"),
        };
    }

    static string Gb(double bytes) => (bytes / 1e9).ToString("0.0", Spanish);

    /// <summary>Real bytes from the engine's report; never an invented percentage.</summary>
    public static string ProgressLabel(JsonNode? job)
    {
        var p = J.At(job, "progress");
        if (J.D(p, "bytes_total") <= 0) return StateLabel(State(job));
        var rate = J.D(p, "bytes_per_second") > 0 ? $" · {(J.D(p, "bytes_per_second") / 1e6).ToString("0", Spanish)} MB/s" : "";
        var files = " · " + Loc.F("{0}/{1} archivos", J.I(p, "files_done"), J.I(p, "files_total"));
        return J.S(p, "phase") switch
        {
            "converting" => Loc.T("Convirtiendo a MP4 y comprobando el video"),
            "copying" => Loc.F("Copiando {0} de {1} GB", Gb(J.D(p, "copied_bytes")), Gb(J.D(p, "bytes_total"))) + rate + files,
            "verifying" => Loc.F("Verificando destinos {0} de {1} GB", Gb(J.D(p, "verified_bytes")), Gb(J.D(p, "verify_total"))) + files,
            "cleaning" => Loc.T("Limpiando SD tras verificar"),
            "checking_card" => Loc.T("Comprobando el estado de la SD"),
            _ => StateLabel(State(job)),
        };
    }

    /// <summary>0…1 from measured bytes, or null when the phase has no byte total.</summary>
    public static double? ProgressFraction(JsonNode? job)
    {
        var p = J.At(job, "progress");
        if (!J.IsNull(p, "global_fraction")) return J.D(p, "global_fraction");
        return J.S(p, "phase") switch
        {
            "copying" when J.D(p, "bytes_total") > 0 => Math.Min(1, J.D(p, "copied_bytes") / J.D(p, "bytes_total")),
            "verifying" when J.D(p, "verify_total") > 0 => Math.Min(1, J.D(p, "verified_bytes") / J.D(p, "verify_total")),
            _ => null,
        };
    }

    /// <summary>«Avance global: 42 %» and the estimate, when the engine gives them.</summary>
    public static string? GlobalLine(JsonNode? job)
    {
        var p = J.At(job, "progress");
        if (J.IsNull(p, "global_fraction")) return null;
        var line = Loc.F("Avance global: {0} %", (int)(J.D(p, "global_fraction") * 100));
        if (J.D(p, "eta_seconds") > 0)
        {
            var minutes = Math.Max(1, (int)Math.Ceiling(J.D(p, "eta_seconds") / 60));
            line += J.S(p, "eta_scope") == "backup"
                ? " · " + Loc.F("Respaldo: ~{0} min; después se revisa la liberación", minutes)
                : " · " + Loc.F("Restante aproximado: {0} min", minutes);
        }
        return line;
    }

    /// <summary>Per destination: «MEDIA9 120/300».</summary>
    public static IReadOnlyList<(string Name, int Done, int Total)> Destinations(JsonNode? job) =>
        J.Arr(job, "progress", "destinations").Where(d => J.S(d, "name").Length > 0)
            .Select(d => (J.S(d, "name"), J.I(d, "files_done"), J.I(d, "files_total"))).ToList();

    /// <summary>Whether a job is still running (Actividad reads it again while it does).</summary>
    public static bool Running(JsonNode? job) => State(job) is "planned" or "copying" or "verifying" or "cleaning" or "cleaning_source";

    /// <summary>The engine's words for the failures Actividad can meet.</summary>
    public static string Explain(string code, string message) => code switch
    {
        "job_busy" => Loc.T("Otra operación de media está en curso. Intenta de nuevo al terminar."),
        "unknown_job" => Loc.T("Ese job ya no está en el catálogo."),
        "source_not_resumable" => Loc.T("Ese job se recuperó de otro modo: no se reanuda."),
        "not_ported" => Loc.T("Esta versión del motor todavía no hace esto en este sistema."),
        "cancelled" => Loc.T("En pausa en un punto recuperable: lo copiado queda verificado y nada se limpió."),
        _ => message,
    };
}
