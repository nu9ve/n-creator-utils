using System.Globalization;
using Nu9ve.Shell;

namespace Nu9ve.Commands;

/// <summary>
/// A catalog shortcut on Windows (windows-app-v1 §4): which keys press it and how they are written. ⌘ and ⌃ are Ctrl,
/// ⌥ is Alt and ⇧ is Shift, with the table's own cases: ⌃⌘F is F11, ⇧⌘Z is Ctrl+Y (and Ctrl+Shift+Z), ⌘? is F1 and ⌘Q
/// has no key (Alt+F4 is the system's). A shortcut with both ⌃ and ⌘ and no case of its own has no Windows key: both
/// would be Ctrl. The text is Windows' own, <c>Ctrl+Mayús+Z</c> in Spanish and <c>Ctrl+Shift+Z</c> in English.
/// </summary>
public static class WindowsKeys
{
    /// <summary>The highest function key Windows has a virtual key for.</summary>
    public const int MaxFunction = 24;

    static readonly (string Mac, KeyChord[] Windows)[] Cases =
    {
        ("⌃⌘F", new[] { new KeyChord(Modifiers.None, "F11") }),
        ("⇧⌘Z", new[] { new KeyChord(Modifiers.Ctrl, "Y"), new KeyChord(Modifiers.Ctrl | Modifiers.Shift, "Z") }),
        ("⌘?", new[] { new KeyChord(Modifiers.None, "F1") }),
        ("⌘Q", Array.Empty<KeyChord>()),
    };

    /// <summary>The punctuation keys by the stable name <see cref="KeyChord"/> gives them.</summary>
    static readonly (string Character, string Name)[] Punctuation =
    {
        (",", "Comma"), (".", "Period"), ("/", "Slash"), ("\\", "Backslash"), (";", "Semicolon"), ("'", "Quote"),
        ("[", "BracketLeft"), ("]", "BracketRight"), ("-", "Minus"), ("=", "Equal"), ("+", "Plus"), ("`", "Backquote"),
    };

    static readonly (NamedKey Key, string Name, string Spanish, string English)[] Named =
    {
        (NamedKey.Up, "Up", "↑", "↑"), (NamedKey.Down, "Down", "↓", "↓"),
        (NamedKey.Left, "Left", "←", "←"), (NamedKey.Right, "Right", "→", "→"),
        (NamedKey.Return, "Enter", "Entrar", "Enter"), (NamedKey.Escape, "Escape", "Esc", "Esc"),
        (NamedKey.Tab, "Tab", "Tab", "Tab"), (NamedKey.Space, "Space", "Espacio", "Space"),
        (NamedKey.Delete, "Back", "Retroceso", "Backspace"), (NamedKey.ForwardDelete, "Delete", "Supr", "Del"),
        (NamedKey.Home, "Home", "Inicio", "Home"), (NamedKey.End, "End", "Fin", "End"),
        (NamedKey.PageUp, "PageUp", "RePág", "PgUp"), (NamedKey.PageDown, "PageDown", "AvPág", "PgDn"),
    };

    /// <summary>
    /// The keys that press a catalog shortcut on Windows, the one to show first; empty when it has none here (⌘Q, a
    /// shortcut with ⌃ and ⌘, a function key past F24).
    /// </summary>
    public static KeyChord[] Chords(KeyShortcut shortcut)
    {
        foreach (var (mac, windows) in Cases)
            if (KeyShortcut.Read(mac) == shortcut) return (KeyChord[])windows.Clone();
        var mods = shortcut.Modifiers;
        if (mods.HasFlag(KeyModifiers.Control) && mods.HasFlag(KeyModifiers.Command)) return Array.Empty<KeyChord>();
        if (KeyName(shortcut.Key) is not { } key) return Array.Empty<KeyChord>();
        var modifiers = Modifiers.None;
        if (mods.HasFlag(KeyModifiers.Command) || mods.HasFlag(KeyModifiers.Control)) modifiers |= Modifiers.Ctrl;
        if (mods.HasFlag(KeyModifiers.Shift)) modifiers |= Modifiers.Shift;
        if (mods.HasFlag(KeyModifiers.Option)) modifiers |= Modifiers.Alt;
        return new[] { new KeyChord(modifiers, key) };
    }

    /// <summary>The first of <see cref="Chords(KeyShortcut)"/>, or null.</summary>
    public static KeyChord? Chord(KeyShortcut shortcut) => Chords(shortcut) is { Length: > 0 } chords ? chords[0] : null;

    /// <summary>The Windows chord of the catalog's text of keys, or null (no keys, a gesture, none on Windows).</summary>
    public static KeyChord? Chord(string? catalogKeys) => KeyShortcut.Read(catalogKeys) is { } shortcut ? Chord(shortcut) : null;

    /// <summary>
    /// The stable name of a key in <see cref="KeyChord"/>: <c>A</c>, <c>1</c>, <c>Comma</c>, <c>Enter</c>, <c>F5</c>.
    /// Another character keeps itself in upper case (<c>Ñ</c>): it is written, but no virtual key presses it. Null
    /// for a function key past F24.
    /// </summary>
    public static string? KeyName(ShortcutKey key)
    {
        switch (key.Named)
        {
            case NamedKey.Function:
                return key.Function <= MaxFunction ? "F" + key.Function.ToString(CultureInfo.InvariantCulture) : null;
            case NamedKey.Character:
                foreach (var (character, name) in Punctuation)
                    if (character == key.Character) return name;
                return key.Text;
            default:
                return Named.First(entry => entry.Key == key.Named).Name;
        }
    }

    /// <summary>Whether a <see cref="KeyChord"/> key name is a letter, a digit, a named key or punctuation Windows has a virtual key for.</summary>
    public static bool IsTypable(string key) =>
        (key.Length == 1 && key[0] is >= 'A' and <= 'Z' or >= '0' and <= '9')
        || Punctuation.Any(entry => entry.Name == key)
        || Named.Any(entry => entry.Name == key)
        || (key.Length >= 2 && key[0] == 'F' && int.TryParse(key.AsSpan(1), NumberStyles.None, CultureInfo.InvariantCulture, out var n)
            && n is >= 1 and <= MaxFunction && key[1] != '0');

    /// <summary>
    /// How Windows writes the chord, the modifiers first: <c>Ctrl+Mayús+Z</c>, <c>Ctrl+,</c>, <c>Alt+←</c>, <c>F11</c>; in
    /// English <c>Ctrl+Shift+Z</c>. The order is the suite's, the same as <see cref="KeyChord.Label"/>: Ctrl, Shift, Alt.
    /// </summary>
    public static string Text(KeyChord chord, bool english = false)
    {
        var parts = new List<string>(4);
        if (chord.Modifiers.HasFlag(Modifiers.Ctrl)) parts.Add("Ctrl");
        if (chord.Modifiers.HasFlag(Modifiers.Shift)) parts.Add(english ? "Shift" : "Mayús");
        if (chord.Modifiers.HasFlag(Modifiers.Alt)) parts.Add("Alt");
        parts.Add(KeyText(chord.Key, english));
        return string.Join('+', parts);
    }

    /// <summary>The Windows text of the catalog's keys (<c>⇧⌘E</c> → <c>Ctrl+Mayús+E</c>), or null when they have none here.</summary>
    public static string? Text(string? catalogKeys, bool english = false) =>
        Chord(catalogKeys) is { } chord ? Text(chord, english) : null;

    /// <summary>The written form of one key name: a punctuation key by its character, a named key by Windows' word for it.</summary>
    public static string KeyText(string key, bool english = false)
    {
        foreach (var (character, name) in Punctuation)
            if (name == key) return character;
        foreach (var entry in Named)
            if (entry.Name == key) return english ? entry.English : entry.Spanish;
        return key;
    }

    /// <summary>
    /// A chord written the Windows way, in either language and any case: <c>Ctrl+Shift+Z</c>, <c>ctrl+mayús+z</c>,
    /// <c>Ctrl++</c>, <c>Alt+Left</c>, <c>F11</c>. Null for anything else. It is how a palette reads a query typed as keys.
    /// </summary>
    public static KeyChord? ParseChord(string text)
    {
        text = text.Trim();
        if (text.Length == 0) return null;
        string keyText;
        string[] modifierTexts;
        if (text.EndsWith("++", StringComparison.Ordinal))
        {
            keyText = "+";
            modifierTexts = text[..^2].Split('+');
        }
        else
        {
            var parts = text.Split('+');
            keyText = parts[^1];
            modifierTexts = parts[..^1];
        }
        var modifiers = Modifiers.None;
        foreach (var raw in modifierTexts)
        {
            var modifier = raw.Trim().ToLowerInvariant() switch
            {
                "ctrl" or "control" => Modifiers.Ctrl,
                "shift" or "mayús" or "mayus" => Modifiers.Shift,
                "alt" => Modifiers.Alt,
                _ => (Modifiers?)null,
            };
            if (modifier is null || modifiers.HasFlag(modifier.Value)) return null;
            modifiers |= modifier.Value;
        }
        return ParseKey(keyText.Trim()) is { } key ? new KeyChord(modifiers, key) : null;
    }

    static string? ParseKey(string text)
    {
        if (text.Length == 0) return null;
        var folded = text.ToLowerInvariant();
        foreach (var (character, name) in Punctuation)
            if (character == text || name.ToLowerInvariant() == folded) return name;
        foreach (var entry in Named)
            if (entry.Name.ToLowerInvariant() == folded || entry.Spanish.ToLowerInvariant() == folded || entry.English.ToLowerInvariant() == folded)
                return entry.Name;
        if (folded is "del" or "delete" or "supr") return "Delete";
        if (folded is "esc" or "escape") return "Escape";
        if (folded is "enter" or "intro" or "entrar" or "return") return "Enter";
        if (text.Length == 1 && char.IsLetterOrDigit(text[0])) return text.ToUpperInvariant();
        if (folded.Length >= 2 && folded[0] == 'f' && folded[1] != '0'
            && int.TryParse(folded.AsSpan(1), NumberStyles.None, CultureInfo.InvariantCulture, out var n) && n is >= 1 and <= MaxFunction)
            return "F" + n.ToString(CultureInfo.InvariantCulture);
        return null;
    }
}
