using System.Text.Json.Nodes;
using Nu9ve.Engine;

namespace Nu9ve.Agent;

/// <summary>
/// The app's link to the agent's <c>suite</c> engine (nu9ve-agent-v1 §5), the pair of <c>AgentLink</c> in Swift's
/// <c>Nu9veAgentLink</c>. The real one is <c>AgentLink</c> in Nu9ve.Core (the registry and a named pipe); tests give
/// one in memory. A client of one capability (<see cref="Account.AccountClient"/> for <c>cloud_v1</c>) is built on it.
/// </summary>
public interface IAgentLink
{
    /// <summary>The agent is there, alive, and announces <paramref name="capability"/>. Reads the disk, calls nobody.</summary>
    bool Serves(string capability);

    /// <summary>
    /// The <c>data</c> of the reply to <paramref name="method"/>, or the agent's error as <see cref="EngineException"/>.
    /// Without a live agent, <c>engine_unavailable</c>; when it does not announce <paramref name="capability"/>,
    /// <see cref="AgentErrorCodes.NotSupported"/>.
    /// </summary>
    Task<JsonNode?> CallAsync(string method, JsonObject parameters, string capability, TimeSpan timeout, CancellationToken cancel = default);
}

public static class AgentErrorCodes
{
    /// <summary>The agent runs and does not announce the capability asked for.</summary>
    public const string NotSupported = "not_supported";
}
