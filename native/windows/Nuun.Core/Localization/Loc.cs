using System.Globalization;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;

namespace Nuun.Core.Localization;

/// <summary>
/// The window's words in Spanish or English, as on Mac (`native/Nuun/Localization`): the key is always the Spanish
/// source text, written as is in the code, and English looks it up. Two tables, both embedded: the Mac's
/// `en.lproj/Localizable.strings` (its `%@`/`%lld` become `{0}`, `{1}`…) and Windows' own `Localization/en*.strings` (one per area),
/// which wins when both have a key. A key with no English stays in Spanish and is remembered in <see cref="Missing"/>.
///
/// Use: <c>Loc.T("Abrir actividad")</c>; with values, <c>Loc.F("{0} de {1} archivos", done, total)</c> (.NET composite
/// format, the key keeps the placeholders); with a count, <c>Loc.Count(n, "{0} archivo", "{0} archivos")</c>. Never
/// build a key from pieces: each sentence is one key. Engine messages, file names and the person's own text are not
/// translated. The language is chosen once at launch (<see cref="Initialize"/>); a change applies on the next launch,
/// as on Mac.
/// </summary>
public static class Loc
{
    static Dictionary<string, string> english = new(StringComparer.Ordinal);
    static readonly HashSet<string> missing = new(StringComparer.Ordinal);
    static readonly object gate = new();

    /// <summary>"es" or "en", what the window shows.</summary>
    public static string Language { get; private set; } = "es";

    public static bool English => Language == "en";

    /// <summary>The Spanish keys asked in English that have no translation yet (for the coverage check).</summary>
    public static IReadOnlyCollection<string> Missing { get { lock (gate) return missing.ToArray(); } }

    /// <summary>
    /// <paramref name="preferred"/> is the person's choice in Ajustes → Idioma: "es", "en", or empty for the system's
    /// language (English for an English Windows, Spanish otherwise).
    /// </summary>
    public static void Initialize(string? preferred)
    {
        var chosen = preferred is "es" or "en" ? preferred
            : CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "en" ? "en" : "es";
        Language = chosen;
        english = chosen == "en" ? LoadEnglish() : new(StringComparer.Ordinal);
    }

    /// <summary>The text in the window's language.</summary>
    public static string T(string spanish)
    {
        if (!English || spanish.Length == 0) return spanish;
        if (english.TryGetValue(spanish, out var found)) return found;
        lock (gate) missing.Add(spanish);
        return spanish;
    }

    /// <summary>A sentence with values: the key keeps `{0}`, `{1}`… and the values are formatted after the lookup.</summary>
    public static string F(string spanishFormat, params object?[] values) =>
        string.Format(CultureInfo.CurrentCulture, T(spanishFormat), values);

    /// <summary>A count with its own singular: «1 archivo», «3 archivos» / «1 file», «3 files».</summary>
    public static string Count(long count, string spanishOne, string spanishOther) =>
        F(count == 1 ? spanishOne : spanishOther, count);

    // ----- The tables -----

    static Dictionary<string, string> LoadEnglish()
    {
        var table = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var (key, value) in Parse(Resource("Nuun.Core.Localization.mac.en.strings")))
            table[FromApple(key)] = FromApple(value);
        // Windows' own tables, one per area (`en.strings`, `en.home.strings`, `en.library.strings`…), in name order.
        var own = Assembly.GetExecutingAssembly().GetManifestResourceNames()
            .Where(name => name.StartsWith("Nuun.Core.Localization.en", StringComparison.Ordinal) && name.EndsWith(".strings", StringComparison.Ordinal))
            .Order(StringComparer.Ordinal);
        foreach (var name in own)
            foreach (var (key, value) in Parse(Resource(name)))
                table[key] = value;
        return table;
    }

    static string Resource(string name)
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        if (stream is null) return "";
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return reader.ReadToEnd();
    }

    static readonly Regex Entry = new("""^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;""", RegexOptions.Multiline);

    /// <summary>The `"key" = "value";` lines of a .strings file, with `\"`, `\\`, `\n` and `\t` unescaped.</summary>
    public static IEnumerable<(string Key, string Value)> Parse(string text)
    {
        foreach (Match match in Entry.Matches(text))
            yield return (Unescape(match.Groups[1].Value), Unescape(match.Groups[2].Value));
    }

    static string Unescape(string text)
    {
        if (!text.Contains('\\')) return text;
        var built = new StringBuilder(text.Length);
        for (var i = 0; i < text.Length; i++)
        {
            if (text[i] != '\\' || i == text.Length - 1) { built.Append(text[i]); continue; }
            var next = text[++i];
            built.Append(next switch { 'n' => '\n', 't' => '\t', _ => next });
        }
        return built.ToString();
    }

    static readonly Regex ApplePlaceholder = new(@"%(?:(\d+)\$)?(?:@|lld|ld|lu|d|i|u|(?:\.\d+)?f)");

    /// <summary>The Mac's `%@`, `%lld`, `%2$@`… as .NET's `{0}`, `{1}`…; `%%` is a plain `%`.</summary>
    public static string FromApple(string text)
    {
        if (!text.Contains('%') && !text.Contains('{') && !text.Contains('}')) return text;
        var escaped = text.Replace("{", "{{").Replace("}", "}}");
        var next = 0;
        var converted = ApplePlaceholder.Replace(escaped, match =>
            match.Groups[1].Success ? $"{{{int.Parse(match.Groups[1].Value, CultureInfo.InvariantCulture) - 1}}}" : $"{{{next++}}}");
        return converted.Replace("%%", "%");
    }
}
