using Nu9ve.Shell;

namespace Nu9ve.Commands;

/// <summary>
/// The keys a command has now: its default (<c>keys</c> of the catalog) or the one the person gave it (interaction §6),
/// as the catalog writes it and as Windows presses it. A gesture, a command without keys or one whose keys have no
/// Windows chord has <see cref="Chords"/> empty: it is shown, but no accelerator presses it.
/// </summary>
public sealed record CommandKeyBinding(CatalogCommand Command, string? Keys, KeyChord[] Chords, ShortcutScope Scope)
{
    public string Id => Command.Id;
    /// <summary>The catalog's keys.</summary>
    public string? DefaultKeys => Command.Keys;
    /// <summary>Whether the person changed them.</summary>
    public bool IsRemapped => Keys != DefaultKeys;
    public KeyShortcut? Shortcut => KeyShortcut.Read(Keys);
    /// <summary>The chord to show first, or null.</summary>
    public KeyChord? Chord => Chords.Length > 0 ? Chords[0] : null;
    /// <summary>How Windows writes the first chord (<c>Ctrl+Mayús+Z</c>), or null.</summary>
    public string? Text(bool english = false) => Chord is { } chord ? WindowsKeys.Text(chord, english) : null;
}

/// <summary>Two bindings on the same chord in scopes that are active together, or a binding on a chord Windows keeps.</summary>
/// <param name="Id">The command that takes the chord.</param>
/// <param name="OtherId">The other command, or null when the chord is the system's (<see cref="CommandKeys.SystemOwned"/>).</param>
public readonly record struct CommandKeyConflict(string Id, string? OtherId, KeyChord Chord);

/// <summary>
/// Building the bindings of a catalog and checking them (interaction §1: no two commands of the same scope on one key,
/// none on a key of the system; §6: reassigning with conflict detection and going back to the defaults).
/// </summary>
public static class CommandKeys
{
    /// <summary>
    /// Chords Windows or the shell keep, which no command of the catalog takes. Ctrl+C, Ctrl+V, Ctrl+X, Ctrl+A and
    /// Ctrl+Z are not here: they belong to the catalog's own edit commands, and a text field keeps them while it types.
    /// </summary>
    public static readonly KeyChord[] SystemOwned =
    {
        new(Modifiers.Alt, "F4"), new(Modifiers.Alt, "Tab"), new(Modifiers.Alt, "Escape"), new(Modifiers.Alt, "Space"),
        new(Modifiers.Ctrl, "Escape"), new(Modifiers.Ctrl | Modifiers.Alt, "Delete"), new(Modifiers.Ctrl | Modifiers.Shift, "Escape"),
        new(Modifiers.None, "F10"), new(Modifiers.Shift, "F10"),
    };

    /// <summary>
    /// One binding per command, in catalog order. <paramref name="overrides"/> maps an id to the keys the person gave it,
    /// written as the catalog writes them, or to null to leave it without keys; a missing id keeps its default. A gesture
    /// never binds. <paramref name="scope"/> gives each command its scope (interaction §1); without it every command is
    /// <see cref="ShortcutScope.Global"/>.
    /// </summary>
    public static CommandKeyBinding[] Bindings(IEnumerable<CatalogCommand> commands,
        IReadOnlyDictionary<string, string?>? overrides = null, Func<CatalogCommand, ShortcutScope>? scope = null) =>
        commands.Select(command =>
        {
            var keys = overrides is not null && overrides.TryGetValue(command.Id, out var chosen) ? chosen : command.Keys;
            var chords = !command.IsGesture && KeyShortcut.Read(keys) is { } shortcut
                ? WindowsKeys.Chords(shortcut)
                : Array.Empty<KeyChord>();
            return new CommandKeyBinding(command, keys, chords, scope?.Invoke(command) ?? ShortcutScope.Global);
        }).ToArray();

    /// <summary>
    /// Every conflict, in catalog order: each chord of the system a binding takes, then each pair of bindings on one chord
    /// whose scopes are the same or one of them global. Empty when the catalog is right.
    /// </summary>
    public static CommandKeyConflict[] Conflicts(IReadOnlyList<CommandKeyBinding> bindings)
    {
        var found = new List<CommandKeyConflict>();
        foreach (var binding in bindings)
            foreach (var chord in binding.Chords)
                if (SystemOwned.Contains(chord)) found.Add(new CommandKeyConflict(binding.Id, null, chord));
        for (var i = 0; i < bindings.Count; i++)
            for (var j = i + 1; j < bindings.Count; j++)
            {
                var a = bindings[i];
                var b = bindings[j];
                if (!Together(a.Scope, b.Scope)) continue;
                foreach (var chord in a.Chords)
                    if (b.Chords.Contains(chord)) found.Add(new CommandKeyConflict(a.Id, b.Id, chord));
            }
        return found.ToArray();
    }

    /// <summary>
    /// What giving <paramref name="keys"/> to the command <paramref name="id"/> would collide with, before the person
    /// confirms it: the system's chord, or the other commands on it. Empty when it is free (or when the keys are null,
    /// which clears the command).
    /// </summary>
    public static CommandKeyConflict[] Check(IReadOnlyList<CommandKeyBinding> bindings, string id, string? keys)
    {
        var target = bindings.FirstOrDefault(binding => binding.Id == id);
        if (target is null || keys is null) return Array.Empty<CommandKeyConflict>();
        var chords = KeyShortcut.Read(keys) is { } shortcut ? WindowsKeys.Chords(shortcut) : Array.Empty<KeyChord>();
        var found = new List<CommandKeyConflict>();
        foreach (var chord in chords)
        {
            if (SystemOwned.Contains(chord)) found.Add(new CommandKeyConflict(id, null, chord));
            foreach (var other in bindings)
                if (other.Id != id && Together(target.Scope, other.Scope) && other.Chords.Contains(chord))
                    found.Add(new CommandKeyConflict(id, other.Id, chord));
        }
        return found.ToArray();
    }

    /// <summary>The overrides without the ids whose keys are the default again: what the app stores.</summary>
    public static Dictionary<string, string?> Changed(IEnumerable<CommandKeyBinding> bindings) =>
        bindings.Where(binding => binding.IsRemapped).ToDictionary(binding => binding.Id, binding => binding.Keys, StringComparer.Ordinal);

    /// <summary>The binding a pressed chord runs in a scope that is active, or null.</summary>
    public static CommandKeyBinding? Find(IReadOnlyList<CommandKeyBinding> bindings, KeyChord chord, Func<ShortcutScope, bool>? active = null) =>
        bindings.FirstOrDefault(binding => binding.Chords.Contains(chord) && (active?.Invoke(binding.Scope) ?? true));

    static bool Together(ShortcutScope a, ShortcutScope b) => a == b || a == ShortcutScope.Global || b == ShortcutScope.Global;
}
