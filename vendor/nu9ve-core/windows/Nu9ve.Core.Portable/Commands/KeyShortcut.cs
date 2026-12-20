using System.Globalization;
using System.Text;

namespace Nu9ve.Commands;

// nu9ve-commands-v1 §1 `keys` and nu9ve-interaction-v1 §1: a shortcut as the catalog writes it (`⇧⌘Z`, `⌥⌘←`,
// `Espacio`). The same reading and writing as KeyShortcut in swift/Sources/Nu9veCommands; what a Mac menu takes
// (AppKit's key equivalents) stays in Swift. How the shortcut is pressed and written on Windows is WindowsKeys.

/// <summary>The modifiers of a catalog shortcut, written in the Mac's order: ⌃⌥⇧⌘.</summary>
[Flags]
public enum KeyModifiers { None = 0, Control = 1, Option = 2, Shift = 4, Command = 8 }

/// <summary>The glyphs and names of <see cref="KeyModifiers"/>.</summary>
public static class KeyModifierText
{
    static readonly (KeyModifiers Modifier, char Glyph, string Name)[] Ordered =
    {
        (KeyModifiers.Control, '⌃', "control"), (KeyModifiers.Option, '⌥', "option"),
        (KeyModifiers.Shift, '⇧', "shift"), (KeyModifiers.Command, '⌘', "command"),
    };

    /// <summary>The modifier a glyph names, or null.</summary>
    public static KeyModifiers? FromGlyph(char glyph)
    {
        foreach (var (modifier, g, _) in Ordered)
            if (g == glyph) return modifier;
        return null;
    }

    /// <summary>From names (<c>control</c>, <c>option</c>, <c>shift</c>, <c>command</c>); a name it does not know is skipped.</summary>
    public static KeyModifiers FromNames(IEnumerable<string> names)
    {
        var modifiers = KeyModifiers.None;
        foreach (var name in names)
            foreach (var (modifier, _, n) in Ordered)
                if (n == name) modifiers |= modifier;
        return modifiers;
    }

    /// <summary>The glyphs in order: <c>⇧⌘</c> for shift and command.</summary>
    public static string Text(this KeyModifiers modifiers)
    {
        var text = new StringBuilder();
        foreach (var (modifier, glyph, _) in Ordered)
            if (modifiers.HasFlag(modifier)) text.Append(glyph);
        return text.ToString();
    }

    /// <summary>The names in order: <c>["shift", "command"]</c>.</summary>
    public static string[] Names(this KeyModifiers modifiers) =>
        Ordered.Where(entry => modifiers.HasFlag(entry.Modifier)).Select(entry => entry.Name).ToArray();
}

/// <summary>What kind of key a <see cref="ShortcutKey"/> is: a character it types, a named key or F1–F35.</summary>
public enum NamedKey
{
    Character,
    Up, Down, Left, Right,
    Return, Escape, Tab, Space, Delete, ForwardDelete,
    Home, End, PageUp, PageDown,
    Function,
}

/// <summary>
/// A key: a printable character (a letter in lower case: <c>q</c>, <c>,</c>, <c>[</c>, <c>1</c>), a named key or a
/// function key. Built only through its factories, which normalize it, so two equal keys compare equal.
/// </summary>
public readonly record struct ShortcutKey
{
    /// <summary>What kind of key it is.</summary>
    public NamedKey Named { get; }
    readonly string? character;
    /// <summary>The character, one text element in lower case; empty for any other key.</summary>
    public string Character => character ?? "";
    /// <summary>1 to 35 for a function key; 0 for any other.</summary>
    public int Function { get; }

    ShortcutKey(NamedKey named, string character, int function)
    {
        Named = named;
        this.character = character;
        Function = function;
    }

    /// <summary>The function keys there are.</summary>
    public const int MaxFunction = 35;

    readonly record struct Spec(NamedKey Key, string Glyph, string Name, string[] Aliases);

    static readonly Spec[] Specs =
    {
        new(NamedKey.Up, "↑", "up", Array.Empty<string>()),
        new(NamedKey.Down, "↓", "down", Array.Empty<string>()),
        new(NamedKey.Left, "←", "left", Array.Empty<string>()),
        new(NamedKey.Right, "→", "right", Array.Empty<string>()),
        new(NamedKey.Return, "↩", "return", new[] { "⏎", "Intro", "Enter" }),
        new(NamedKey.Escape, "⎋", "escape", new[] { "Esc" }),
        new(NamedKey.Tab, "⇥", "tab", Array.Empty<string>()),
        new(NamedKey.Space, "Espacio", "space", new[] { "␣" }),
        new(NamedKey.Delete, "⌫", "delete", new[] { "Backspace" }),
        new(NamedKey.ForwardDelete, "⌦", "forward_delete", Array.Empty<string>()),
        new(NamedKey.Home, "↖", "home", new[] { "Inicio" }),
        new(NamedKey.End, "↘", "end", new[] { "Fin" }),
        new(NamedKey.PageUp, "⇞", "page_up", Array.Empty<string>()),
        new(NamedKey.PageDown, "⇟", "page_down", Array.Empty<string>()),
    };

    /// <summary>A named key (not <see cref="NamedKey.Character"/> nor <see cref="NamedKey.Function"/>, which have their own factories).</summary>
    public static ShortcutKey Of(NamedKey key) =>
        key is NamedKey.Character or NamedKey.Function
            ? throw new ArgumentException("A character or a function key has its own factory.", nameof(key))
            : new ShortcutKey(key, "", 0);

    /// <summary>F1 to F35, or null outside them.</summary>
    public static ShortcutKey? F(int number) => number is >= 1 and <= MaxFunction ? new ShortcutKey(NamedKey.Function, "", number) : null;

    /// <summary>
    /// A key from a character: one that is a named key (<c> </c>, <c>↑</c>) becomes that key and a letter goes to lower
    /// case. Null for a character no shortcut can hold (a control character, a modifier's glyph, more than one text
    /// element once lowered).
    /// </summary>
    public static ShortcutKey? Char(string character)
    {
        if (TextElements(character) != 1) return null;
        foreach (var spec in Specs)
            if (spec.Glyph == character) return Of(spec.Key);
        if (character == " ") return Of(NamedKey.Space);
        var lowered = character.ToLowerInvariant();
        if (TextElements(lowered) != 1 || !Printable(lowered)) return null;
        return new ShortcutKey(NamedKey.Character, lowered, 0);
    }

    /// <summary>Every named key, function keys included: what a keyboard map draws besides the characters.</summary>
    public static ShortcutKey[] AllNamed() =>
        Specs.Select(spec => Of(spec.Key)).Concat(Enumerable.Range(1, MaxFunction).Select(n => F(n)!.Value)).ToArray();

    /// <summary>
    /// Reads a key as text: one printable character, a named key's glyph, name or another spelling of it (<c>Espacio</c>,
    /// <c>Space</c>, <c>Esc</c>; words in any case), or <c>F1</c>…<c>F35</c>. Null for anything else, a bare space and a
    /// modifier's glyph included.
    /// </summary>
    public static ShortcutKey? FromText(string text)
    {
        if (TextElements(text) == 1)
        {
            foreach (var spec in Specs)
                if (spec.Glyph == text || spec.Aliases.Contains(text)) return Of(spec.Key);
            return Printable(text) ? Char(text) : null;
        }
        var folded = text.ToLowerInvariant();
        foreach (var spec in Specs)
        {
            if (spec.Glyph.ToLowerInvariant() == folded || spec.Name == folded || spec.Name.Replace('_', ' ') == folded
                || spec.Aliases.Any(alias => alias.ToLowerInvariant() == folded))
                return Of(spec.Key);
        }
        return folded.Length >= 2 && folded[0] == 'f' ? FunctionNumber(folded.AsSpan(1)) : null;
    }

    /// <summary>The key a plain name names (<see cref="Name"/>): <c>left</c>, <c>space</c>, <c>page_up</c>, <c>f5</c>, <c>q</c>; or null.</summary>
    public static ShortcutKey? FromName(string name)
    {
        foreach (var spec in Specs)
            if (spec.Name == name) return Of(spec.Key);
        if (name.Length >= 2 && name[0] == 'f' && FunctionNumber(name.AsSpan(1)) is { } function) return function;
        return TextElements(name) == 1 && Printable(name) ? Char(name) : null;
    }

    static ShortcutKey? FunctionNumber(ReadOnlySpan<char> digits)
    {
        if (digits.Length == 0 || digits[0] == '0') return null;
        foreach (var c in digits)
            if (c is < '0' or > '9') return null;
        return digits.Length <= 2 ? F(int.Parse(digits, CultureInfo.InvariantCulture)) : null;
    }

    /// <summary>How the catalog writes it: a letter in upper case, a named key by its glyph (<c>↑</c>, <c>↩</c>, <c>⎋</c>, <c>Espacio</c>), <c>F5</c>.</summary>
    public string Text => Named switch
    {
        NamedKey.Character => TextElements(Character.ToUpperInvariant()) == 1 ? Character.ToUpperInvariant() : Character,
        NamedKey.Function => "F" + Function.ToString(CultureInfo.InvariantCulture),
        _ => SpecOf(Named).Glyph,
    };

    /// <summary>A plain name, for data that names keys in words: <c>left</c>, <c>space</c>, <c>page_up</c>, <c>f5</c>, or the character itself.</summary>
    public string Name => Named switch
    {
        NamedKey.Character => Character,
        NamedKey.Function => "f" + Function.ToString(CultureInfo.InvariantCulture),
        _ => SpecOf(Named).Name,
    };

    static Spec SpecOf(NamedKey key)
    {
        foreach (var spec in Specs)
            if (spec.Key == key) return spec;
        return Specs[0];
    }

    /// <summary>Whether it is one of the four arrows.</summary>
    public bool IsArrow => Named is NamedKey.Up or NamedKey.Down or NamedKey.Left or NamedKey.Right;

    public override string ToString() => Text;

    static int TextElements(string text) => text.Length == 0 ? 0 : new StringInfo(text).LengthInTextElements;

    /// <summary>Not white space, not a modifier's glyph, no control character and nothing of AppKit's private function-key range.</summary>
    static bool Printable(string text)
    {
        if (text.Length == 1 && KeyModifierText.FromGlyph(text[0]) is not null) return false;
        foreach (var rune in text.EnumerateRunes())
        {
            if (Rune.IsWhiteSpace(rune)) return false;
            if (rune.Value < 0x20 || rune.Value is >= 0x7F and < 0xA0) return false;
            if (rune.Value is >= 0xF700 and <= 0xF8FF) return false;
        }
        return true;
    }
}

/// <summary>
/// A shortcut: one key and its modifiers, as the catalog's <c>keys</c> writes it (<c>⇧⌘Z</c>, <c>⌥⌘←</c>, <c>Espacio</c>).
/// <see cref="Read"/> reads the text and <see cref="Text"/> writes it back canonically: the modifiers in the order ⌃⌥⇧⌘,
/// then the key, a letter in upper case and a named key by its glyph. Two texts of the same shortcut (<c>⌘⇧z</c>,
/// <c>⇧⌘Z</c>) give equal values. One shortcut per text: no chords, no lists.
/// </summary>
public readonly record struct KeyShortcut(ShortcutKey Key, KeyModifiers Modifiers)
{
    /// <summary>
    /// Reads a shortcut written as the catalog writes it: each modifier's glyph at most once, in any order, then one
    /// key. Null for anything else (<c>⌘</c>, <c>⌘QQ</c>, <c>Cmd+Q</c>, <c>⌘ Q</c>, a gesture such as <c>Pellizcar</c>).
    /// </summary>
    public static KeyShortcut? Read(string? text)
    {
        if (text is null) return null;
        var modifiers = KeyModifiers.None;
        var start = 0;
        while (start < text.Length && KeyModifierText.FromGlyph(text[start]) is { } modifier)
        {
            if (modifiers.HasFlag(modifier)) return null;
            modifiers |= modifier;
            start++;
        }
        return ShortcutKey.FromText(text[start..]) is { } key ? new KeyShortcut(key, modifiers) : null;
    }

    /// <summary>The canonical text: <c>⇧⌘Z</c>, <c>⌥⌘←</c>, <c>Espacio</c>, <c>⌃F5</c>.</summary>
    public string Text => Modifiers.Text() + Key.Text;

    public override string ToString() => Text;

    /// <summary>The canonical text of a shortcut's text, or null when it is not one: <c>⌘⇧z</c> gives <c>⇧⌘Z</c>.</summary>
    public static string? Canonical(string text) => Read(text)?.Text;
}
