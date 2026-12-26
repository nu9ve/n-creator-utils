using System.Diagnostics;
using System.Runtime.InteropServices;
using Windows.Foundation;
using Windows.Media;
using Windows.Media.Audio;
using Windows.Media.MediaProperties;
using Windows.Media.Render;
using Windows.Media.Transcoding;
using Windows.Storage;
using Windows.Storage.Streams;
using WinRT;

namespace Nu9ve.Stage;

/// <summary>
/// The music of a style: a short entrance and a loop, in two takes of the same music — <see cref="Calm"/> while it waits
/// and <see cref="Full"/> while it installs — and its effects, one after another in <see cref="Effects"/>, each in a slot
/// of <see cref="Slot"/> seconds. Audio files Windows decodes (<c>.m4a</c>); the times are in seconds.
/// </summary>
public sealed record StageTrack(string Calm, string Full, string Effects, double Intro, double Loop, double Beat, double Slot, IReadOnlyList<string> Names);

/// <summary>
/// The sound of a Setup (nu9ve-sound-v1 §7): one <see cref="AudioGraph"/> that mixes the music and the effects, with the
/// loop closed at the sample. It is an ornament: without an audio device, or with a file that does not open, the Setup
/// goes on in silence. The mute button is of the window and always on screen.
/// </summary>
public sealed partial class StageSound : IDisposable
{
    [ComImport, Guid("5B0D3235-4DBA-4D44-865E-8F1D0E4FD04D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IBytes { unsafe void GetBuffer(out byte* value, out uint capacity); }

    [LibraryImport("user32.dll", EntryPoint = "SystemParametersInfoW")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SystemParametersInfo(uint action, uint size, out int value, uint flags);

    /// <summary>A screen reader is running: the Setup starts silent, so its voice is heard.</summary>
    public static bool ScreenReader => SystemParametersInfo(0x46, 0, out var on, 0) && on != 0;

    const int Rate = 44100, Listen = 1024;

    sealed class Take(StageTrack track, float[] calm, float[] full, Dictionary<string, float[]> effects)
    {
        public readonly StageTrack Track = track;
        public readonly float[] Calm = calm, Full = full;
        public readonly Dictionary<string, float[]> Effects = effects;
        public readonly long Loop = (long)Math.Round(track.Loop * Rate);
        public readonly long End = (long)Math.Round((track.Intro + track.Loop + 0.3) * Rate);
    }

    sealed class Voice(float[] samples, float gain) { public readonly float[] Samples = samples; public readonly float Gain = gain; public int At; }
    sealed class Playing(Take take) { public readonly Take Take = take; public long At; public float Gain; public bool Leaving; }

    readonly object sync = new();
    readonly Dictionary<StageTrack, Task<Take?>> takes = [];
    readonly List<Playing> music = [];
    readonly List<Voice> voices = [];
    readonly float[] heard = new float[Listen];
    readonly Random random = new();
    AudioGraph? graph;
    AudioFrameInputNode? input;
    float energy, energyGoal, master, masterGoal;
    int heardAt;
    double beat = -1;
    bool disposed;

    public bool On => masterGoal > 0;

    /// <summary>What went wrong the last time, for a log: the Setup never shows it.</summary>
    public string? Trouble { get; private set; }

    /// <summary>Decodes a style's files ahead, off the window's thread.</summary>
    public Task Prepare(StageTrack track) => TakeAsync(track);

    /// <summary>Turns the sound on or off, with a short fade.</summary>
    public async Task TurnAsync(bool on)
    {
        lock (sync) masterGoal = on ? 0.62f : 0;
        if (on && graph is null) await OpenAsync();
    }

    /// <summary>The music of <paramref name="track"/> from its entrance; the one that was sounding leaves.</summary>
    public async Task PlayAsync(StageTrack track)
    {
        if (await TakeAsync(track) is not { } take) return;
        lock (sync)
        {
            foreach (var other in music) other.Leaving = true;
            music.Add(new(take));
        }
    }

    public void Stop()
    {
        lock (sync) foreach (var other in music) other.Leaving = true;
    }

    /// <summary>0: the calm take; 1: the full one. It goes from one to the other in about a second.</summary>
    public double Energy { set { lock (sync) energyGoal = (float)Math.Clamp(value, 0, 1); } }

    /// <summary>An effect of the style by name; with variants (<c>hover0</c>, <c>hover1</c>…), <paramref name="variant"/> or one at random. False when it does not sound.</summary>
    public bool Effect(StageTrack track, string name, int? variant = null, double gain = 1)
    {
        lock (sync)
        {
            if (masterGoal <= 0 || !takes.TryGetValue(track, out var task) || !task.IsCompletedSuccessfully || task.Result is not { } take) return false;
            if (!take.Effects.TryGetValue(name, out var samples))
            {
                var count = 0;
                while (take.Effects.ContainsKey(name + count)) count++;
                if (count == 0) return false;
                samples = take.Effects[name + Math.Clamp(variant ?? random.Next(count), 0, count - 1)];
            }
            if (voices.Count > 11) voices.RemoveAt(0);
            voices.Add(new(samples, (float)gain));
            return true;
        }
    }

    /// <summary>Waits for the effects that are sounding to end, <paramref name="most"/> at most: a window that closes takes its sound with it.</summary>
    public async Task DrainAsync(TimeSpan most)
    {
        for (var clock = Stopwatch.StartNew(); clock.Elapsed < most; await Task.Delay(40))
            lock (sync) if (graph is null || voices.Count == 0) break;
        // What the device still holds.
        await Task.Delay(80);
    }

    /// <summary>What sounds now, for the drawing. False when nothing does.</summary>
    public bool Read(StageFrame frame, double seconds)
    {
        Span<float> signal = stackalloc float[Listen], magnitude = stackalloc float[Listen / 2];
        Span<double> bands = stackalloc double[16];
        double now = -1;
        lock (sync)
        {
            if (graph is null || master < 0.01f || music.Count == 0) return false;
            for (var i = 0; i < Listen; i++) signal[i] = heard[(heardAt + i) % Listen] / master;
            var playing = music[^1];
            now = Math.Floor(playing.At / (double)Rate / playing.Take.Track.Beat);
        }
        StagePace.Spectrum(signal, magnitude);
        StagePace.Bands(magnitude, bands);
        double sum = 0;
        for (var i = 0; i < 16; i++) { frame.Bands[i] = StagePace.Ease(frame.Bands[i], bands[i], seconds, bands[i] > frame.Bands[i] ? 0.02 : 0.11); sum += frame.Bands[i]; }
        frame.Level = sum / 16;
        if (now != beat) { beat = now; frame.Beat = 1; }
        return true;
    }

    Task<Take?> TakeAsync(StageTrack track)
    {
        lock (sync)
        {
            if (!takes.TryGetValue(track, out var task)) takes[track] = task = Task.Run(() => DecodeAsync(track));
            return task;
        }
    }

    async Task<Take?> DecodeAsync(StageTrack track)
    {
        try
        {
            var files = await Task.WhenAll(DecodeAsync(track.Calm), DecodeAsync(track.Full), DecodeAsync(track.Effects));
            var effects = new Dictionary<string, float[]>();
            var slot = (int)(track.Slot * Rate) * 2;
            for (var i = 0; i < track.Names.Count && i * slot < files[2].Length; i++)
                effects[track.Names[i]] = Trim(files[2].AsSpan(i * slot, Math.Min(slot, files[2].Length - i * slot)));
            var take = new Take(track, files[0], files[1], effects);
            if (Math.Min(take.Calm.Length, take.Full.Length) / 2 < take.End) throw new InvalidDataException("La música es más corta que su ciclo.");
            return take;
        }
        catch (Exception error) when (error is COMException or IOException or InvalidDataException or UnauthorizedAccessException or ArgumentException)
        {
            Trouble = error.Message;
            return null;
        }
    }

    /// <summary>An effect without the silence around it: a click answers at once.</summary>
    static float[] Trim(ReadOnlySpan<float> samples)
    {
        int first = 0, last = samples.Length;
        while (first < samples.Length && Math.Abs(samples[first]) < 0.0012f) first++;
        while (last > first && Math.Abs(samples[last - 1]) < 0.0004f) last--;
        return samples[Math.Max(0, (first & ~1) - 64)..Math.Min(samples.Length, (last + 1) & ~1)].ToArray();
    }

    static async Task<float[]> DecodeAsync(string path)
    {
        var file = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(path));
        using var source = await file.OpenReadAsync();
        using var wave = new InMemoryRandomAccessStream();
        // The rate by name: the qualities of CreateWav give 48 kHz, and every slot and the loop would land elsewhere.
        var plain = MediaEncodingProfile.CreateWav(AudioEncodingQuality.High);
        plain.Audio = AudioEncodingProperties.CreatePcm(Rate, 2, 16);
        var ready = await new MediaTranscoder { AlwaysReencode = true }.PrepareStreamTranscodeAsync(source, wave, plain);
        if (!ready.CanTranscode) throw new InvalidDataException($"{Path.GetFileName(path)}: {ready.FailureReason}");
        await ready.TranscodeAsync();
        var bytes = new byte[wave.Size];
        using (var reader = new DataReader(wave.GetInputStreamAt(0)))
        {
            await reader.LoadAsync((uint)wave.Size);
            reader.ReadBytes(bytes);
        }
        return StageWave.Samples(bytes, Rate) ?? throw new InvalidDataException($"{Path.GetFileName(path)}: no salió a {Rate} Hz, en estéreo y 16 bits");
    }

    async Task OpenAsync()
    {
        try
        {
            var made = await AudioGraph.CreateAsync(new AudioGraphSettings(AudioRenderCategory.Media));
            if (made.Status != AudioGraphCreationStatus.Success) { Trouble = made.Status.ToString(); return; }
            var speaker = await made.Graph.CreateDeviceOutputNodeAsync();
            if (speaker.Status != AudioDeviceNodeCreationStatus.Success || disposed) { Trouble = speaker.Status.ToString(); made.Graph.Dispose(); return; }
            var format = AudioEncodingProperties.CreatePcm(Rate, 2, 32);
            format.Subtype = "Float";
            input = made.Graph.CreateFrameInputNode(format);
            input.AddOutgoingConnection(speaker.DeviceOutputNode);
            input.QuantumStarted += OnQuantum;
            graph = made.Graph;
            graph.Start();
        }
        catch (Exception error) when (error is COMException or UnauthorizedAccessException) { Trouble = error.Message; }
    }

    unsafe void OnQuantum(AudioFrameInputNode node, FrameInputNodeQuantumStartedEventArgs args)
    {
        if (args.RequiredSamples <= 0) return;
        var count = args.RequiredSamples;
        var frame = new AudioFrame((uint)(count * 2 * sizeof(float)));
        using (var buffer = frame.LockBuffer(AudioBufferAccessMode.Write))
        using (var reference = buffer.CreateReference())
        {
            reference.As<IBytes>().GetBuffer(out var bytes, out _);
            Mix(new Span<float>(bytes, count * 2));
        }
        node.AddFrame(frame);
    }

    void Mix(Span<float> output)
    {
        output.Clear();
        lock (sync)
        {
            for (var i = 0; i < output.Length; i += 2)
            {
                energy += (energyGoal - energy) * 0.00004f;
                master += (masterGoal - master) * 0.0004f;
                float left = 0, right = 0;
                foreach (var one in music)
                {
                    one.Gain += ((one.Leaving ? 0 : 1) - one.Gain) * (one.Leaving ? 0.00022f : 0.002f);
                    var k = one.At * 2;
                    Add(one.Take, k, one.Gain, ref left, ref right);
                    // The last 20 ms before the jump lean on the music it jumps to.
                    var near = one.Take.End - one.At;
                    if (near is > 0 and <= 882 && one.At >= one.Take.Loop)
                    {
                        var x = 1 - near / 882f;
                        float a = 0, b = 0, c = 0, d = 0;
                        Add(one.Take, k, one.Gain, ref a, ref b);
                        Add(one.Take, k - one.Take.Loop * 2, one.Gain, ref c, ref d);
                        left += (c - a) * x;
                        right += (d - b) * x;
                    }
                    one.At = StagePace.Wrap(one.At + 1, one.Take.End, one.Take.Loop);
                }
                foreach (var voice in voices)
                {
                    if (voice.At + 1 >= voice.Samples.Length) continue;
                    left += voice.Samples[voice.At] * voice.Gain;
                    right += voice.Samples[voice.At + 1] * voice.Gain;
                    voice.At += 2;
                }
                left = Soft(left * master);
                right = Soft(right * master);
                output[i] = left;
                output[i + 1] = right;
                heard[heardAt] = (left + right) / 2;
                heardAt = (heardAt + 1) % Listen;
            }
            music.RemoveAll(one => one.Leaving && one.Gain < 0.001f);
            voices.RemoveAll(voice => voice.At + 1 >= voice.Samples.Length);
        }
    }

    void Add(Take take, long k, float gain, ref float left, ref float right)
    {
        // The two takes are exported equally loud: here the calm one steps back and the full one steps forward, 7 dB apart.
        float calm = (1 - energy) * 0.65f, full = energy * 1.45f;
        left += (take.Calm[k] * calm + take.Full[k] * full) * gain;
        right += (take.Calm[k + 1] * calm + take.Full[k + 1] * full) * gain;
    }

    /// <summary>Straight up to 0.8 and rounded above: two loud things together do not crackle.</summary>
    static float Soft(float x) => Math.Abs(x) < 0.8f ? x : Math.Sign(x) * (0.8f + 0.2f * MathF.Tanh((Math.Abs(x) - 0.8f) * 5));

    public void Dispose()
    {
        disposed = true;
        if (input is not null) input.QuantumStarted -= OnQuantum;
        graph?.Dispose();
        graph = null;
    }
}
