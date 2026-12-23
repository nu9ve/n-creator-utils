using System.ComponentModel;
using System.Diagnostics;
using System.Text;

namespace Nu9ve.Agent;

/// <summary>Runs the <c>nu9ve.exe</c> an app carries, for <see cref="AgentOffer"/>.</summary>
public static class AgentProcess
{
    /// <summary>
    /// An installer waits up to 60 s for another one (nu9ve-agent-v1 §4) and then stops the old agent, so this is longer.
    /// Past it the app stops waiting and the installer is left to finish: stopping it halfway would be worse.
    /// </summary>
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(180);

    /// <param name="environment">
    /// Variables to add to the app's own. An app that isolates its QA by other variables gives <c>NU9VE_AGENT_DIR</c>, or
    /// the person's agent would answer.
    /// </param>
    public static AgentRunner Runner(string binary, IReadOnlyDictionary<string, string>? environment = null, TimeSpan? timeout = null) =>
        async arguments =>
        {
            var run = Task.Run(() => RunAsync(binary, arguments, environment));
            try { return await run.WaitAsync(timeout ?? DefaultTimeout); }
            catch (TimeoutException) { throw new AgentCommandException(AgentCommandProblem.TimedOut); }
        };

    static async Task<AgentOutput> RunAsync(string binary, IReadOnlyList<string> arguments, IReadOnlyDictionary<string, string>? environment)
    {
        // Never looked for in PATH: only the app's own.
        if (!Path.IsPathFullyQualified(binary)) throw new AgentCommandException(AgentCommandProblem.NotRunnable);
        var start = new ProcessStartInfo(binary)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = new UTF8Encoding(false),
            StandardErrorEncoding = new UTF8Encoding(false),
        };
        foreach (var argument in arguments) start.ArgumentList.Add(argument);
        if (environment is not null)
            foreach (var (key, value) in environment) start.Environment[key] = value;
        Process process;
        try { process = Process.Start(start) ?? throw new AgentCommandException(AgentCommandProblem.NotRunnable); }
        catch (Exception e) when (e is Win32Exception or InvalidOperationException or PlatformNotSupportedException)
        {
            throw new AgentCommandException(AgentCommandProblem.NotRunnable);
        }
        using (process)
        {
            process.StandardInput.Close();
            // Both at once: a full pipe would stop the process.
            var output = process.StandardOutput.ReadToEndAsync();
            var errors = process.StandardError.ReadToEndAsync();
            await Task.WhenAll(output, errors).ConfigureAwait(false);
            await process.WaitForExitAsync().ConfigureAwait(false);
            return new AgentOutput(process.ExitCode, await output.ConfigureAwait(false), await errors.ConfigureAwait(false));
        }
    }
}
