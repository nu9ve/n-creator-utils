using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Nu9ve.Theme;

namespace Nu9ve.WinUI.Controls;

// nu9ve-theme-v1 §8 «una sola fila» · par de periodClearing() y periodPlate() de NuMacShell (PeriodWindowBar.swift).

/// <summary>
/// A group of the app's bar placed on a period caption (the Mac's <c>singleRow</c>): in Macintosh, a margin of paper
/// (<c>surface</c>) so the pinstripes stop short of it, 2 px under the top and 1 px over the bottom rule; with
/// <see cref="Plate"/>, in Windows 9x a raised panel of the era's face, like a toolbar band of Windows 98. In any
/// other skin, in high contrast or with <see cref="OnCaption"/> false it draws nothing and only holds its child.
/// The decoration takes no clicks and is not read by Narrator.
/// </summary>
[ContentProperty(Name = nameof(Child))]
public sealed partial class NuPeriodPlate : Grid
{
    readonly Border paper = new() { IsHitTestVisible = false };
    readonly NuSurface face = new() { Kind = SurfaceKind.Panel, IsHitTestVisible = false, Visibility = Visibility.Collapsed };
    readonly Border holder = new() { VerticalAlignment = VerticalAlignment.Center };

    public NuPeriodPlate()
    {
        AutomationProperties.SetAccessibilityView(paper, AccessibilityView.Raw);
        AutomationProperties.SetAccessibilityView(face, AccessibilityView.Raw);
        Children.Add(paper);
        Children.Add(face);
        Children.Add(holder);
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
        Refresh();
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new FrameworkElementAutomationPeer(this);

    public UIElement? Child { get => holder.Child; set => holder.Child = value; }

    /// <summary>True: a raised panel in Windows 9x too (the Mac's <c>periodPlate()</c>). False: paper in Macintosh only (<c>periodClearing()</c>).</summary>
    public bool Plate { get => plate; set { plate = value; Refresh(); } }
    bool plate;

    /// <summary>True while the group sits on the caption. The owner sets it when it moves the group.</summary>
    public bool OnCaption { get => onCaption; set { onCaption = value; Refresh(); } }
    bool onCaption = true;

    /// <summary>The era this plate draws now, or null when it draws nothing.</summary>
    public static ThemeSkin? Era(bool onCaption)
    {
        var theme = ThemeService.Current;
        if (!onCaption || theme.HighContrast) return null;
        return theme.Roles.Skin is ThemeSkin.ClassicMac or ThemeSkin.Win9x ? theme.Roles.Skin : null;
    }

    void OnTheme(bool _) => Refresh();

    void Refresh()
    {
        var era = Era(onCaption);
        var mac = era == ThemeSkin.ClassicMac;
        var win = era == ThemeSkin.Win9x && plate;
        paper.Background = mac ? ThemeService.Current.Brush("surface") : null;
        face.Visibility = win ? Visibility.Visible : Visibility.Collapsed;
        // Paper reaches from 2 px under the caption's top to its bottom rule, as the Mac's clearing.
        Margin = mac ? new Thickness(0, 2, 0, 1) : win ? new Thickness(0, 3, 0, 3) : new Thickness(0);
        VerticalAlignment = mac || win ? VerticalAlignment.Stretch : VerticalAlignment.Center;
        holder.Margin = mac ? new Thickness(7, 0, 7, 0) : win ? new Thickness(4, 1, 4, 1) : new Thickness(0);
    }
}
