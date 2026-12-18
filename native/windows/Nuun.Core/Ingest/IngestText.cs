using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.Ingest;

/// <summary>
/// The Mac's ingest words for cards and plans (Model.swift «Labels», PlanReview). The job's own labels (state,
/// stage, progress, Sony follow-up) are <see cref="Jobs"/>, shared with Actividad. Codes stay the engine's.
/// </summary>
public static class IngestText
{
    public static string Family(string raw) => raw switch
    {
        "sony" => "Sony", "h6" => "Zoom H6", "gopro" => "GoPro", "dji" => "DJI", "insta360" => "Insta360", "canon" => "Canon",
        "stalker" => "Stalker", _ => Loc.T("Tarjeta"),
    };

    /// <summary>«DCR-SR42» when the card is a Sony Handycam HDD; null otherwise.</summary>
    public static string? HandycamModel(JsonNode? hint)
    {
        var model = J.S(hint, "device", "model");
        return model.StartsWith("DCR-SR", StringComparison.OrdinalIgnoreCase) ? model : null;
    }

    /// <summary>The device read from one photo names the card better than its folders.</summary>
    public static string CardKind(JsonNode? hint)
    {
        if (HandycamModel(hint) is { } model) return "Sony Handycam " + model;
        var label = J.S(hint, "device", "label");
        var device = label.Length == 0 ? J.S(hint, "device", "source") : label;
        return device.Length == 0 ? Family(J.S(hint, "family")) : device;
    }

    public static string CardRecommendation(JsonNode? hint) =>
        HandycamModel(hint) is not null ? Loc.T("Convierte a MP4 · sólo respaldo") : Recommendation(J.S(hint, "recommendation"));

    public static string Recommendation(string raw) => raw switch
    {
        "drone_missions" => Loc.T("Fotos de dron: separa las de misión y copia sólo sus JPG para editar"),
        "sony_format_in_camera" => Loc.T("Respaldo y copia para editar; al terminar, formatea en la cámara"),
        "audio_needs_work_disk" => Loc.T("Audio: conecta el SSD de trabajo o confirma sólo respaldo"),
        "dji_choose_category" => Loc.T("Elige dron, 360 o action en Contenido antes de revisar"),
        "stalker_batch" => Loc.T("Sesiones Stalker: proyecto por sesión en un lote"),
        _ => Loc.T("Respaldo y copia para editar"),
    };

    public static string Work(string raw) => raw switch
    {
        "pending" => Loc.T("Copia para editar pendiente"),
        "ready" => Loc.T("Copias para editar listas"),
        "skipped" => Loc.T("Sólo respaldo · sin copias para editar"),
        _ => raw,
    };

    /// <summary>The cleanup line of a reviewed plan (Mac `PlanReview.cleanupText`).</summary>
    public static string Cleanup(JsonNode? plan)
    {
        var kind = J.S(plan, "source_kind");
        if (kind == "stalker")
            return J.B(plan, "release_stalker_source")
                ? Loc.T("Después de verificar se revisa Clipper y se libera el original Stalker; si algo falla, se conserva.")
                : Loc.T("El original Stalker se conserva según Ajustes.");
        if (!J.B(plan, "cleanup")) return Loc.T("El origen se conserva.");
        if (kind == "delivery") return Loc.T("Después de verificar y volver a leer cada archivo, se borra del disco de edición. Las carpetas se quedan.");
        return J.S(plan, "cleanup_profile") == "sony_clips_then_format"
            ? Loc.T("Después de verificar se borran los clips; termina con formato en la cámara.")
            : Loc.T("La SD se limpia después de verificar.");
    }

    public static bool Releases(JsonNode? plan) => J.B(plan, "cleanup") || J.B(plan, "release_stalker_source");

    /// <summary>The primary action names what it authorizes (ingest-flow-v1).</summary>
    public static string Primary(JsonNode? plan) => Releases(plan) ? Loc.T("Respaldar y liberar origen") : Loc.T("Respaldar y conservar origen");
}
