using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Shell;
using Nuun.Ui;
using Windows.ApplicationModel.DataTransfer;

namespace Nuun.Pages;

/// <summary>
/// Acerca de (macos-app-v1 §5 / windows-app-v1 §5): the same facts as on Mac, plus what this package is — version, build,
/// whether it runs packaged, the runtime and the engine it talks to. «Copiar versión» puts them all on the clipboard.
/// </summary>
public static class AboutView
{
    public static UIElement Build(AppState state)
    {
        var version = MainWindow.Version.Split('+')[0];
        var facts = Facts(state, version);
        var report = Presentation.AboutReport(version, BuildId()) + "\n" + string.Join("\n", facts.Select(f => $"{f.Label}: {f.Value}"));
        var copy = UI.Button("Copiar versión", () =>
        {
            var package = new DataPackage();
            package.SetText(report);
            Clipboard.SetContent(package);
            state.Notify("Versión copiada");
        }, glyph: "\uE8C8");
        var table = UI.Column(Space.S4);
        foreach (var (label, value) in facts)
        {
            var text = UI.Text(value, TextRole.Mono);
            text.IsTextSelectionEnabled = true;
            text.TextWrapping = TextWrapping.Wrap;
            table.Children.Add(UI.Columns((UI.Text(label, TextRole.Muted, 12), new GridLength(150)), (text, new GridLength(1, GridUnitType.Star))));
        }
        var column = UI.Column(Space.S12,
            UI.Text("nüün", TextRole.Display, 44),
            UI.Text("Una multiherramienta para creadores: organiza archivos, almacenamiento y pequeños flujos.", TextRole.Body),
            UI.Text($"Versión {version} ({BuildId()}) · Windows", TextRole.Muted),
            table,
            copy,
            UI.Rule(),
            UI.Text("Parte de la suite nu9ve: nüün (suizo alemán, «nueve»), curado, kyu, nove, neuf, Stalker, Clipper, SoundShop, Fractos.", TextRole.Muted, 12),
            UI.Text("Código: github.com/nu9ve/n-creator-utils · © nu9ve", TextRole.Muted, 12),
            UI.Text("Atribuciones: Windows App SDK y .NET (MIT, Microsoft). Iconos: Segoe Fluent Icons del sistema.", TextRole.Muted, 12));
        return PageScaffold.Build(column, null, 640);
    }

    static IReadOnlyList<(string Label, string Value)> Facts(AppState state, string version) =>
    [
        ("Versión", version),
        ("Build", BuildId()),
        ("Paquete", PackageIdentity()),
        ("Sistema", $"{RuntimeInformation.OSDescription} · {RuntimeInformation.OSArchitecture}"),
        ("Runtime", $"{RuntimeInformation.FrameworkDescription} · Windows App SDK 1.8"),
        ("Motor", state.Engine.IsFixture ? "maqueta (datos ficticios)" : state.RustBinary ?? "—"),
        ("Estado", state.StateDirectory ?? "el del motor, por omisión"),
    ];

    /// <summary>The MSIX identity when the app runs packaged; an unpackaged build has none and says so.</summary>
    static string PackageIdentity()
    {
        try { return Windows.ApplicationModel.Package.Current.Id.FullName; }
        catch (InvalidOperationException) { return "sin empaquetar"; }
        catch (COMException) { return "sin empaquetar"; }
    }

    static string BuildId()
    {
        var info = MainWindow.Version;
        var plus = info.IndexOf('+');
        return plus >= 0 && info.Length > plus + 1 ? info[(plus + 1)..Math.Min(info.Length, plus + 13)] : "dev";
    }
}
