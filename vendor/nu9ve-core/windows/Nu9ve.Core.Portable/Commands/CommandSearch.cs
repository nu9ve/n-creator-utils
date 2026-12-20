using System.Globalization;
using System.Text;
using Nu9ve.Shell;

namespace Nu9ve.Commands;

/// <summary>Ranks of a match, best first.</summary>
public enum CommandMatchRank
{
    /// <summary>The command's keys are the query.</summary>
    Keys,
    /// <summary>The title is the word.</summary>
    Title,
    /// <summary>The title, or a word of it, starts with the word.</summary>
    TitlePrefix,
    /// <summary><c>short</c> starts with the word, or a part of the id does.</summary>
    ShortOrId,
    /// <summary>The title or <c>short</c> contains the word.</summary>
    Contains,
    /// <summary>The id, the group, the keys or an extra text contains the word.</summary>
    Elsewhere,
}

/// <summary>
/// A search over commands, for a palette or the shortcuts view (interaction §5: by name or by key), the same as
/// CommandSearch in Nu9veCommands. The text is folded without case, accents or width (<c>edicion</c> finds «Edición»,
/// <c>ano</c> finds «Año»). Each word must appear in the title, <c>short</c>, the id, the group, the keys or the extra
/// texts the app gives (a help line); results go best first, and in catalog order within a rank. A query that is a
/// shortcut with modifiers finds only the commands with exactly those keys; a plain key (<c>P</c>, <c>Espacio</c>) puts
/// the commands with that key first and still searches the words. On Windows a query can also be written as Windows
/// writes keys (<c>Ctrl+Mayús+Z</c>, <c>ctrl+q</c>): it is compared with each command's Windows chords.
/// </summary>
public sealed class CommandSearch
{
    public string Query { get; }
    readonly string[] words;
    readonly KeyShortcut? shortcut;
    readonly KeyChord? chord;

    public CommandSearch(string query)
    {
        Query = query;
        var trimmed = query.Trim();
        shortcut = KeyShortcut.Read(trimmed);
        chord = shortcut is null && trimmed.Contains('+') ? WindowsKeys.ParseChord(trimmed) : null;
        words = Fold(trimmed).Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
    }

    /// <summary>Whether the query has no words.</summary>
    public bool IsEmpty => words.Length == 0;

    /// <summary>Text without case, accents or width, as the search compares it.</summary>
    public static string Fold(string text)
    {
        var decomposed = text.Normalize(NormalizationForm.FormKD);
        var kept = new StringBuilder(decomposed.Length);
        foreach (var c in decomposed)
            if (CharUnicodeInfo.GetUnicodeCategory(c) != UnicodeCategory.NonSpacingMark) kept.Append(c);
        return kept.ToString().Normalize(NormalizationForm.FormC).ToLowerInvariant();
    }

    /// <summary>
    /// The rank of a command for this query, or null if it does not match. <paramref name="also"/> are more texts of the
    /// command to search (its help line), ranked as <see cref="CommandMatchRank.Elsewhere"/>.
    /// </summary>
    public CommandMatchRank? Rank(CatalogCommand command, IEnumerable<string>? also = null)
    {
        if (shortcut is { } wanted)
        {
            if (command.Shortcut == wanted) return CommandMatchRank.Keys;
            if (wanted.Modifiers != KeyModifiers.None) return null;
        }
        else if (chord is { } pressed)
        {
            if (!command.IsGesture && command.Shortcut is { } own && WindowsKeys.Chords(own).Contains(pressed)) return CommandMatchRank.Keys;
            if (pressed.Modifiers != Modifiers.None) return null;
        }
        if (words.Length == 0) return CommandMatchRank.Title;
        var title = Fold(command.Title);
        var titleWords = SplitWords(title);
        var shortText = command.Short is null ? "" : Fold(command.Short);
        var id = command.Id;
        var idParts = id.Split('.', '_');
        var others = new[] { command.Group, command.Keys ?? "" }.Concat(also ?? Array.Empty<string>()).Select(Fold).ToArray();
        var worst = CommandMatchRank.Keys;
        foreach (var word in words)
        {
            CommandMatchRank rank;
            if (title == word)
                rank = CommandMatchRank.Title;
            else if (title.StartsWith(word, StringComparison.Ordinal) || titleWords.Any(part => part.StartsWith(word, StringComparison.Ordinal)))
                rank = CommandMatchRank.TitlePrefix;
            else if ((shortText.Length > 0 && shortText.StartsWith(word, StringComparison.Ordinal))
                     || idParts.Any(part => part.StartsWith(word, StringComparison.Ordinal)))
                rank = CommandMatchRank.ShortOrId;
            else if (title.Contains(word, StringComparison.Ordinal) || shortText.Contains(word, StringComparison.Ordinal))
                rank = CommandMatchRank.Contains;
            else if (id.Contains(word, StringComparison.Ordinal) || others.Any(text => text.Contains(word, StringComparison.Ordinal)))
                rank = CommandMatchRank.Elsewhere;
            else
                return null;
            if (rank > worst) worst = rank;
        }
        return worst;
    }

    /// <summary>The commands that match, best first and in their order within a rank.</summary>
    public CatalogCommand[] Matching(IReadOnlyList<CatalogCommand> commands, Func<CatalogCommand, IEnumerable<string>>? also = null)
    {
        if (IsEmpty && shortcut is null && chord is null) return commands.ToArray();
        return commands
            .Select((command, index) => (Rank: Rank(command, also?.Invoke(command)), Index: index))
            .Where(match => match.Rank is not null)
            .OrderBy(match => match.Rank!.Value)
            .ThenBy(match => match.Index)
            .Select(match => commands[match.Index])
            .ToArray();
    }

    /// <summary>The commands that match <paramref name="query"/>, best first.</summary>
    public static CatalogCommand[] Matching(IReadOnlyList<CatalogCommand> commands, string query, Func<CatalogCommand, IEnumerable<string>>? also = null) =>
        new CommandSearch(query).Matching(commands, also);

    static string[] SplitWords(string text)
    {
        var parts = new List<string>();
        var current = new StringBuilder();
        foreach (var c in text)
        {
            if (char.IsLetterOrDigit(c)) { current.Append(c); continue; }
            if (current.Length > 0) { parts.Add(current.ToString()); current.Clear(); }
        }
        if (current.Length > 0) parts.Add(current.ToString());
        return parts.ToArray();
    }
}
