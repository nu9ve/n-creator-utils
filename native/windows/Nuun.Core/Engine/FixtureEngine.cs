using System.Reflection;
using System.Text.Json.Nodes;

namespace Nuun.Core.Engine;

/// <summary>
/// Maqueta: datos ficticios con la forma del motor real, para ver temas y pantallas en Windows sin
/// el motor de Rust ni discos. No lee ni escribe ningún volumen; «aplicar» sólo emite progreso simulado,
/// y la UI lo rotula como maqueta. Nunca usa SDs ni discos reales (AGENTS.md).
/// </summary>
public sealed class FixtureEngine(TimeSpan? step = null) : IMediaEngine
{
    readonly TimeSpan step = step ?? TimeSpan.FromMilliseconds(140);
    public bool IsFixture => true;

    static JsonNode? Load(string name)
    {
        var assembly = typeof(FixtureEngine).Assembly;
        var resource = assembly.GetManifestResourceNames().Single(n => n.EndsWith($"Fixtures.{name}", StringComparison.Ordinal));
        using var stream = assembly.GetManifestResourceStream(resource)!;
        return JsonNode.Parse(stream);
    }

    public Task<Snapshot> SnapshotAsync(CancellationToken cancellation = default) =>
        Task.FromResult(Snapshot.Parse(Load("snapshot.json")));

    public Task<IReadOnlyList<RecipeCard>> RecipeAsync(CancellationToken cancellation = default) =>
        Task.FromResult(RecipeCard.ParseSummary(Load("recipe.json")));

    public async Task<IReadOnlyList<Volume>> VolumesAsync(CancellationToken cancellation = default) =>
        (await SnapshotAsync(cancellation).ConfigureAwait(false)).Volumes;

    public async Task<IReadOnlyList<SourceCard>> SourceCardsAsync(CancellationToken cancellation = default) =>
        (await SnapshotAsync(cancellation).ConfigureAwait(false)).Cards;

    public Task<PlanPreview> PlanAsync(PlanRequest request, CancellationToken cancellation = default)
    {
        var source = request.Source;
        var name = string.IsNullOrWhiteSpace(request.Project) ? "proyecto-demo" : request.Project.Trim();
        // Same plan the Mac README screenshot shows (fixture data): one clip and the camera's support files.
        var sony = source.Family == "sony";
        PlanItem[] items = sony
            ? [new("C0001.MP4", name, 4_200_000, [PlanDestination.Archive, PlanDestination.Work], 1, "Liberar tras verificar", false),
               new("Datos de cámara", name, 8_000, [PlanDestination.Archive], 1, "Conservar índices · formato en cámara", true)]
            : [new("DJI_0001.JPG", name, 9_400_000, [PlanDestination.Archive, PlanDestination.Work], 1, "Liberar tras verificar", false),
               new("DJI_0002.JPG", name, 9_100_000, [PlanDestination.Archive, PlanDestination.Work], 1, "Liberar tras verificar", false),
               new("Registro de vuelo", name, 64_000, [PlanDestination.Archive], 1, "Sólo respaldo", true)];
        string[] steps = ["Respaldo en MEDIA", "Copias para editar en SSD verificadas antes de limpiar"];
        var warning = sony ? "Después de verificar se borran los clips; termina con formato en la cámara." : "Después de verificar se vacía la tarjeta.";
        return Task.FromResult(new PlanPreview($"fixture-{Math.Abs(source.Path.GetHashCode()) % 100000:00000}", name,
            items.Sum(i => i.Files), items.Sum(i => i.Bytes), steps, warning, items));
    }

    public async Task ApplyAsync(PlanPreview plan, IProgress<ActionProgress> progress, CancellationToken cancellation = default)
    {
        // Read + verify on each destination + reread before cleanup, as one measure (ActionMeter).
        // Bytes copied and verified on every destination: the plan size times its destinations.
        var total = plan.Items.Sum(i => i.Bytes * i.Destinations.Count);
        long done = 0;
        var files = 0;
        var log = new List<string>();
        foreach (var item in plan.Items)
        {
            foreach (var destination in item.Destinations)
            {
                var target = destination == PlanDestination.Archive ? "MEDIA" : "EDICION";
                const int slices = 8;
                for (var s = 0; s < slices; s++)
                {
                    cancellation.ThrowIfCancellationRequested();
                    done += item.Bytes / slices;
                    progress.Report(new("Copiando y verificando", Math.Min(done, total), total, files, plan.Files,
                        item.Name, "SD", target, [.. log], false));
                    await Task.Delay(step, cancellation).ConfigureAwait(false);
                }
                log.Add($"✓ copiado y verificado {item.Name} → {target}");
            }
            files++;
        }
        log.Add(plan.ReleasesSource ? "− liberado de la tarjeta tras verificar (maqueta: no se borró nada)" : "= la tarjeta se conserva");
        progress.Report(new("Listo", total, total, files, plan.Files, null, null, null, [.. log], true));
    }

    public Task ResumeAsync(string jobId, IProgress<ActionProgress> progress, CancellationToken cancellation = default) =>
        throw new EngineFailure("not_ported", "La maqueta no guarda jobs que reanudar");

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;
}

/// <summary>Where one-shot writes run: the Rust binary and its catalog (`--state-dir`).</summary>
public sealed record EngineWorker(string Binary, string? StateDirectory);

/// <summary>
/// The real engine. Reads go through the persistent `rpc-serve` connection; `plan_document`, `apply` and `resume`
/// each run in their own `rpc` worker (as the Mac app does), so a write never shares a process with the reader.
/// Without a <paramref name="worker"/> (a reader alone, as in the contract tests) planning answers `not_ported`.
/// </summary>
public sealed class RpcEngine(RpcConnection connection, IAsyncDisposable? owner = null, EngineWorker? worker = null) : IMediaEngine
{
    /// <summary>How often the Result view reads the job while a worker copies.</summary>
    public TimeSpan PollInterval { get; init; } = TimeSpan.FromMilliseconds(500);

    public bool IsFixture => false;

    public async Task<Snapshot> SnapshotAsync(CancellationToken cancellation = default) =>
        Snapshot.Parse(await connection.CallAsync("snapshot", null, cancellation).ConfigureAwait(false));

    public async Task<IReadOnlyList<RecipeCard>> RecipeAsync(CancellationToken cancellation = default) =>
        RecipeCard.ParseSummary(await connection.CallAsync("recipe", null, cancellation).ConfigureAwait(false));

    public async Task<IReadOnlyList<Volume>> VolumesAsync(CancellationToken cancellation = default) =>
        (await connection.CallAsync("volumes", null, cancellation).ConfigureAwait(false) as JsonArray ?? []).Where(n => n is not null).Select(n => Volume.Parse(n!)).ToList();

    public async Task<IReadOnlyList<SourceCard>> SourceCardsAsync(CancellationToken cancellation = default) =>
        (await connection.CallAsync("source_cards", null, cancellation).ConfigureAwait(false) as JsonArray ?? []).Where(n => n is not null).Select(n => SourceCard.Parse(n!)).ToList();

    EngineWorker Worker => worker ?? throw new EngineFailure("not_ported", "Este motor no planea ni respalda en Windows");

    /// <summary>`plan_document`: the engine builds, checks and stores the reviewed plan; nothing is copied.</summary>
    public async Task<PlanPreview> PlanAsync(PlanRequest request, CancellationToken cancellation = default)
    {
        var w = Worker;
        var document = await EngineWrites.CallOnceAsync(w.Binary, w.StateDirectory, "plan_document", request.Parameters(), cancellation)
            .ConfigureAwait(false);
        if (document is not JsonValue value || !value.TryGetValue<string>(out var text))
            throw new EngineFailure("invalid_response", "plan_document no devolvió el documento");
        return PlanPreview.FromDocument(text, request.Archive, request.Work);
    }

    /// <summary>`apply` with the exact reviewed document and digest.</summary>
    public Task ApplyAsync(PlanPreview plan, IProgress<ActionProgress> progress, CancellationToken cancellation = default)
    {
        if (plan.Document is null || plan.Digest is null)
            throw new EngineFailure("invalid_plan", "Ese plan no viene del motor: no se aplica");
        return RunJobAsync("apply", new JsonObject { ["plan"] = plan.Document, ["digest"] = plan.Digest }, plan.Id, progress, cancellation);
    }

    public Task ResumeAsync(string jobId, IProgress<ActionProgress> progress, CancellationToken cancellation = default) =>
        RunJobAsync("resume", new JsonObject { ["job_id"] = jobId }, jobId, progress, cancellation);

    async Task RunJobAsync(string method, JsonObject parameters, string jobId, IProgress<ActionProgress> progress, CancellationToken cancellation)
    {
        var w = Worker;
        using var stopWatching = new CancellationTokenSource();
        // The worker writes the job's progress to the catalog; the persistent reader shows it (Mac: `job` every second).
        var watching = Task.Run(async () =>
        {
            while (!stopWatching.IsCancellationRequested)
            {
                await Task.Delay(PollInterval, stopWatching.Token).ConfigureAwait(false);
                try
                {
                    var job = await connection.CallAsync("job", new JsonObject { ["job_id"] = jobId }, stopWatching.Token).ConfigureAwait(false);
                    if (job?["progress"] is JsonObject && !stopWatching.IsCancellationRequested) progress.Report(ActionProgress.FromJob(job, false));
                }
                catch (EngineFailure) { } // Not created yet, or the reader restarted: the next read tries again.
            }
        });
        JsonNode? result;
        try
        {
            result = await EngineWrites.CallCancellableAsync(w.Binary, w.StateDirectory, method, parameters, cancellation).ConfigureAwait(false);
        }
        finally
        {
            stopWatching.Cancel();
            try { await watching.ConfigureAwait(false); } catch (OperationCanceledException) { }
        }
        progress.Report(ActionProgress.FromJob(result, true));
    }

    public async ValueTask DisposeAsync()
    {
        await connection.DisposeAsync().ConfigureAwait(false);
        if (owner is not null) await owner.DisposeAsync().ConfigureAwait(false);
    }
}

/// <summary>
/// Method by method (Rust analysis §7, bitácora history): ask <paramref name="primary"/> and, when it answers `not_ported`, ask
/// <paramref name="fallback"/>. This is how the Windows window uses the Rust engine while it grows. The window still
/// says «Maqueta» while any read falls back to fixture data.
/// </summary>
public sealed class MethodByMethodEngine(IMediaEngine primary, IMediaEngine fallback) : IMediaEngine
{
    readonly HashSet<string> answeredByPrimary = [];
    /// <summary>Still a maqueta until the primary engine answers `snapshot` with this PC's real catalog.</summary>
    public bool IsFixture => fallback.IsFixture && !RealSnapshot;
    /// <summary>The views show real data: plans and applies must never fall back to the simulated ones.</summary>
    public bool RealSnapshot { get { lock (answeredByPrimary) return answeredByPrimary.Contains("snapshot"); } }
    /// <summary>Methods the primary engine answered so far (shown in Ajustes → Motor).</summary>
    public IReadOnlyCollection<string> AnsweredByPrimary => answeredByPrimary;

    async Task<T> Try<T>(string method, Func<IMediaEngine, Task<T>> call)
    {
        try
        {
            var value = await call(primary).ConfigureAwait(false);
            lock (answeredByPrimary) answeredByPrimary.Add(method);
            return value;
        }
        catch (EngineFailure failure) when (failure.Code is "not_ported")
        {
            return await call(fallback).ConfigureAwait(false);
        }
    }

    public Task<Snapshot> SnapshotAsync(CancellationToken cancellation = default) => Try("snapshot", e => e.SnapshotAsync(cancellation));
    public Task<IReadOnlyList<RecipeCard>> RecipeAsync(CancellationToken cancellation = default) => Try("recipe", e => e.RecipeAsync(cancellation));
    public Task<IReadOnlyList<Volume>> VolumesAsync(CancellationToken cancellation = default) => Try("volumes", e => e.VolumesAsync(cancellation));
    public Task<IReadOnlyList<SourceCard>> SourceCardsAsync(CancellationToken cancellation = default) => Try("source_cards", e => e.SourceCardsAsync(cancellation));

    /// <summary>Only what the primary engine itself answers (never the fallback): real data, or null when not ported.</summary>
    public async Task<T?> PrimaryOnlyAsync<T>(Func<IMediaEngine, Task<T>> call) where T : class
    {
        try { return await call(primary).ConfigureAwait(false); }
        catch (EngineFailure failure) when (failure.Code is "not_ported") { return null; }
    }
    // A simulated plan of a real card would look like a backup that never happened: with a real snapshot, plan and
    // apply go to the primary engine only and its `not_ported` reaches the person.
    public Task<PlanPreview> PlanAsync(PlanRequest request, CancellationToken cancellation = default) =>
        RealSnapshot ? primary.PlanAsync(request, cancellation) : Try("plan", e => e.PlanAsync(request, cancellation));
    public Task ApplyAsync(PlanPreview plan, IProgress<ActionProgress> progress, CancellationToken cancellation = default) =>
        RealSnapshot ? primary.ApplyAsync(plan, progress, cancellation)
            : Try("apply", async e => { await e.ApplyAsync(plan, progress, cancellation).ConfigureAwait(false); return true; });
    /// <summary>Only the primary engine keeps jobs: resuming never falls back to the maqueta.</summary>
    public Task ResumeAsync(string jobId, IProgress<ActionProgress> progress, CancellationToken cancellation = default) =>
        primary.ResumeAsync(jobId, progress, cancellation);

    public async ValueTask DisposeAsync()
    {
        await primary.DisposeAsync().ConfigureAwait(false);
        await fallback.DisposeAsync().ConfigureAwait(false);
    }
}

/// <summary>
/// The views' engine with the maqueta (<see cref="IEngineCalls"/>): nothing is live, so every call answers
/// `not_ported` and each view says why instead of showing fixture data that would look real.
/// </summary>
public sealed class MaquetaCalls : IEngineCalls
{
    public bool IsLive => false;

    public Task<JsonNode?> ReadAsync(string method, JsonObject? parameters = null, CancellationToken cancellation = default) =>
        Task.FromException<JsonNode?>(new EngineFailure("not_ported", $"La maqueta no tiene «{method}»: hace falta el motor de Rust junto a la app.", "maqueta"));

    public Task<JsonNode?> WriteAsync(string method, JsonObject parameters, CancellationToken cancellation = default) =>
        Task.FromException<JsonNode?>(new EngineFailure("not_ported", $"La maqueta no escribe «{method}»: hace falta el motor de Rust junto a la app.", "maqueta"));
}
