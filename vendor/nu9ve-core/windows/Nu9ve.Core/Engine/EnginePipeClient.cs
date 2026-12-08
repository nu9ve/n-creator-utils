using System.Buffers.Binary;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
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
    public const string PipePrefix = @"\\.\pipe\";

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
    /// <c>{"pipe": "\\.\pipe\&lt;prefix&gt;&lt;hex&gt;", "pid": n}</c>: the name must be <paramref name="namePrefix"/>
    /// followed by 16 to 64 lowercase hex digits, the unpredictable part §9 asks for. Null when it is not that.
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
            return new EnginePipeEndpoint(name, processId);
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
/// The client of an engine's named pipe (nu9ve-engine-v1 §1, §6.5, §7 and §9): one frame per connection, a 4-byte
/// big-endian length and the UTF-8 JSON, 1 MiB at most in both directions. Before sending anything it checks that
/// the record is live (registry §4, when the endpoint has a start time) and that the pipe is served by the published
/// pid running as this user; the request goes with identification-level impersonation only. Errors are
/// <see cref="EngineException"/> with the client codes of §7; <c>engine_busy</c>, <c>response_timeout</c> and
/// <c>timeout</c> are not disconnections (§6.5).
/// </summary>
public sealed class EnginePipeClient(EnginePipeEndpoint endpoint)
{
    public const int MaxFrameBytes = 1024 * 1024;

    /// <summary>§2: <c>idempotency_key</c> is 1 to 128 bytes.</summary>
    public const int MaxIdempotencyKeyBytes = 128;

    public static readonly TimeSpan DefaultConnectTimeout = TimeSpan.FromSeconds(5);
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(15);

    /// <summary>The waits before sending again after <c>engine_busy</c> (§6.5): 0.5 s, 1 s and 2 s.</summary>
    public static IReadOnlyList<TimeSpan> BusyRetryDelays { get; } =
        [TimeSpan.FromMilliseconds(500), TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(2)];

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
        var id = NewId();
        var reply = await SendAsync(BuildRequest(id, method, parameters, idempotencyKey), cancel).ConfigureAwait(false);
        return EngineEnvelope.Unwrap(reply, id);
    }

    /// <summary>
    /// <see cref="CallAsync"/>, sent again after each <c>engine_busy</c> with the waits in <paramref name="delays"/>
    /// (<see cref="BusyRetryDelays"/> when null). A busy engine did not admit the request, so a write may be resent with
    /// the same <paramref name="idempotencyKey"/> (§6.5). Any other error, and the last <c>engine_busy</c>, comes back.
    /// </summary>
    public Task<JsonNode?> CallRetryingBusyAsync(string method, JsonObject? parameters = null, string? idempotencyKey = null,
        IReadOnlyList<TimeSpan>? delays = null, CancellationToken cancel = default) =>
        RetryingBusyAsync(token => CallAsync(method, parameters, idempotencyKey, token), delays ?? BusyRetryDelays, cancel);

    /// <summary>Runs <paramref name="call"/> again after each <c>engine_busy</c> the engine wrote, waiting each of <paramref name="delays"/>.</summary>
    public static async Task<T> RetryingBusyAsync<T>(Func<CancellationToken, Task<T>> call, IReadOnlyList<TimeSpan> delays,
        CancellationToken cancel = default)
    {
        for (var attempt = 0; ; attempt++)
        {
            try
            {
                return await call(cancel).ConfigureAwait(false);
            }
            catch (EngineException e) when (e.FromEngine && e.Code == EngineErrorCodes.EngineBusy && attempt < delays.Count)
            {
                await Task.Delay(delays[attempt], cancel).ConfigureAwait(false);
            }
        }
    }

    /// <summary>
    /// Connects, checks the server and exchanges one frame: the reply frame's bytes, not yet checked as an envelope.
    /// </summary>
    public async Task<byte[]> SendAsync(ReadOnlyMemory<byte> request, CancellationToken cancel = default)
    {
        CheckRequest(request);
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
        return await ExchangeAsync(pipe, request, Timeout, cancel).ConfigureAwait(false);
    }

    /// <summary>
    /// <see cref="CallAsync"/> over a stream that is already connected (and checked) to an engine that speaks frames:
    /// a test double, or a transport the app opens itself.
    /// </summary>
    public static async Task<JsonNode?> CallOverAsync(Stream connected, string method, JsonObject? parameters = null,
        string? idempotencyKey = null, TimeSpan? timeout = null, CancellationToken cancel = default)
    {
        var id = NewId();
        var reply = await ExchangeAsync(connected, BuildRequest(id, method, parameters, idempotencyKey), timeout ?? DefaultTimeout, cancel)
            .ConfigureAwait(false);
        return EngineEnvelope.Unwrap(reply, id);
    }

    /// <summary>
    /// Writes one frame and reads one back within <paramref name="timeout"/>. A reply frame of 0 bytes is
    /// <c>invalid_response</c> and one over 1 MiB is <c>response_too_large</c>, both without reading its body.
    /// </summary>
    public static async Task<byte[]> ExchangeAsync(Stream stream, ReadOnlyMemory<byte> request, TimeSpan timeout,
        CancellationToken cancel = default)
    {
        CheckRequest(request);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancel);
        deadline.CancelAfter(timeout);
        var dispatched = false;
        try
        {
            var header = new byte[4];
            BinaryPrimitives.WriteUInt32BigEndian(header, (uint)request.Length);
            await stream.WriteAsync(header, deadline.Token).ConfigureAwait(false);
            await stream.WriteAsync(request, deadline.Token).ConfigureAwait(false);
            await stream.FlushAsync(deadline.Token).ConfigureAwait(false);
            dispatched = true;
            await stream.ReadExactlyAsync(header, deadline.Token).ConfigureAwait(false);
            var size = BinaryPrimitives.ReadUInt32BigEndian(header);
            if (size == 0)
                throw EngineException.FromClient(EngineErrorCodes.InvalidResponse, "The engine sent an empty frame.", dispatched: true);
            if (size > MaxFrameBytes)
                throw EngineException.FromClient(EngineErrorCodes.ResponseTooLarge, "The engine's reply does not fit in one frame.", dispatched: true);
            var body = new byte[size];
            await stream.ReadExactlyAsync(body, deadline.Token).ConfigureAwait(false);
            return body;
        }
        catch (OperationCanceledException) when (!cancel.IsCancellationRequested)
        {
            throw EngineException.FromClient(EngineErrorCodes.Timeout, "The engine did not answer in time.", dispatched);
        }
        catch (Exception e) when (e is IOException or ObjectDisposedException)
        {
            throw EngineException.FromClient(EngineErrorCodes.ConnectionLost, "The connection to the engine closed.", dispatched);
        }
    }

    /// <summary>
    /// The compact request of §2: <c>id</c>, <c>method</c>, <c>params</c> when given (copied, so the same object can be
    /// sent again) and <c>idempotency_key</c> when given.
    /// </summary>
    public static byte[] BuildRequest(EngineId id, string method, JsonObject? parameters = null, string? idempotencyKey = null)
    {
        ArgumentNullException.ThrowIfNull(method);
        var request = new JsonObject
        {
            ["id"] = id.Kind switch
            {
                EngineId.IdKind.Null => null,
                EngineId.IdKind.Integer => JsonNode.Parse(id.Text),
                _ => JsonValue.Create(id.Text),
            },
            ["method"] = method,
        };
        if (parameters is not null) request["params"] = parameters.DeepClone();
        if (idempotencyKey is not null)
        {
            var bytes = Encoding.UTF8.GetByteCount(idempotencyKey);
            if (bytes is 0 or > MaxIdempotencyKeyBytes)
                throw new ArgumentException("idempotency_key must be 1 to 128 bytes.", nameof(idempotencyKey));
            request["idempotency_key"] = idempotencyKey;
        }
        return Encoding.UTF8.GetBytes(request.ToJsonString());
    }

    /// <summary>A fresh string id, <c>nu9ve-</c> and 16 hex digits: short enough for every reader (§2.1).</summary>
    public static EngineId NewId() => EngineId.Of("nu9ve-" + Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(8)));

    static void CheckRequest(ReadOnlyMemory<byte> request)
    {
        if (request.Length is 0 or > MaxFrameBytes)
            throw EngineException.FromClient(EngineErrorCodes.RequestTooLarge, "The request does not fit in one frame.");
    }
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
