using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Nu9ve.Commands;
using Nu9ve.Shell;
using Windows.System;

namespace Nu9ve.WinUI.Commands;

// nu9ve-commands-v1 y nu9ve-interaction-v1 §1-§3 · origen: los equivalentes de teclado de Nu9veCommands en
// swift/Sources/Nu9veCommands. Divergencia Windows: las teclas son KeyboardAccelerator de WinUI sobre la raíz de la
// ventana o de una página, y las escribe WindowsKeys (windows-app-v1 §4) desde las del catálogo.

/// <summary>The virtual keys of a <see cref="KeyChord"/>: the stable names of <see cref="WindowsKeys"/> to WinUI's keys.</summary>
public static class VirtualKeys
{
    /// <summary>The key of a <see cref="KeyChord.Key"/> name; null for a name Windows cannot press as one key.</summary>
    public static VirtualKey? Of(string key)
    {
        if (key.Length == 1)
        {
            var c = key[0];
            if (c is >= 'A' and <= 'Z') return (VirtualKey)c;
            if (c is >= '0' and <= '9') return (VirtualKey)c;
        }
        if (key.Length is 2 or 3 && key[0] == 'F' && int.TryParse(key.AsSpan(1), out var f) && f is >= 1 and <= 24)
            return (VirtualKey)((int)VirtualKey.F1 + f - 1);
        return key switch
        {
            "Up" => VirtualKey.Up,
            "Down" => VirtualKey.Down,
            "Left" => VirtualKey.Left,
            "Right" => VirtualKey.Right,
            "Enter" => VirtualKey.Enter,
            "Escape" => VirtualKey.Escape,
            "Tab" => VirtualKey.Tab,
            "Space" => VirtualKey.Space,
            "Back" => VirtualKey.Back,
            "Delete" => VirtualKey.Delete,
            "Home" => VirtualKey.Home,
            "End" => VirtualKey.End,
            "PageUp" => VirtualKey.PageUp,
            "PageDown" => VirtualKey.PageDown,
            // The OEM keys of a US layout; on another layout the same physical key, as every Windows app does.
            "Semicolon" => (VirtualKey)0xBA,
            "Equal" or "Plus" => (VirtualKey)0xBB,
            "Comma" => (VirtualKey)0xBC,
            "Minus" => (VirtualKey)0xBD,
            "Period" => (VirtualKey)0xBE,
            "Slash" => (VirtualKey)0xBF,
            "Backquote" => (VirtualKey)0xC0,
            "BracketLeft" => (VirtualKey)0xDB,
            "Backslash" => (VirtualKey)0xDC,
            "BracketRight" => (VirtualKey)0xDD,
            "Quote" => (VirtualKey)0xDE,
            _ => null,
        };
    }

    public static VirtualKeyModifiers Of(Modifiers modifiers)
    {
        var result = VirtualKeyModifiers.None;
        if (modifiers.HasFlag(Modifiers.Ctrl)) result |= VirtualKeyModifiers.Control;
        if (modifiers.HasFlag(Modifiers.Shift)) result |= VirtualKeyModifiers.Shift;
        if (modifiers.HasFlag(Modifiers.Alt)) result |= VirtualKeyModifiers.Menu;
        return result;
    }

    /// <summary>A <see cref="KeyboardAccelerator"/> for the chord, or null when its key has no virtual key.</summary>
    public static KeyboardAccelerator? Accelerator(KeyChord chord) =>
        Of(chord.Key) is { } key ? new KeyboardAccelerator { Key = key, Modifiers = Of(chord.Modifiers) } : null;

    /// <summary>
    /// Whether a text field keeps the chord for itself: keys without Ctrl or Alt type text, and Ctrl with Z, Y, C, V, X, A,
    /// the arrows, Home, End, Back and Delete edit it. While a text field has focus those go to it, not to a command.
    /// </summary>
    public static bool IsTextEditing(KeyChord chord)
    {
        if (!chord.Modifiers.HasFlag(Modifiers.Ctrl) && !chord.Modifiers.HasFlag(Modifiers.Alt)) return true;
        if (chord.Modifiers.HasFlag(Modifiers.Alt)) return false;
        return chord.Key is "Z" or "Y" or "C" or "V" or "X" or "A" or "Left" or "Right" or "Up" or "Down"
            or "Home" or "End" or "Back" or "Delete";
    }

    /// <summary>Whether <paramref name="element"/> is where text is typed.</summary>
    public static bool IsTextInput(object? element) => element is TextBox or RichEditBox or PasswordBox;
}

/// <summary>
/// Binds the catalog's keys to a window's root or a page: one <see cref="KeyboardAccelerator"/> per chord, which runs
/// <c>invoke(id)</c>. The same binder serves the command palette: it opens with its own command's key like any other.
/// The tooltips of the accelerators stay hidden (<see cref="KeyboardAcceleratorPlacementMode.Hidden"/>): each control
/// says its key with <see cref="UI.Describe"/>. After a remap the app calls <see cref="Bind"/> again.
/// </summary>
public sealed class CommandAccelerators : IDisposable
{
    readonly UIElement root;
    readonly Action<string> invoke;
    readonly Func<string, bool> canInvoke;
    readonly List<KeyboardAccelerator> added = new();
    readonly Dictionary<KeyboardAccelerator, (CommandKeyBinding Binding, KeyChord Chord)> owners = new();

    /// <param name="root">The window's content or a page: the accelerators work while focus is anywhere under its XAML root.</param>
    /// <param name="invoke">Runs a command by its id.</param>
    /// <param name="canInvoke">Whether the command can run now; a disabled one lets the key go on.</param>
    public CommandAccelerators(UIElement root, Action<string> invoke, Func<string, bool>? canInvoke = null)
    {
        this.root = root;
        this.invoke = invoke;
        this.canInvoke = canInvoke ?? (_ => true);
        root.KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
    }

    /// <summary>The bindings in use, as the last <see cref="Bind"/> gave them.</summary>
    public CommandKeyBinding[] Bindings { get; private set; } = Array.Empty<CommandKeyBinding>();

    /// <summary>
    /// Replaces the accelerators with those of <paramref name="bindings"/> that <paramref name="where"/> takes (all by
    /// default; a page passes its own scope). Chords the system keeps (<see cref="CommandKeys.SystemOwned"/>) and keys
    /// with no virtual key are left out.
    /// </summary>
    public void Bind(IReadOnlyList<CommandKeyBinding> bindings, Func<CommandKeyBinding, bool>? where = null)
    {
        Unbind();
        var taken = new List<CommandKeyBinding>();
        foreach (var binding in bindings)
        {
            if (where is not null && !where(binding)) continue;
            taken.Add(binding);
            foreach (var chord in binding.Chords)
            {
                if (CommandKeys.SystemOwned.Contains(chord)) continue;
                if (VirtualKeys.Accelerator(chord) is not { } accelerator) continue;
                accelerator.Invoked += OnInvoked;
                owners[accelerator] = (binding, chord);
                added.Add(accelerator);
                root.KeyboardAccelerators.Add(accelerator);
            }
        }
        Bindings = taken.ToArray();
    }

    /// <summary>Takes away the accelerators this binder added; those of anyone else stay.</summary>
    public void Unbind()
    {
        foreach (var accelerator in added)
        {
            accelerator.Invoked -= OnInvoked;
            root.KeyboardAccelerators.Remove(accelerator);
        }
        added.Clear();
        owners.Clear();
        Bindings = Array.Empty<CommandKeyBinding>();
    }

    public void Dispose() => Unbind();

    void OnInvoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        if (!owners.TryGetValue(sender, out var owner)) return;
        var (binding, chord) = owner;
        if (VirtualKeys.IsTextEditing(chord) && root.XamlRoot is { } xamlRoot
            && VirtualKeys.IsTextInput(FocusManager.GetFocusedElement(xamlRoot))) return;
        if (!canInvoke(binding.Id)) return;
        args.Handled = true;
        invoke(binding.Id);
    }
}

/// <summary>How a menu, a button or <see cref="UI.Shortcuts"/> say a command's key, from its binding.</summary>
public static class CommandKeyText
{
    /// <summary>
    /// The menu item shows the key as Windows writes it («Ctrl+Mayús+Z») and Narrator reads it. The item does not get an
    /// accelerator of its own: <see cref="CommandAccelerators"/> already runs it.
    /// </summary>
    public static void Describe(MenuFlyoutItem item, CommandKeyBinding binding, bool english = false)
    {
        var text = binding.Text(english);
        item.KeyboardAcceleratorTextOverride = text ?? "";
        if (text is not null) AutomationProperties.SetAcceleratorKey(item, text);
    }

    /// <summary>
    /// The binding as the <see cref="Shortcut"/> that <see cref="UI.Shortcuts"/> reads, so <see cref="UI.Describe"/> writes
    /// «Título (Ctrl+K)» from the catalog. The catalog has one title: it is also the English one.
    /// </summary>
    public static Shortcut ToShortcut(CommandKeyBinding binding, bool english = false) =>
        new(binding.Id, binding.Command.Title, binding.Command.Title, binding.Command.Group, binding.Chord, binding.Scope,
            binding.Text(english) ?? "", binding.Command.Short ?? "");

    /// <summary>A lookup for <see cref="UI.Shortcuts"/>: <c>UI.Shortcuts = CommandKeyText.Lookup(bindings)</c>.</summary>
    public static Func<string, Shortcut?> Lookup(IReadOnlyList<CommandKeyBinding> bindings, bool english = false)
    {
        var byId = new Dictionary<string, Shortcut>();
        foreach (var binding in bindings) byId[binding.Id] = ToShortcut(binding, english);
        return id => byId.TryGetValue(id, out var shortcut) ? shortcut : null;
    }
}
