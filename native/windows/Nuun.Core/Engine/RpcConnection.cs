using System.Collections.Concurrent;
using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Nu9ve.Engine;
using Nuun.Core.Localization;

namespace Nuun.Core.Engine;

/// <summary>
/// A failure the engine reported (`{"ok": false, "error": {code, message, reason?}}`) or the transport hit. It is
/// the app's face of the core's <see cref="EngineException"/>: views compare <see cref="Code"/> and never parse text.
/// </summary>
public sealed class EngineFailure(string code, string message, string? reason = null) : Exception(message)
{
    public string Code { get; } = code;

    /// <summary>Why it is `not_ported` (`method_unavailable`, `platform_unavailable`…), when the engine said it.</summary>
    public string? Reason { get; } = reason;

    /// <summary>The core's checked error, kept with its code and reason.</summary>
    public static EngineFailure From(EngineException error) => new(error.Code, error.Message, error.Reason);
}

// Mismo protocolo que native/Nuun/Sources/NuunCore/Protocol.swift (PersistentBackend) y que nu9ve-engine-v1:
// una línea JSON por petición `{"id", "method", "params"}` y una por respuesta. El sobre se comprueba con
// `EngineEnvelope` del core (§3: id, `ok`, exactamente uno de `data` o `error`, `reason` en `not_ported`).
// El transporte es independiente del proceso para poder probarlo con flujos en memoria.
/// <summary>Line-delimited JSON RPC over a pair of streams, with id correlation and cancellation.</summary>
public sealed class RpcConnection : IAsyncDisposable
{
    readonly Stream output;
    readonly StreamReader input;
    readonly ConcurrentDictionary<long, TaskCompletionSource<JsonNode?>> pending = new();
    readonly SemaphoreSlim writeLock = new(1, 1);
    readonly CancellationTokenSource stop = new();
    readonly Task reader;
    long nextId;

    public RpcConnection(Stream fromEngine, Stream toEngine)
    {
        input = new StreamReader(fromEngine, new UTF8Encoding(false));
        output = toEngine;
        reader = Task.Run(ReadLoopAsync);
    }

    /// <summary>
    /// The envelope rule shared with Swift, through the core's <see cref="EngineEnvelope"/>: data on success, an
    /// <see cref="EngineFailure"/> otherwise. A parsed node without `id` (a test, a one-shot answer read elsewhere)
    /// is checked as `id: null`.
    /// </summary>
    public static JsonNode? Unwrap(JsonNode? envelope)
    {
        if (envelope is not JsonObject obj) throw new EngineFailure(EngineErrorCodes.InvalidResponse, "Respuesta sin sobre");
        var copy = (JsonObject)obj.DeepClone();
        if (!copy.ContainsKey("id")) copy["id"] = null;
        return Unwrap(copy.ToJsonString());
    }

    /// <summary>One envelope as text, whatever its id.</summary>
    public static JsonNode? Unwrap(string text)
    {
        if (!EngineEnvelope.TryParse(text, out var envelope, out var problem) || envelope is null)
            throw new EngineFailure(EngineErrorCodes.InvalidResponse, $"Respuesta inválida del motor: {EngineEnvelope.Why(problem)}");
        if (envelope.Ok) return envelope.Data;
        throw EngineFailure.From(EngineException.FromEngineError(envelope.Error!));
    }

    public async Task<JsonNode?> CallAsync(string method, JsonObject? parameters = null, CancellationToken cancellation = default)
    {
        var id = Interlocked.Increment(ref nextId);
        var completion = new TaskCompletionSource<JsonNode?>(TaskCreationOptions.RunContinuationsAsynchronously);
        pending[id] = completion;
        // A node has one parent: parameters already sent once (a retry, a poll) travel as a copy.
        JsonNode body = parameters is null ? new JsonObject() : parameters.Parent is null ? parameters : parameters.DeepClone();
        var request = new JsonObject { ["id"] = id, ["method"] = method, ["params"] = body };
        var line = Encoding.UTF8.GetBytes(request.ToJsonString() + "\n");
        await writeLock.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            await output.WriteAsync(line, cancellation).ConfigureAwait(false);
            await output.FlushAsync(cancellation).ConfigureAwait(false);
        }
        catch (Exception error) when (error is IOException or ObjectDisposedException)
        {
            pending.TryRemove(id, out _);
            throw new EngineFailure("reader_unavailable", error.Message);
        }
        finally { writeLock.Release(); }
        // A cancelled caller stops waiting; a late answer for its id is dropped by the reader.
        using var registration = cancellation.Register(() =>
        {
            if (pending.TryRemove(id, out var waiting)) waiting.TrySetCanceled(cancellation);
        });
        return await completion.Task.ConfigureAwait(false);
    }

    async Task ReadLoopAsync()
    {
        try
        {
            while (!stop.IsCancellationRequested)
            {
                var line = await input.ReadLineAsync(stop.Token).ConfigureAwait(false);
                if (line is null) break;
                if (line.Length == 0) continue;
                if (EngineEnvelope.TryParse(line, out var envelope, out var problem) && envelope is not null)
                {
                    // Only integer ids are ours; anything else is an answer nobody here asked for.
                    if (envelope.Id.Kind != EngineId.IdKind.Integer || !long.TryParse(envelope.Id.Text, out var id)) continue;
                    if (!pending.TryRemove(id, out var waiting)) continue;
                    if (envelope.Ok) waiting.TrySetResult(envelope.Data);
                    else waiting.TrySetException(EngineFailure.From(EngineException.FromEngineError(envelope.Error!)));
                }
                else if (IdOf(line) is { } broken && pending.TryRemove(broken, out var waiting))
                {
                    // A broken envelope for a known id fails that call instead of leaving it waiting (§2.1).
                    waiting.TrySetException(new EngineFailure(EngineErrorCodes.InvalidResponse, $"Respuesta inválida del motor: {EngineEnvelope.Why(problem)}"));
                }
            }
        }
        catch (Exception error) when (error is OperationCanceledException or IOException or ObjectDisposedException) { }
        finally
        {
            foreach (var key in pending.Keys)
                if (pending.TryRemove(key, out var waiting))
                    waiting.TrySetException(new EngineFailure("reader_unavailable", "Lector reiniciado"));
        }
    }

    static long? IdOf(string line)
    {
        try { return JsonNode.Parse(line)?["id"] is JsonValue v && v.TryGetValue<long>(out var id) ? id : null; }
        catch (JsonException) { return null; }
        catch (InvalidOperationException) { return null; }
    }

    public async ValueTask DisposeAsync()
    {
        stop.Cancel();
        try { await output.DisposeAsync().ConfigureAwait(false); } catch (IOException) { }
        input.Dispose();
        try { await reader.ConfigureAwait(false); } catch (OperationCanceledException) { }
        stop.Dispose();
        writeLock.Dispose();
    }
}

/// <summary>Finds and starts the Rust engine (`engine/nuun-engine`). There is no other engine on Windows.</summary>
public static class EngineProcess
{
    /// <summary>
    /// `NUUN_ENGINE_BIN`, or bundled next to the app as `engine\nuun-engine.exe` (nove's layout). Null when there is
    /// neither: the window then shows the maqueta, labelled as such.
    /// </summary>
    public static string? FindRustEngine()
    {
        var configured = Environment.GetEnvironmentVariable("NUUN_ENGINE_BIN");
        if (!string.IsNullOrEmpty(configured)) return File.Exists(configured) ? configured : null;
        var bundled = Path.Combine(AppContext.BaseDirectory, "engine", "nuun-engine.exe");
        return File.Exists(bundled) ? bundled : null;
    }

    /// <summary>The persistent reader: `nuun-engine [--state-dir …] rpc-serve`, without a console window.</summary>
    public static (Process Process, RpcConnection Connection) StartRust(string binary, string? stateDirectory)
    {
        var start = new ProcessStartInfo(binary)
        {
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            UseShellExecute = false,
            CreateNoWindow = true,
        };
        if (stateDirectory is not null) { start.ArgumentList.Add("--state-dir"); start.ArgumentList.Add(stateDirectory); }
        start.ArgumentList.Add("rpc-serve");
        var process = Process.Start(start) ?? throw new EngineFailure(EngineErrorCodes.StartupFailed, "No se pudo iniciar el motor de Rust");
        return (process, new RpcConnection(process.StandardOutput.BaseStream, process.StandardInput.BaseStream));
    }
}

/// <summary>
/// Writes to the Rust engine, and the reads it answers only once: one process per request
/// (`nuun-engine [--state-dir …] rpc`), as the Mac app does, so a write never shares a process with the reader. Each
/// worker runs through the core's <see cref="OneShotWorker"/>: inside a Job Object, with its cancel file in
/// `NUUN_CANCEL_FILE`, and cut with `TerminateJobObject` only after the grace period (nu9ve-engine-v1 §6.2).
/// </summary>
public static class EngineWrites
{
    /// <summary>The variable through which a worker learns its cancel file (engine `interrupt.rs`).</summary>
    public const string CancelFileVariable = "NUUN_CANCEL_FILE";

    /// <summary>How long a cancelled worker has to reach its next recoverable point before it is cut.</summary>
    public static TimeSpan GracePeriod { get; set; } = TimeSpan.FromSeconds(10);

    public static Task<JsonNode?> CallOnceAsync(string binary, string? stateDirectory, string method, JsonObject parameters,
        CancellationToken cancellation = default) => RunAsync(binary, stateDirectory, method, parameters, cancellation);

    /// <summary>
    /// A long write (`apply`, `resume`) that can be cancelled: cancelling creates the worker's cancel file and the
    /// engine stops at the next recoverable point, records the job `paused` and answers `cancelled`. Only a worker
    /// that does not stop within <see cref="GracePeriod"/> is cut; then the call fails with `worker_terminated` and the
    /// job is resumed from its journal.
    /// </summary>
    public static Task<JsonNode?> CallCancellableAsync(string binary, string? stateDirectory, string method, JsonObject parameters,
        CancellationToken cancellation) => RunAsync(binary, stateDirectory, method, parameters, cancellation);

    static async Task<JsonNode?> RunAsync(string binary, string? stateDirectory, string method, JsonObject parameters,
        CancellationToken cancellation)
    {
        var arguments = new List<string>();
        if (stateDirectory is not null) { arguments.Add("--state-dir"); arguments.Add(stateDirectory); }
        arguments.Add("rpc");
        var request = new JsonObject { ["id"] = 1, ["method"] = method, ["params"] = parameters.DeepClone() };
        OneShotResult result;
        try
        {
            result = await OneShotWorker.RunAsync(new OneShotRequest(binary, arguments, request.ToJsonString())
            {
                CancelFileVariable = CancelFileVariable,
                GracePeriod = GracePeriod,
            }, cancellation).ConfigureAwait(false);
        }
        catch (Exception error) when (error is InvalidOperationException or System.ComponentModel.Win32Exception)
        {
            throw new EngineFailure(EngineErrorCodes.StartupFailed, $"No se pudo iniciar el motor de Rust: {error.Message}");
        }
        if (result.End == OneShotEnd.Terminated)
            throw new EngineFailure("worker_terminated", "El motor no se detuvo a tiempo y se cortó; lo ya verificado queda y se puede reanudar.");
        if (string.IsNullOrWhiteSpace(result.Output))
            throw new EngineFailure(EngineErrorCodes.ConnectionLost, Loc.F("El motor terminó sin responder (código {0}).", result.ExitCode?.ToString() ?? "—"));
        try
        {
            return EngineEnvelope.Unwrap(Encoding.UTF8.GetBytes(result.Output.Trim()), EngineId.Of(1));
        }
        catch (EngineException error) { throw EngineFailure.From(error); }
    }

    /// <summary>`register_volume`: configuration only (the catalog), never media. External unless <paramref name="allowLocal"/>.</summary>
    public static Task<JsonNode?> RegisterVolumeAsync(string binary, string? stateDirectory, string name, string role, string root,
        string? prefix, bool allowLocal, CancellationToken cancellation = default)
    {
        var parameters = new JsonObject { ["name"] = name, ["role"] = role, ["root"] = root, ["allow_local"] = allowLocal };
        if (!string.IsNullOrWhiteSpace(prefix)) parameters["prefix"] = prefix.Trim();
        return CallOnceAsync(binary, stateDirectory, "register_volume", parameters, cancellation);
    }

    /// <summary>`discover` (read only, one-shot): what a card holds, grouped in units.</summary>
    public static async Task<Discovery> DiscoverAsync(string binary, string? stateDirectory, string source, CancellationToken cancellation = default) =>
        Discovery.Parse(await CallOnceAsync(binary, stateDirectory, "discover", new JsonObject { ["source"] = source }, cancellation).ConfigureAwait(false));

    /// <summary>The engine's codes in words, for the views.</summary>
    public static string Explain(EngineFailure failure) => failure.Code switch
    {
        "external_required" => Loc.T("Ese disco no es externo. Si de verdad quieres usar una carpeta interna como destino, marca «Es una carpeta interna»."),
        "volume_exists" => Loc.T("Ya hay un destino con ese nombre o en esa carpeta."),
        "invalid_role" => Loc.T("El papel debe ser Archivo o Trabajo."),
        "invalid_tag" => Loc.T("El nombre necesita al menos una letra o un número."),
        "unsafe_path" => Loc.T("La carpeta dentro del disco debe ser relativa, con «/» y sin «..»."),
        "job_busy" => Loc.T("Otra operación de media está en curso. Intenta de nuevo al terminar."),
        "recycle_bin_unavailable" => Loc.T("La unidad no tiene Papelera de reciclaje (extraíble o de red), así que no se borró nada. Revísalo y, si ya no lo necesitas, bórralo a mano desde el Explorador."),
        "volume_offline" => Loc.T("Esa carpeta no está disponible. ¿El disco está conectado?"),
        "volume_identity_unavailable" => Loc.T("Windows no dijo en qué disco físico está ese volumen; nüün no registra un destino sin saberlo."),
        "confirmation_required" => Loc.T("Sin copia para editar, confirma «sólo respaldo» para esta operación."),
        "work_required" => Loc.T("Elige un disco de trabajo o confirma «sólo respaldo»."),
        "same_physical_disk" => Loc.T("Archivo y trabajo están en el mismo disco físico: no serían dos copias independientes."),
        "overlapping_roots" => Loc.T("La fuente y un destino se solapan: elige otra carpeta."),
        "source_on_work_disk" => Loc.T("Esa carpeta ya está en el disco de trabajo: elige sólo respaldo."),
        "card_root_required" => Loc.T("Sólo se libera la raíz de una tarjeta montada; una carpeta se respalda sin limpiar."),
        "insufficient_space" => Loc.English ? failure.Message : failure.Message.Replace("Insufficient free space on", "No hay espacio suficiente en"),
        "destination_conflict" => Loc.T("En el destino hay un archivo distinto con el mismo nombre; nada se reemplaza."),
        "plan_changed" or "source_changed" => Loc.T("La fuente cambió desde la revisión: vuelve a revisar el plan."),
        "cancelled" => Loc.T("En pausa en un punto recuperable: lo copiado queda verificado y nada se limpió."),
        "worker_terminated" => Loc.T(failure.Message),
        "device_unavailable" => Loc.T("No se pudo leer ni crear la identidad de este dispositivo."),
        "not_ported" when failure.Reason == "platform_unavailable" => Loc.T("Esto todavía no existe en Windows: el motor sólo lo hace en macOS por ahora."),
        "not_ported" => Loc.T("Esta versión del motor todavía no hace esto en este sistema."),
        "engine_missing" or "startup_failed" => Loc.T("No se encontró el motor de nüün junto a la app."),
        _ => failure.Message,
    };
}

/// <summary>Ends an engine process when its client is disposed.</summary>
public sealed class ProcessOwner(Process process) : IAsyncDisposable
{
    public ValueTask DisposeAsync()
    {
        try { if (!process.HasExited) process.Kill(); } catch (InvalidOperationException) { }
        process.Dispose();
        return ValueTask.CompletedTask;
    }
}

/// <summary>
/// The engine for the views (<see cref="IEngineCalls"/>): reads through the persistent `rpc-serve`, except those the
/// engine answers only once (`ONCE_READS` in engine/nuun-engine/src/main.rs), which run in an `rpc` worker like every
/// write. A read the reader refuses as `read_only` is asked again once. <see cref="AnsweredBy"/> says which transport
/// answered each method (Ajustes → Diagnóstico), like the Mac's `answeredBy`.
/// </summary>
public sealed class LiveEngineCalls(RpcConnection reader, string binary, string? stateDirectory) : IEngineCalls
{
    // engine/nuun-engine/src/main.rs `ONCE_READS`, read on 2026-12-18. `KEPT_READS` (project_picks, items_inbox) stay in
    // the reader: the engine keeps them there so a field can ask them on every keystroke.
    static readonly HashSet<string> OnceReads =
    [
        "catalog_snapshots", "catalog_snapshot_verify", "download_batch_history", "download_batches", "bookmarks",
        "project_keys", "suite_profiles", "storage_accumulations", "code_projects", "code_project_changes",
        "suite_adopt_volume", "suite_suggestions", "conversations_status", "volume_apps", "work_copies",
        "missions_archived_review", "clipper_restore_plan", "save_all_work_plan", "clipper_project_status",
        "save_all_review", "save_all_draft", "discover", "finals_status", "captures", "publications",
        "retitle_operations", "collection_release_plans", "resolve", "capture_discard_check", "sources", "handoff",
    ];

    readonly ConcurrentDictionary<string, string> answeredBy = new();

    public bool IsLive => true;
    public string Binary => binary;
    public string? StateDirectory => stateDirectory;

    /// <summary>Method → "rpc-serve" or "rpc", for each method answered so far.</summary>
    public IReadOnlyDictionary<string, string> AnsweredBy => answeredBy;

    /// <summary>Raised after a write answered (on a worker thread): the window reads its state again.</summary>
    public event Action<string>? Wrote;

    public async Task<JsonNode?> ReadAsync(string method, JsonObject? parameters = null, CancellationToken cancellation = default)
    {
        if (OnceReads.Contains(method)) return await OnceAsync(method, parameters, cancellation).ConfigureAwait(false);
        try
        {
            var data = await reader.CallAsync(method, parameters, cancellation).ConfigureAwait(false);
            answeredBy[method] = "rpc-serve";
            return data;
        }
        catch (EngineFailure failure) when (failure.Code == EngineErrorCodes.ReadOnly)
        {
            return await OnceAsync(method, parameters, cancellation).ConfigureAwait(false);
        }
    }

    /// <summary>Reads the engine answered in one shot because its reader does not keep them.</summary>
    public static bool AnsweredOnce(string method) => OnceReads.Contains(method);

    public async Task<JsonNode?> WriteAsync(string method, JsonObject parameters, CancellationToken cancellation = default)
    {
        var data = await EngineWrites.CallOnceAsync(binary, stateDirectory, method, parameters, cancellation).ConfigureAwait(false);
        answeredBy[method] = "rpc";
        Wrote?.Invoke(method);
        return data;
    }

    async Task<JsonNode?> OnceAsync(string method, JsonObject? parameters, CancellationToken cancellation)
    {
        var data = await EngineWrites.CallOnceAsync(binary, stateDirectory, method, parameters ?? new JsonObject(), cancellation).ConfigureAwait(false);
        answeredBy[method] = "rpc";
        return data;
    }
}
