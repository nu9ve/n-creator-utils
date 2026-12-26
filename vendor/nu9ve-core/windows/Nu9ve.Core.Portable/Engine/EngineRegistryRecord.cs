using System.Text.Json;

namespace Nu9ve.Engine;

/// <summary>
/// One engine's record in the registry folder (nu9ve-registry-v1 §2 and §3), read the same way as <c>nu9ve-ipc</c>
/// in Rust: <see cref="Parse"/> gives the record or the <c>problem</c> token of <c>data/registry-examples-v1.json</c>.
/// Liveness (§4) is <see cref="EnginePipeEndpoint"/>'s job, checked each time the record is used.
/// </summary>
public sealed record EngineRegistryRecord(
    string App,
    string AppVersion,
    uint Pid,
    ulong ProcessStartUs,
    string TransportKind,
    string TransportTarget,
    string EngineContract,
    string EngineProtocol,
    string EngineName,
    string EngineVersion,
    IReadOnlyList<string> Capabilities,
    string WrittenAt,
    string? Library,
    string? ProfileId)
{
    public const string Contract = "nu9ve-registry/1";

    /// <summary>§2: a record is at most 16 KiB.</summary>
    public const int MaxBytes = 16 * 1024;

    /// <summary>The folder (§1): <c>NU9VE_ENGINES_DIR</c> when absolute, else <c>%LOCALAPPDATA%\nu9ve\engines</c> on Windows.</summary>
    public const string EnvironmentVariable = "NU9VE_ENGINES_DIR";

    public const string PipeKind = "pipe";
    public const string UnixKind = "unix";
    /// <summary>What every Windows pipe name starts with (portable, so the record checks it off Windows too).</summary>
    public const string PipePrefix = @"\\.\pipe\";
    /// <summary>The largest integer every JSON reader keeps exact.</summary>
    public const ulong MaxSafe = (1UL << 53) - 1;

    /// <summary>
    /// §1: the registry folder, or null when there is none. A relative <c>NU9VE_ENGINES_DIR</c> disables the registry,
    /// and so does <c>NU9VE_AGENT_DIR</c> without it: a QA agent, and whatever runs with it, never sees the person's.
    /// </summary>
    public static string? DefaultFolder()
    {
        var overridden = Environment.GetEnvironmentVariable(EnvironmentVariable);
        if (overridden is not null) return Path.IsPathFullyQualified(overridden) ? overridden : null;
        if (Environment.GetEnvironmentVariable("NU9VE_AGENT_DIR") is not null) return null;
        if (!OperatingSystem.IsWindows()) return null;
        var local = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        return local is not null && Path.IsPathFullyQualified(local) ? Path.Combine(local, "nu9ve", "engines") : null;
    }

    /// <summary>§5: only <c>&lt;app&gt;.json</c> with a valid app name is a registry file.</summary>
    public static bool IsRecordFileName(string fileName) =>
        fileName.EndsWith(".json", StringComparison.Ordinal) && IsApp(fileName[..^5]);

    /// <summary>
    /// The record in <paramref name="path"/>, read with the 16 KiB cap and never through a link, or null with
    /// <paramref name="problem"/> set (<c>unreadable</c> when the file cannot be read).
    /// </summary>
    public static EngineRegistryRecord? Read(string path, out string? problem)
    {
        var bytes = ReadBounded(path, MaxBytes);
        if (bytes is null)
        {
            problem = "unreadable";
            return null;
        }
        return Parse(Path.GetFileName(path), bytes, out problem);
    }

    /// <summary>§2, §3 and §6 for one record: the record, or null and the problem token of the examples.</summary>
    public static EngineRegistryRecord? Parse(string fileName, ReadOnlyMemory<byte> utf8, out string? problem)
    {
        problem = Check(fileName, utf8, out var record);
        return record;
    }

    static string? Check(string fileName, ReadOnlyMemory<byte> utf8, out EngineRegistryRecord? record)
    {
        record = null;
        if (utf8.Length > MaxBytes) return "too_large";
        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(utf8);
        }
        catch (JsonException)
        {
            return "not_json";
        }
        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return "not_object";
            (string Key, JsonValueKind Kind)[] required =
            [
                ("contract", JsonValueKind.String), ("app", JsonValueKind.String), ("app_version", JsonValueKind.String),
                ("pid", JsonValueKind.Number), ("process_start_us", JsonValueKind.Number),
                ("transport", JsonValueKind.Object), ("engine", JsonValueKind.Object),
                ("capabilities", JsonValueKind.Array), ("written_at", JsonValueKind.String),
            ];
            foreach (var (key, expected) in required)
            {
                if (!root.TryGetProperty(key, out var field)) return "missing_field";
                if (field.ValueKind != expected) return "wrong_type";
                if (expected == JsonValueKind.Number && !field.TryGetInt64(out _) && !field.TryGetUInt64(out _)) return "wrong_type";
            }
            if (root.GetProperty("contract").GetString() != Contract) return "unknown_contract";
            var app = root.GetProperty("app").GetString()!;
            if (!IsApp(app)) return "bad_app";
            if (fileName != app + ".json") return "app_mismatch";
            if (!root.GetProperty("pid").TryGetUInt64(out var pid) || pid is 0 or > uint.MaxValue) return "bad_pid";
            if (!root.GetProperty("process_start_us").TryGetUInt64(out var start) || start is 0 or > MaxSafe) return "bad_start";
            var writtenAt = root.GetProperty("written_at").GetString()!;
            if (!IsUtc(writtenAt)) return "bad_time";

            var engine = root.GetProperty("engine");
            string? EngineField(string key) =>
                engine.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String && v.GetString() is { Length: > 0 } s ? s : null;
            if (EngineField("contract") is not { } engineContract || EngineField("protocol") is not { } engineProtocol
                || EngineField("engine") is not { } engineName || EngineField("version") is not { } engineVersion)
                return "bad_engine";

            var capabilities = new List<string>();
            foreach (var capability in root.GetProperty("capabilities").EnumerateArray())
            {
                if (capability.ValueKind != JsonValueKind.String || !IsCapability(capability.GetString()!)) return "bad_capability";
                capabilities.Add(capability.GetString()!);
            }

            var transport = root.GetProperty("transport");
            var kind = transport.TryGetProperty("kind", out var k) && k.ValueKind == JsonValueKind.String ? k.GetString() : null;
            string target;
            switch (kind)
            {
                case UnixKind:
                    if (!transport.TryGetProperty("path", out var path) || path.ValueKind != JsonValueKind.String
                        || !path.GetString()!.StartsWith('/'))
                        return "bad_transport";
                    target = path.GetString()!;
                    break;
                case PipeKind:
                    if (!transport.TryGetProperty("name", out var name) || name.ValueKind != JsonValueKind.String
                        || !name.GetString()!.StartsWith(PipePrefix, StringComparison.Ordinal)
                        || name.GetString()!.Length <= PipePrefix.Length)
                        return "bad_transport";
                    target = name.GetString()!;
                    break;
                default:
                    return "unknown_transport";
            }

            string? profileId = null;
            if (root.TryGetProperty("profile_id", out var profile))
            {
                if (profile.ValueKind != JsonValueKind.String || !IsProfileId(profile.GetString()!)) return "bad_profile_id";
                profileId = profile.GetString();
            }
            var library = root.TryGetProperty("library", out var lib) && lib.ValueKind == JsonValueKind.String ? lib.GetString() : null;

            record = new EngineRegistryRecord(app, root.GetProperty("app_version").GetString()!, (uint)pid, start, kind, target,
                engineContract, engineProtocol, engineName, engineVersion, capabilities, writtenAt, library, profileId);
            return null;
        }
    }

    /// <summary>§4 on Windows: a FILETIME (100 ns since 1601) as microseconds since 1970, truncated.</summary>
    public static ulong FileTimeToUnixMicroseconds(long fileTime) => (ulong)((fileTime - 116_444_736_000_000_000L) / 10);

    /// <summary>§2: <c>^[a-z][a-z0-9-]{0,31}$</c>.</summary>
    public static bool IsApp(string app) =>
        app.Length is >= 1 and <= 32 && app[0] is >= 'a' and <= 'z' && app.All(c => c is (>= 'a' and <= 'z') or (>= '0' and <= '9') or '-');

    /// <summary>nu9ve-profile-v1 §2: <c>^[a-z0-9][a-z0-9-]{0,31}$</c>.</summary>
    public static bool IsProfileId(string id) =>
        id.Length is >= 1 and <= 32 && id[0] is (>= 'a' and <= 'z') or (>= '0' and <= '9')
        && id.All(c => c is (>= 'a' and <= 'z') or (>= '0' and <= '9') or '-');

    static bool IsCapability(string capability)
    {
        var at = capability.LastIndexOf("_v", StringComparison.Ordinal);
        if (at <= 0) return false;
        var head = capability[..at];
        var version = capability[(at + 2)..];
        return head[0] is >= 'a' and <= 'z' && head.All(c => c is (>= 'a' and <= 'z') or (>= '0' and <= '9') or '_')
            && version.Length > 0 && version.All(char.IsAsciiDigit);
    }

    /// <summary>RFC 3339 in UTC with <c>Z</c>, an optional fraction of 1 to 9 digits.</summary>
    static bool IsUtc(string text)
    {
        if (text.Length < 20 || text[^1] != 'Z') return false;
        bool Digits(int from, int to)
        {
            for (var i = from; i < to; i++) if (!char.IsAsciiDigit(text[i])) return false;
            return true;
        }
        var fixedPart = Digits(0, 4) && text[4] == '-' && Digits(5, 7) && text[7] == '-' && Digits(8, 10) && text[10] == 'T'
            && Digits(11, 13) && text[13] == ':' && Digits(14, 16) && text[16] == ':' && Digits(17, 19);
        var fraction = text[19..^1];
        return fixedPart && (fraction.Length == 0
            || (fraction[0] == '.' && fraction.Length is >= 2 and <= 10 && fraction[1..].All(char.IsAsciiDigit)));
    }

    /// <summary>A regular file (not a link) of at most <paramref name="limit"/> bytes, or null.</summary>
    internal static byte[]? ReadBounded(string path, int limit)
    {
        try
        {
            var info = new FileInfo(path);
            if (!info.Exists || info.LinkTarget is not null || info.Length > limit) return null;
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var buffer = new byte[limit + 1];
            var total = 0;
            int read;
            while (total < buffer.Length && (read = stream.Read(buffer, total, buffer.Length - total)) > 0) total += read;
            return total > limit ? null : buffer[..total];
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }
}
