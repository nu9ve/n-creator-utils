using System.Runtime.InteropServices;

namespace Nu9ve.WinUI.Setup;

/// <summary>
/// The voice of a Setup run with <c>--quiet</c> (windows-app-v1 §9): a WinExe has no console of its own, so it writes to
/// the streams it inherited (a redirected script) or attaches to the console of the shell that launched it. Nothing is
/// written to a file: without a package a Setup writes nothing on the system, and a bad argument does not either.
/// </summary>
public static partial class QuietConsole
{
    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool AttachConsole(int processId);

    const int ParentProcess = -1;

    /// <summary>Standard output and error for one line each; attaches to the parent's console when nothing was redirected.</summary>
    public static (TextWriter Output, TextWriter Error) Open()
    {
        var inherited = Console.IsOutputRedirected || Console.IsErrorRedirected;
        if (!inherited) _ = AttachConsole(ParentProcess);
        return (new StreamWriter(Console.OpenStandardOutput()) { AutoFlush = true },
                new StreamWriter(Console.OpenStandardError()) { AutoFlush = true });
    }
}
