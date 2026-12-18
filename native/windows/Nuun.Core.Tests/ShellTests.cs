using Nu9ve.Shell;
using Nuun.Core.Shell;
using Nu9ve.Theme;
using Xunit;

namespace Nuun.Core.Tests;

public class ShortcutCatalogTests
{
    [Fact]
    public void IdsAreUniqueAndNoActionsShareAChord()
    {
        Assert.Equal(ShortcutCatalog.All.Count, ShortcutCatalog.All.Select(s => s.Id).Distinct().Count());
        Assert.Empty(ShortcutCatalog.Conflicts());
    }

    [Fact]
    public void NoShortcutTakesAKeyOfTheSystem()
    {
        foreach (var shortcut in ShortcutCatalog.All.Where(s => s.Keys is not null))
            Assert.DoesNotContain(shortcut.Keys!.Value, ShortcutCatalog.Reserved);
    }

    [Fact]
    public void SuiteShortcutsUseTheirWindowsKeys()
    {
        // nu9ve-interaction-v1 §8 translated by windows-app-v1 §4.
        Assert.Equal("Ctrl+,", ShortcutCatalog.Get("app.settings").Keys!.Value.Label);
        Assert.Equal("Ctrl+/", ShortcutCatalog.Get("app.shortcuts").Keys!.Value.Label);
        Assert.Equal("F1", ShortcutCatalog.Get("app.help").Keys!.Value.Label);
        Assert.Equal("F11", ShortcutCatalog.Get("app.fullscreen").Keys!.Value.Label);
        Assert.Equal("Ctrl+\\", ShortcutCatalog.Get("app.mode").Keys!.Value.Label);
        // The Mac's Ver menu (NuunCore/Commands.swift): Inicio, Ingreso, Archivos, Actividad, Discos, Flujos.
        var navigation = ShortcutCatalog.RouteIds.Select(id => ShortcutCatalog.Get(id).Keys!.Value.Label);
        Assert.Equal(["Ctrl+1", "Ctrl+2", "Ctrl+3", "Ctrl+4", "Ctrl+5", "Ctrl+6"], navigation);
    }

    [Fact]
    public void EveryActionExplainsItself()
    {
        Assert.All(ShortcutCatalog.All, s =>
        {
            Assert.False(string.IsNullOrWhiteSpace(s.Title));
            Assert.False(string.IsNullOrWhiteSpace(s.TitleEn));
            Assert.False(string.IsNullOrWhiteSpace(s.Help));
            Assert.InRange(s.Keycap.Length, 1, 3);
        });
    }
}

public class WindowLayoutTests
{
    [Fact]
    public void ModesMatchTheMacSizes()
    {
        Assert.Equal((440, 700), WindowLayout.Size(WindowMode.Compact));
        Assert.Equal((780, 820), WindowLayout.Size(WindowMode.Selection));
        Assert.Equal((1180, 900), WindowLayout.Size(WindowMode.Full));
        Assert.True(WindowLayout.AlwaysOnTop(WindowMode.Compact));
        Assert.False(WindowLayout.AlwaysOnTop(WindowMode.Full));
    }

    [Fact]
    public void TitleBarGivesWayInOrder()
    {
        TitleBarFit? previous = null;
        foreach (var width in Enumerable.Range(30, 120).Select(i => i * 10.0))
        {
            var fit = TitleBarFit.For(width);
            // Disks go before the subtitle, the subtitle before labels, labels before the wordmark.
            if (fit.Disks) Assert.True(fit.Subtitle);
            if (fit.Subtitle) Assert.True(fit.NavigationLabels);
            if (fit.NavigationLabels) Assert.True(fit.Wordmark);
            if (previous is not null)
            {
                // Widening never hides anything.
                Assert.True(!previous.Disks || fit.Disks);
                Assert.True(!previous.NavigationLabels || fit.NavigationLabels);
            }
            previous = fit;
        }
        Assert.Equal(16, WindowLayout.Gutter(440));
        Assert.Equal(32, WindowLayout.Gutter(1180));
    }

    [Fact]
    public void BytesUseDecimalUnits()
    {
        Assert.Equal("4.2 MB", Presentation.Bytes(4_200_000));
        Assert.Equal("2.1 TB", Presentation.Bytes(2_140_000_000_000));
        Assert.Equal("—", Presentation.Bytes(null));
    }
}
