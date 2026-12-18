using System.ComponentModel;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Ingest;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Pages.Ingest;
using Nuun.Ui;
using Nuun.Core.Localization;

namespace Nuun.Pages;

/// <summary>
/// Ingreso (ingest-flow-v1, the Mac's `IngestFlow`): Fuente y proyecto → Contenido → Destinos → Revisar → Copiar,
/// grouped on the step bar as Entrada → Flujo → Resultado. Source and content together; destinations and the plan
/// together; one primary button authorizes the plan shown and its verified cleanup. The view only shows what the
/// engine read and planned: the client never recalculates plans or cleanup. Compact (the importer) shows the same
/// steps with less around them, like the Mac's compact density.
/// </summary>
public sealed partial class IngestView
{
    readonly AppState state;
    readonly MainWindow shell;
    readonly Grid host = new();
    bool queued;
    bool subscribed;
    ScrollViewer? scroller;
    Border footerHost = new();
    IngestStage? builtStage;
    /// <summary>Which project field had the cursor before a rebuild («batch», «flow», «assign»), to give it back.</summary>
    string? focusedField;

    public UIElement Root => host;

    /// <summary>The importer: the window is not in its full mode (Mac `presentation != .full`).</summary>
    bool Compact => state.Mode != WindowMode.Full;

    public IngestView(AppState state, MainWindow shell)
    {
        this.state = state;
        this.shell = shell;
        // The card watcher opens the importer in this window.
        CardWatcher.Attach(shell);
        host.Loaded += (_, _) => Subscribe(true);
        host.Unloaded += (_, _) => Subscribe(false);
        // Space opens the preview and Esc clears the selection, unless a field has the keyboard.
        host.PreviewKeyDown += OnKey;
        Build();
    }

    void Subscribe(bool on)
    {
        if (on == subscribed) return;
        subscribed = on;
        if (on) state.PropertyChanged += OnState;
        else state.PropertyChanged -= OnState;
    }

    void OnState(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case AppState.IngestChanged: Rebuild(); break;
            case AppState.IngestInputRequested: FocusInput(); break;
        }
    }

    public void SetActive(bool active)
    {
        // The animation pauses while the window is inactive, like the Mac app.
        if (animation is not null) animation.Running = active && state.Busy;
    }

    public bool Run(string id)
    {
        switch (id)
        {
            case "ingest.previous_step":
                if (state.Busy || state.Step == IngestStep.Entry) return false;
                state.Back();
                return true;
            case "ingest.next_step": _ = PrimaryAsync(); return true;
            case "ingest.review_plan":
                if (state.Busy || state.Step == IngestStep.Result) return false;
                _ = state.ReviewAsync();
                return true;
            case "ingest.apply_plan":
                if (state.Plan is null || state.Busy || state.Step != IngestStep.Flow) return false;
                _ = ConfirmApplyAsync();
                return true;
            case "file.choose_source":
                if (state.Busy) return false;
                if (state.Step != IngestStep.Entry) state.GoTo(IngestStage.Source);
                _ = PickFolderAsync();
                return true;
            case "file.eject_sd":
                if (state.Busy) return false;
                if (state.SelectedCard is { } card) _ = state.EjectAsync(card);
                else state.Report(Loc.T("Elige una SD conectada para expulsarla."));
                return true;
            default: return false;
        }
    }

    /// <summary>The shell and the state ask for a rebuild several times per change: one build per turn.</summary>
    public void Rebuild()
    {
        if (queued) return;
        queued = true;
        host.DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, () =>
        {
            queued = false;
            Build();
        });
    }

    void Build()
    {
        // What survives a rebuild: the page's scroll on the same step and the cursor in a project field.
        var offset = builtStage == state.Stage ? scroller?.VerticalOffset : null;
        focusedField = FocusedField();
        ResetRunParts();
        projectFields.Clear();
        builtStage = state.Stage;

        var column = UI.Column(Compact ? Space.S8 : Space.S12, StepBar());
        switch (state.Step)
        {
            case IngestStep.Flow:
                if (Draft.SourceKind != "delivery") column.Children.Add(DestinationsStep());
                column.Children.Add(ReviewStep());
                break;
            case IngestStep.Result:
                column.Children.Add(RunStep());
                break;
            default:
                foreach (var part in EntryParts()) column.Children.Add(part);
                break;
        }
        footerHost = new Border { Child = Footer() };
        var page = PageScaffold.Build(column, footerHost, Compact ? 900 : 1240);
        host.Children.Clear();
        host.Children.Add(page);
        scroller = page.Children.OfType<ScrollViewer>().FirstOrDefault();
        if (offset is { } y && scroller is { } scroll)
            host.DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, () => scroll.ChangeView(null, y, null, true));
        if (focusedField is { } key && projectFields.TryGetValue(key, out var field))
            host.DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, () =>
            {
                field.Focus(FocusState.Programmatic);
                field.SelectionStart = field.Text.Length;
            });
        UpdateProgress();
    }

    IngestDraft Draft => state.Draft;

    /// <summary>Project fields on screen, by role, so a rebuild can give the cursor back.</summary>
    readonly Dictionary<string, TextBox> projectFields = [];

    string? FocusedField()
    {
        if (host.XamlRoot is null) return null;
        var focused = FocusManager.GetFocusedElement(host.XamlRoot);
        return projectFields.FirstOrDefault(f => ReferenceEquals(f.Value, focused)).Key;
    }

    /// <summary>The cursor goes where the next step needs it: the source, then the project (Mac `ingestInputRequest`).</summary>
    void FocusInput()
    {
        if (state.Source is null) { sourceExpanded = true; Rebuild(); return; }
        if (state.ProjectIsReady && !Draft.Units.Any(u => u.NeedsCameraReview)) return;
        if (Draft.Units.Any(u => u.NeedsCameraReview))
        {
            Draft.TypeFilter = "dji";
            Rebuild();
            return;
        }
        var key = projectFields.ContainsKey("batch") ? "batch" : projectFields.ContainsKey("flow") ? "flow" : null;
        if (key is null) { sourceExpanded = true; focusedField = "batch"; Rebuild(); return; }
        projectFields[key].Focus(FocusState.Programmatic);
    }

    // ---------- Step bar (Mac `StepBar`) ----------

    UIElement StepBar()
    {
        var steps = new (IngestStep Step, string Title, string Glyph)[]
        {
            (IngestStep.Entry, Loc.T("Entrada"), Glyphs.Ingest), (IngestStep.Flow, Loc.T("Flujo"), Glyphs.Disk), (IngestStep.Result, Loc.T("Resultado"), Glyphs.Play),
        };
        var row = UI.Row(Space.S4);
        for (var i = 0; i < steps.Length; i++)
        {
            var (step, title, glyph) = steps[i];
            var current = state.Step == step;
            var done = state.StepDone(step) && !current;
            var toggle = UI.Toggle(title, current, () => state.Go(step), done ? Glyphs.Check : glyph);
            toggle.IsEnabled = step switch
            {
                IngestStep.Flow => !state.Busy && state.CanEnterFlow,
                IngestStep.Result => state.LastResult is not null || state.Busy || state.Progress is not null,
                _ => !state.Busy,
            };
            AutomationProperties.SetName(toggle, done ? Loc.F("Paso {0} de {1}: {2}, hecho", i + 1, steps.Length, title) : Loc.F("Paso {0} de {1}: {2}", i + 1, steps.Length, title));
            row.Children.Add(toggle);
            if (i < steps.Length - 1) row.Children.Add(UI.Icon("\uE76C", 10, "muted"));
        }
        var bar = UI.Surface(SurfaceKind.Group, row, Space.S4);
        bar.HorizontalAlignment = HorizontalAlignment.Center;
        bar.Margin = new Thickness(0, Space.S4, 0, Space.S4);
        return bar;
    }

    // ---------- Footer (Mac `IngestFooter`) ----------

    UIElement Footer()
    {
        var status = state.Message;
        if (!state.Busy && state.Stage is IngestStage.Source or IngestStage.Content or IngestStage.Destinations
            && state.PlanBlockers.FirstOrDefault() is { } blocker)
            status += "\n" + blocker;
        var buttons = new List<UIElement>();
        switch (state.Stage)
        {
            case IngestStage.Source or IngestStage.Content:
                buttons.Add(Enabled(UI.Button(Loc.T("Cerrar"), Close), !state.Busy));
                buttons.Add(Enabled(UI.Button(Loc.T("Continuar al flujo"), state.Next, prominent: state.CanAdvance, glyph: "\uE72A", shortcut: "ingest.next_step"),
                    !state.Busy && !state.DiscoveryLoading));
                break;
            case IngestStage.Destinations or IngestStage.Review:
                buttons.Add(Enabled(UI.Button(Loc.T("Atrás"), state.Back, shortcut: "ingest.previous_step"), !state.Busy));
                if (state.Plan is { } plan)
                    buttons.Add(Enabled(UI.Button(PrimaryLabel(plan) + "…", () => _ = ConfirmApplyAsync(), prominent: state.CanAdvance, glyph: "\uE768",
                        shortcut: "ingest.apply_plan"), state.CanAdvance));
                else
                    buttons.Add(Enabled(UI.Button(Loc.T("Preparar plan"), state.Next, prominent: state.CanAdvance, glyph: "\uE9D5", shortcut: "ingest.review_plan"),
                        !state.Busy && !state.DiscoveryLoading && !state.Planning));
                break;
            default:
                if (state.LastResult is not null)
                {
                    buttons.Add(UI.Button(Loc.T("Cerrar"), Close));
                    // The shell follows the step change to Entrada; leave after it, or it would bring the window back here.
                    buttons.Add(UI.Button(Loc.T("Terminar"), () =>
                    {
                        state.NewIngest();
                        host.DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, Close);
                    }, prominent: true, glyph: Glyphs.Check));
                }
                else if (state.Busy) buttons.Add(UI.Button(Loc.T("Cancelar"), state.Cancel, shortcut: "ingest.cancel"));
                else buttons.Add(UI.Button(Loc.T("Nueva ingesta"), state.NewIngest, prominent: true, shortcut: "file.new_ingest"));
                break;
        }
        var footer = PageScaffold.Footer(status, [.. buttons]);
        if (state.Busy || state.Planning)
        {
            var ring = new ProgressRing { IsActive = true, Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center };
            return UI.Columns((ring, GridLength.Auto), (footer, new GridLength(1, GridUnitType.Star)));
        }
        return footer;
    }

    /// <summary>Typing changes what the footer allows; only the footer is drawn again, the field keeps the keyboard.</summary>
    void RefreshFooter() => footerHost.Child = Footer();

    static NuButton Enabled(NuButton button, bool enabled)
    {
        button.IsEnabled = enabled;
        return button;
    }

    static string PrimaryLabel(PlanPreview plan) => plan.Raw is null
        ? plan.ReleasesSource ? Loc.T("Respaldar y liberar origen") : Loc.T("Respaldar y conservar origen")
        : IngestText.Primary(plan.Raw);

    /// <summary>«Cerrar»: the importer goes back to the full window; the full window goes to Inicio.</summary>
    void Close()
    {
        if (state.Busy) return;
        if (state.Mode != WindowMode.Full) shell.SetMode(WindowMode.Full);
        shell.Navigate("home");
    }

    /// <summary>The footer's primary action and its shortcut (Mac `nextStep`).</summary>
    async Task PrimaryAsync()
    {
        if (state.Busy) return;
        if (state.Stage is IngestStage.Destinations or IngestStage.Review && state.Plan is not null) await ConfirmApplyAsync();
        else if (state.Stage == IngestStage.Run) state.NewIngest();
        else state.Next();
    }

    /// <summary>
    /// «Ejecutar…»: what the plan copies, where, and what happens to the source, confirmed in a sheet. The engine
    /// copies, verifies every destination and only then cleans; the dialog states the same.
    /// </summary>
    async Task ConfirmApplyAsync()
    {
        if (state.Plan is not { } plan || state.Busy || host.XamlRoot is null) return;
        var releases = plan.Raw is null ? plan.ReleasesSource : IngestText.Releases(plan.Raw);
        var archive = state.VolumeNamed(state.Archive)?.Name ?? state.Archive ?? Loc.T("el respaldo");
        var work = plan.Raw is { } raw && J.S(raw, "work_id") is { Length: > 0 } workId ? state.VolumeNamed(workId)?.Name ?? workId : null;
        var cleanup = plan.Raw is { } document ? IngestText.Cleanup(document)
            : releases ? Loc.T("La SD se limpia después de verificar.") : Loc.T("El origen se conserva.");
        var destinations = work is null
            ? Loc.F("{0} archivos · {1} a {2}.", plan.Files, Presentation.Bytes(plan.Bytes), archive)
            : Loc.F("{0} archivos · {1} a {2} y {3} para editar.", plan.Files, Presentation.Bytes(plan.Bytes), archive, work);
        var message = destinations + "\n\n" + Loc.F("Cada archivo se copia y se verifica en cada destino. {0}", cleanup) +
            "\n\n" + Loc.T("Cancelar se detiene en un punto recuperable y lo verificado se conserva.");
        if (!await SkinDialog.ConfirmAsync(host.XamlRoot, PrimaryLabel(plan), message, Loc.T("Ejecutar"), destructive: releases)) return;
        await state.ApplyAsync();
    }

    void OnKey(object sender, KeyRoutedEventArgs e)
    {
        if (state.Step != IngestStep.Entry || host.XamlRoot is null) return;
        var focused = FocusManager.GetFocusedElement(host.XamlRoot);
        if (focused is TextBox or ComboBox or AutoSuggestBox or PasswordBox) return;
        switch (e.Key)
        {
            case Windows.System.VirtualKey.Space:
                if ((Draft.Anchor ?? Draft.Selection.FirstOrDefault()) is { } id && Draft.Units.FirstOrDefault(u => u.Id == id) is { } unit)
                {
                    e.Handled = true;
                    _ = PreviewAsync(unit);
                }
                break;
            case Windows.System.VirtualKey.Escape when Draft.Selection.Count > 0:
                e.Handled = true;
                Draft.Selection.Clear();
                Draft.Anchor = null;
                RefreshSelection();
                break;
        }
    }

    async Task PickFolderAsync()
    {
        var picker = new Windows.Storage.Pickers.FolderPicker { SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.ComputerFolder };
        picker.FileTypeFilter.Add("*");
        // Unpackaged WinUI: the picker needs its owner window.
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(shell));
        if (await picker.PickSingleFolderAsync() is { } folder) state.UseFolder(folder.Path);
    }

    static TextBlock Wrap(TextBlock text)
    {
        text.TextWrapping = TextWrapping.Wrap;
        return text;
    }

    static TextBlock Trim(TextBlock text)
    {
        text.TextTrimming = TextTrimming.CharacterEllipsis;
        text.MaxLines = 1;
        return text;
    }

    static Microsoft.UI.Xaml.Media.Brush Brush(string role) => ThemeService.Current.Brush(role);
}
