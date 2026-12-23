using System.Text.Json;
using System.Text.Json.Nodes;

namespace Nu9ve.Agent;

/// <summary>What a run of the <c>nu9ve</c> binary left.</summary>
public sealed record AgentOutput(int Status = 0, string Stdout = "", string Stderr = "");

/// <summary>
/// Runs the <c>nu9ve</c> binary the app carries with these arguments; it throws <see cref="AgentCommandException"/> when
/// it gives no answer. The real one is <c>AgentProcess.Runner</c> in Nu9ve.Core; a test gives a fake one.
/// </summary>
public delegate Task<AgentOutput> AgentRunner(IReadOnlyList<string> arguments);

public enum AgentCommandProblem
{
    /// <summary>The app carries no binary there, or it does not run.</summary>
    NotRunnable,
    TimedOut,
    /// <summary>It ended with an error; its own words are the message.</summary>
    Refused,
    BadReply,
}

/// <summary>Why the agent's binary gave no answer.</summary>
public sealed class AgentCommandException(AgentCommandProblem problem, string words = "") : Exception(words.Length > 0 ? words : problem.ToString())
{
    public AgentCommandProblem Problem { get; } = problem;

    /// <summary>The installer's own words, only for <see cref="AgentCommandProblem.Refused"/>.</summary>
    public string Words { get; } = words;
}

/// <summary>What <c>nu9ve agent install</c> answers, with and without <c>--auto</c> (nu9ve-agent-v1 §3.1).</summary>
/// <param name="Auto"><c>--auto</c> only: <c>update</c>, <c>ask_install</c>, <c>keep</c> or the reason not to.</param>
/// <param name="Action"><c>install</c>, <c>update</c> or <c>keep</c>.</param>
/// <param name="Installed">The version already installed, when nothing changed.</param>
/// <param name="Version">The version now installed, after <c>install</c> or <c>update</c>.</param>
public sealed record AgentReply(string? Auto, string? Action, string? Installed, string? Version, string? BundledVersion, string? BundledBuild)
{
    public static AgentReply Of(AgentOutput output)
    {
        var o = Object(output);
        var bundled = o["bundled"] as JsonObject;
        var version = Text(o, "version");
        return new AgentReply(Text(o, "auto"), Text(o, "action"), Text(o["installed"] as JsonObject, "version"), version,
            Text(bundled, "version") ?? version, Text(bundled, "build") ?? Text(o, "build"));
    }

    internal static JsonObject Object(AgentOutput output)
    {
        if (output.Status != 0)
        {
            const string prefix = "nu9ve agent: ";
            var words = output.Stderr.Trim();
            if (words.StartsWith(prefix, StringComparison.Ordinal)) words = words[prefix.Length..];
            throw new AgentCommandException(AgentCommandProblem.Refused, words.Length > 300 ? words[..300] : words);
        }
        try
        {
            if (JsonNode.Parse(output.Stdout) is JsonObject o) return o;
        }
        catch (JsonException) { }
        throw new AgentCommandException(AgentCommandProblem.BadReply);
    }

    internal static string? Text(JsonObject? o, string key) => o?[key] is JsonValue v && v.TryGetValue(out string? s) ? s : null;
}

/// <summary>What <c>nu9ve agent state</c> says (nu9ve-agent-v1 §5).</summary>
public enum AgentPresence
{
    Absent,
    /// <summary>Installed and not running: «Arrancar» (<see cref="AgentOffer.StartAgentAsync"/>).</summary>
    Installed,
    Running,
    /// <summary>The app carries a newer one that may replace it: «Actualizar» (<see cref="AgentOffer.UpdateAsync"/>).</summary>
    Outdated,
}
