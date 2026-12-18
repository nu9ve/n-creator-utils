using System.Globalization;
using System.Runtime.InteropServices;
using Nuun.Core.Localization;

namespace Nuun.Core.Shell;

/// <summary>Text the views show for engine codes. Codes stay stable; only their words are localized.</summary>
public static class Presentation
{
    static readonly CultureInfo Spanish = CultureInfo.GetCultureInfo("es-MX");

    /// <summary>Decimal units, like Finder and the Mac app (1 KB = 1000 B).</summary>
    public static string Bytes(long? value)
    {
        if (value is null) return "—";
        double v = value.Value;
        string[] units = ["B", "KB", "MB", "GB", "TB"];
        var unit = 0;
        while (v >= 1000 && unit < units.Length - 1) { v /= 1000; unit++; }
        var format = unit == 0 || v >= 100 ? "0" : "0.#";
        return $"{v.ToString(format, Loc.English ? CultureInfo.InvariantCulture : Spanish)} {units[unit]}";
    }

    public static string Recommendation(string code) => code switch
    {
        "sony_format_in_camera" => Loc.T("Respaldar, retirar clips y formatear en la cámara"),
        "stalker_batch" => Loc.T("Preparar lote de sesiones Stalker"),
        "audio_needs_work_disk" => Loc.T("Audio: respaldo y copia en el disco de trabajo"),
        "dji_choose_category" => Loc.T("DJI: elegir dron, 360 o acción antes de planear"),
        "archive_and_work" => Loc.T("Respaldo y copia para editar"),
        _ => code,
    };

    public static string Cleanup(string? code) => code switch
    {
        "sony_clips_then_format" => Loc.T("Retira clips verificados, conserva índices; formato en cámara"),
        null or "" => Loc.T("Limpieza tras verificar los destinos requeridos"),
        _ => code,
    };

    public static string Stage(string code) => code switch
    {
        "in_progress" => Loc.T("En progreso"),
        "backed_up" => Loc.T("Respaldado"),
        "finished" => Loc.T("Terminado"),
        "paused" => Loc.T("En pausa"),
        "" => "—",
        _ => Loc.T("Borrador"),
    };

    public static string JobState(string code) => code switch
    {
        "camera_action_required" => Loc.T("Formatear en la cámara y volver a conectar"),
        "completed" => Loc.T("Completado"),
        "running" => Loc.T("En curso"),
        "source_retained" => Loc.T("Respaldo verificado · origen conservado"),
        "paused" => Loc.T("En pausa · se puede reanudar"),
        "failed" => Loc.T("Se detuvo con error · revisar y reanudar"),
        "interrupted" or "copying" or "backup_verified" or "cleaning_source" => Loc.T("Interrumpido · se puede reanudar"),
        "planned" => Loc.T("Planeado, sin empezar"),
        _ => code,
    };

    /// <summary>The «Copiar» text of Acerca de (macos-app-v1 §5 / windows-app-v1 §5).</summary>
    public static string AboutReport(string version, string build) =>
        $"nüün {version} ({build}) · {RuntimeInformation.OSDescription} · {RuntimeInformation.OSArchitecture}";
}

