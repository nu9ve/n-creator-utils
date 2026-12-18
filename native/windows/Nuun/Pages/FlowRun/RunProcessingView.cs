using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Shell;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages.FlowRun;

/// <summary>
/// The 4:3 `processing` window while «Poner al día» applies (Mac FlowRunProcessing): «Paso N de M: título», the file in
/// hand, one bar for the whole run, «Paso X % · N de M archivos» and «Total X %», then «Detalles» (the window grows
/// down with the steps and the log), «Vista grande» and «Detener». It reads only the run's record.
/// </summary>
public sealed class RunProcessingView
{
    readonly MainWindow shell;
    readonly Grid host = new();
    readonly TextBlock title = UI.Text("", TextRole.Heading, 17);
    readonly TextBlock file = UI.Text("", TextRole.Muted, 12);
    readonly ProgressBar bar = UI.Meter(0, "Progreso total", "info");
    readonly TextBlock step = UI.Text("", TextRole.Mono, 11);
    readonly TextBlock total = UI.Text("", TextRole.Mono, 11);
    readonly Border details = new();
    readonly StackPanel buttons = UI.Row(Space.S8);
    readonly NuToggle detailsToggle;
    bool showDetails;

    public UIElement Root => host;

    public RunProcessingView(MainWindow shell, bool showDetails)
    {
        this.shell = shell;
        this.showDetails = showDetails;
        foreach (var text in new[] { title, file, step, total })
        {
            text.HorizontalAlignment = HorizontalAlignment.Center;
            text.TextAlignment = TextAlignment.Center;
        }
        title.TextWrapping = TextWrapping.Wrap;
        file.TextTrimming = TextTrimming.CharacterEllipsis;
        file.TextWrapping = TextWrapping.NoWrap;
        bar.Height = 8;
        detailsToggle = UI.Toggle(showDetails ? Loc.T("Ocultar detalles") : Loc.T("Detalles"), showDetails, () => { }, Glyphs.Details);
        detailsToggle.Click += (_, _) =>
        {
            this.showDetails = detailsToggle.IsChecked == true;
            detailsToggle.Content = this.showDetails ? Loc.T("Ocultar detalles") : Loc.T("Detalles");
            shell.SetProcessingDetails(this.showDetails);
            Update();
        };
        buttons.HorizontalAlignment = HorizontalAlignment.Center;

        host.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        host.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        host.Padding = new Thickness(Space.S16, Space.S12, Space.S16, Space.S16);
        host.Children.Add(UI.Column(Space.S8, title, file, bar, step, total, buttons));
        Grid.SetRow(details, 1);
        details.Margin = new Thickness(0, Space.S12, 0, 0);
        host.Children.Add(details);

        void OnChange() => host.DispatcherQueue.TryEnqueue(Update);
        host.Loaded += (_, _) => { CatchUpState.Changed += OnChange; CatchUpState.Progressed += OnChange; };
        host.Unloaded += (_, _) => { CatchUpState.Changed -= OnChange; CatchUpState.Progressed -= OnChange; };
        Update();
    }

    public void Update()
    {
        if (CatchUpState.Run is not { } run) return;
        var several = ActionRun.Shown(run.Position, run.Count);
        title.Text = run.Stage switch
        {
            RunStage.Result => Loc.T("Terminado"),
            _ when run.CurrentTitle.Length == 0 => Loc.T("Preparando…"),
            _ => several ? Loc.F("Paso {0} de {1}: {2}", run.Position, run.Count, run.CurrentTitle) : run.CurrentTitle,
        };
        file.Text = run.Record.Current ?? (run.Stopping ? Loc.T("Deteniendo en un punto recuperable…") : run.Record.StageText);
        var fraction = run.Overall;
        bar.IsIndeterminate = fraction is null && run.Stage == RunStage.Applying;
        bar.Value = fraction ?? 0;
        var percent = ActionRun.Percent(fraction ?? 0);
        AutomationProperties.SetName(bar, Loc.F("Progreso total {0} %", percent));
        step.Text = run.Record.Line(several);
        total.Text = several ? Loc.F("Total {0}\u00A0%", percent) : "";
        total.Visibility = several ? Visibility.Visible : Visibility.Collapsed;

        buttons.Children.Clear();
        buttons.Children.Add(detailsToggle);
        buttons.Children.Add(UI.Button(Loc.T("Vista grande"), () => { shell.SetMode(WindowMode.Full); shell.Navigate("ingest"); }, glyph: Glyphs.ToFull));
        buttons.Children.Add(FlowRunView.StopButton(run));

        if (!showDetails) { details.Child = null; details.Visibility = Visibility.Collapsed; return; }
        details.Visibility = Visibility.Visible;
        var column = UI.Column(Space.S8, FlowRunView.Trail(run));
        if (FlowRunView.Log(run) is { } log) column.Children.Add(UI.Section(Loc.T("Registro"), log));
        details.Child = new ScrollViewer { Content = column };
    }
}
