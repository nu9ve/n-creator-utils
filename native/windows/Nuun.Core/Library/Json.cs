using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using Nuun.Core.Localization;

namespace Nuun.Core.Library;

/// <summary>
/// Lenient reads of an engine answer, as the Mac app's `JSONValue` subscripts: a missing key, a null or another
/// type reads as empty, zero or false, never as an exception. A view picks the fields it shows; the engine owns the
/// shape (its contracts), so nothing here validates it.
/// </summary>
public static class J
{
    /// <summary>The value at <paramref name="path"/>, or null when any step is missing or not an object.</summary>
    public static JsonNode? At(JsonNode? node, params string[] path)
    {
        var current = node;
        foreach (var key in path)
        {
            if (current is not JsonObject obj || !obj.TryGetPropertyValue(key, out var next)) return null;
            current = next;
        }
        return current;
    }

    public static string S(JsonNode? node, params string[] path) =>
        At(node, path) is JsonValue value && value.GetValueKind() == JsonValueKind.String ? value.GetValue<string>() : "";

    public static double D(JsonNode? node, params string[] path)
    {
        if (At(node, path) is not JsonValue value) return 0;
        if (value.GetValueKind() != JsonValueKind.Number) return 0;
        return double.TryParse(value.ToJsonString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var number) ? number : 0;
    }

    public static int I(JsonNode? node, params string[] path) => (int)Math.Round(D(node, path));

    public static bool B(JsonNode? node, params string[] path) =>
        At(node, path) is JsonValue value && value.GetValueKind() == JsonValueKind.True;

    /// <summary>A boolean that may be absent: null when the key is missing or not a boolean.</summary>
    public static bool? OptionalBool(JsonNode? node, params string[] path) =>
        At(node, path) is JsonValue value ? value.GetValueKind() switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False => false,
            _ => null,
        } : null;

    public static bool IsNull(JsonNode? node, params string[] path) => At(node, path) is null;

    public static IReadOnlyList<JsonNode?> Arr(JsonNode? node, params string[] path) =>
        At(node, path) is JsonArray array ? array.ToList() : [];

    /// <summary>The strings of an array, without the empty ones.</summary>
    public static IReadOnlyList<string> Strings(JsonNode? node, params string[] path) =>
        Arr(node, path).Select(item => S(item)).Where(text => text.Length > 0).ToList();

    public static IReadOnlyList<KeyValuePair<string, JsonNode?>> Obj(JsonNode? node, params string[] path) =>
        At(node, path) is JsonObject obj ? obj.ToList() : [];

    /// <summary>A string array as JSON, for a request.</summary>
    public static JsonArray Array(IEnumerable<string> values)
    {
        var array = new JsonArray();
        foreach (var value in values) array.Add(JsonValue.Create(value));
        return array;
    }

    /// <summary>A detached copy, so a node can go in another request or replace a list entry.</summary>
    public static JsonNode? Copy(JsonNode? node) => node?.DeepClone();
}

/// <summary>Timestamps as the Mac app shows them (NuunCore/Timestamps.swift): in the viewer's zone, or as they came.</summary>
public static class Timestamps
{
    static readonly CultureInfo Spanish = CultureInfo.GetCultureInfo("es-MX");

    /// <summary>Dates in the window's language: Spanish (es-MX) as on Mac, or English in the system's own English culture (en-US otherwise).</summary>
    static CultureInfo DateCulture => !Loc.English ? Spanish
        : CultureInfo.CurrentCulture.TwoLetterISOLanguageName == "en" ? CultureInfo.CurrentCulture : CultureInfo.GetCultureInfo("en-US");

    public static DateTimeOffset? Parse(string raw)
    {
        if (raw.Length < 16) return null;
        return DateTimeOffset.TryParse(raw, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var value) ? value : null;
    }

    /// <summary>«13 dic 2026, 18:02» in local time; anything unreadable as it came, without the «T».</summary>
    public static string Label(string raw)
    {
        if (Parse(raw) is { } value) return value.ToLocalTime().ToString("d MMM yyyy, HH:mm", DateCulture);
        return (raw.Length > 19 ? raw[..19] : raw).Replace('T', ' ');
    }

    /// <summary>Seconds since 1970 (git's times) as «hace 3 h», «hace 2 d»; empty for zero.</summary>
    public static string Ago(double seconds, DateTimeOffset? now = null)
    {
        if (seconds <= 0) return "";
        var elapsed = (now ?? DateTimeOffset.UtcNow) - DateTimeOffset.FromUnixTimeSeconds((long)seconds);
        if (elapsed.TotalSeconds < 60) return Loc.T("hace un momento");
        if (elapsed.TotalMinutes < 60) return Loc.F("hace {0} min", (int)elapsed.TotalMinutes);
        if (elapsed.TotalHours < 24) return Loc.F("hace {0} h", (int)elapsed.TotalHours);
        if (elapsed.TotalDays < 31) return Loc.F("hace {0} d", (int)elapsed.TotalDays);
        if (elapsed.TotalDays < 365) return Loc.F("hace {0} mes.", (int)(elapsed.TotalDays / 30));
        return Loc.F("hace {0} a", (int)(elapsed.TotalDays / 365));
    }

    /// <summary>«1:05» for a voice note's length.</summary>
    public static string Duration(double seconds)
    {
        var total = (int)Math.Round(Math.Max(0, seconds));
        return $"{total / 60}:{total % 60:00}";
    }
}
