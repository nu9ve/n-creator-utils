using Nuun.Core.Engine;
using Nuun.Core.Localization;

namespace Nuun.Core.CatchUp;

/// <summary>
/// What the person reads when a step of a run fails on Windows, before the common <see cref="EngineWrites.Explain"/>:
/// the codes of the writes that coordinate with Clipper or use the Recycle Bin say why and what was not done.
/// </summary>
public static class RunErrors
{
    /// <summary>The engine plans and applies this only on macOS while Clipper is configured on this PC.</summary>
    public static string ClipperPlatform =>
        Loc.T("Clipper está configurado en este PC y en Windows nüün todavía no puede coordinarse con él: no se movió ni se liberó nada. En la Mac sí se puede.");

    public static string ClipperUnavailable =>
        Loc.T("No se pudo consultar a Clipper, así que no se liberó nada: abre Clipper o revisa su configuración en Ajustes → Capturas y vuelve a revisar el plan.");

    public static string Explain(EngineFailure failure, string? path = null) => failure.Code switch
    {
        "recycle_bin_unavailable" => RecycleBin(failure, path),
        "clipper_unavailable" => ClipperUnavailable,
        "platform_unavailable" => failure.Message.Contains("Clipper", StringComparison.OrdinalIgnoreCase) ? ClipperPlatform
            : Loc.T("Esto todavía no existe en Windows: el motor sólo lo hace en macOS por ahora. No se movió nada."),
        "not_ported" when failure.Reason == "platform_unavailable" && failure.Message.Contains("Clipper", StringComparison.OrdinalIgnoreCase) => ClipperPlatform,
        _ => EngineWrites.Explain(failure),
    };

    /// <summary>
    /// `recycle_bin_unavailable`: the drive has no Recycle Bin (a removable or network drive, or one where it is off).
    /// Nothing was deleted; the folder can be deleted by hand once it has been looked at.
    /// </summary>
    public static string RecycleBin(EngineFailure failure, string? path)
    {
        var where = path is { Length: > 0 } ? $"«{path}»" : failure.Message.Length > 0 ? Loc.F("lo indicado ({0})", failure.Message) : Loc.T("esos archivos");
        return Loc.F("La unidad no tiene Papelera de reciclaje, así que no se borró nada. Revisa {0} y, si ya no lo necesitas, bórralo a mano desde el Explorador.", where);
    }
}
