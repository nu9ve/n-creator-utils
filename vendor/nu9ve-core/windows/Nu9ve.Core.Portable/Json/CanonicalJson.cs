using System.Globalization;
using System.Numerics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Nu9ve.Json;

/// <summary>
/// The canonical JSON of nu9ve-json-v1: the bytes of CPython's
/// <c>json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':'), allow_nan=False)</c>, as
/// <c>Nu9veJSON</c> writes them in Swift and <c>nu9ve-json</c> in Rust. Keys sorted by code point, no spaces, an integer
/// stays an integer (any size), a decimal is written as Python's <c>repr</c>, strings without <c>\u</c> for what is not
/// ASCII. Checked against data/json-vectors-v1.json.
/// </summary>
public static class CanonicalJson
{
    /// <summary>
    /// Reads JSON text as the canonical writer needs it (§2, §5): a repeated key keeps the last value, every number
    /// keeps the text it came with (so <c>1</c> stays an integer and <c>1.0</c> a decimal), and a number out of a double
    /// or a lone surrogate is refused. Throws <see cref="JsonException"/> for text that is not JSON or cannot be canonical.
    /// </summary>
    public static JsonNode? Parse(ReadOnlyMemory<byte> utf8)
    {
        try
        {
            using var doc = JsonDocument.Parse(utf8, Options);
            return Convert(doc.RootElement);
        }
        catch (InvalidOperationException e)
        {
            // A string with a lone surrogate cannot be read as .NET text.
            throw new JsonException(e.Message, e);
        }
        catch (ArgumentException e)
        {
            throw new JsonException(e.Message, e);
        }
    }

    /// <inheritdoc cref="Parse(ReadOnlyMemory{byte})"/>
    public static JsonNode? Parse(string text) => Parse(Encoding.UTF8.GetBytes(text).AsMemory());

    // Deep enough for any layout or plan the suite writes; the reader of each record limits its own depth.
    static readonly JsonDocumentOptions Options = new() { MaxDepth = 256 };

    static JsonNode? Convert(JsonElement element)
    {
        switch (element.ValueKind)
        {
            case JsonValueKind.Object:
                var obj = new JsonObject();
                foreach (var property in element.EnumerateObject()) obj[property.Name] = Convert(property.Value);
                return obj;
            case JsonValueKind.Array:
                var array = new JsonArray();
                foreach (var item in element.EnumerateArray()) array.Add(Convert(item));
                return array;
            case JsonValueKind.String:
                var text = element.GetString() ?? "";
                CheckSurrogates(text);
                return JsonValue.Create(text);
            case JsonValueKind.Number:
                var raw = element.GetRawText();
                if (IsDecimalText(raw) && !double.IsFinite(double.Parse(raw, NumberStyles.Float, CultureInfo.InvariantCulture)))
                    throw new JsonException($"{raw} is out of a double");
                return JsonValue.Create(element.Clone());
            case JsonValueKind.True:
                return JsonValue.Create(true);
            case JsonValueKind.False:
                return JsonValue.Create(false);
            default:
                return null;
        }
    }

    /// <summary>The canonical text of a value. Throws <see cref="JsonException"/> for a value with no canonical form
    /// (a non-finite number, a lone surrogate, a value that is not JSON).</summary>
    public static string Write(JsonNode? value)
    {
        var builder = new StringBuilder();
        Write(builder, value);
        return builder.ToString();
    }

    /// <summary>The canonical UTF-8 bytes of a value.</summary>
    public static byte[] Bytes(JsonNode? value) => Encoding.UTF8.GetBytes(Write(value));

    /// <summary>The SHA-256 of the canonical bytes, lowercase hex (nu9ve-json-v1 «digest»).</summary>
    public static string Digest(JsonNode? value) => System.Convert.ToHexStringLower(SHA256.HashData(Bytes(value)));

    /// <summary>The same JSON value: equal canonical text.</summary>
    public static bool Same(JsonNode? a, JsonNode? b) => Write(a) == Write(b);

    /// <summary>A number written as an integer (<c>1</c>, not <c>1.0</c>), within a <see cref="long"/>.</summary>
    public static bool TryGetInteger(JsonNode? node, out long value)
    {
        value = 0;
        if (node is not JsonValue json || json.GetValueKind() != JsonValueKind.Number) return false;
        if (json.TryGetValue<JsonElement>(out var element))
            return !IsDecimalText(element.GetRawText()) && element.TryGetInt64(out value);
        if (json.TryGetValue<int>(out var i)) { value = i; return true; }
        if (json.TryGetValue<long>(out var l)) { value = l; return true; }
        if (json.TryGetValue<short>(out var s)) { value = s; return true; }
        if (json.TryGetValue<byte>(out var b)) { value = b; return true; }
        if (json.TryGetValue<uint>(out var u)) { value = u; return true; }
        return false;
    }

    /// <summary>Any number as a double (an integer too).</summary>
    public static bool TryGetNumber(JsonNode? node, out double value)
    {
        value = 0;
        if (node is not JsonValue json || json.GetValueKind() != JsonValueKind.Number) return false;
        if (json.TryGetValue<JsonElement>(out var element)) return element.TryGetDouble(out value);
        if (json.TryGetValue<double>(out value)) return true;
        if (json.TryGetValue<float>(out var f)) { value = f; return true; }
        if (json.TryGetValue<decimal>(out var m)) { value = (double)m; return true; }
        if (TryGetInteger(node, out var l)) { value = l; return true; }
        if (json.TryGetValue<ulong>(out var ul)) { value = ul; return true; }
        return false;
    }

    /// <summary>A string value, or null for anything else.</summary>
    public static string? StringValue(JsonNode? node) =>
        node is JsonValue json && json.GetValueKind() == JsonValueKind.String ? json.GetValue<string>() : null;

    static bool IsDecimalText(string raw) => raw.AsSpan().IndexOfAny('.', 'e', 'E') >= 0;

    static void Write(StringBuilder builder, JsonNode? value)
    {
        switch (value)
        {
            case null:
                builder.Append("null");
                return;
            case JsonObject obj:
                var keys = obj.Select(pair => pair.Key).ToList();
                foreach (var key in keys) CheckSurrogates(key);
                keys.Sort(CompareCodePoints);
                builder.Append('{');
                for (var i = 0; i < keys.Count; i++)
                {
                    if (i > 0) builder.Append(',');
                    WriteString(builder, keys[i]);
                    builder.Append(':');
                    Write(builder, obj[keys[i]]);
                }
                builder.Append('}');
                return;
            case JsonArray array:
                builder.Append('[');
                for (var i = 0; i < array.Count; i++)
                {
                    if (i > 0) builder.Append(',');
                    Write(builder, array[i]);
                }
                builder.Append(']');
                return;
            case JsonValue json:
                WriteValue(builder, json);
                return;
            default:
                throw new JsonException("not a JSON value");
        }
    }

    static void WriteValue(StringBuilder builder, JsonValue json)
    {
        switch (json.GetValueKind())
        {
            case JsonValueKind.Null:
                builder.Append("null");
                return;
            case JsonValueKind.True:
                builder.Append("true");
                return;
            case JsonValueKind.False:
                builder.Append("false");
                return;
            case JsonValueKind.String:
                var text = json.GetValue<string>();
                CheckSurrogates(text);
                WriteString(builder, text);
                return;
            case JsonValueKind.Number:
                builder.Append(NumberText(json));
                return;
            default:
                throw new JsonException("not a JSON value");
        }
    }

    static string NumberText(JsonValue json)
    {
        if (json.TryGetValue<JsonElement>(out var element))
        {
            var raw = element.GetRawText();
            if (IsDecimalText(raw)) return FloatRepr(double.Parse(raw, NumberStyles.Float, CultureInfo.InvariantCulture));
            // An integer of any size, without a sign on zero (Python reads -0 as the integer 0).
            return BigInteger.Parse(raw, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture).ToString(CultureInfo.InvariantCulture);
        }
        if (json.TryGetValue<double>(out var d)) return FloatRepr(d);
        if (json.TryGetValue<float>(out var f)) return FloatRepr(f);
        if (json.TryGetValue<decimal>(out var m)) return FloatRepr((double)m);
        if (json.TryGetValue<int>(out var i)) return i.ToString(CultureInfo.InvariantCulture);
        if (json.TryGetValue<long>(out var l)) return l.ToString(CultureInfo.InvariantCulture);
        if (json.TryGetValue<ulong>(out var ul)) return ul.ToString(CultureInfo.InvariantCulture);
        if (json.TryGetValue<uint>(out var ui)) return ui.ToString(CultureInfo.InvariantCulture);
        if (json.TryGetValue<short>(out var s)) return s.ToString(CultureInfo.InvariantCulture);
        if (json.TryGetValue<ushort>(out var us)) return us.ToString(CultureInfo.InvariantCulture);
        if (json.TryGetValue<byte>(out var b)) return b.ToString(CultureInfo.InvariantCulture);
        if (json.TryGetValue<sbyte>(out var sb)) return sb.ToString(CultureInfo.InvariantCulture);
        throw new JsonException("a number of an unknown type");
    }

    /// <summary>
    /// A double as CPython's <c>repr</c> (nu9ve-json-v1 §3.2): the shortest digits that read back the same, in fixed
    /// notation (with <c>.0</c> when integral) unless the point is at −4 or before, or past 16. Throws
    /// <see cref="JsonException"/> for NaN and the infinities (§3.3).
    /// </summary>
    public static string FloatRepr(double value)
    {
        if (!double.IsFinite(value)) throw new JsonException("NaN and the infinities have no canonical form");
        if (value == 0) return double.IsNegative(value) ? "-0.0" : "0.0";
        // .NET Core 3.0 and later write the shortest round-trip digits with "R".
        var shortest = Math.Abs(value).ToString("R", CultureInfo.InvariantCulture);
        var exponent = 0;
        var mark = shortest.IndexOfAny(['E', 'e']);
        var mantissa = shortest;
        if (mark >= 0)
        {
            exponent = int.Parse(shortest[(mark + 1)..], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture);
            mantissa = shortest[..mark];
        }
        var point = mantissa.IndexOf('.');
        var whole = point >= 0 ? mantissa[..point] : mantissa;
        var fraction = point >= 0 ? mantissa[(point + 1)..] : "";
        var digits = whole + fraction;
        // value = 0.digits × 10^decimalPoint, as CPython's repr counts it.
        var decimalPoint = whole.Length + exponent;
        var lead = 0;
        while (lead < digits.Length - 1 && digits[lead] == '0') lead++;
        digits = digits[lead..];
        decimalPoint -= lead;
        digits = digits.TrimEnd('0');
        if (digits.Length == 0) digits = "0";

        var sign = value < 0 ? "-" : "";
        if (decimalPoint <= -4 || decimalPoint > 16)
        {
            var e = decimalPoint - 1;
            var body = digits.Length == 1 ? digits : $"{digits[0]}.{digits[1..]}";
            return $"{sign}{body}e{(e < 0 ? '-' : '+')}{Math.Abs(e):00}";
        }
        if (decimalPoint <= 0) return $"{sign}0.{new string('0', -decimalPoint)}{digits}";
        if (decimalPoint < digits.Length) return $"{sign}{digits[..decimalPoint]}.{digits[decimalPoint..]}";
        return $"{sign}{digits}{new string('0', decimalPoint - digits.Length)}.0";
    }

    static void WriteString(StringBuilder builder, string text)
    {
        builder.Append('"');
        foreach (var c in text)
        {
            switch (c)
            {
                case '"': builder.Append("\\\""); break;
                case '\\': builder.Append("\\\\"); break;
                case '\n': builder.Append("\\n"); break;
                case '\r': builder.Append("\\r"); break;
                case '\t': builder.Append("\\t"); break;
                case '\b': builder.Append("\\b"); break;
                case '\f': builder.Append("\\f"); break;
                default:
                    if (c < 0x20) builder.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                    else builder.Append(c);
                    break;
            }
        }
        builder.Append('"');
    }

    static void CheckSurrogates(string text)
    {
        for (var i = 0; i < text.Length; i++)
        {
            if (char.IsHighSurrogate(text[i]) && i + 1 < text.Length && char.IsLowSurrogate(text[i + 1])) { i++; continue; }
            if (char.IsSurrogate(text[i])) throw new JsonException("a lone surrogate has no UTF-8");
        }
    }

    /// <summary>Unicode code point order, the same as the order of the UTF-8 bytes (§2); not UTF-16's.</summary>
    static int CompareCodePoints(string a, string b)
    {
        int i = 0, j = 0;
        while (i < a.Length && j < b.Length)
        {
            var x = char.ConvertToUtf32(a, i);
            var y = char.ConvertToUtf32(b, j);
            if (x != y) return x.CompareTo(y);
            i += x > 0xFFFF ? 2 : 1;
            j += y > 0xFFFF ? 2 : 1;
        }
        return (a.Length - i).CompareTo(b.Length - j);
    }
}
