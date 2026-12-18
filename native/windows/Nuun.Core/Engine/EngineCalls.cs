using System.Text.Json.Nodes;

namespace Nuun.Core.Engine;

/// <summary>
/// The engine methods a page asks by name (Biblioteca, the Home panels), as the Mac app's `oneShot`. The shell
/// implements it and exposes it as <c>state.Calls</c>: reads go to the reader it keeps (or a one-shot `rpc` for the
/// reads `rpc-serve` does not answer) and each write to its own `rpc` worker. A failure arrives as
/// <see cref="EngineFailure"/> with the engine's code. With <see cref="IsLive"/> false there is no engine: a page
/// explains it and never invents data.
/// </summary>
public interface IEngineCalls
{
    bool IsLive { get; }
    Task<JsonNode?> ReadAsync(string method, JsonObject? parameters = null, CancellationToken cancellation = default);
    Task<JsonNode?> WriteAsync(string method, JsonObject parameters, CancellationToken cancellation = default);
}
