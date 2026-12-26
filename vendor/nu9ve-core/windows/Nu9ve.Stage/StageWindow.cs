using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Nu9ve.Shell;
using Nu9ve.WinUI.Setup;
using Windows.Foundation;
using Windows.UI;
using Windows.UI.ViewManagement;

namespace Nu9ve.Stage;

/// <summary>
/// A Setup that is its app's object (windows-app-v1 §9 «Instalador con identidad»): a window with the outline of a
/// drawing that lives, with music, effects and native controls on it. It stays an honest installer: it says what, where
/// and which version before anything happens, shows the real percentage, cancels, explains failures in words, works with
/// the keyboard and Narrator, uses the system's colors in high contrast, and without a package is a labelled
/// demonstration that writes nothing.
/// </summary>
public sealed partial class StageWindow : Window
{
    readonly StageSpec spec;
    readonly InstallerArguments arguments;
    readonly PackageIdentity? package;
    /// <summary>The package this Setup carries inside, when that is the one to install, and taking it out: why it cannot be used, or null.</summary>
    readonly SetupPayload? carried;
    Task<string?> ready = Task.FromResult<string?>(null);
    string? problem;
    readonly StageSound sound = new();
    readonly StageView view;
    readonly Grid root = new() { Background = null };
    readonly Canvas desk = new();
    readonly Border page = new();
    readonly StackPanel buttons = new() { Orientation = Orientation.Horizontal };
    readonly ScaleTransform fit = new();
    readonly TextBlock status = new() { Width = 1, Height = 1, Opacity = 0, IsHitTestVisible = false };
    readonly UISettings system = new();
    readonly AccessibilitySettings access = new();
    readonly Dictionary<string, StageScene> scenes = [];
    CancellationTokenSource? installing;
    StageStyle style;
    Action again;
    double shaped;
    Button? corner;
    bool muted, changing, painted;
    DispatcherQueueTimer? looking;
    StageWait? wait;
    string? failure;
    /// <summary>Opening the app; leaving into it, with its entrance still sounding.</summary>
    bool opening, leaving;
    /// <summary>On the welcome page, or on the wait in its place; asking what stands in the way; closed.</summary>
    bool home, asking, closed;

    /// <param name="muted">Start without sound: the person's choice, or a script that only looks at the window.</param>
    /// <param name="carried">The package of <paramref name="arguments"/>, when it is still inside the Setup.</param>
    public StageWindow(StageSpec spec, InstallerArguments arguments, string? problem, bool muted = false, SetupPayload? carried = null)
    {
        (this.spec, this.arguments, this.carried) = (spec, arguments, carried);
        package = problem is null && arguments.Package is { } path ? carried is null ? PackageIdentity.Read(path) : carried.Identity() : null;
        this.problem = problem ?? (arguments.Package is { } given ? PackageIdentity.Refusal(package, given, spec.Identity, spec.Voice.AppName) : null);
        this.muted = muted || StageSound.ScreenReader;
        style = spec.Styles.FirstOrDefault(s => s.Id == (arguments.Skin ?? spec.First)) ?? spec.Styles[0];
        again = Welcome;
        view = new(spec.Width, spec.Height, sound) { Moves = system.AnimationsEnabled };
        ShapedWindow.Borderless(this);
        ClearBackdrop.Apply(this);

        (desk.Width, desk.Height) = (spec.Width, spec.Height);
        desk.HorizontalAlignment = HorizontalAlignment.Left;
        desk.VerticalAlignment = VerticalAlignment.Top;
        desk.RenderTransform = fit;
        (page.Width, page.Height) = (spec.Page.Width, spec.Page.Height);
        Canvas.SetLeft(page, spec.Page.X);
        Canvas.SetTop(page, spec.Page.Y);
        Canvas.SetLeft(buttons, spec.Buttons.X);
        Canvas.SetTop(buttons, spec.Buttons.Y);
        view.Panel.HorizontalAlignment = HorizontalAlignment.Left;
        view.Panel.VerticalAlignment = VerticalAlignment.Top;
        AutomationProperties.SetAccessibilityView(view.Panel, AccessibilityView.Raw);
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Assertive);
        desk.Children.Add(page);
        desk.Children.Add(buttons);
        root.Children.Add(view.Panel);
        root.Children.Add(desk);
        root.Children.Add(status);
        root.Opacity = 0;
        root.KeyDown += (_, e) =>
        {
            if (e.Key != global::Windows.System.VirtualKey.Escape) return;
            e.Handled = true;
            Leave();
        };
        Content = root;
        Names();
        root.Loaded += async (_, _) => await OpenAsync();
        VisibilityChanged += (_, e) => Awake(e.Visible);
        AppWindow.Closing += (_, e) => { if (installing is not null) { e.Cancel = true; installing.Cancel(); } };
        view.Lost += () => _ = LoadAsync();
        // AccessibilitySettings.HighContrastChanged wants a CoreWindow; the colors change with it.
        system.ColorValuesChanged += (_, _) => DispatcherQueue.TryEnqueue(() => { if (Contrast != painted) Repaint(); });
        Closed += (_, _) =>
        {
            closed = true;
            looking?.Stop();
            installing?.Cancel();
            view.Dispose();
            sound.Dispose();
            foreach (var scene in scenes.Values) scene.Dispose();
        };
    }

    /// <summary>The drawing, for a test that it paints and what it costs.</summary>
    public StageView View => view;

    public StageSound Sound => sound;

    // ---------- Shape, art and life ----------

    async Task OpenAsync()
    {
        Shape(first: true);
        root.XamlRoot.Changed += async (_, _) =>
        {
            if (root.XamlRoot.RasterizationScale == shaped) return;
            Shape(first: false);
            await LoadAsync();
        };
        var asked = AskAsync();
        await SceneAsync(style);
        wait = await asked;
        if (closed) return;
        view.Show(scenes[style.Id]);
        Repaint();
        if (Asks)
        {
            looking = DispatcherQueue.CreateTimer();
            looking.Interval = TimeSpan.FromSeconds(1);
            looking.Tick += async (_, _) => await LookAsync();
            looking.Start();
        }
        view.Run(true);
        Enter();
        _ = ReadyAsync();
        if (!muted) await sound.TurnAsync(true);
        if (style.Track is { } track) await sound.PlayAsync(track);
        // The other styles, ready for the change to be a blow and not a wait.
        foreach (var other in spec.Styles.Where(s => s != style).ToArray())
        {
            await SceneAsync(other);
            if (other.Track is { } next) await sound.Prepare(next);
        }
    }

    /// <summary>
    /// Takes out the package the Setup carries while the person reads the first page: the antivirus may need up to a
    /// minute for it, and by the time they press the button it is usually done.
    /// </summary>
    async Task ReadyAsync()
    {
        if (carried is null || problem is not null) return;
        ready = Task.Run(carried.Prepare);
        if (await ready is not { } broken || closed) return;
        problem = broken;
        if (home && !changing) Welcome();
    }

    double Unit => fit.ScaleX;

    void Shape(bool first)
    {
        shaped = root.XamlRoot.RasterizationScale;
        // On a low screen the whole object gets smaller, never cut.
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        var unit = Math.Min(1, Math.Min((area.Height - 8) / shaped / spec.Height, (area.Width - 8) / shaped / spec.Width));
        fit.ScaleX = fit.ScaleY = unit;
        var outline = spec.Outline.Select(p => new OutlinePoint(p.X * unit, p.Y * unit)).ToArray();
        var drag = spec.Drag.Select(r => (r.X * unit, r.Y * unit, r.Width * unit, r.Height * unit)).ToArray();
        if (first) ShapedWindow.Apply(this, spec.Width * unit, spec.Height * unit, shaped, outline, drag);
        else ShapedWindow.Reshape(this, spec.Width * unit, spec.Height * unit, shaped, outline, drag);
        view.Resize(unit, shaped);
    }

    async Task SceneAsync(StageStyle one)
    {
        if (scenes.ContainsKey(one.Id)) return;
        var scene = one.Scene();
        await scene.LoadAsync(CanvasDevice.GetSharedDevice(), Unit * shaped);
        if (!scenes.TryAdd(one.Id, scene)) scene.Dispose();
    }

    /// <summary>The art again, for another scale or another device.</summary>
    async Task LoadAsync()
    {
        foreach (var scene in scenes.Values) await scene.LoadAsync(CanvasDevice.GetSharedDevice(), Unit * shaped);
        view.Resize(Unit, shaped);
        view.Show(scenes[style.Id]);
    }

    void Awake(bool seen)
    {
        if (leaving) return;
        view.Run(seen);
        _ = sound.TurnAsync(seen && !muted);
    }

    void Names()
    {
        Title = arguments.Demo ? $"Instalar {style.AppName} (demostración)" : $"Instalar {style.AppName}";
        AutomationProperties.SetName(root, Title);
        if (File.Exists(style.Icon)) AppWindow.SetIcon(style.Icon);
    }

    void Enter()
    {
        if (!view.Moves) { root.Opacity = 1; return; }
        root.CenterPoint = new((float)(spec.Width * Unit / 2), (float)(spec.Height * Unit * 0.6), 0);
        root.Scale = new(0.94f);
        root.Translation = new(0, 26, 0);
        root.ScaleTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(420) };
        root.TranslationTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(420) };
        root.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(260) };
        DispatcherQueue.TryEnqueue(() => { root.Scale = Vector3.One; root.Translation = Vector3.Zero; root.Opacity = 1; });
    }

    async void Change(StageStyle next)
    {
        if (next == style || changing) { again(); return; }
        changing = true;
        Effect("shift");
        sound.Stop();
        await SceneAsync(next);
        if (view.Moves)
        {
            page.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(180) };
            page.Opacity = 0;
            root.Scale = new(0.975f);
            await Task.Delay(400);
            root.Scale = Vector3.One;
        }
        style = next;
        view.Show(scenes[style.Id]);
        view.Flash(0.55);
        Names();
        Repaint();
        page.Opacity = 1;
        changing = false;
        if (style.Track is { } track) await sound.PlayAsync(track);
    }

    bool Effect(string name, int? variant = null) => style.Track is { } track && sound.Effect(track, name, variant);

    void Leave()
    {
        if (installing is not null) installing.Cancel();
        else Close();
    }

    /// <summary>
    /// The way out into the app: the window goes at once and its entrance (<c>open</c>) ends of its own accord. A style
    /// without that effect, or a Setup in silence, just closes.
    /// </summary>
    async Task EnterAppAsync()
    {
        if (leaving) return;
        leaving = true;
        sound.Stop();
        if (Effect("open"))
        {
            view.Run(false);
            AppWindow.Hide();
            await sound.DrainAsync(TimeSpan.FromSeconds(4));
        }
        if (!closed) Close();
    }

    // ---------- Controls ----------

    bool Contrast => access.HighContrast;

    static Color Of(uint color, double alpha = 1) => Color.FromArgb((byte)(255 * alpha), (byte)(color >> 16), (byte)(color >> 8), (byte)color);

    static SolidColorBrush Ink(uint color, double alpha = 1) => new(Of(color, alpha));

    void Repaint()
    {
        painted = Contrast;
        var dark = Luminance(style.Look.Paper) < 0.3;
        root.RequestedTheme = Contrast ? ElementTheme.Default : dark ? ElementTheme.Dark : ElementTheme.Light;
        // In high contrast the page is a sheet of the system over the drawing: every color of a control is Windows'.
        page.Background = Contrast ? (Brush)Application.Current.Resources["SystemControlBackgroundAltHighBrush"] : null;
        page.Padding = new Thickness(Contrast ? 8 : 0);
        Buttons();
        if (installing is null) again();
    }

    static double Luminance(uint color)
    {
        static double Linear(uint value) { var x = (value & 255) / 255.0; return x <= 0.04045 ? x / 12.92 : Math.Pow((x + 0.055) / 1.055, 2.4); }
        return 0.2126 * Linear(color >> 16) + 0.7152 * Linear(color >> 8) + 0.0722 * Linear(color);
    }

    void Buttons()
    {
        buttons.Children.Clear();
        var mute = muted ? "Activar el sonido" : "Silenciar";
        buttons.Children.Add(Small(muted ? "\uE74F" : "\uE767", mute, () =>
        {
            muted = !muted;
            _ = sound.TurnAsync(!muted);
            Buttons();
            ((Control)buttons.Children[0]).Focus(FocusState.Programmatic);
        }));
        buttons.Children.Add(Small("\uE921", "Minimizar", () => ShapedWindow.Minimize(this)));
        buttons.Children.Add(Small("\uE8BB", "Cerrar", Leave, close: true));
    }

    Button Small(string glyph, string name, Action action, bool close = false)
    {
        var button = new Button
        {
            Content = new FontIcon { Glyph = glyph, FontSize = glyph is "\uE921" or "\uE8BB" ? 10 : 14 },
            Width = 38, Height = 32, Padding = new Thickness(0), BorderThickness = new Thickness(0), CornerRadius = new CornerRadius(4),
        };
        if (!Contrast)
        {
            var ink = style.Look.Buttons ?? style.Look.Ink;
            Tint(button, "Button", 0, 0, ink, ink, close ? 0xC42B1C : ink, close ? 1 : 0.14, close ? 0xFFFFFF : ink);
            button.Background = Ink(0, 0);
        }
        AutomationProperties.SetName(button, name);
        ToolTipService.SetToolTip(button, name);
        button.Click += (_, _) => action();
        return button;
    }

    /// <summary>The colors of a control in each of its states, by the names its Windows template reads.</summary>
    static void Tint(Control control, string prefix, uint back, double backAlpha, uint ink, uint line, uint over, double overAlpha, uint? inkOver = null)
    {
        void Set(string key, Brush brush) => control.Resources[prefix + key] = brush;
        Set("Background", Ink(back, backAlpha));
        Set("BackgroundPointerOver", Ink(over, overAlpha));
        Set("BackgroundPressed", Ink(over, overAlpha * 0.75));
        Set("Foreground", Ink(ink));
        Set("ForegroundPointerOver", Ink(inkOver ?? ink));
        Set("ForegroundPressed", Ink(inkOver ?? ink, 0.85));
        Set("BorderBrush", Ink(line));
        Set("BorderBrushPointerOver", Ink(line));
        Set("BorderBrushPressed", Ink(line));
        control.Foreground = Ink(ink);
        control.BorderBrush = Ink(line);
    }

    TextBlock Text(string text, double? size = null, bool strong = false) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, FontSize = size ?? style.Look.BodySize, FontFamily = new(style.Look.BodyFont),
        FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal, Foreground = Contrast ? null : Ink(style.Look.Ink),
        TextAlignment = spec.Centered ? TextAlignment.Center : TextAlignment.Left,
    };

    TextBlock Heading(string text, double? size = null)
    {
        var block = Text(text, size ?? style.Look.TitleSize);
        block.FontFamily = new(style.Look.TitleFont);
        block.FontWeight = new(style.Look.TitleWeight);
        block.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
        block.LineHeight = Math.Round(block.FontSize * 1.16);
        AutomationProperties.SetHeadingLevel(block, AutomationHeadingLevel.Level1);
        return block;
    }

    /// <summary>A button of the page. It sinks when pressed and says it is there when the pointer arrives.</summary>
    Button Act(string text, Action action, bool main = false, string? key = null)
    {
        var look = style.Look;
        var button = new Button
        {
            Content = text, MinHeight = 42, MinWidth = 96, Padding = new Thickness(18, 0, 18, 1), CornerRadius = new CornerRadius(look.Radius),
            FontFamily = new(look.BodyFont), FontSize = look.BodySize + 1, FontWeight = FontWeights.SemiBold, BorderThickness = new Thickness(main ? 1 : 1.5),
        };
        if (key is not null) button.AccessKey = key;
        if (!Contrast)
        {
            if (main)
            {
                Tint(button, "Button", look.Go.Top, 1, look.Go.Text, look.Go.Bottom, look.Go.Top, 1);
                Brush Fade(double light) => new LinearGradientBrush
                {
                    StartPoint = new(0, 0), EndPoint = new(0, 1),
                    GradientStops = { new GradientStop { Color = Lit(look.Go.Top, light), Offset = 0 }, new GradientStop { Color = Lit(look.Go.Bottom, light), Offset = 1 } },
                };
                (button.Resources["ButtonBackground"], button.Resources["ButtonBackgroundPointerOver"], button.Resources["ButtonBackgroundPressed"]) = (Fade(0), Fade(0.14), Fade(-0.12));
                button.Background = Fade(0);
                button.Shadow = new ThemeShadow();
                button.Translation = new(0, 0, 14);
            }
            else
            {
                Tint(button, "Button", look.Ink, 0.03, look.Ink, look.Line, look.Ink, 0.12);
                button.Background = Ink(look.Ink, 0.03);
            }
        }
        Alive(button);
        button.Click += (_, _) => action();
        return button;
    }

    static Color Lit(uint color, double light)
    {
        byte One(uint value) => (byte)Math.Clamp((value & 255) + 255 * light, 0, 255);
        return Color.FromArgb(255, One(color >> 16), One(color >> 8), One(color));
    }

    void Alive(FrameworkElement element, UIElement? picture = null)
    {
        element.PointerEntered += (_, _) => { Effect("hover"); if (picture is not null && view.Moves) picture.Scale = new(1.12f); };
        element.PointerExited += (_, _) => { if (picture is not null) picture.Scale = Vector3.One; };
        if (!view.Moves) return;
        element.TranslationTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(90) };
        var rest = element.Translation;
        element.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => element.Translation = rest + new Vector3(0, 2, 0)), true);
        element.AddHandler(UIElement.PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => element.Translation = rest), true);
        element.PointerCaptureLost += (_, _) => element.Translation = rest;
    }

    ToggleButton Choice(StageStyle one)
    {
        var look = style.Look;
        var picture = new Image { Source = new BitmapImage(new Uri(one.Picture)), Width = 34, Height = 34, CenterPoint = new(17, 17, 0), ScaleTransition = new Vector3Transition { Duration = TimeSpan.FromMilliseconds(160) } };
        AutomationProperties.SetAccessibilityView(picture, AccessibilityView.Raw);
        var label = Text(one.Label, look.BodySize + 0.5, strong: true);
        label.VerticalAlignment = VerticalAlignment.Center;
        label.ClearValue(TextBlock.ForegroundProperty);
        var on = one == style;
        var button = new ToggleButton
        {
            IsChecked = on, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left, MinHeight = 50,
            Padding = new Thickness(10, 6, 10, 6), CornerRadius = new CornerRadius(look.Radius), BorderThickness = new Thickness(on ? 2 : 1.5),
            Content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Children = { picture, label } },
        };
        if (!Contrast)
        {
            Tint(button, "ToggleButton", look.Ink, 0.03, look.Ink, look.Line, look.Ink, 0.1);
            foreach (var state in new[] { "Checked", "CheckedPointerOver", "CheckedPressed" })
            {
                button.Resources["ToggleButtonBackground" + state] = Ink(look.Selected);
                button.Resources["ToggleButtonForeground" + state] = Ink(look.Ink);
                button.Resources["ToggleButtonBorderBrush" + state] = Ink(look.Accent);
            }
        }
        AutomationProperties.SetName(button, one.Label);
        Alive(button, picture);
        button.Click += (_, _) =>
        {
            if (one == style) { button.IsChecked = true; Effect("select"); return; }
            Change(one);
        };
        return button;
    }

    void Page(UIElement[] content, UIElement? left, params Button[] acts)
    {
        var grid = new Grid { RowSpacing = 8 };
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var column = new StackPanel();
        foreach (var element in content) column.Children.Add(element);
        // Text enlarged in Windows may not fit the drawing: the page scrolls and the buttons stay.
        grid.Children.Add(new ScrollViewer { Content = column, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });
        var foot = new Grid();
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = spec.Centered ? HorizontalAlignment.Center : HorizontalAlignment.Right };
        if (left is not null) (spec.Centered ? row : (Panel)foot).Children.Add(left);
        if (corner is not null) desk.Children.Remove(corner);
        corner = null;
        if (spec.Main is { } place && !Contrast)
        {
            corner = acts[^1];
            Corner(corner, place);
            desk.Children.Add(corner);
        }
        foreach (var act in acts) if (act != corner) row.Children.Add(act);
        foot.Children.Add(row);
        // Room for the shadow of the main button.
        foot.Padding = new Thickness(0, 0, 2, 4);
        Grid.SetRow(foot, 1);
        grid.Children.Add(foot);
        page.Child = grid;
        acts[^1].Loaded += (_, _) => acts[^1].Focus(FocusState.Programmatic);
    }

    /// <summary>The main button in its own place of the drawing: the glyph over the word.</summary>
    void Corner(Button button, Rect place)
    {
        var word = (string)button.Content;
        var glyph = view.Frame.Step == StageStep.Installing ? "\uE71A" : word == "Cerrar" ? "\uE73E" : "\uE768";
        AutomationProperties.SetName(button, word);
        button.Content = new StackPanel
        {
            Spacing = 6,
            Children =
            {
                new FontIcon { Glyph = glyph, FontSize = 40 },
                new TextBlock { Text = word, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center },
            },
        };
        (button.Width, button.Height, button.Padding) = (place.Width, place.Height, new Thickness(6));
        Canvas.SetLeft(button, place.X);
        Canvas.SetTop(button, place.Y);
    }

    /// <summary>Says <paramref name="text"/> through Narrator without moving the focus.</summary>
    void Say(string text)
    {
        status.Text = text;
        FrameworkElementAutomationPeer.FromElement(status)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    // ---------- Pages ----------

    void Welcome()
    {
        again = Welcome;
        (view.Frame.Step, view.Progress) = (StageStep.Welcome, 0);
        sound.Energy = 0;
        home = true;
        if (problem is not null) { Refused(); return; }
        if (wait is not null) { Waiting(wait); return; }
        var installed = package is null ? null : PackageInstaller.InstalledVersion(spec.Identity);
        var upgrade = package?.Upgrade(installed) ?? PackageUpgrade.New;
        var version = package is null ? "Demostración: no instala nada" : upgrade switch
        {
            PackageUpgrade.Newer => $"{package.Version}, sobre la {installed}",
            PackageUpgrade.Same => $"{package.Version}, la que ya tienes: Windows no la repite",
            PackageUpgrade.Older => $"{package.Version}, más vieja que tu {installed}: Windows no la instala",
            _ => $"{package.Version}, {package.Size}",
        };
        var title = Heading($"Instalar {style.AppName}");
        if (!spec.Centered) title.Margin = new Thickness(0, 0, 120, 0);
        var what = Text(spec.What);
        what.Margin = new Thickness(0, 5, 0, 7);
        var facts = new StackPanel { Spacing = 3 };
        foreach (var (label, text) in spec.Facts.Prepend(("Versión", version))) facts.Children.Add(Fact(label, text));
        var question = Text(spec.Question, strong: true);
        question.Margin = new Thickness(0, 9, 0, 5);
        var choices = new Grid { ColumnSpacing = 10 };
        foreach (var (one, i) in spec.Styles.Select((s, i) => (s, i)))
        {
            choices.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var choice = Choice(one);
            Grid.SetColumn(choice, i);
            choices.Children.Add(choice);
        }
        AutomationProperties.SetName(choices, spec.Question);
        var details = Act("Detalles", () => { }, key: "D");
        details.MinWidth = 0;
        details.Flyout = Details();
        details.HorizontalAlignment = HorizontalAlignment.Left;
        details.Click += (_, _) => Effect("select");
        Page([title, what, facts, question, choices], details, Act("Ahora no", Leave, key: "C"),
            Act(arguments.Demo ? "Ver la demostración" : upgrade == PackageUpgrade.Newer ? "Actualizar" : style.Install, () => _ = InstallAsync(), main: true, key: "I"));
        Say($"{Title}. {version}");
    }

    FrameworkElement Fact(string label, string text)
    {
        if (spec.Centered) return Text(package is null && label == "Versión" ? text : $"{label}: {text}");
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(84) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(Text(label, strong: true));
        var value = Text(text);
        Grid.SetColumn(value, 1);
        row.Children.Add(value);
        return row;
    }

    Flyout Details()
    {
        var column = new StackPanel { Spacing = 10, Width = 380 };
        var rows = spec.Details.ToList();
        if (package is not null) rows.Insert(0, ("Paquete", $"{package.Name}, {package.Architecture}, {package.Size}, firmado por {package.Publisher}."));
        foreach (var (label, text) in rows)
        {
            var one = new StackPanel { Spacing = 1 };
            one.Children.Add(new TextBlock { Text = label, FontWeight = FontWeights.SemiBold });
            one.Children.Add(new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true });
            column.Children.Add(one);
        }
        return new Flyout { Content = new ScrollViewer { Content = column, MaxHeight = 420 }, Placement = FlyoutPlacementMode.Top, ShouldConstrainToRootBounds = false };
    }

    // ---------- What stands in the way ----------

    bool Asks => spec.Before is not null && problem is null && arguments.Package is not null;

    Task<StageWait?> AskAsync() => Asks ? Task.Run(() => spec.Before!(arguments.Package!)) : Task.FromResult<StageWait?>(null);

    async Task LookAsync()
    {
        if (!home || asking || changing) return;
        asking = true;
        var found = await AskAsync();
        asking = false;
        // Meanwhile it could have started to install: then Windows says.
        if (home && !closed && !changing) Turn(found);
    }

    void Turn(StageWait? found)
    {
        if (found == wait) return;
        if (found?.Title != wait?.Title) failure = null;
        wait = found;
        Welcome();
    }

    void Waiting(StageWait one)
    {
        List<UIElement> content = [Heading(one.Title), Text(one.Text)];
        if (failure is not null) content.Add(Text(failure, strong: true));
        foreach (var line in content.Skip(1)) ((FrameworkElement)line).Margin = new Thickness(0, 8, 0, 0);
        var leave = Act("Ahora no", Leave, key: "C");
        if (one.Act is { } act) Page([.. content], null, leave, Act(act.Label, () => _ = SolveAsync(act), main: true));
        else Page([.. content], null, leave);
        Say($"{one.Title}. {failure ?? one.Text}");
    }

    async Task SolveAsync(StageWaitAct act)
    {
        if (asking || !home) return;
        asking = true;
        failure = null;
        Effect("select");
        Page([Heading(act.Title), Text(act.Text)], null, Act("Ahora no", Leave, key: "C"));
        Say($"{act.Title}. {act.Text}");
        failure = await Task.Run(act.Run);
        var found = await AskAsync();
        asking = false;
        if (closed) return;
        // Solved, or another thing stands in the way now: why this one failed is no longer news.
        if (found?.Act?.Label != act.Label) failure = null;
        wait = found;
        Welcome();
    }

    void Refused()
    {
        Page([Heading("No puedo empezar"), Text(problem!)], null, Act("Cerrar", Close, main: true));
        Say($"No puedo empezar. {problem}");
    }

    async Task InstallAsync()
    {
        if (installing is not null) return;
        using var source = installing = new CancellationTokenSource();
        // Something could have opened since the last look.
        if (await AskAsync() is { } found)
        {
            installing = null;
            if (!closed) (wait, failure) = (found, null);
            if (!closed) Welcome();
            return;
        }
        if (closed) return;
        home = false;
        (view.Frame.Step, view.Progress) = (StageStep.Installing, 0);
        sound.Energy = 1;
        Effect("start");
        var percent = Heading("0 %", 60);
        var note = Text(arguments.Demo ? "Demostración: no se escribe nada en tu equipo." : "Si cancelas, Windows deshace lo que llevaba.");
        note.Margin = new Thickness(0, 6, 0, 0);
        var cancel = Act("Cancelar", source.Cancel, key: "C");
        // The number is the bar: Narrator reads it as one.
        var bar = new ProgressBar { Maximum = 100, Height = 6, Margin = new Thickness(0, 8, 0, 10) };
        if (!Contrast) (bar.Foreground, bar.Background) = (Ink(style.Look.Accent), Ink(style.Look.Ink, 0.16));
        AutomationProperties.SetName(bar, "Avance");
        Page([Heading($"Instalando {style.AppName}"), percent, bar, Text(spec.Doing), note], null, cancel);
        Say($"Instalando {style.AppName}.");
        var (tick, quarter) = (0, 0);
        var progress = new Progress<double>(value =>
        {
            if (installing != source) return;
            view.Progress = Math.Clamp(value, 0, 1);
            var now = (int)Math.Round(view.Progress * 100);
            percent.Text = $"{now} %";
            bar.Value = now;
            if (now / 10 > tick && now < 100) { tick = now / 10; Effect("tick", tick); }
            if (now / 25 > quarter && now < 100) { quarter = now / 25; Say($"{quarter * 25} por ciento"); }
        });
        using var told = source.Token.Register(() => DispatcherQueue.TryEnqueue(() => { cancel.IsEnabled = false; note.Text = "Cancelando. Windows deshace lo que llevaba."; }));
        InstallResult result;
        if (arguments.Package is null)
        {
            try
            {
                for (var i = 1; i <= 90; i++) { await Task.Delay(100, source.Token); ((IProgress<double>)progress).Report(i / 90.0); }
                result = new(InstallerExit.Installed, "Fin de la demostración. No se instaló nada.");
            }
            catch (OperationCanceledException) { result = new(InstallerExit.Cancelled, "Demostración cancelada. No se escribió nada."); }
        }
        else
        {
            if (!ready.IsCompleted)
            {
                var doing = note.Text;
                note.Text = "Reviso el paquete antes de instalarlo. Puede tardar hasta un minuto.";
                Say(note.Text);
                await Task.WhenAny(ready, Task.Delay(Timeout.Infinite, source.Token));
                if (!source.IsCancellationRequested) note.Text = doing;
            }
            if (source.IsCancellationRequested) result = new(InstallerExit.Cancelled, InstallerTexts.Cancelled);
            else if (await ready is { } broken) result = new(InstallerExit.Failed, broken);
            else result = await PackageInstaller.InstallAsync(arguments.Package, spec.Voice, progress, source.Token);
        }
        var message = result.Message;
        (StageWait? Left, string? Why) rest = default;
        if (result.Code == InstallerExit.Installed && arguments.Package is not null)
        {
            // Windows is done: nothing to cancel any more, and closing leaves the app installed.
            installing = null;
            if (spec.After is { } after) rest = await Task.Run(() => StageWait.Settle(after, act => DispatcherQueue.TryEnqueue(() => { if (!closed) Working(act); })));
            try { spec.Keep?.Invoke(style); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { message += " No pude guardar el estilo: elígelo en Ajustes."; }
        }
        installing = null;
        if (!closed) Finish(result with { Message = message }, rest.Left, rest.Why);
    }

    Task<StageWait?> LeftAsync() => spec.After is { } after ? Task.Run(after) : Task.FromResult<StageWait?>(null);

    void Working(StageWaitAct act)
    {
        again = () => Page([Heading(act.Title), Text(act.Text)], null, Act("Cerrar", Close));
        again();
        Say($"{act.Title}. {act.Text}");
    }

    /// <summary>Does what the last page offered, says why it could not, and offers what is still left.</summary>
    async Task ClearAsync(InstallResult result, StageWaitAct act)
    {
        if (opening) return;
        opening = true;
        Effect("select");
        Working(act);
        var why = await Task.Run(act.Run);
        var left = await LeftAsync();
        opening = false;
        if (!closed) Finish(result, left, left is null ? null : why);
    }

    /// <param name="left">What is still offered after installing (<see cref="StageSpec.After"/>).</param>
    /// <param name="why">Why its act could not do it.</param>
    void Finish(InstallResult result, StageWait? left = null, string? why = null)
    {
        again = () => Finish(result, left, why);
        home = false;
        var ok = result.Code == InstallerExit.Installed;
        if (view.Frame.Step == StageStep.Installing) { Effect(ok ? "done" : "back"); if (ok) view.Flash(0.5); }
        (view.Frame.Step, view.Progress) = ok ? (StageStep.Done, 1) : (StageStep.Welcome, 0);
        sound.Energy = ok ? 1 : 0;
        var title = ok ? $"{style.AppName} {style.Ready}" : result.Code == InstallerExit.Cancelled ? "Cancelado" : "No se pudo instalar";
        var body = new List<UIElement> { Heading(title), Text(result.Message) };
        if (left is not null) body.Add(Text($"{left.Title}. {left.Text}"));
        if (why is not null) body.Add(Text(why, strong: true));
        if (ok && left is null && spec.Keep is not null) body.Add(Text($"{(arguments.Demo ? "Abriría" : "Abre")} con el estilo {style.Label}. {spec.Later}"));
        foreach (var line in body.Skip(1)) ((FrameworkElement)line).Margin = new Thickness(0, 8, 0, 0);
        Say(left is null ? $"{title}. {result.Message}" : $"{title}. {why ?? $"{result.Message} {left.Title}. {left.Text}"}");
        if (!ok && arguments.Package is { } path && InstallerTexts.Untrusted(result.HResult) && InstallerTexts.CertificateBeside(path, spec.Voice) is { } certificate)
        {
            var trust = Text($"Puedo agregar {Path.GetFileName(certificate)}, el certificado de desarrollo que viene junto al paquete, a las personas de confianza de este equipo. Es el único paso que necesita administrador: Windows te lo pregunta.");
            trust.Margin = new Thickness(0, 8, 0, 0);
            Page([.. body, trust], null, Act("Cerrar", Close), Act("Confiar e instalar", () => _ = TrustAsync(certificate), main: true));
        }
        else if (ok && arguments.Package is not null)
        {
            var open = Act(style.Open, () => _ = StartAsync(), main: true);
            if (left?.Act is { } act) Page([.. body], null, Act("Cerrar", Close), Act(act.Label, () => _ = ClearAsync(result, act)), open);
            else Page([.. body], null, Act("Cerrar", Close), open);
        }
        else
            // A demonstration opens nothing, but it leaves as the real one does.
            Page([.. body], null, Act("Volver", () => { Effect("select"); Welcome(); }), Act("Cerrar", () => { if (ok) _ = EnterAppAsync(); else Close(); }, main: true));
    }

    async Task TrustAsync(string certificate)
    {
        if (await PackageInstaller.TrustAsync(certificate)) await InstallAsync();
        else Finish(new(InstallerExit.Failed, "No se agregó el certificado: Windows no dio el permiso de administrador. No cambió nada; puedes intentarlo otra vez."));
    }

    async Task StartAsync()
    {
        if (opening) return;
        opening = true;
        Effect("select");
        var opened = await PackageInstaller.OpenAsync(spec.Identity);
        opening = false;
        if (closed) return;
        if (opened) await EnterAppAsync();
        else Say($"No pude abrir {spec.Voice.AppName} desde aquí. Está en Inicio.");
    }
}
