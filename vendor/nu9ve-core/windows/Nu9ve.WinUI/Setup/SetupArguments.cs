using Nu9ve.Shell;

namespace Nu9ve.WinUI.Setup;

// windows-app-v1 §9 «Instalador con identidad»: lo que un Setup de la suite acepta en su línea de órdenes. Puro (sin
// ventanas ni sistema) para probarlo en cualquier sistema: Nu9ve.Setup.Tests compila este archivo enlazado. Sobre
// InstallerArguments (Nu9ve.Core.Portable) añade `--demo` y el rechazo de palabras desconocidas.

/// <summary>
/// The command line of a suite Setup: the suite's <see cref="InstallerArguments"/> plus <c>--demo</c>, which keeps a
/// release folder's package out (a labelled demonstration on purpose), and a strict check of unknown words, so
/// <c>--quiet --bogus</c> with a package beside the Setup refuses instead of installing.
/// </summary>
public static class SetupArguments
{
    public static readonly string[] Flags = ["--quiet", "--demo"];
    public static readonly string[] Options = ["--package", "--skin"];

    /// <summary>The usage line for an executable and its skin ids: «Uso: AppSetup.exe [--package &lt;app.msix&gt;] …».</summary>
    public static string Usage(string executable, string packageHint, IReadOnlyList<string> skins) =>
        $"Uso: {executable} [--package <{packageHint}>] [--quiet] [--skin <{string.Join('|', skins)}>] [--demo]";

    /// <summary>
    /// The words as this Setup reads them: <c>/quiet</c>, as other Windows installers write it, is <c>--quiet</c>. The
    /// value of an option stays as it is, and so does any word it does not know.
    /// </summary>
    public static string[] Usual(IReadOnlyList<string> args)
    {
        var words = args.ToArray();
        for (var i = 0; i < words.Length; i++)
        {
            var name = words[i].StartsWith('/') ? "--" + words[i][1..].ToLowerInvariant() : words[i];
            if (Flags.Contains(name)) words[i] = name;
            else if (Options.Contains(name)) words[i++] = name;
        }
        return words;
    }

    /// <summary>The first word the Setup does not know, or an option without its value; null when every word is known.</summary>
    public static string? Unknown(IReadOnlyList<string> args)
    {
        for (var i = 0; i < args.Count; i++)
        {
            if (Flags.Contains(args[i])) continue;
            if (Options.Contains(args[i]))
            {
                if (i + 1 >= args.Count || args[i + 1].StartsWith("--", StringComparison.Ordinal)) return $"{args[i]} necesita un valor";
                i++;
                continue;
            }
            return $"No conozco «{args[i]}»";
        }
        return null;
    }

    /// <summary>
    /// What to run: the parsed arguments, with the package found beside the Setup (<paramref name="beside"/>) when none
    /// was given and <c>--demo</c> was not asked, and the problem in words followed by <paramref name="usage"/> when they
    /// cannot run. A skin outside <paramref name="skins"/> is a problem too (null: any).
    /// </summary>
    public static (InstallerArguments Arguments, string? Problem) Resolve(IReadOnlyList<string> args, string usage, Func<string?> beside,
        Func<string, bool> exists, IReadOnlyCollection<string>? skins = null)
    {
        if (Unknown(args) is { } unknown) return (InstallerArguments.Parse(args), $"{unknown}. {usage}");
        var demo = args.Contains("--demo");
        if (demo && args.Contains("--package")) return (InstallerArguments.Parse(args), $"--demo no lleva --package. {usage}");
        var effective = args.ToList();
        if (!demo && !args.Contains("--package") && beside() is { } found) effective.AddRange(new[] { "--package", found });
        var parsed = InstallerArguments.Parse(effective);
        if (demo && parsed.Quiet) return (parsed, $"--quiet instala un paquete; la demostración sólo tiene ventana. {usage}");
        if (parsed.Skin is { } skin && skins is not null && !skins.Contains(skin)) return (parsed, $"No conozco el skin «{skin}». {usage}");
        return (parsed, parsed.Problem(exists) is { } problem ? $"{problem}. {usage}" : null);
    }

    /// <summary>
    /// The newest package matching <paramref name="pattern"/> (<c>app-*.msix</c>) in the Setup's folder or the one above
    /// it (a release keeps <c>Setup\AppSetup.exe</c> beside <c>app-1.2.3.4-x64.msix</c>), so a double click installs it
    /// without <c>--package</c>. Null when there is none.
    /// </summary>
    public static string? PackageBeside(string setupFolder, string pattern)
    {
        foreach (var folder in new[] { setupFolder, Path.GetFullPath(Path.Combine(setupFolder, "..")) })
        {
            if (!Directory.Exists(folder)) continue;
            var newest = Directory.GetFiles(folder, pattern).OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
            if (newest is not null) return newest;
        }
        return null;
    }
}
