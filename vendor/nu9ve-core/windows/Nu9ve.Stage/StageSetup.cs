using System.Reflection;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Nu9ve.Shell;
using Nu9ve.WinUI.Setup;

namespace Nu9ve.Stage;

/// <summary>
/// The way in of a Setup with a <see cref="StageWindow"/>: <c>AppSetup.exe [--package app.msix] [--quiet] [--skin id]
/// [--demo]</c>, also as <c>/quiet</c>. It installs the package it carries inside (<see cref="SetupPayload"/>) or the one
/// beside it. With <c>--quiet</c> there is no window: it installs, writes one line on the console that launched it and
/// returns <see cref="InstallerExit"/>. The app's <c>Main</c> calls <see cref="Run"/> and its <c>OnLaunched</c>, <see cref="Open"/>.
/// </summary>
public static class StageSetup
{
    static StageSpec? spec;
    static InstallerArguments arguments = InstallerArguments.Parse([]);
    static string? problem;
    /// <summary>What <c>--quiet</c> returns for <see cref="problem"/>: the arguments, unless it is something of this PC.</summary>
    static int refused = InstallerExit.InvalidArguments;
    static StageWindow? window;
    /// <summary>Kept while the Setup lives: letting go of it would delete its files in the middle of an install.</summary>
    static SetupPayload? payload;

    /// <summary>For a script that only looks at the window: it opens without sound.</summary>
    public const string SilentVariable = "NU9VE_SETUP_SILENT";

    /// <param name="executable">As it is written in the usage line.</param>
    /// <param name="packages">The packages a release puts beside the Setup, <c>app-*.msix</c>; null when it only installs the one it
    /// carries inside. With neither, it is a demonstration.</param>
    /// <param name="application">Makes the app, whose <c>App.xaml</c> merges <c>XamlControlsResources</c>.</param>
    public static int Run(string[] args, string executable, string? packages, StageSpec setup, Func<Application> application) =>
        Run(args, executable, packages, _ => setup, application);

    /// <param name="setup">The same, for a Setup whose words change in a demonstration (true).</param>
    public static int Run(string[] args, string executable, string? packages, Func<bool, StageSpec> setup, Func<Application> application)
    {
        args = SetupArguments.Usual(args);
        spec = setup(false);
        var temporary = Path.GetTempPath();
        payload = SetupPayload.Of(Assembly.GetEntryAssembly(), Environment.ProcessPath, AppContext.BaseDirectory, temporary, spec.Voice.CertificateFile);
        if (payload is not null)
        {
            AppDomain.CurrentDomain.ProcessExit += (_, _) => payload.Dispose();
            _ = Task.Run(() => SetupPayload.Sweep(temporary));
        }
        // A one-file Setup runs from where .NET extracts it: what is beside it is beside its .exe.
        var beside = Path.GetDirectoryName(Environment.ProcessPath) ?? AppContext.BaseDirectory;
        var skins = spec.Styles.Select(s => s.Id).ToArray();
        var usage = SetupArguments.Usage(executable, packages?.Replace("-*", "") ?? "app.msix", skins);
        (arguments, problem) = SetupArguments.Resolve(args, usage,
            () => payload?.Package ?? (packages is null ? null : SetupArguments.PackageBeside(beside, packages)), path => path == payload?.Package || File.Exists(path), skins);
        if (arguments.Package is null) spec = setup(true);
        else if (problem is null && !OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000))
            Refuse($"{spec.Voice.AppName} necesita Windows 11 (compilación 22000 o más nueva) y éste es {Environment.OSVersion.Version}.");
        else if (problem is null && spec.Check?.Invoke() is { } lack) Refuse(lack);
        if (args.Contains("--quiet")) return Quiet(executable);
        Application.Start(init =>
        {
            SynchronizationContext.SetSynchronizationContext(new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            var app = application();
            // What went wrong, for the console or the script that launched it; Windows closes the Setup as usual.
            app.UnhandledException += (_, e) => Console.Error.WriteLine(e.Exception);
        });
        return 0;
    }

    /// <summary>
    /// The package a <see cref="StageSpec.Before"/> was asked about, to read it: the one inside the Setup may not be out
    /// yet, so its path is only a name. Null when it cannot be read.
    /// </summary>
    public static Stream? OpenPackage(string package)
    {
        if (package == payload?.Package) return payload.Open();
        try { return File.OpenRead(package); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    static SetupPayload? Carried => arguments.Package is { } package && package == payload?.Package ? payload : null;

    static void Refuse(string why) => (problem, refused) = (why, InstallerExit.Failed);

    public static StageWindow Open()
    {
        window = new StageWindow(spec!, arguments, problem, Environment.GetEnvironmentVariable(SilentVariable) == "1", Carried);
        window.Activate();
        return window;
    }

    static int Quiet(string executable)
    {
        var (output, error) = QuietConsole.Open();
        var name = Path.GetFileNameWithoutExtension(executable);
        if (problem is null && Carried?.Prepare() is { } broken) Refuse(broken);
        problem ??= PackageIdentity.Refusal(PackageIdentity.Read(arguments.Package!), arguments.Package!, spec!.Identity, spec.Voice.AppName);
        if (problem is not null)
        {
            error.WriteLine($"{name}: {problem}");
            return refused;
        }
        if (spec!.Before is { } before && StageWait.Solve(() => before(arguments.Package!)) is { } wait)
        {
            error.WriteLine($"{name}: {InstallerTexts.ExitName(InstallerExit.Failed)} · {wait}");
            return InstallerExit.Failed;
        }
        using var cancel = new CancellationTokenSource();
        Console.CancelKeyPress += (_, e) => { e.Cancel = true; cancel.Cancel(); };
        var result = PackageInstaller.InstallAsync(arguments.Package!, spec!.Voice, null, cancel.Token).GetAwaiter().GetResult();
        if (result.Code == InstallerExit.Installed && spec.After is { } after && StageWait.Settle(after) is { Left: { } left } settled)
            result = result with { Message = $"{result.Message} {left.Title}. {settled.Why ?? left.Unattended ?? left.Text}" };
        (result.Code == InstallerExit.Installed ? output : error).WriteLine($"{name}: {InstallerTexts.ExitName(result.Code)} · {result.Message}");
        return result.Code;
    }
}
