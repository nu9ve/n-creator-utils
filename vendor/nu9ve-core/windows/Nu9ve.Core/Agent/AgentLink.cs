using System.Text.Json.Nodes;
using Nu9ve.Engine;

namespace Nu9ve.Agent;

/// <summary>
/// The app's link to the agent of this machine (nu9ve-agent-v1 §5): it finds the agent by the engine registry
/// (<c>engines\suite.json</c>, nu9ve-registry-v1), checks on every call that the record is alive and announces the
/// capability asked for, and sends one frame per connection with <see cref="EnginePipeClient"/>, which checks who serves the pipe.
/// </summary>
public sealed class AgentLink(string engines) : IAgentLink
{
    /// <summary>The agent's app name in the registry.</summary>
    public const string App = "suite";

    /// <summary>The registry folder (nu9ve-registry-v1 §1).</summary>
    public string Engines { get; } = engines;

    /// <summary>The link to the agent of this machine, or null without a registry folder (<see cref="EngineRegistryRecord.DefaultFolder"/>).</summary>
    public static AgentLink? Standard() => EngineRegistryRecord.DefaultFolder() is { } folder ? new AgentLink(folder) : null;

    /// <summary>The <c>suite</c> record, if its process is alive now (registry §4).</summary>
    public EngineRegistryRecord? Record() =>
        EngineRegistryRecord.Read(Path.Combine(Engines, App + ".json"), out _) is { } record && EnginePipeEndpoint.FromRecord(record) is not null
            && PipePeer.IsLive(record.Pid, record.ProcessStartUs) ? record : null;

    public bool Serves(string capability) => Record()?.Capabilities.Contains(capability) ?? false;

    public async Task<JsonNode?> CallAsync(string method, JsonObject parameters, string capability, TimeSpan timeout, CancellationToken cancel = default)
    {
        // Reading the record and connecting touch the disk and another process: never on the caller's thread.
        return await Task.Run(async () =>
        {
            var record = Record() ?? throw EngineException.FromClient(EngineErrorCodes.EngineUnavailable, "El agente no está corriendo.");
            if (!record.Capabilities.Contains(capability))
                throw EngineException.FromClient(AgentErrorCodes.NotSupported, $"Este agente no sirve {capability}.");
            var client = new EnginePipeClient(EnginePipeEndpoint.FromRecord(record)!) { Timeout = timeout };
            return await client.CallRetryingBusyAsync(method, parameters, cancel: cancel).ConfigureAwait(false);
        }, cancel).ConfigureAwait(false);
    }
}
