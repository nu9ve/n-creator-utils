using Nu9ve.Sound;
using Windows.Media.Audio;
using Windows.Media.Render;
using Windows.Storage;

namespace Nu9ve.WinUI.Sound;

// nu9ve-sound-v1 §4 (camino A, un paquete de archivos) y §5 (el reproductor) · origen: SoundPlayer de
// swift/Sources/Nu9veSound. Divergencias Windows: suena con AudioGraph de baja latencia (categoría SoundEffects), que ya
// viene en el SDK de Windows, en lugar de un MediaPlayer por evento; reproduce archivos de un paquete, no el sintetizador;
// sin paneo por posición ni duración sostenida (los archivos son fijos), y el robo de voz reinicia sin fundido.

/// <summary>
/// The suite's player on Windows: an <see cref="ISoundSink"/> for <see cref="InterfaceSounds"/>. It plays the files of a
/// sound pack, found by <c>resolve</c> (<see cref="Folder"/> for the layout of <see cref="SoundRecipe.PackPath"/>), through
/// one low-latency <see cref="AudioGraph"/>. It keeps the realtime rules of §5 with <see cref="SoundThrottle"/>: the
/// minimum time between takes, the voices of each gesture (a new one steals the oldest), the fatigue of a run, the
/// variants in turn, and it stops the graph after <see cref="SoundThrottle.Idle"/> without sound. A sound of
/// <see cref="InterfaceSounds.Ready"/> that is not loaded yet is dropped rather than played late. Whether to sound at all
/// (silence, volume, system, focus) is decided before, in <see cref="InterfaceSounds"/>.
/// </summary>
public sealed class NuSoundPlayer : ISoundSink, IDisposable
{
    /// <summary>How late a ready sound may still start; later, the gesture it answers has passed.</summary>
    public static readonly TimeSpan Late = TimeSpan.FromMilliseconds(80);

    readonly Func<SoundTheme, SoundGesture, int, int, Uri?> resolve;
    readonly SoundThrottle throttle = new();
    readonly SemaphoreSlim gate = new(1, 1);
    readonly object sync = new();
    readonly Dictionary<VoiceKey, List<Voice>> voices = new();
    readonly HashSet<VoiceKey> missing = new();
    readonly Dictionary<(SoundTheme, SoundGesture, int), int> turns = new();
    readonly Timer idle;
    AudioGraph? graph;
    AudioDeviceOutputNode? output;
    bool running;
    bool disposed;

    readonly record struct VoiceKey(SoundTheme Theme, SoundGesture Gesture, int Direction, int Variant);

    sealed class Voice(AudioFileInputNode node)
    {
        public AudioFileInputNode Node { get; } = node;
        public DateTimeOffset StartedAt { get; set; } = DateTimeOffset.MinValue;
        public bool Busy(DateTimeOffset now) => now - StartedAt < Node.Duration;
    }

    /// <param name="resolve">
    /// Where the file of a theme, gesture, direction (−1, 0, +1) and variant (0…<see cref="SoundRecipe.Variants"/>−1)
    /// is: a <c>file:</c> path, or <c>ms-appx:</c> in a packaged app. Null: the pack has none, and it stays quiet.
    /// </param>
    public NuSoundPlayer(Func<SoundTheme, SoundGesture, int, int, Uri?> resolve)
    {
        this.resolve = resolve;
        idle = new Timer(OnIdle, null, Timeout.Infinite, Timeout.Infinite);
    }

    /// <summary>A resolver for a pack in a folder, laid out as <see cref="SoundRecipe.PackPath"/> says.</summary>
    public static Func<SoundTheme, SoundGesture, int, int, Uri?> Folder(string folder) =>
        (theme, gesture, direction, variant) =>
        {
            var path = Path.Combine(folder, SoundRecipe.PackPath(theme, gesture, direction, variant).Replace('/', Path.DirectorySeparatorChar));
            return File.Exists(path) ? new Uri(path) : null;
        };

    /// <summary>The last thing that went wrong (a file that would not open, the device gone), for the app's log.</summary>
    public string? LastProblem { get; private set; }

    public void Prepare(SoundTheme theme, SoundGesture[] gestures)
    {
        if (disposed) return;
        var keys = new List<VoiceKey>();
        foreach (var gesture in gestures)
            foreach (var direction in Directions(gesture))
                for (var variant = 0; variant < SoundRecipe.Variants; variant++)
                    keys.Add(new VoiceKey(theme, gesture, direction, variant));
        Forget(PrepareAsync(keys));
    }

    public void Play(SoundGesture gesture, SoundTheme theme, SoundExpression expression, DateTimeOffset now)
    {
        if (disposed || throttle.Take(gesture, now) is not { } fatigue) return;
        var direction = SoundRecipe.HasDirections(gesture) ? Math.Sign(expression.Direction) : 0;
        int variant;
        lock (sync)
        {
            var turn = (theme, gesture, direction);
            variant = turns.GetValueOrDefault(turn);
            turns[turn] = (variant + 1) % SoundRecipe.Variants;
        }
        var key = new VoiceKey(theme, gesture, direction, variant);
        var gain = Math.Clamp(expression.Level * fatigue, 0, 1);
        var ready = Array.IndexOf(InterfaceSounds.Ready, gesture) >= 0;
        Forget(PlayAsync(key, gain, now, ready));
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        idle.Dispose();
        lock (sync)
        {
            foreach (var list in voices.Values)
                foreach (var voice in list) voice.Node.Dispose();
            voices.Clear();
            output?.Dispose();
            graph?.Dispose();
            output = null;
            graph = null;
            running = false;
        }
        gate.Dispose();
    }

    static int[] Directions(SoundGesture gesture) =>
        SoundRecipe.HasDirections(gesture) ? new[] { 0, 1, -1 } : new[] { 0 };

    async Task PrepareAsync(List<VoiceKey> keys)
    {
        foreach (var key in keys)
        {
            if (disposed) return;
            await VoiceAsync(key, DateTimeOffset.MaxValue);
        }
    }

    async Task PlayAsync(VoiceKey key, double gain, DateTimeOffset asked, bool ready)
    {
        bool loaded;
        lock (sync) loaded = voices.ContainsKey(key);
        if (!loaded && ready)
        {
            // Too late for this one; load it for the next.
            await VoiceAsync(key, DateTimeOffset.MaxValue);
            return;
        }
        var voice = await VoiceAsync(key, DateTimeOffset.Now);
        if (voice is null || disposed) return;
        if (ready && DateTimeOffset.Now - asked > Late) return;
        lock (sync)
        {
            if (graph is not { } live) return;
            if (!running)
            {
                live.Start();
                running = true;
            }
            voice.Node.Stop();
            voice.Node.OutgoingGain = gain;
            voice.Node.Seek(TimeSpan.Zero);
            voice.Node.Start();
            voice.StartedAt = DateTimeOffset.Now;
        }
        idle.Change(SoundThrottle.Idle, Timeout.InfiniteTimeSpan);
    }

    /// <summary>
    /// A voice of <paramref name="key"/> to play at <paramref name="now"/>: a free one, a new one while the gesture has
    /// voices left, or the oldest, stolen. <see cref="DateTimeOffset.MaxValue"/>: only make sure one is loaded.
    /// </summary>
    async Task<Voice?> VoiceAsync(VoiceKey key, DateTimeOffset now)
    {
        lock (sync)
        {
            if (missing.Contains(key)) return null;
            if (voices.TryGetValue(key, out var list) && list.Count > 0)
            {
                if (now == DateTimeOffset.MaxValue) return list[0];
                var free = list.FirstOrDefault(voice => !voice.Busy(now));
                if (free is not null) return free;
                if (list.Count >= SoundThrottle.MaximumVoices(key.Gesture))
                    return list.OrderBy(voice => voice.StartedAt).First();
            }
        }
        var node = await LoadAsync(key);
        if (node is null) return null;
        var made = new Voice(node);
        lock (sync)
        {
            if (!voices.TryGetValue(key, out var list)) voices[key] = list = new List<Voice>();
            list.Add(made);
        }
        return made;
    }

    async Task<AudioFileInputNode?> LoadAsync(VoiceKey key)
    {
        await gate.WaitAsync();
        try
        {
            if (disposed) return null;
            if (await GraphAsync() is not { } live || output is null) return null;
            var uri = resolve(key.Theme, key.Gesture, key.Direction, key.Variant);
            if (uri is null && key.Direction != 0) uri = resolve(key.Theme, key.Gesture, 0, key.Variant);
            if (uri is null && key.Variant != 0) uri = resolve(key.Theme, key.Gesture, key.Direction, 0);
            if (uri is null)
            {
                lock (sync) missing.Add(key);
                return null;
            }
            var file = uri.IsFile
                ? await StorageFile.GetFileFromPathAsync(uri.LocalPath)
                : await StorageFile.GetFileFromApplicationUriAsync(uri);
            var made = await live.CreateFileInputNodeAsync(file);
            if (made.Status != AudioFileNodeCreationStatus.Success)
            {
                LastProblem = $"{uri}: {made.Status}";
                lock (sync) missing.Add(key);
                return null;
            }
            var node = made.FileInputNode;
            node.Stop();
            node.AddOutgoingConnection(output);
            node.FileCompleted += OnFileCompleted;
            return node;
        }
        catch (Exception problem) when (problem is IOException or UnauthorizedAccessException or ArgumentException or System.Runtime.InteropServices.COMException)
        {
            LastProblem = problem.Message;
            lock (sync) missing.Add(key);
            return null;
        }
        finally
        {
            if (!disposed) gate.Release();
        }
    }

    async Task<AudioGraph?> GraphAsync()
    {
        if (graph is not null) return graph;
        var settings = new AudioGraphSettings(AudioRenderCategory.SoundEffects)
        {
            QuantumSizeSelectionMode = QuantumSizeSelectionMode.LowestLatency,
        };
        var created = await AudioGraph.CreateAsync(settings);
        if (created.Status != AudioGraphCreationStatus.Success)
        {
            LastProblem = $"AudioGraph: {created.Status}";
            return null;
        }
        var device = await created.Graph.CreateDeviceOutputNodeAsync();
        if (device.Status != AudioDeviceNodeCreationStatus.Success)
        {
            LastProblem = $"AudioGraph output: {device.Status}";
            created.Graph.Dispose();
            return null;
        }
        created.Graph.UnrecoverableErrorOccurred += OnGraphError;
        lock (sync)
        {
            graph = created.Graph;
            output = device.DeviceOutputNode;
            running = false;
        }
        return graph;
    }

    static void OnFileCompleted(AudioFileInputNode sender, object args) => sender.Stop();

    /// <summary>The device went away or changed: start over with a new graph at the next sound.</summary>
    void OnGraphError(AudioGraph sender, AudioGraphUnrecoverableErrorOccurredEventArgs args)
    {
        LastProblem = $"AudioGraph: {args.Error}";
        lock (sync)
        {
            foreach (var list in voices.Values)
                foreach (var voice in list) voice.Node.Dispose();
            voices.Clear();
            missing.Clear();
            output?.Dispose();
            sender.Dispose();
            if (graph == sender) graph = null;
            output = null;
            running = false;
        }
    }

    void OnIdle(object? state)
    {
        lock (sync)
        {
            if (graph is { } live && running)
            {
                live.Stop();
                running = false;
            }
        }
    }

    /// <summary>Runs a load or a take without waiting for it: a sound that fails stays quiet, it never stops the app.</summary>
    async void Forget(Task task)
    {
        try { await task; }
        catch (Exception problem) { LastProblem = problem.Message; }
    }
}
