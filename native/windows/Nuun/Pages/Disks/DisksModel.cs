using System.Text.Json.Nodes;
using Nu9ve.WinUI;
using Nuun.Core.Disks;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Pages.Disks;

/// <summary>Which screen of Discos is on: the map, or one of the sheets the Mac opens over it.</summary>
public enum DisksScreen { Map, Accumulations, Copy, Release }

/// <summary>
/// What Biblioteca → Discos knows between draws (DisksView.swift's part of `Model`): the disks of `storage_overview`, the
/// folder on screen, the scan or comparison running, the last Acumulados scan and the sheet open. The views draw from
/// here and call <see cref="Notify"/> after each change; nothing here invents a value the engine did not give.
/// </summary>
public static class DisksModel
{
    public static DisksScreen Screen { get; set; } = DisksScreen.Map;

    public static IReadOnlyList<JsonNode?> Targets { get; private set; } = [];
    public static bool Loaded { get; private set; }
    public static bool Loading { get; private set; }
    public static string? TargetId { get; private set; }
    /// <summary>The folder on screen, relative to the disk's root; "" is the root.</summary>
    public static string FolderPath { get; private set; } = "";
    /// <summary>The row in focus (a folder or file path); null is the folder on screen.</summary>
    public static string? Selection { get; set; }
    public static JsonNode? Tree { get; private set; }
    public static JsonNode? Accumulations { get; set; }
    /// <summary>A warning in words (storageError); empty when there is none.</summary>
    public static string Error { get; set; } = "";
    /// <summary>`storage_progress.running`: the scan or comparison in course, this window's or the CLI's.</summary>
    public static JsonNode? Run { get; private set; }
    /// <summary>Cancels this window's own scan or comparison (its own `rpc` worker); null when it did not start one.</summary>
    static CancellationTokenSource? runCancel;
    public static bool OwnsRun => runCancel is not null;
    public static bool AccumulationsRunning { get; private set; }
    public static bool AnalysisRunning => J.S(Run, "kind") == "scan" || AccumulationsRunning;
    public static bool StorageRunning => Run is not null || runCancel is not null;

    static DisksPreferences? preferences;
    public static DisksPreferences Preferences => preferences ??= DisksPreferences.Parse(Storage.Read(DisksPreferences.FileName));
    public static string Lens
    {
        get => Preferences.Lens;
        set { Preferences.Lens = value; Storage.Write(DisksPreferences.FileName, Preferences.Serialize()); Notify(); }
    }

    /// <summary>Raised after every change; the page draws again.</summary>
    public static event Action? Changed;
    public static void Notify() => Changed?.Invoke();

    /// <summary>Raised when only the run's measure changed: the footer draws again, not the map.</summary>
    public static event Action? RunChanged;

    public static JsonNode? Target => Targets.FirstOrDefault(t => DiskTargets.Id(t) == TargetId);
    /// <summary>What the footer acts on: the selected row, otherwise the folder on screen.</summary>
    public static string ActionPath => Selection ?? FolderPath;

    static IReadOnlySet<string>? writes;

    /// <summary>
    /// The writes this engine declares on this system (`engine_info.writes`), to show a Unix-only action explained and
    /// disabled instead of failing. Empty when the engine cannot be asked.
    /// </summary>
    public static async Task<IReadOnlySet<string>> WritesAsync(AppState state)
    {
        if (writes is not null) return writes;
        try
        {
            var info = await state.Calls.ReadAsync("engine_info");
            writes = J.Strings(info, "writes").ToHashSet(StringComparer.Ordinal);
        }
        catch (EngineFailure) { return new HashSet<string>(); }
        return writes;
    }

    // ----- Reads -----

    public static async Task LoadAsync(AppState state)
    {
        if (!state.Calls.IsLive || Loading) return;
        Loading = true;
        Notify();
        try
        {
            var data = J.Copy(await state.Calls.ReadAsync("storage_overview"));
            Targets = J.Arr(data, "targets");
            Loaded = true;
            Follow(state, J.At(data, "running"));
            if (Target is null) Select(DiskTargets.Preferred(Targets), reload: false);
            await LoadTreeAsync(state);
            // U2: the last Acumulados scan, to mark where on this disk there is something to review.
            if (Accumulations is null) await LoadAccumulationsAsync(state);
        }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); }
        finally { Loading = false; }
        Notify();
    }

    public static async Task LoadTreeAsync(AppState state)
    {
        if (Target is not { } target || !DiskTargets.Indexed(target)) { Tree = null; Notify(); return; }
        try
        {
            Tree = J.Copy(await state.Calls.ReadAsync("storage_tree", new JsonObject { ["target"] = DiskTargets.Id(target), ["path"] = FolderPath }));
        }
        catch (EngineFailure failure) when (failure.Code == "unknown_path" && FolderPath.Length > 0)
        {
            // The folder left the index after a newer scan.
            FolderPath = "";
            Selection = null;
            await LoadTreeAsync(state);
            return;
        }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); }
        Notify();
    }

    public static async Task LoadAccumulationsAsync(AppState state)
    {
        try { Accumulations = J.Copy(await state.Calls.ReadAsync("storage_accumulations")); }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); }
        Notify();
    }

    /// <summary>
    /// The disk and folder a `nuun://show` asked for (<see cref="MainWindow.TakeDiskRequest"/>). An unknown disk falls
    /// back to the preferred one when the overview is read, and a folder no longer indexed to the disk's root.
    /// </summary>
    public static void Open(string target, string path, AppState state)
    {
        Select(target, reload: false);
        FolderPath = path;
        if (Loaded) _ = LoadTreeAsync(state);
        Notify();
    }

    public static void Select(string? id, bool reload, AppState? state = null)
    {
        TargetId = id;
        FolderPath = "";
        Selection = null;
        Tree = null;
        if (reload && state is not null) _ = LoadTreeAsync(state);
        Notify();
    }

    public static void Open(AppState state, string relative)
    {
        FolderPath = relative;
        Selection = null;
        _ = LoadTreeAsync(state);
    }

    // ----- Scan and compare: each in its own worker, cancellable, never in the way of a copy -----

    /// <summary>
    /// «Analizar» (2026-12-08): the disk on screen, then Acumulados, one after the other so they never walk the same disk
    /// at once. A disk that is away, or a scan already running, leaves only Acumulados. A cancelled or failed scan stops
    /// there. Comprobar stays apart: it reads content and can take hours.
    /// </summary>
    public static void Analyze(AppState state, MainWindow shell)
    {
        if (AnalysisRunning) return;
        if (Target is { } target && DiskTargets.Online(target) && !StorageRunning)
            _ = RunStorageAsync(state, shell, "storage_scan", new JsonObject { ["target"] = DiskTargets.Id(target) }, "scan",
                then: () => ScanAccumulationsAsync(state));
        else _ = ScanAccumulationsAsync(state);
    }

    public static void Compare(AppState state, MainWindow shell)
    {
        if (Target is not { } target) return;
        _ = RunStorageAsync(state, shell, "storage_compare", new JsonObject { ["target"] = DiskTargets.Id(target), ["path"] = ActionPath }, "compare");
    }

    public static void Cancel() => runCancel?.Cancel();

    static async Task RunStorageAsync(AppState state, MainWindow shell, string method, JsonObject parameters, string kind, Func<Task>? then = null)
    {
        if (StorageRunning || !state.Calls.IsLive) return;
        var cancel = new CancellationTokenSource();
        runCancel = cancel;
        Error = "";
        Run = new JsonObject { ["kind"] = kind, ["target_id"] = parameters["target"]?.DeepClone(), ["files"] = 0, ["allocated"] = 0 };
        Platform.TaskbarProgress.Set(shell, double.NaN);
        Notify();
        var watch = WatchAsync(state, cancel.Token);
        var succeeded = true;
        try
        {
            var result = await state.Calls.WriteAsync(method, parameters, cancel.Token);
            if (kind == "compare" && J.D(result, "skipped") > 0)
                Error = Loc.F("{0} archivos cambiaron desde el último análisis y no se compararon. Analiza y vuelve a comprobar.", J.I(result, "skipped"));
        }
        catch (EngineFailure failure)
        {
            succeeded = false;
            Error = failure.Code == "cancelled" ? (kind == "compare" ? Loc.T("Comparación detenida; lo ya comparado se conserva.") : Loc.T("Análisis detenido."))
                : EngineWrites.Explain(failure);
        }
        catch (OperationCanceledException)
        {
            succeeded = false;
            Error = kind == "compare" ? Loc.T("Comparación detenida; lo ya comparado se conserva.") : Loc.T("Análisis detenido.");
        }
        finally
        {
            runCancel = null;
            cancel.Cancel();
            Platform.TaskbarProgress.Set(shell, null);
        }
        await watch;
        cancel.Dispose();
        Run = null;
        await LoadAsync(state);
        if (succeeded)
        {
            var name = Target is { } t ? DiskTargets.Name(t) : Loc.T("El disco");
            Platform.Notifier.Show(kind == "compare" ? Loc.T("Comparación terminada") : Loc.T("Análisis terminado"),
                kind == "compare" ? Loc.F("{0}: comparado con el respaldo.", name) : Loc.F("{0}: mapa actualizado.", name), "library:disks");
            if (then is not null) await then();
        }
    }

    /// <summary>The run's measure every second while it lasts (`storage_progress`); the CLI's runs are followed the same way.</summary>
    static async Task WatchAsync(AppState state, CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            try { await Task.Delay(TimeSpan.FromSeconds(1), token); }
            catch (OperationCanceledException) { return; }
            try
            {
                var data = await state.Calls.ReadAsync("storage_progress", null, token);
                if (token.IsCancellationRequested) return;
                if (J.At(data, "running") is JsonObject running) { Run = running.DeepClone(); RunChanged?.Invoke(); }
            }
            catch (EngineFailure) { }
            catch (OperationCanceledException) { return; }
        }
    }

    /// <summary>A scan started elsewhere (the CLI): followed, not owned, so it shows without a Cancelar.</summary>
    static void Follow(AppState state, JsonNode? running)
    {
        if (runCancel is not null) return;
        if (running is not JsonObject value) { Run = null; return; }
        var first = Run is null;
        Run = value.DeepClone();
        if (first) _ = FollowAsync(state);
    }

    static async Task FollowAsync(AppState state)
    {
        while (Run is not null && runCancel is null)
        {
            await Task.Delay(TimeSpan.FromSeconds(1));
            try
            {
                var data = await state.Calls.ReadAsync("storage_progress");
                if (runCancel is not null) return;
                if (J.At(data, "running") is JsonObject running) { Run = running.DeepClone(); RunChanged?.Invoke(); continue; }
                Run = null;
                await LoadAsync(state);
                return;
            }
            catch (EngineFailure) { Run = null; Notify(); return; }
        }
    }

    // ----- Acumulados -----

    public static async Task ScanAccumulationsAsync(AppState state)
    {
        if (AccumulationsRunning || !state.Calls.IsLive) return;
        AccumulationsRunning = true;
        Notify();
        try
        {
            Accumulations = J.Copy(await state.Calls.WriteAsync("storage_accumulations_scan", new JsonObject()));
            state.Notify(Loc.T("Acumulados actualizados; no se movió ni borró nada"));
            await Library.CodeProjectsList.LoadAccumulationsAsync(state);
        }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); }
        finally { AccumulationsRunning = false; }
        Notify();
    }

    /// <summary>`storage_accumulations_settings` (roots, kinds, the system disk's threshold), then the listing again.</summary>
    public static async Task AccumulationSettingsAsync(AppState state, JsonObject parameters)
    {
        try
        {
            await state.Calls.WriteAsync("storage_accumulations_settings", parameters);
            await LoadAccumulationsAsync(state);
        }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); Notify(); }
    }

    // ----- Folders -----

    /// <summary>«Añadir carpeta…» (`storage_add_folder`): a folder or disk to see what fills it. Never a destination.</summary>
    public static async Task AddFolderAsync(AppState state, MainWindow shell)
    {
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add("*");
        Library.LibraryKit.Own(picker, shell);
        if (await picker.PickSingleFolderAsync() is not { } folder) return;
        try
        {
            var added = await state.Calls.WriteAsync("storage_add_folder", new JsonObject { ["root"] = folder.Path });
            await LoadAsync(state);
            Select(J.S(added, "id"), reload: true, state);
        }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); Notify(); }
    }

    public static async Task ForgetFolderAsync(AppState state, string id)
    {
        try
        {
            await state.Calls.WriteAsync("storage_remove_folder", new JsonObject { ["target"] = id });
            if (TargetId == id) { TargetId = null; Tree = null; }
            await LoadAsync(state);
        }
        catch (EngineFailure failure) { Error = EngineWrites.Explain(failure); Notify(); }
    }

    /// <summary>«Mostrar en el Explorador»: the folder or file selected in its parent, when it is still on the disk.</summary>
    public static void Reveal(string relative)
    {
        if (Target is not { } target) return;
        var full = DiskTargets.FullPath(target, relative);
        if (!Directory.Exists(full) && !File.Exists(full))
        {
            Error = Loc.T("No se encontró en el disco; actualiza el análisis.");
            Notify();
            return;
        }
        if (relative.Length == 0) OpenFolder(full);
        else Library.LibraryKit.Reveal(full);
    }

    public static void OpenFolder(string path)
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", $"\"{path}\"") { UseShellExecute = false }); }
        catch (System.ComponentModel.Win32Exception) { }
    }

    /// <summary>The Recycle Bin, as the Mac opens its Trash after a release.</summary>
    public static void OpenRecycleBin()
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe", "shell:RecycleBinFolder") { UseShellExecute = false }); }
        catch (System.ComponentModel.Win32Exception) { }
    }
}
