using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Win32.SafeHandles;

namespace Nu9ve.Engine;

/// <summary>
/// Where an engine serves its named pipe (nu9ve-engine-v1 §9): the full pipe name and the pid that must serve it.
/// From a registry record (<see cref="FromRecord"/>, nu9ve-registry-v1 §3), which also gives the process start time
/// that liveness compares (§4), or from the <c>{"pipe", "pid"}</c> file an engine publishes inside its private root
/// (<see cref="ReadEndpointFile"/>), where only the app's own clients look.
/// </summary>
public sealed record EnginePipeEndpoint(string Pipe, uint Pid, ulong? ProcessStartUs = null)
{
    public const string PipePrefix = EngineRegistryRecord.PipePrefix;

    /// <summary>A pipe name has at most 256 characters after <see cref="PipePrefix"/>.</summary>
    public const int MaxNameLength = 256;

    /// <summary>The name without <see cref="PipePrefix"/>, as <see cref="NamedPipeClientStream"/> takes it.</summary>
    public string Name => Pipe[PipePrefix.Length..];

    /// <summary>The pipe of a record whose transport is <c>pipe</c>, with its pid and start time; null for another transport.</summary>
    public static EnginePipeEndpoint? FromRecord(EngineRegistryRecord record) =>
        record.TransportKind == EngineRegistryRecord.PipeKind && IsPipeName(record.TransportTarget)
            ? new EnginePipeEndpoint(record.TransportTarget, record.Pid, record.ProcessStartUs)
            : null;

    /// <summary>
    /// <c>{"pipe": "\\.\pipe\&lt;prefix&gt;&lt;hex&gt;", "pid": n, "process_start_us": n}</c>: the name must be <paramref name="namePrefix"/>
    /// followed by 16 to 64 lowercase hex digits, the unpredictable part §9 asks for. The start time is optional: with it, a pid the system gave to another process is told apart (registry §4). Null when it is not that.
    /// </summary>
    public static EnginePipeEndpoint? FromEndpointFile(ReadOnlyMemory<byte> utf8, string namePrefix)
    {
        if (utf8.Length > EngineRegistryRecord.MaxBytes) return null;
        try
        {
            using var doc = JsonDocument.Parse(utf8);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object
                || !root.TryGetProperty("pipe", out var pipe) || pipe.ValueKind != JsonValueKind.String
                || !root.TryGetProperty("pid", out var pid) || pid.ValueKind != JsonValueKind.Number
                || !pid.TryGetUInt32(out var processId) || processId == 0)
                return null;
            var name = pipe.GetString()!;
            var head = PipePrefix + namePrefix;
            if (!name.StartsWith(head, StringComparison.Ordinal) || !IsPipeName(name)) return null;
            var random = name[head.Length..];
            if (random.Length is < 16 or > 64 || !random.All(c => c is (>= '0' and <= '9') or (>= 'a' and <= 'f'))) return null;
            ulong? start = null;
            if (root.TryGetProperty("process_start_us", out var started) && started.ValueKind != JsonValueKind.Null)
            {
                if (started.ValueKind != JsonValueKind.Number || !started.TryGetUInt64(out var us) || us is 0 or > EngineRegistryRecord.MaxSafe) return null;
                start = us;
            }
            return new EnginePipeEndpoint(name, processId, start);
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary><see cref="FromEndpointFile"/> on a file read with the 16 KiB cap and never through a link.</summary>
    public static EnginePipeEndpoint? ReadEndpointFile(string path, string namePrefix) =>
        EngineRegistryRecord.ReadBounded(path, EngineRegistryRecord.MaxBytes) is { } bytes ? FromEndpointFile(bytes, namePrefix) : null;

    /// <summary><c>\\.\pipe\</c> and 1 to 256 characters with no backslash, slash or control character.</summary>
    public static bool IsPipeName(string pipe)
    {
        if (!pipe.StartsWith(PipePrefix, StringComparison.Ordinal)) return false;
        var name = pipe.AsSpan(PipePrefix.Length);
        if (name.Length is 0 or > MaxNameLength) return false;
        foreach (var c in name)
            if (c is '\\' or '/' || char.IsControl(c)) return false;
        return true;
    }
}

/// <summary>
/// The client of an engine's named pipe (nu9ve-engine-v1 §1, §6.5, §7 and §9): one frame per connection, exchanged
/// by <see cref="EngineFrame"/> (portable). Before sending anything it checks that the record is live (registry §4,
/// when the endpoint has a start time) and that the pipe is served by the published pid running as this user; the
/// request goes with identification-level impersonation only. Errors are <see cref="EngineException"/> with the
/// client codes of §7; <c>engine_busy</c>, <c>response_timeout</c> and <c>timeout</c> are not disconnections (§6.5).
/// The static members repeat <see cref="EngineFrame"/>'s so existing callers keep compiling.
/// </summary>
public sealed class EnginePipeClient(EnginePipeEndpoint endpoint)
{
    public const int MaxFrameBytes = EngineFrame.MaxFrameBytes;

    /// <summary>§2: <c>idempotency_key</c> is 1 to 128 bytes.</summary>
    public const int MaxIdempotencyKeyBytes = EngineFrame.MaxIdempotencyKeyBytes;

    public static readonly TimeSpan DefaultConnectTimeout = TimeSpan.FromSeconds(5);
    public static readonly TimeSpan DefaultTimeout = EngineFrame.DefaultTimeout;

    /// <summary>The waits before sending again after <c>engine_busy</c> (§6.5): 0.5 s, 1 s and 2 s.</summary>
    public static IReadOnlyList<TimeSpan> BusyRetryDelays => EngineFrame.BusyRetryDelays;

    public EnginePipeEndpoint Endpoint { get; } = endpoint;

    /// <summary>How long to wait for the pipe to accept the connection: then <c>engine_unavailable</c>.</summary>
    public TimeSpan ConnectTimeout { get; init; } = DefaultConnectTimeout;

    /// <summary>How long to wait for the reply once connected: then <c>timeout</c>, with <see cref="EngineException.Dispatched"/>.</summary>
    public TimeSpan Timeout { get; init; } = DefaultTimeout;

    /// <summary>
    /// Sends <paramref name="method"/> and returns <c>data</c>, or throws the engine's error as it came, or the
    /// client's own. After a <c>timeout</c> or <c>connection_lost</c> with <see cref="EngineException.Dispatched"/>, a
    /// write may have happened: ask its status, do not resend it blindly (§6.3).
    /// </summary>
    public async Task<JsonNode?> CallAsync(string method, JsonObject? parameters = null, string? idempotencyKey = null,
        CancellationToken cancel = default)
    {
        var id = EngineFrame.NewId();
        var reply = await SendAsync(EngineFrame.BuildRequest(id, method, parameters, idempotencyKey), cancel).ConfigureAwait(false);
        return EngineEnvelope.Unwrap(reply, id);
    }

    /// <summary>
    /// <see cref="CallAsync"/>, sent again after each <c>engine_busy</c> with the waits in <paramref name="delays"/>
    /// (<see cref="BusyRetryDelays"/> when null). A busy engine did not admit the request, so a write may be resent with
    /// the same <paramref name="idempotencyKey"/> (§6.5). Any other error, and the last <c>engine_busy</c>, comes back.
    /// </summary>
    public Task<JsonNode?> CallRetryingBusyAsync(string method, JsonObject? parameters = null, string? idempotencyKey = null,
        IReadOnlyList<TimeSpan>? delays = null, CancellationToken cancel = default) =>
        EngineFrame.RetryingBusyAsync(token => CallAsync(method, parameters, idempotencyKey, token), delays ?? BusyRetryDelays, cancel);

    /// <summary>
    /// Connects, checks the server and exchanges one frame: the reply frame's bytes, not yet checked as an envelope.
    /// </summary>
    public async Task<byte[]> SendAsync(ReadOnlyMemory<byte> request, CancellationToken cancel = default)
    {
        EngineFrame.CheckRequest(request);
        if (!OperatingSystem.IsWindows())
            throw EngineException.FromClient(EngineErrorCodes.EngineUnavailable, "Engine named pipes are only served on Windows.");
        if (!EnginePipeEndpoint.IsPipeName(Endpoint.Pipe))
            throw EngineException.FromClient(EngineErrorCodes.UnsafeEndpoint, "The endpoint is not a local named pipe.");
        if (Endpoint.ProcessStartUs is { } start && !PipePeer.IsLive(Endpoint.Pid, start))
            throw EngineException.FromClient(EngineErrorCodes.EngineUnavailable, "The registered engine is no longer running.");

        await using var pipe = new NamedPipeClientStream(".", Endpoint.Name, PipeDirection.InOut, PipeOptions.Asynchronous,
            TokenImpersonationLevel.Identification);
        using (var connect = CancellationTokenSource.CreateLinkedTokenSource(cancel))
        {
            connect.CancelAfter(ConnectTimeout);
            try
            {
                await pipe.ConnectAsync(connect.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (!cancel.IsCancellationRequested)
            {
                throw EngineException.FromClient(EngineErrorCodes.EngineUnavailable, "The engine pipe did not accept the connection in time.",
                    retryable: true);
            }
            catch (Exception e) when (e is IOException or TimeoutException or UnauthorizedAccessException)
            {
                throw EngineException.FromClient(EngineErrorCodes.EngineUnavailable, "The engine pipe is not reachable.");
            }
        }
        // A squatted name: the server must be the published pid, running as this user.
        if (!PipePeer.ServerIs(pipe.SafePipeHandle, Endpoint.Pid))
            throw EngineException.FromClient(EngineErrorCodes.PeerUser, "The pipe is not served by the registered engine of this user.");
        return await EngineFrame.ExchangeAsync(pipe, request, Timeout, cancel).ConfigureAwait(false);
    }

    /// <inheritdoc cref="EngineFrame.RetryingBusyAsync"/>
    public static Task<T> RetryingBusyAsync<T>(Func<CancellationToken, Task<T>> call, IReadOnlyList<TimeSpan> delays,
        CancellationToken cancel = default) => EngineFrame.RetryingBusyAsync(call, delays, cancel);

    /// <inheritdoc cref="EngineFrame.CallOverAsync"/>
    public static Task<JsonNode?> CallOverAsync(Stream connected, string method, JsonObject? parameters = null,
        string? idempotencyKey = null, TimeSpan? timeout = null, CancellationToken cancel = default) =>
        EngineFrame.CallOverAsync(connected, method, parameters, idempotencyKey, timeout, cancel);

    /// <inheritdoc cref="EngineFrame.ExchangeAsync"/>
    public static Task<byte[]> ExchangeAsync(Stream stream, ReadOnlyMemory<byte> request, TimeSpan timeout,
        CancellationToken cancel = default) => EngineFrame.ExchangeAsync(stream, request, timeout, cancel);

    /// <inheritdoc cref="EngineFrame.BuildRequest"/>
    public static byte[] BuildRequest(EngineId id, string method, JsonObject? parameters = null, string? idempotencyKey = null) =>
        EngineFrame.BuildRequest(id, method, parameters, idempotencyKey);

    /// <inheritdoc cref="EngineFrame.NewId"/>
    public static EngineId NewId() => EngineFrame.NewId();
}

/// <summary>Who serves a pipe and whether a process is the one a record names (engine §9, registry §4). Windows only.</summary>
static class PipePeer
{
    /// <summary>The pipe's server is <paramref name="pid"/> and runs as this user.</summary>
    public static bool ServerIs(SafePipeHandle pipe, uint pid) =>
        NativeMethods.GetNamedPipeServerProcessId(pipe, out var server) && server == pid && WithProcess(pid, _ => true);

    /// <summary>§4: the process exists, runs as this user and started at <paramref name="startUs"/>.</summary>
    public static bool IsLive(uint pid, ulong startUs) =>
        WithProcess(pid, process => NativeMethods.GetProcessTimes(process, out var creation, out _, out _, out _)
            && EngineRegistryRecord.FileTimeToUnixMicroseconds(creation) == startUs);

    /// <summary>Opens <paramref name="pid"/>; false when it cannot be opened (gone, protected) or runs as another user.</summary>
    static bool WithProcess(uint pid, Func<IntPtr, bool> check)
    {
        if (!OperatingSystem.IsWindows() || pid == 0) return false;
        var process = NativeMethods.OpenProcess(NativeMethods.ProcessQueryLimitedInformation, false, pid);
        if (process == IntPtr.Zero) return false;
        try
        {
            if (!NativeMethods.OpenProcessToken(process, NativeMethods.TokenQuery, out var token)) return false;
            try
            {
                using var owner = new WindowsIdentity(token);
                using var current = WindowsIdentity.GetCurrent();
                return owner.User is { } user && user == current.User && check(process);
            }
            finally
            {
                NativeMethods.CloseHandle(token);
            }
        }
        catch (Exception e) when (e is ArgumentException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            return false;
        }
        finally
        {
            NativeMethods.CloseHandle(process);
        }
    }
}

static partial class NativeMethods
{
    public const uint ProcessQueryLimitedInformation = 0x1000;
    public const uint TokenQuery = 0x0008;

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out uint serverProcessId);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    public static partial IntPtr OpenProcess(uint access, [MarshalAs(UnmanagedType.Bool)] bool inheritHandle, uint processId);

    [LibraryImport("advapi32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);

    /// <summary>The four FILETIMEs as 100 ns counts since 1601.</summary>
    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static partial bool GetProcessTimes(IntPtr process, out long creation, out long exit, out long kernel, out long user);
}
