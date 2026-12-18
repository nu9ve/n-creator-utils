using System.Globalization;
using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace Nuun.Ui;

/// <summary>
/// windows-app-v1 §4: Alt shows a letter on the main actions. The bar's letters are fixed and listed here; a page's
/// main actions (its footer) take the first free letter of their own name, so a footer never needs to choose them by
/// hand and never repeats one of the bar's.
/// </summary>
/// <remarks>
/// Bar: I Inicio, N Ingreso, F Flujos, B Biblioteca (MainWindow.Tabs), P «Poner al día…», T Atajos de teclado,
/// A Ajustes, M vista compacta/completa, X Cancelar de la acción larga. A footer's letters come from its labels
/// («Continuar al flujo» → C, «Nueva ingesta» → U because N and I are the bar's).
/// </remarks>
public static class AccessKeys
{
    public const string CatchUp = "P", Shortcuts = "T", Settings = "A", Mode = "M", Cancel = "X";

    /// <summary>The letters the window's bar uses; a page never takes them.</summary>
    public static readonly IReadOnlySet<string> Reserved = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        "I", "N", "F", "B", CatchUp, Shortcuts, Settings, Mode, Cancel,
    };

    /// <summary>
    /// Gives each button under <paramref name="roots"/> that has none the first free letter of its accessible name (the
    /// initials of its words first, then its other letters). Buttons inside a button are left alone; disabled ones
    /// keep a letter too, so it does not move when they turn on.
    /// </summary>
    public static void Assign(params UIElement?[] roots)
    {
        var buttons = new List<ButtonBase>();
        foreach (var root in roots) Collect(root, buttons);
        var used = new HashSet<string>(Reserved, StringComparer.OrdinalIgnoreCase);
        foreach (var button in buttons)
            if (button.AccessKey is { Length: > 0 } taken) used.Add(taken);
        foreach (var button in buttons)
        {
            if (button.AccessKey is { Length: > 0 }) continue;
            if (Pick(AutomationProperties.GetName(button), used) is { } key)
            {
                button.AccessKey = key;
                used.Add(key);
            }
        }
    }

    static void Collect(object? node, List<ButtonBase> buttons)
    {
        switch (node)
        {
            case ButtonBase button:
                buttons.Add(button);
                break;
            case Panel panel:
                foreach (var child in panel.Children) Collect(child, buttons);
                break;
            case Border border:
                Collect(border.Child, buttons);
                break;
            case ContentControl content:
                Collect(content.Content, buttons);
                break;
        }
    }

    /// <summary>The first free letter of <paramref name="name"/>: word initials, then the rest; accents dropped (é → E).</summary>
    public static string? Pick(string? name, IReadOnlySet<string> used)
    {
        if (string.IsNullOrWhiteSpace(name)) return null;
        var letters = Plain(name);
        var words = letters.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        var candidates = words.Select(word => word[0]).Concat(letters.Where(char.IsLetter));
        foreach (var letter in candidates)
        {
            if (letter is < 'A' or > 'Z') continue;
            var key = letter.ToString();
            if (!used.Contains(key)) return key;
        }
        return null;
    }

    /// <summary>Upper case, without diacritics, letters and spaces only («Configuración…» → «CONFIGURACION»).</summary>
    static string Plain(string text)
    {
        var builder = new StringBuilder(text.Length);
        foreach (var c in text.Normalize(NormalizationForm.FormD))
        {
            if (CharUnicodeInfo.GetUnicodeCategory(c) == UnicodeCategory.NonSpacingMark) continue;
            builder.Append(char.IsLetter(c) ? char.ToUpperInvariant(c) : ' ');
        }
        return builder.ToString();
    }
}
