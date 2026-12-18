using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Theme;
using Nuun.Ui;
using static Nuun.Settings.SettingsKit;

namespace Nuun.Settings;

/// <summary>
/// Apariencia in the Mac's order (Appearance.swift): Ícono, Tema, color (presets, H/S/V, «Restaurar claro · #FFBB5C»),
/// Skin, Época for the period skins, and Sonidos. Every control changes what is on screen at once, in both windows.
/// </summary>
static class AppearanceSettings
{
    public static UIElement Build(SettingsContext context)
    {
        var theme = ThemeService.Current;
        var prefs = theme.Preferences;
        var column = UI.Column(Space.S12, Heading(Glyphs.Appearance, "Apariencia"));

        // Ícono (nu9ve-icon-v1 §5): Bender, the default, or the throwback Original; applied to the windows at once.
        var icons = UI.Row(Space.S12);
        foreach (var style in new[] { AppIconStyle.Bender, AppIconStyle.Original })
        {
            var picture = new Image { Width = 48, Height = 48 };
            var path = style.IcoPath(Path.Combine(AppContext.BaseDirectory, "Assets", "icons"));
            var png = Path.ChangeExtension(path, ".png");
            if (File.Exists(png)) picture.Source = new BitmapImage(new Uri(png));
            var label = UI.Text(style == AppIconStyle.Bender ? "MediaBender" : "nüün", TextRole.Body, 12);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            var stack = UI.Column(Space.S4, picture.Source is null ? null : picture, label);
            var toggle = new NuToggle { Card = true, Content = stack, IsChecked = prefs.Icon == style, Padding = new Thickness(8) };
            AutomationProperties.SetName(toggle, style.Title());
            toggle.Click += (_, _) => theme.Update(theme.Preferences with { Icon = style });
            icons.Children.Add(toggle);
        }
        column.Children.Add(Subheading("Ícono"));
        column.Children.Add(icons);
        column.Children.Add(Caption("Se ve en la barra de tareas y al cambiar de app mientras nüün está abierta; el ejecutable muestra siempre MediaBender."));
        column.Children.Add(UI.Rule());

        // Tema: off while the skin decides light or dark for its period (forcedDark with the era).
        var forced = prefs.Skin.ForcedDark(prefs.Era);
        var modes = UI.Row(Space.S4);
        AutomationProperties.SetName(modes, "Tema");
        foreach (var (mode, label) in new[] { (ThemeMode.Light, "Claro"), (ThemeMode.Dark, "Oscuro"), (ThemeMode.System, "Sistema") })
        {
            var toggle = UI.Toggle(label, prefs.Mode == mode, () => theme.Update(theme.Preferences with { Mode = mode }));
            toggle.IsEnabled = forced is null;
            modes.Children.Add(toggle);
        }
        column.Children.Add(Subheading("Tema"));
        column.Children.Add(modes);
        if (forced is { } dark)
            column.Children.Add(Caption($"{prefs.Skin.Name()} siempre es {(dark ? "oscuro" : "claro")}; tu tema vuelve al elegir otro skin."));
        else if (prefs.Mode == ThemeMode.System)
            column.Children.Add(Caption("«Sistema» sigue el modo de Windows sin cambiar el color de nüün."));
        column.Children.Add(UI.Rule());

        // Color.
        column.Children.Add(Caption("El color base coordina fondo, superficies, controles y barra de título."));
        var presets = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal };
        foreach (var preset in NuunTheme.Presets)
        {
            var swatch = new Border
            {
                Width = 16, Height = 16, CornerRadius = new CornerRadius(4), Background = ThemeService.NewBrush(preset.Color),
                BorderBrush = theme.Brush("line"), BorderThickness = new Thickness(1),
            };
            var toggle = UI.Toggle(preset.Name(), prefs.Seed.ToHex() == preset.Hex, () => theme.Update(theme.Preferences with { Base = preset.Hex }));
            toggle.Content = UI.Row(6, swatch, new TextBlock { Text = preset.Name() });
            toggle.Margin = new Thickness(0, 0, Space.S8, Space.S8);
            ToolTipService.SetToolTip(toggle, preset.Hex);
            presets.Children.Add(toggle);
        }
        column.Children.Add(presets);
        var (h, s, v) = prefs.Seed.Hsv;
        var hue = Slider("Matiz (H)", h, 0);
        var saturation = Slider("Saturación (S)", s, 0);
        var brightness = Slider("Brillo (V)", Math.Max(0.15, v), 0.15);
        var hex = new TextBox { Text = prefs.Seed.ToHex(), Width = 110, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(hex, "Color base en hexadecimal");
        void Commit()
        {
            var color = ThemeColor.FromHsv(hue.Value % 1, saturation.Value, brightness.Value);
            hex.Text = color.ToHex();
            if (color.ToHex() != theme.Preferences.Base) theme.Update(theme.Preferences with { Base = color.ToHex() });
        }
        foreach (var slider in new[] { hue, saturation, brightness })
        {
            slider.PointerCaptureLost += (_, _) => Commit();
            slider.KeyUp += (_, _) => Commit();
        }
        hex.LostFocus += (_, _) =>
        {
            if (ThemeColor.FromHex(hex.Text) is { } color) theme.Update(theme.Preferences with { Base = color.ToHex() });
            else hex.Text = theme.Preferences.Seed.ToHex();
        };
        column.Children.Add(Labeled("Matiz (H)", hue));
        column.Children.Add(Labeled("Saturación (S)", saturation));
        column.Children.Add(Labeled("Brillo (V)", brightness));
        column.Children.Add(Labeled("Hex", hex));
        var accent = new Border { Width = 32, Height = 24, CornerRadius = Space.Control, Background = theme.Brush("accent") };
        var restore = UI.Button($"Restaurar claro · {NuunTheme.Defaults.Base}", () =>
            theme.Update((theme.Preferences with { Mode = ThemeMode.Light, Base = NuunTheme.Defaults.Base }).WithSkin(ThemeSkin.Glass)));
        column.Children.Add(UI.Row(Space.S8, accent, restore));
        if (theme.HighContrast)
            column.Children.Add(Caption("Alto contraste de Windows activo: mandan los colores del sistema."));
        column.Children.Add(UI.Rule());

        // Skin cards, each painted with its own palette (theme §4 «Conviene»).
        column.Children.Add(Subheading("Skin"));
        column.Children.Add(Caption("Cristal es el de todos los días. Los demás cambian la ventana completa: barra, controles, botones y letra de títulos. En Windows la ventana y sus botones siguen siendo del sistema."));
        var skins = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, ItemWidth = 200 };
        foreach (var skin in ThemeSkinInfo.All) skins.Children.Add(SkinCard(skin, prefs));
        column.Children.Add(skins);

        // Época (theme §4): only Macintosh and Windows 9x; the skin's measures never change.
        if (prefs.Skin.HasEra())
        {
            var eras = UI.Row(Space.S4);
            AutomationProperties.SetName(eras, "Época");
            foreach (var (era, label) in new[] { (ThemeEra.Original, "Original"), (ThemeEra.Tinted, "Con tu color") })
                eras.Children.Add(UI.Toggle(label, prefs.Era == era, () => theme.Update(theme.Preferences with { Era = era })));
            column.Children.Add(Subheading("Época"));
            column.Children.Add(eras);
            column.Children.Add(Caption(prefs.Era == ThemeEra.Tinted
                ? "El papel, las reglas y la tinta salen de tu color, y sigue tu tema claro u oscuro."
                : "La paleta de la época, siempre clara; tu color queda en el acento."));
        }
        column.Children.Add(UI.Rule());

        // Sonidos.
        column.Children.Add(Subheading("Sonidos"));
        column.Children.Add(Switch("Sonidos de la interfaz", prefs.InterfaceSounds, on => theme.Update(theme.Preferences with { InterfaceSounds = on })));
        column.Children.Add(Caption(AppPreferences.ShowDevelopment
            ? "En desarrollo: la preferencia se guarda con tu apariencia y viaja con ella, pero el cliente de Windows todavía no reproduce sonidos."
            : "Sonidos cortos al terminar una copia o cuando algo necesita tu atención."));
        return column;
    }

    /// <summary>A 0…1 slider (the Mac's ranges; Brillo starts at 0.15 so the color never becomes black).</summary>
    static Slider Slider(string name, double value, double minimum)
    {
        var slider = new Slider { Minimum = minimum, Maximum = 1, Value = value, StepFrequency = 0.005, Width = 280, HorizontalAlignment = HorizontalAlignment.Left };
        AutomationProperties.SetName(slider, name);
        return slider;
    }

    static UIElement Labeled(string label, FrameworkElement control)
    {
        control.VerticalAlignment = VerticalAlignment.Center;
        return UI.Row(Space.S12, new TextBlock { Text = label, Width = 105, VerticalAlignment = VerticalAlignment.Center, Foreground = ThemeService.Current.Brush("muted") }, control);
    }

    /// <summary>A card that previews the skin with its own roles (not the current ones).</summary>
    static UIElement SkinCard(ThemeSkin skin, ThemePreferences prefs)
    {
        var theme = ThemeService.Current;
        var roles = ThemeRoles.From(skin, theme.Roles.Dark, prefs.Seed);
        var selected = prefs.Skin == skin && prefs.AppSkin is null;
        var strip = new Border
        {
            Height = 18,
            Background = skin == ThemeSkin.Win9x
                ? new LinearGradientBrush { StartPoint = new(0, 0.5), EndPoint = new(1, 0.5), GradientStops = { new GradientStop { Color = ThemeService.Color(roles.Win9xCaption().Start) }, new GradientStop { Color = ThemeService.Color(roles.Win9xCaption().End), Offset = 1 } } }
                : ThemeService.NewBrush(roles.Surface),
            BorderBrush = ThemeService.NewBrush(roles.Line, roles.LineOpacity), BorderThickness = new Thickness(0, 0, 0, 1),
        };
        var preview = new Border
        {
            Background = ThemeService.NewBrush(roles.Canvas), CornerRadius = new CornerRadius(skin.PanelRadius()),
            BorderBrush = ThemeService.NewBrush(roles.Line, roles.LineOpacity), BorderThickness = new Thickness(skin == ThemeSkin.Win9x ? 2 : 1),
            Child = new StackPanel
            {
                Children =
                {
                    strip,
                    new StackPanel
                    {
                        Padding = new Thickness(10, 8, 10, 10), Spacing = 4,
                        Children =
                        {
                            new TextBlock { Text = skin.Name(), FontFamily = new FontFamily(skin.DisplayFamily()), FontSize = 16, Foreground = ThemeService.NewBrush(roles.Ink) },
                            new TextBlock { Text = skin.Summary(), FontSize = 11, TextWrapping = TextWrapping.Wrap, Foreground = ThemeService.NewBrush(roles.Muted), Height = 44 },
                            new Border { Height = 18, Width = 70, HorizontalAlignment = HorizontalAlignment.Left, CornerRadius = new CornerRadius(Math.Min(9, skin.ControlRadius())), Background = ThemeService.NewBrush(roles.Accent) },
                        },
                    },
                },
            },
        };
        var toggle = new NuToggle { Card = true, Content = preview, IsChecked = selected, Padding = new Thickness(4), Margin = new Thickness(0, 0, 10, 10), HorizontalContentAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetName(toggle, $"Skin {skin.Name()}: {skin.Summary()}");
        toggle.Click += (_, _) => theme.Update(theme.Preferences.WithSkin(skin));
        return toggle;
    }
}
