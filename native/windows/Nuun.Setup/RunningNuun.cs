using System.ComponentModel;
using System.Diagnostics;
using Nu9ve.Stage;

namespace Nuun.Setup;

/// <summary>
/// The installed nüün that is open. Windows does not update a package in use, and this Setup never ends it: it may be in the
/// middle of a copy. It says how to close it, and waits.
/// </summary>
static class RunningNuun
{
    /// <summary>The app, its engine and the suite's tool it carries (Nuun.csproj): any of them holds the package.</summary>
    static readonly string[] names = ["Nuun", "nuun-engine", "nu9ve"];

    // Always the same one: two equal waits are the same page.
    static readonly StageWait open = new("nüün está abierto",
        "Puede estar copiando, así que yo no lo cierro. Elige Salir en su ícono, junto al reloj, y sigo aquí mismo.")
        { Unattended = "No lo cierro porque puede estar copiando. Elige Salir en su ícono, junto al reloj, y vuelve a intentar." };

    /// <summary>What <see cref="StageSpec.Before"/> asks, every second and once more before installing.</summary>
    public static StageWait? Wait(string package) => names.Any(IsInstalledOne) ? open : null;

    /// <summary>One built from a checkout is not in the way.</summary>
    static bool IsInstalledOne(string name)
    {
        var found = false;
        foreach (var process in Process.GetProcessesByName(name))
            using (process)
                try { found |= process.MainModule?.FileName?.Contains($@"\WindowsApps\{NuunSetup.Identity}_", StringComparison.OrdinalIgnoreCase) == true; }
                catch (Exception error) when (error is Win32Exception or InvalidOperationException) { } // Someone else's, or already closed.
        return found;
    }
}
