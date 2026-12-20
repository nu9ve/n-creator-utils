using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Nu9ve.ActionProgress;
using Nu9ve.Theme;
using Rectangle = Microsoft.UI.Xaml.Shapes.Rectangle;

namespace Nu9ve.WinUI.Controls;

// nu9ve-interaction-v1 §7 «Acciones largas» y nu9ve-action-v1 §4 · origen: ActionScreen, ActionBar, ActionRing y
// ActionIndicator de swift/Sources/Nu9veActionProgress. Divergencias Windows: la barra y el anillo son los de WinUI con
// los colores del skin; el skin Terminal dibuja la barra con texto; el progreso en la barra de tareas
// (ITaskbarList3) no se porta: lo pone la app sobre su ventana si lo quiere.

/// <summary>
/// The bar of a long action: the WinUI bar (indeterminate until there is a fraction), the strip of its phases when it
/// has more than one, the status line and the amounts. The Terminal skin draws <c>[████░░░░]</c>. It shows a snapshot;
/// <see cref="ActionProgressFollow.Follow"/> keeps it current from an <see cref="ActionMonitor"/>.
/// </summary>
public sealed partial class NuActionProgressBar : UserControl
{
    readonly ProgressBar bar = new() { Minimum = 0, Maximum = 1, Height = 6, MinHeight = 6 };
    readonly TextBlock textBar = new() { FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 13 };
    readonly Grid phases = new() { ColumnSpacing = 3, Height = 4 };
    readonly TextBlock status = new() { TextWrapping = TextWrapping.Wrap, FontSize = 13 };
    readonly TextBlock summary = new() { TextWrapping = TextWrapping.Wrap, FontSize = 12 };
    ActionSnapshot snapshot = ActionSnapshot.Preparing;
    ActionRun? run;

    public NuActionProgressBar()
    {
        IsTabStop = false;
        Content = UI.Column(6, bar, textBar, phases, status, summary);
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
    }

    /// <summary>What the bar shows.</summary>
    public ActionSnapshot Snapshot { get => snapshot; set { snapshot = value; Refresh(); } }

    /// <summary>The action as one step of several (§4.1): the bar then shows the total and the status says the step.</summary>
    public ActionRun? Run { get => run; set { run = value; Refresh(); } }

    /// <summary>Hides the status and amount lines, for a compact row that writes its own.</summary>
    public bool Compact { get; set; }

    void OnTheme(bool _) => Refresh();

    void Refresh()
    {
        var theme = ThemeService.Current;
        var terminal = theme.Roles.Skin == ThemeSkin.Terminal;
        var finished = snapshot.Display.IsFinished();
        double? fraction = run is { IsShown: true } steps ? steps.Fraction(snapshot.Fraction) : snapshot.Fraction;
        if (finished && snapshot.Display is ActionDisplay.Complete or ActionDisplay.CompleteWithWarnings) fraction = 1;

        bar.Visibility = terminal ? Visibility.Collapsed : Visibility.Visible;
        bar.IsIndeterminate = fraction is null && !finished && theme.AnimationsEnabled;
        bar.Value = Math.Clamp(fraction ?? 0, 0, 1);
        bar.Foreground = theme.Brush(finished ? ActionTexts.ClosingRole(snapshot) : "accent");
        bar.Background = theme.Brush("raised");
        bar.CornerRadius = new CornerRadius(theme.Roles.Skin.ControlRadius());
        bar.ShowPaused = snapshot.Display == ActionDisplay.NoSignal;
        bar.ShowError = snapshot.Display == ActionDisplay.Failed;

        textBar.Visibility = terminal ? Visibility.Visible : Visibility.Collapsed;
        textBar.Text = finished ? $"{ActionTexts.TerminalMark(snapshot)} {ActionTexts.TextBar(fraction)}" : ActionTexts.TextBar(fraction);
        textBar.Foreground = theme.Brush("ink");

        Phases(snapshot.Record?.Phase, theme);

        var line = run is { IsShown: true } shown ? ActionTexts.RunLine(shown, snapshot) : ActionTexts.Status(snapshot);
        status.Text = finished ? ActionTexts.ClosingLine(snapshot) : line;
        status.Foreground = theme.Brush(snapshot.Display == ActionDisplay.NoSignal ? "warning" : "ink");
        summary.Text = ActionTexts.Summary(snapshot);
        summary.Foreground = theme.Brush("muted");
        status.Visibility = Compact ? Visibility.Collapsed : Visibility.Visible;
        summary.Visibility = Compact || summary.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;

        var spoken = run is { IsShown: true } ? $"{ActionTexts.Status(snapshot)}, {line}" : line;
        AutomationProperties.SetName(bar, spoken);
        AutomationProperties.SetName(textBar, spoken);
        AutomationProperties.SetLiveSetting(status, finished ? AutomationLiveSetting.Polite : AutomationLiveSetting.Off);
    }

    /// <summary>One segment per phase: done in accent, the current one half, the rest raised.</summary>
    void Phases(ActionCounter? phase, ThemeService theme)
    {
        phases.Children.Clear();
        phases.ColumnDefinitions.Clear();
        if (phase is not { Count: > 1 and <= 24 } counter)
        {
            phases.Visibility = Visibility.Collapsed;
            return;
        }
        phases.Visibility = Visibility.Visible;
        AutomationProperties.SetAccessibilityView(phases, AccessibilityView.Raw);
        for (var i = 0; i < counter.Count; i++)
        {
            phases.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var position = i + 1;
            var segment = new Rectangle
            {
                RadiusX = 2,
                RadiusY = 2,
                Fill = theme.Brush(position < counter.Index ? "accent" : position == counter.Index ? "accentSoft" : "raised"),
            };
            Grid.SetColumn(segment, i);
            phases.Children.Add(segment);
        }
    }
}

/// <summary>
/// The ring of a long action, for a toolbar or the indicator chip: the WinUI ring (indeterminate until there is a
/// fraction) and, with <see cref="ShowsCaption"/>, «42 %», «2 acciones» or a mark beside it.
/// </summary>
public sealed partial class NuActionProgressRing : UserControl
{
    readonly ProgressRing ring = new() { Width = 16, Height = 16, Minimum = 0, Maximum = 100 };
    readonly TextBlock caption = new() { FontSize = 12, VerticalAlignment = VerticalAlignment.Center };
    ActionSnapshot[] actions = Array.Empty<ActionSnapshot>();

    public NuActionProgressRing()
    {
        IsTabStop = false;
        Content = UI.Row(6, ring, caption);
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => ThemeService.Current.Changed -= OnTheme;
    }

    /// <summary>One action.</summary>
    public ActionSnapshot? Snapshot
    {
        get => actions.Length > 0 ? actions[0] : null;
        set { actions = value is null ? Array.Empty<ActionSnapshot>() : new[] { value }; Refresh(); }
    }

    public bool ShowsCaption { get; set; } = true;

    /// <summary>Every action of the app, for the indicator: the ring follows the first one still running.</summary>
    public void Show(IReadOnlyList<ActionSnapshot> all)
    {
        actions = all.ToArray();
        Refresh();
    }

    void OnTheme(bool _) => Refresh();

    void Refresh()
    {
        var theme = ThemeService.Current;
        var lead = actions.FirstOrDefault(action => !action.Display.IsFinished()) ?? actions.FirstOrDefault();
        Visibility = lead is null ? Visibility.Collapsed : Visibility.Visible;
        if (lead is null) return;
        var finished = lead.Display.IsFinished();
        ring.IsActive = !finished || lead.Percent is not null;
        ring.IsIndeterminate = !finished && lead.Percent is null && theme.AnimationsEnabled;
        ring.Value = finished ? 100 : lead.Percent ?? 0;
        ring.Foreground = theme.Brush(finished ? ActionTexts.ClosingRole(lead) : "accent");
        caption.Text = ActionTexts.IndicatorCaption(actions);
        caption.Foreground = theme.Brush(finished ? ActionTexts.ClosingRole(lead) : "ink");
        caption.Visibility = ShowsCaption ? Visibility.Visible : Visibility.Collapsed;
        var spoken = actions.Count(action => !action.Display.IsFinished()) > 1
            ? caption.Text
            : finished ? ActionTexts.ClosingLine(lead) : $"{ActionTexts.Status(lead)}, {caption.Text}";
        AutomationProperties.SetName(ring, spoken);
        AutomationProperties.SetName(this, spoken);
    }
}

/// <summary>
/// The screen of a long action (interaction §7): the headline, the transfer animation while it runs, the bar with its
/// phases and amounts, the details (the file in hand and the log), and the closing in the role of how it ended, with
/// Cancelar while it can be cancelled and Reanudar or Reintentar after a failure or a cancel. The app answers the
/// buttons through the events; the view never sends anything itself.
/// </summary>
public sealed partial class NuActionProgressView : UserControl
{
    /// <summary>The lines of the log the details show, the newest last.</summary>
    public const int LogLines = 50;

    readonly TextBlock headline = UI.Text("", TextRole.Heading);
    readonly TransferAnimation animation = new();
    readonly NuActionProgressBar bar = new();
    readonly TextBlock closing = new() { TextWrapping = TextWrapping.Wrap, FontSize = 15 };
    readonly TextBlock hint = new() { TextWrapping = TextWrapping.Wrap, FontSize = 13 };
    readonly StackPanel messages = new() { Spacing = 4 };
    readonly TextBlock route = new() { TextWrapping = TextWrapping.Wrap, FontSize = 12, IsTextSelectionEnabled = true };
    readonly StackPanel log = new() { Spacing = 2 };
    readonly Expander details = new() { HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
    readonly StackPanel buttons = new() { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
    ActionSnapshot snapshot = ActionSnapshot.Preparing;
    string? title;
    ActionRun? run;
    bool animates = true;

    /// <summary>Cancelar: the app sends the action's cancel.</summary>
    public event EventHandler? CancelRequested;
    /// <summary>Reanudar, after a failure or a cancel the record says can resume.</summary>
    public event EventHandler? ResumeRequested;
    /// <summary>Reintentar, after a failure or a cancel that cannot resume.</summary>
    public event EventHandler? RetryRequested;
    /// <summary>Cerrar, once it ended.</summary>
    public event EventHandler? Dismissed;

    public NuActionProgressView()
    {
        IsTabStop = false;
        AutomationProperties.SetLiveSetting(closing, AutomationLiveSetting.Assertive);
        details.Content = UI.Column(6, route, log);
        var body = UI.Column(12, headline, animation, bar, closing, hint, messages, details, buttons);
        body.MaxWidth = 560;
        body.Padding = new Thickness(24);
        body.HorizontalAlignment = HorizontalAlignment.Center;
        body.VerticalAlignment = VerticalAlignment.Center;
        Content = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Loaded += (_, _) => { ThemeService.Current.Changed += OnTheme; Refresh(); };
        Unloaded += (_, _) => { ThemeService.Current.Changed -= OnTheme; animation.Running = false; };
    }

    public ActionSnapshot Snapshot { get => snapshot; set { snapshot = value; Refresh(); } }

    /// <summary>The app's verb for the headline («Copiando la tarjeta»); null: the record's label.</summary>
    public string? Title { get => title; set { title = value; Refresh(); } }

    /// <summary>The action as one step of several (§4.1).</summary>
    public ActionRun? Run { get => run; set { run = value; Refresh(); } }

    /// <summary>Shows the transfer animation while it runs; an action that moves no documents turns it off.</summary>
    public bool Animates { get => animates; set { animates = value; Refresh(); } }

    void OnTheme(bool _) => Refresh();

    void Refresh()
    {
        var theme = ThemeService.Current;
        var finished = snapshot.Display.IsFinished();
        var record = snapshot.Record;

        headline.Text = finished ? ActionTexts.ClosingHeadline(snapshot) : ActionTexts.Headline(snapshot, title);
        headline.Foreground = theme.Brush(finished ? ActionTexts.ClosingRole(snapshot) : "ink");

        animation.Visibility = animates && !finished ? Visibility.Visible : Visibility.Collapsed;
        animation.Running = animates && !finished && IsLoaded;

        bar.Run = run;
        bar.Snapshot = snapshot;

        closing.Visibility = finished ? Visibility.Visible : Visibility.Collapsed;
        closing.Text = finished ? ClosingText(theme) : "";
        closing.Foreground = theme.Brush(ActionTexts.ClosingRole(snapshot));

        var resume = finished ? ActionTexts.ResumeHint(snapshot) : null;
        hint.Text = resume ?? "";
        hint.Foreground = theme.Brush("muted");
        hint.Visibility = resume is null ? Visibility.Collapsed : Visibility.Visible;

        Messages(record, theme);
        Details(record, theme);
        Buttons();
    }

    /// <summary>The closing line: the terminal mark on the Terminal skin, the record's error after a failure.</summary>
    string ClosingText(ThemeService theme)
    {
        var line = snapshot.Display == ActionDisplay.Failed && snapshot.Record?.Error is { } error
            ? error.Message
            : ActionTexts.ClosingLine(snapshot);
        return theme.Roles.Skin == ThemeSkin.Terminal ? $"{ActionTexts.TerminalMark(snapshot)} {line}" : line;
    }

    void Messages(ActionRecord? record, ThemeService theme)
    {
        messages.Children.Clear();
        var warnings = snapshot.Display.IsFinished() ? record?.Outcome?.Warnings ?? Array.Empty<ActionMessage>() : Array.Empty<ActionMessage>();
        foreach (var warning in warnings)
        {
            var text = new TextBlock { Text = "⚠ " + warning.Message, TextWrapping = TextWrapping.Wrap, FontSize = 13, IsTextSelectionEnabled = true, Foreground = theme.Brush("warning") };
            messages.Children.Add(text);
        }
        if (snapshot.Display.IsFinished() && record?.Outcome?.Receipt is { Length: > 0 } receipt)
        {
            var text = new TextBlock { Text = receipt, TextWrapping = TextWrapping.Wrap, FontSize = 12, IsTextSelectionEnabled = true, Foreground = theme.Brush("muted") };
            messages.Children.Add(text);
        }
        messages.Visibility = messages.Children.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    void Details(ActionRecord? record, ThemeService theme)
    {
        details.Header = NuText.Details;
        AutomationProperties.SetName(details, NuText.Details);
        var current = record?.Current;
        route.Text = current is null ? "" : ActionTexts.Route(current.From, current.To) is { Length: > 0 } path ? path : current.Name;
        route.Foreground = theme.Brush("muted");
        route.Visibility = route.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        log.Children.Clear();
        var entries = record?.Log ?? Array.Empty<ActionLogEntry>();
        foreach (var entry in entries.Skip(Math.Max(0, entries.Length - LogLines)))
        {
            var mark = new TextBlock { Text = ActionTexts.Mark(entry.Kind), Width = 14, FontSize = 12, Foreground = theme.Brush(ActionTexts.Role(entry.Kind)) };
            var line = new TextBlock { Text = ActionTexts.Line(entry), FontSize = 12, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, Foreground = theme.Brush("ink") };
            log.Children.Add(UI.Row(4, mark, line));
        }
        details.Visibility = route.Visibility == Visibility.Visible || log.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    void Buttons()
    {
        buttons.Children.Clear();
        if (!snapshot.Display.IsFinished())
        {
            if (snapshot.CanCancel) buttons.Children.Add(UI.Button(NuText.Cancel, () => CancelRequested?.Invoke(this, EventArgs.Empty)));
        }
        else
        {
            if (snapshot.OffersResume == true)
                buttons.Children.Add(UI.Button(NuText.Resume, () => ResumeRequested?.Invoke(this, EventArgs.Empty), prominent: true));
            else if (snapshot.OffersResume == false)
                buttons.Children.Add(UI.Button(NuText.Retry, () => RetryRequested?.Invoke(this, EventArgs.Empty), prominent: true));
            buttons.Children.Add(UI.Button(NuText.Close, () => Dismissed?.Invoke(this, EventArgs.Empty), prominent: snapshot.OffersResume is null));
        }
        buttons.Visibility = buttons.Children.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
    }
}

/// <summary>Keeps a progress control current from an <see cref="ActionMonitor"/>.</summary>
public static class ActionProgressFollow
{
    /// <summary>
    /// Calls <paramref name="show"/> with the monitor's snapshot now and after each read, on the thread the monitor
    /// raises <see cref="ActionMonitor.Changed"/> (the UI thread, when it was started there). Disposing stops following;
    /// the monitor keeps reading until the app stops it.
    /// </summary>
    public static IDisposable Follow(ActionMonitor monitor, Action<ActionSnapshot> show)
    {
        var follow = new Following(monitor, show);
        show(monitor.Snapshot);
        return follow;
    }

    sealed class Following : IDisposable
    {
        readonly ActionMonitor monitor;
        readonly Action<ActionSnapshot> show;

        public Following(ActionMonitor monitor, Action<ActionSnapshot> show)
        {
            this.monitor = monitor;
            this.show = show;
            monitor.Changed += OnChanged;
        }

        void OnChanged(object? sender, ActionSnapshot snapshot) => show(snapshot);

        public void Dispose() => monitor.Changed -= OnChanged;
    }
}
