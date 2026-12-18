using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Theme;
using Nuun.Platform;
using Nuun.Core.Localization;
using Nuun.Ui;
using static Nuun.Settings.SettingsKit;

namespace Nuun.Settings;

/// <summary>
/// Apariencia one to one with the Mac (Appearance.swift, Sounds.swift): Ícono, Tema, color (presets, H/S/V, «Restaurar claro · #FFBB5C»),
/// Skin with its cards as preview, Época for the period skins, and Sonidos (with «Callar al reproducir»); then, Windows
/// only, «Al iniciar sesión». Every control changes what is on screen at once, in both windows.
/// </summary>
static class AppearanceSettings
{
    public static UIElement Build(SettingsContext context)
    {
        var theme = ThemeService.Current;
        var prefs = theme.Preferences;
        var column = UI.Column(Space.S12, Heading(Glyphs.Appearance, Loc.T("Apariencia")));

        // Ícono (nu9ve-icon-v1 §5): Bender, the default, or the throwback Original; applied to the windows at once.
        var icons = UI.Row(Space.S12);
        foreach (var style in new[] { AppIconStyle.Bender, AppIconStyle.Original })
        {
            var picture = new Image { Width = 56, Height = 56 };
            var path = style.IcoPath(Path.Combine(AppContext.BaseDirectory, "Assets", "icons"));
            var png = Path.ChangeExtension(path, ".png");
            if (File.Exists(png)) picture.Source = new BitmapImage(new Uri(png));
            var label = UI.Text(style == AppIconStyle.Bender ? "MediaBender" : "nüün", TextRole.Body, 12);
            label.HorizontalAlignment = HorizontalAlignment.Center;
            var stack = UI.Column(Space.S4, picture.Source is null ? null : picture, label);
            var toggle = new NuToggle { Card = true, Content = stack, IsChecked = prefs.Icon == style, Padding = new Thickness(6) };
            AutomationProperties.SetName(toggle, style.Title());
            toggle.Click += (_, _) => theme.Update(theme.Preferences with { Icon = style });
            icons.Children.Add(toggle);
        }
        column.Children.Add(Subheading(Loc.T("Ícono")));
        column.Children.Add(icons);
        column.Children.Add(Caption(Loc.T("Se ve en la barra de tareas, en el área de notificación y al cambiar de app mientras nüün está abierta; el ejecutable muestra siempre MediaBender.")));
        column.Children.Add(UI.Rule());

        // Tema: off while the skin decides light or dark for its period (forcedDark with the era).
        var forced = prefs.Skin.ForcedDark(prefs.Era);
        var modes = UI.Row(Space.S4);
        AutomationProperties.SetName(modes, Loc.T("Tema"));
        foreach (var (mode, label) in new[] { (ThemeMode.Light, Loc.T("Claro")), (ThemeMode.Dark, Loc.T("Oscuro")), (ThemeMode.System, Loc.T("Sistema")) })
        {
            var toggle = UI.Toggle(label, prefs.Mode == mode, () => theme.Update(theme.Preferences with { Mode = mode }));
            toggle.IsEnabled = forced is null;
            modes.Children.Add(toggle);
        }
        column.Children.Add(Subheading(Loc.T("Tema")));
        column.Children.Add(modes);
        if (forced is { } dark)
            column.Children.Add(Caption(dark ? Loc.F("{0} siempre es oscuro; tu tema vuelve al elegir otro skin.", prefs.Skin.Name()) : Loc.F("{0} siempre es claro; tu tema vuelve al elegir otro skin.", prefs.Skin.Name())));
        else if (prefs.Mode == ThemeMode.System)
            column.Children.Add(Caption(Loc.T("«Sistema» sigue el modo de Windows sin cambiar el color de nüün.")));
        column.Children.Add(UI.Rule());

        // Color.
        column.Children.Add(Caption(Loc.T("El color base coordina fondo, superficies, controles y barra de título.")));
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
        var hue = Slider(Loc.T("Matiz (H)"), h, 0);
        var saturation = Slider(Loc.T("Saturación (S)"), s, 0);
        var brightness = Slider(Loc.T("Brillo (V)"), Math.Max(0.15, v), 0.15);
        void Commit()
        {
            var color = ThemeColor.FromHsv(hue.Value % 1, saturation.Value, brightness.Value);
            if (color.ToHex() != theme.Preferences.Base) theme.Update(theme.Preferences with { Base = color.ToHex() });
        }
        foreach (var slider in new[] { hue, saturation, brightness })
        {
            slider.PointerCaptureLost += (_, _) => Commit();
            slider.KeyUp += (_, _) => Commit();
        }
        column.Children.Add(Labeled(Loc.T("Matiz (H)"), hue));
        column.Children.Add(Labeled(Loc.T("Saturación (S)"), saturation));
        column.Children.Add(Labeled(Loc.T("Brillo (V)"), brightness));
        var accent = new Border { Width = 32, Height = 24, CornerRadius = Space.Control, Background = theme.Brush("accent") };
        var restore = UI.Button(Loc.F("Restaurar claro · {0}", NuunTheme.Defaults.Base), () =>
            theme.Update((theme.Preferences with { Mode = ThemeMode.Light, Base = NuunTheme.Defaults.Base }).WithSkin(ThemeSkin.Glass)));
        column.Children.Add(UI.Row(Space.S8, accent, restore));
        if (theme.HighContrast)
            column.Children.Add(Caption(Loc.T("Alto contraste de Windows activo: mandan los colores del sistema.")));
        column.Children.Add(UI.Rule());

        // Skin cards, each painted with its own palette (theme §4 «Conviene»).
        column.Children.Add(Subheading(Loc.T("Skin")));
        column.Children.Add(Caption(Loc.T("Cristal es el de todos los días. Los demás cambian la ventana completa: barra, controles, botones y letra de títulos. En Windows la ventana y sus botones siguen siendo del sistema.")));
        var skins = new VariableSizedWrapGrid { Orientation = Orientation.Horizontal, ItemWidth = 200 };
        foreach (var skin in ThemeSkinInfo.All) skins.Children.Add(SkinCard(skin, prefs));
        column.Children.Add(skins);

        // Época (theme §4): only Macintosh and Windows 9x; the skin's measures never change.
        if (prefs.Skin.HasEra())
        {
            var eras = UI.Row(Space.S4);
            AutomationProperties.SetName(eras, Loc.T("Época"));
            foreach (var (era, label) in new[] { (ThemeEra.Original, Loc.T("Original")), (ThemeEra.Tinted, Loc.T("Con tu color")) })
                eras.Children.Add(UI.Toggle(label, prefs.Era == era, () => theme.Update(theme.Preferences with { Era = era })));
            column.Children.Add(Subheading(Loc.T("Época")));
            column.Children.Add(eras);
            column.Children.Add(Caption(prefs.Era == ThemeEra.Tinted
                ? Loc.T("El papel, las reglas y la tinta salen de tu color, y sigue tu tema claro u oscuro.")
                : Loc.T("La paleta de la época, siempre clara; tu color queda en el acento.")));
        }
        column.Children.Add(UI.Rule());

        // Sonidos (nu9ve-sound-v1 §7): on or muted, the master volume, the mix per channel and what happens while
        // this machine records. On and off travels with the appearance record; the levels are this window's.
        column.Children.Add(Subheading(Loc.T("Sonidos")));
        column.Children.Add(Switch(Loc.T("Sonidos de interfaz"), prefs.InterfaceSounds, on =>
        {
            if (on != !Sounds.Muted) Sounds.ToggleMuted();
        }));
        column.Children.Add(Caption(Loc.T("Silenciar está a un paso: Ctrl+Alt+S o el menú del ícono en el área de notificación.")));
        if (Sounds.SystemSchemeSilent)
            column.Children.Add(Caption(Loc.T("Windows tiene el esquema de sonido «Sin sonidos» (Configuración › Sistema › Sonido › Más opciones), así que nüün calla aunque estén encendidos aquí.")));
        var soundsOn = prefs.InterfaceSounds;
        column.Children.Add(UI.Column(Space.S8,
            Level(Loc.T("Volumen general"), AppPreferences.SoundVolume, soundsOn, value => AppPreferences.SoundVolume = value),
            Level(Loc.T("Interfaz"), AppPreferences.SoundLevel("interface"), soundsOn, value => AppPreferences.SetSoundLevel("interface", value)),
            Level(Loc.T("Resultados"), AppPreferences.SoundLevel("alerts"), soundsOn, value => AppPreferences.SetSoundLevel("alerts", value)),
            Level(Loc.T("Avisos"), AppPreferences.SoundLevel("notifications"), soundsOn, value => AppPreferences.SetSoundLevel("notifications", value))));
        var recording = new ComboBox { Width = 220, IsEnabled = prefs.InterfaceSounds };
        AutomationProperties.SetName(recording, Loc.T("Mientras se graba"));
        foreach (var (id, label) in new[] { ("quiet_all", Loc.T("Callar todo")), ("quiet_interface", Loc.T("Callar la interfaz")), ("keep_playing", Loc.T("Seguir sonando")) })
        {
            var item = new ComboBoxItem { Content = label, Tag = id };
            recording.Items.Add(item);
            if (id == AppPreferences.SoundWhileRecording) recording.SelectedItem = item;
        }
        recording.SelectionChanged += (_, _) =>
        {
            if ((recording.SelectedItem as ComboBoxItem)?.Tag is string id) AppPreferences.SoundWhileRecording = id;
        };
        column.Children.Add(Labeled(Loc.T("Mientras se graba"), recording));
        column.Children.Add(Caption(Loc.T("Cuando Stalker u otra app de la suite graba. Callar la interfaz deja sonar el fin de un trabajo largo y los avisos.")));
        var quietPlaying = Switch(Loc.T("Callar al reproducir"), AppPreferences.QuietWhilePlaying, on => AppPreferences.QuietWhilePlaying = on);
        quietPlaying.IsEnabled = soundsOn;
        column.Children.Add(quietPlaying);
        column.Children.Add(Caption(Loc.T("Mientras suena una nota de voz en la Bandeja, la interfaz y los resultados callan.")));
        if (AppPreferences.ShowDevelopment)
            column.Children.Add(Caption(Loc.T("En desarrollo: Windows todavía no tiene la señal de grabación ni el paquete de sonidos de la suite. Hasta que lleguen, la interfaz calla y el fin de un trabajo largo usa el sonido del sistema para ese evento.")));

        // Al iniciar sesión (windows-app-v1 §8): the Mac starts at login with `--background`; here it is a switch,
        // off until the person turns it on, and nüün starts hidden in the notification area.
        column.Children.Add(UI.Rule());
        column.Children.Add(Subheading(Loc.T("Al iniciar sesión")));
        column.Children.Add(LoginSwitch());
        return column;
    }

    /// <summary>
    /// «Abrir nüün al iniciar sesión»: the package's StartupTask or, without a package, this user's Run key. What the
    /// person turned off in Windows only comes back from Windows, so the switch then says where.
    /// </summary>
    static UIElement LoginSwitch()
    {
        var toggle = new ToggleSwitch { Header = Loc.T("Abrir nüün al iniciar sesión"), OnContent = Loc.T("Sí"), OffContent = Loc.T("No"), IsEnabled = false };
        var note = Caption("");
        var startup = UI.Button(Loc.T("Abrir Inicio en Configuración"), () =>
            _ = Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:startupapps")));
        startup.Visibility = Visibility.Collapsed;
        var showing = false;
        void Show(LoginStartupState state)
        {
            showing = true;
            toggle.IsOn = state == LoginStartupState.On;
            showing = false;
            toggle.IsEnabled = state is LoginStartupState.On or LoginStartupState.Off;
            startup.Visibility = state == LoginStartupState.DisabledByUser ? Visibility.Visible : Visibility.Collapsed;
            note.Text = state switch
            {
                LoginStartupState.DisabledByUser => Loc.T("Lo apagaste en Windows (Configuración › Aplicaciones › Inicio o el Administrador de tareas). Sólo ahí vuelve a encenderse."),
                LoginStartupState.ByPolicy => Loc.T("Lo decide una directiva de tu organización."),
                LoginStartupState.Unavailable when Storage.IsQa => Loc.T("En QA nüün no toca el inicio de sesión."),
                LoginStartupState.Unavailable => Loc.T("Windows no dejó leer este ajuste; el detalle queda en last-startup-error.txt (Diagnóstico)."),
                _ when ProtocolRegistration.Packaged => Loc.T("nüün arranca oculta, con su ícono en el área de notificación; la ventana se abre desde ahí. Windows lo quita al desinstalar."),
                _ => Loc.T("nüün arranca oculta, con su ícono en el área de notificación. Sin paquete se guarda para este usuario (HKCU › Run) y abre esta copia de Nuun.exe."),
            };
        }
        toggle.Toggled += async (_, _) =>
        {
            if (showing) return;
            toggle.IsEnabled = false;
            Show(await LoginStartup.SetAsync(toggle.IsOn));
        };
        _ = Load();
        async Task Load() => Show(await LoginStartup.StateAsync());
        return UI.Column(Space.S4, toggle, note, startup);
    }

    /// <summary>A 0…100 % level that saves when the person lets go (not on every step of the drag).</summary>
    static UIElement Level(string name, double value, bool enabled, Action<double> save)
    {
        var slider = new Slider
        {
            Minimum = 0, Maximum = 1, Value = value, StepFrequency = 0.01, Width = 220, HorizontalAlignment = HorizontalAlignment.Left,
            IsEnabled = enabled,
        };
        AutomationProperties.SetName(slider, name);
        var percent = new TextBlock { Width = 44, TextAlignment = TextAlignment.Right, VerticalAlignment = VerticalAlignment.Center, Foreground = ThemeService.Current.Brush("muted") };
        void Show() => percent.Text = $"{Math.Round(slider.Value * 100)} %";
        Show();
        slider.ValueChanged += (_, _) => Show();
        slider.PointerCaptureLost += (_, _) => save(slider.Value);
        slider.KeyUp += (_, _) => save(slider.Value);
        var row = UI.Row(Space.S8, slider, percent);
        return Labeled(name, row);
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
