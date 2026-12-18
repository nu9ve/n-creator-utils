using System.Runtime.InteropServices;
using Microsoft.Win32;
using Nu9ve.WinUI;

namespace Nuun.Platform;

/// <summary>
/// `nuun://` for a nüün that runs without a package (a development build, `dotnet run`, a copied folder). The MSIX
/// declares the protocol itself (Package\AppxManifest.template.xml); without a package identity nobody does, so the
/// MCP's `show_in_app` would open nothing. This registers it for the current user only, in
/// `HKCU\Software\Classes\nuun`, pointing at this executable with the link as its argument (Program and
/// <see cref="Activation.Read"/> take it from there).
/// </summary>
/// <remarks>
/// With a package identity it does nothing: the package owns the protocol and a per-user key would compete with it.
/// It never takes over a `nuun` key that opens another program; one that opens another copy of Nuun.exe (an older
/// build in another folder) moves to this one, the copy opened last. QA runs (NUUN_QA_ROOT) never write it. It needs
/// no administrator and is undone by deleting that key.
/// </remarks>
public static partial class ProtocolRegistration
{
    const string Key = @"Software\Classes\" + ShowRequest.Scheme;
    const int AppModelErrorNoPackage = 15700;

    [LibraryImport("kernel32.dll")]
    private static partial int GetCurrentPackageFullName(ref uint packageFullNameLength, nint packageFullName);

    /// <summary>True when the process runs with a package identity (installed MSIX or a sparse package).</summary>
    public static bool Packaged
    {
        get
        {
            uint length = 0;
            // With a package the call asks for a buffer (ERROR_INSUFFICIENT_BUFFER); without one it says so.
            return GetCurrentPackageFullName(ref length, 0) != AppModelErrorNoPackage;
        }
    }

    /// <summary>Registers `nuun://` for this user when there is no package. Never throws; a failure is kept for diagnosis.</summary>
    public static void EnsureForThisUser()
    {
        if (Storage.IsQa || Packaged || Environment.ProcessPath is not { Length: > 0 } executable) return;
        var command = $"\"{executable}\" \"%1\"";
        try
        {
            using (var existing = Registry.CurrentUser.OpenSubKey(Key + @"\shell\open\command"))
            {
                var current = existing?.GetValue("") as string;
                if (current == command) return;
                // Someone else's handler stays; only nüün's own (any copy of Nuun.exe) is updated.
                if (current is { Length: > 0 } && !current.Contains("Nuun.exe", StringComparison.OrdinalIgnoreCase)) return;
            }
            using var key = Registry.CurrentUser.CreateSubKey(Key);
            key.SetValue("", "URL:nüün");
            key.SetValue("URL Protocol", "");
            using (var icon = key.CreateSubKey("DefaultIcon")) icon.SetValue("", $"\"{executable}\",0");
            using var open = key.CreateSubKey(@"shell\open\command");
            open.SetValue("", command);
        }
        catch (Exception error) when (error is UnauthorizedAccessException or IOException or System.Security.SecurityException)
        {
            Storage.Write("last-protocol-error.txt", $"{DateTimeOffset.UtcNow:O}\n{error}\n");
        }
    }
}
