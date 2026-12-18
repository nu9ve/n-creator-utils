using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Nodes;

namespace Nu9ve.Engine;

/// <summary>
/// The frame of nu9ve-engine-v1 §1 over any <see cref="Stream"/>: a 4-byte big-endian length and the UTF-8 JSON,
/// 1 MiB at most in both directions, with the compact request of §2 and the waits of §6.5 after <c>engine_busy</c>.
/// Portable: the named pipe of Windows (<c>EnginePipeClient</c> in Nu9ve.Core), the stdio of a child engine or a
/// Unix socket all carry the same frames. The stream is the caller's: one <see cref="ExchangeAsync"/> per request,
/// in turn, never two at once on the same stream.
/// </summary>
public static class EngineFrame
{
    public const int MaxFrameBytes = 1024 * 1024;

    /// <summary>§2: <c>idempotency_key</c> is 1 to 128 bytes.</summary>
    public const int MaxIdempotencyKeyBytes = 128;

    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(15);

    /// <summary>The waits before sending again after <c>engine_busy</c> (§6.5): 0.5 s, 1 s and 2 s.</summary>
    public static IReadOnlyList<TimeSpan> BusyRetryDelays { get; } =
        [TimeSpan.FromMilliseconds(500), TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(2)];

    /// <summary>
    /// Sends <paramref name="method"/> over a stream that is already connected (and checked) to an engine that speaks
    /// frames and returns <c>data</c>, or throws the engine's error as it came, or the client's own (§7).
    /// </summary>
    public static async Task<JsonNode?> CallOverAsync(Stream connected, string method, JsonObject? parameters = null,
        string? idempotencyKey = null, TimeSpan? timeout = null, CancellationToken cancel = default)
    {
        var id = NewId();
        var reply = await ExchangeAsync(connected, BuildRequest(id, method, parameters, idempotencyKey), timeout ?? DefaultTimeout, cancel)
            .ConfigureAwait(false);
        return EngineEnvelope.Unwrap(reply, id);
    }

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
    /// Writes one frame and reads one back within <paramref name="timeout"/>. A reply frame of 0 bytes is
    /// <c>invalid_response</c> and one over 1 MiB is <c>response_too_large</c>, both without reading its body.
    /// After a <c>timeout</c> or <c>connection_lost</c> with <see cref="EngineException.Dispatched"/> a write may have
    /// happened: ask its status, do not resend it blindly (§6.3).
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

    /// <summary>A request of 0 bytes or over 1 MiB is <c>request_too_large</c>, before anything is written.</summary>
    public static void CheckRequest(ReadOnlyMemory<byte> request)
    {
        if (request.Length is 0 or > MaxFrameBytes)
            throw EngineException.FromClient(EngineErrorCodes.RequestTooLarge, "The request does not fit in one frame.");
    }
}
