using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.CatchUp;
using Nuun.Core.Library;
using Nuun.Core.Shell;
using Nuun.Pages.Library;
using Nuun.Ui;

namespace Nuun.Pages.FlowRun;

/// <summary>
/// The run of «Poner al día» in Ingreso (Mac FlowRunView): the stages on top (Elegir · Revisar · Aplicar · Resultado),
/// then one thing at a time: the list of steps with what each will do, a step's own page («Paso 3 de 7») with its
/// options and written effects, the progress while it applies, and what each step ended as. The page rebuilds itself
/// when <see cref="CatchUpState.Changed"/> fires, and only while it is on screen.
/// </summary>
public static class FlowRunView
{
    public static UIElement Build(AppState state, MainWindow shell)
    {
        var host = new Border();
        void Rebuild() => host.Child = Content(state, shell);
        void OnChanged() => host.DispatcherQueue.TryEnqueue(Rebuild);
        void OnProgress() => host.DispatcherQueue.TryEnqueue(() => { if (CatchUpState.Run?.Stage == RunStage.Applying) Rebuild(); });
        host.Loaded += (_, _) => { CatchUpState.Changed += OnChanged; CatchUpState.Progressed += OnProgress; };
        host.Unloaded += (_, _) => { CatchUpState.Changed -= OnChanged; CatchUpState.Progressed -= OnProgress; };
        Rebuild();
        return host;
    }

    static UIElement Content(AppState state, MainWindow shell)
    {
        if (CatchUpState.Run is not { } run)
            return PageScaffold.Build(EmptyState.Build(Glyphs.CatchUp, "No hay un recorrido abierto. «Poner al día» se abre desde Inicio."));
        var column = UI.Column(Space.S12);
        column.Children.Add(PageHeader.Build(run.Title, Subtitle(run)));
        column.Children.Add(Stages(run));
        if (run.Failure is { } failure && run.Stage != RunStage.Applying)
            column.Children.Add(Banner.Build(run.Stage == RunStage.Result ? BannerTone.Warning : BannerTone.Danger, failure));
        if (CatchUpState.Error is { } error) column.Children.Add(Banner.Build(BannerTone.Danger, error));

        UIElement footer;
        switch (run.Stage)
        {
            case RunStage.Applying:
                column.Children.Add(Applying(run));
                footer = ActionFooter.Build(StopButton(run));
                break;
            case RunStage.Result:
                column.Children.Add(Result(run));
                footer = ActionFooter.Build(
                    UI.Button("Ver actividad", () => shell.ShowLibrary("activity"), glyph: Glyphs.Snapshots),
                    UI.Button("Volver a Inicio", () => { CatchUpState.End(); shell.Navigate("home"); }, prominent: true, glyph: Glyphs.Home));
                break;
            default:
                if (run.Focus is { } focus && CatchUpState.StepItems().FirstOrDefault(i => i.Id == focus) is { } item)
                {
                    column.Children.Add(StepPage(state, shell, item));
                    footer = StepFooter(state, shell, item);
                }
                else
                {
                    column.Children.Add(ReviewList(state, shell));
                    footer = ReviewFooter(state, shell);
                }
                break;
        }
        return LibraryKit.Page(column, footer);
    }

    static string Subtitle(CatchUpRun run) => run.Stage switch
    {
        RunStage.Applying => "Aplicando lo revisado. Puedes detenerlo en un punto recuperable.",
        RunStage.Result => "Lo que hizo cada paso. Nada que no se aplicó se movió.",
        _ => "Revisa cada paso; nada se mueve hasta «Aplicar».",
    };

    /// <summary>Elegir · Revisar · Aplicar · Resultado, the current one marked.</summary>
    static UIElement Stages(CatchUpRun run)
    {
        var current = run.Choosing is not null ? 0 : run.Stage switch { RunStage.Applying => 2, RunStage.Result => 3, _ => 1 };
        string[] names = ["Elegir", "Revisar", "Aplicar", "Resultado"];
        var row = UI.Row(Space.S4);
        for (var i = 0; i < names.Length; i++)
        {
            if (i > 0) row.Children.Add(UI.Text("·", TextRole.Muted));
            var badge = UI.Badge(names[i], i == current ? SurfaceKind.PillSelected : i < current ? SurfaceKind.Pill : SurfaceKind.Well);
            AutomationProperties.SetName(badge, i == current ? $"{names[i]}, etapa actual" : names[i]);
            row.Children.Add(badge);
        }
        AutomationProperties.SetName(row, "Etapas del recorrido");
        return row;
    }

    // =====================================================================================================
    // Revisar: the list
    // =====================================================================================================

    static UIElement ReviewList(AppState state, MainWindow shell)
    {
        var column = UI.Column(Space.S12);
        var steps = CatchUpState.StepItems();
        if (steps.Count == 0)
            column.Children.Add(EmptyState.Build(Glyphs.Check, "El recorrido no tiene pasos. Agrega uno de «Otros pendientes» o vuelve a Inicio."));
        else
        {
            var list = UI.Column(Space.S8);
            var all = CatchUpState.Steps();
            for (var i = 0; i < steps.Count; i++) list.Children.Add(StepRow(state, shell, steps[i], i + 1, all.Count));
            column.Children.Add(SectionHeader.Build("Pasos", steps.Count));
            column.Children.Add(list);
        }
        if (CatchUpState.Run?.Review is { } review) column.Children.Add(Volumes(review));

        var others = CatchUpState.Others();
        if (others.Count > 0)
        {
            var list = UI.Column(Space.S4);
            foreach (var item in others) list.Children.Add(OtherRow(state, item));
            column.Children.Add(SectionHeader.Build("Otros pendientes", others.Count));
            column.Children.Add(list);
        }
        return column;
    }

    static UIElement StepRow(AppState state, MainWindow shell, CatchUpItem item, int index, int count)
    {
        var stepState = CatchUpState.StepStateOf(item);
        var text = UI.Column(2,
            UI.Text($"{index}. {item.Title}", TextRole.Body),
            UI.Text(item.Detail, TextRole.Muted, 12),
            UI.Colored(StateText(item, stepState), StateRole(stepState), 12));
        if (CatchUpState.Outcomes.TryGetValue(item.Id, out var outcome) && outcome.Length > 0)
            text.Children.Add(UI.Colored(outcome, "danger", 12));
        foreach (var child in text.Children.OfType<TextBlock>()) child.TextWrapping = TextWrapping.Wrap;

        var actions = UI.Row(Space.S4);
        if (stepState == StepState.Loading) actions.Children.Add(LibraryKit.Spinner());
        if (item.Fixable) actions.Children.Add(UI.Button("Elegir carpeta en Flujos", () => shell.Navigate("flows")));
        else if (item.Blocked is null && stepState != StepState.Outside)
            actions.Children.Add(UI.Button("Abrir", () => CatchUpState.OpenStep(item.Id), glyph: Glyphs.Details));
        else if (stepState == StepState.Outside)
            actions.Children.Add(UI.Button(item.Action == StepAction.Suite ? "Copiar al otro disco…" : item.Label, () => CatchUpState.Prepare(state, shell, item)));
        actions.Children.Add(LibraryKit.IconButton(Glyphs.Cancel, $"Quitar «{item.Title}» del recorrido",
            () => _ = CatchUpState.SetIncludedAsync(state, item, false)));

        var row = UI.Columns(
            (UI.Icon(item.Glyph, 18, StateRole(stepState)), new GridLength(32)),
            (text, new GridLength(1, GridUnitType.Star)),
            (actions, GridLength.Auto));
        row.ColumnSpacing = Space.S8;
        var surface = UI.Surface(SurfaceKind.Card, row, Space.S12);
        AutomationProperties.SetName(surface, $"Paso {index} de {count}: {item.Title}, {StateText(item, stepState)}");
        return surface;
    }

    static UIElement OtherRow(AppState state, CatchUpItem item)
    {
        var text = UI.Column(0, UI.Text(item.Title), UI.Text(item.Blocked ?? item.Detail, TextRole.Muted, 12));
        var add = UI.Button("Agregar", () => _ = CatchUpState.SetIncludedAsync(state, item, true), glyph: Glyphs.Add);
        add.IsEnabled = item.Blocked is null;
        AutomationProperties.SetName(add, $"Agregar «{item.Title}» al recorrido");
        var row = UI.Columns((UI.Icon(item.Glyph, 16, "muted"), new GridLength(28)), (text, new GridLength(1, GridUnitType.Star)), (add, GridLength.Auto));
        row.ColumnSpacing = Space.S8;
        return UI.Surface(SurfaceKind.Well, row, Space.S8);
    }

    /// <summary>The engine's review of the plans together: what each disk receives and what it keeps free.</summary>
    static UIElement Volumes(JsonNode review)
    {
        var column = UI.Column(Space.S4);
        foreach (var volume in J.Arr(review, "volumes"))
        {
            var fits = J.OptionalBool(volume, "fits") != false;
            var copy = (long)J.D(volume, "copy_bytes");
            var release = (long)J.D(volume, "release_bytes");
            var free = J.IsNull(volume, "estimated_free") ? (long?)null : (long)J.D(volume, "estimated_free");
            var parts = new List<string> { $"recibe {Presentation.Bytes(copy)}" };
            if (release > 0) parts.Add($"libera {Presentation.Bytes(release)}");
            parts.Add(free is null ? "espacio libre desconocido" : $"quedan {Presentation.Bytes(free)} libres");
            var line = UI.Row(Space.S8,
                UI.Icon(fits ? Glyphs.Disk : Glyphs.DiskOff, 14, fits ? "success" : "danger"),
                UI.Text(J.S(volume, "name"), TextRole.Body),
                UI.Colored(string.Join(" · ", parts) + (fits ? "" : " · no cabe"), fits ? "muted" : "danger", 12));
            column.Children.Add(line);
        }
        foreach (var stale in J.Arr(review, "stale"))
            column.Children.Add(UI.Colored($"{J.S(stale, "source")}: el plan quedó viejo y se prepara de nuevo.", "warning", 12));
        return column.Children.Count == 0 ? new Border() : UI.Section("Discos", column);
    }

    static UIElement ReviewFooter(AppState state, MainWindow shell)
    {
        var steps = CatchUpState.Steps();
        var gate = FlowRunGate.Primary(steps);
        var back = UI.Button("Volver a Inicio", () => { CatchUpState.End(); shell.Navigate("home"); });
        NuButton primary = gate switch
        {
            GatePrimary.Visit visit => UI.Button($"Revisar paso a paso · faltan {visit.Remaining}", CatchUpState.StartVisit, prominent: true, glyph: Glyphs.Play),
            GatePrimary.Apply apply => UI.Button($"Aplicar ({apply.Count})", () => _ = CatchUpState.ApplyAsync(state, shell), prominent: true, glyph: Glyphs.Check),
            GatePrimary.Wait => UI.Button("Preparando…", null, prominent: true),
            _ => UI.Button("Nada que aplicar", null, prominent: true),
        };
        primary.IsEnabled = gate is GatePrimary.Visit or GatePrimary.Apply && !CatchUpState.Updating;
        var status = gate switch
        {
            GatePrimary.Visit visit => $"{visit.Remaining} pasos necesitan tu revisión antes de aplicar.",
            GatePrimary.Apply apply => $"{apply.Count} pasos listos. Nada se mueve hasta «Aplicar».",
            GatePrimary.Wait => "Preparando los planes; nada se mueve todavía.",
            _ => "Ningún paso puede aplicarse desde aquí.",
        };
        return ActionFooter.Build(PageScaffold.Footer(status, back, primary));
    }

    // =====================================================================================================
    // Revisar: a step's page («Paso 3 de 7»)
    // =====================================================================================================

    static UIElement StepPage(AppState state, MainWindow shell, CatchUpItem item)
    {
        var steps = CatchUpState.Steps();
        var stepState = CatchUpState.StepStateOf(item);
        var column = UI.Column(Space.S12);
        if (FlowRunGate.Position(item.Id, steps) is { } place)
            column.Children.Add(UI.Colored($"Paso {place.Index} de {place.Count}", "accentText", 13, strong: true));
        column.Children.Add(UI.Row(Space.S8, UI.Icon(item.Glyph, 22, "accentText"), UI.Text(item.Title, TextRole.Heading, 18)));
        var detail = UI.Text(item.Detail, TextRole.Muted);
        detail.TextWrapping = TextWrapping.Wrap;
        column.Children.Add(detail);

        if (item.Blocked is { } blocked) column.Children.Add(Banner.Build(BannerTone.Warning, blocked));
        if (CatchUpState.Outcomes.TryGetValue(item.Id, out var outcome) && outcome.Length > 0)
            column.Children.Add(Banner.Build(BannerTone.Danger, outcome));

        var options = Options(state, item);
        if (options is not null) column.Children.Add(UI.Section("Opciones", options));
        column.Children.Add(UI.Section("Qué hará", Effects(item, stepState)));

        var note = UI.Text(FlowRunGate.Note(stepState), TextRole.Muted, 12);
        note.TextWrapping = TextWrapping.Wrap;
        column.Children.Add(note);
        return column;
    }

    /// <summary>A step's options: the finals' «Conservar la copia de edición» (changing it plans again).</summary>
    static UIElement? Options(AppState state, CatchUpItem item)
    {
        if (item.Action == StepAction.Closure) return ClosureOptions(state, item);
        if (item.Action != StepAction.Finals || item.Blocked is not null || CatchUpState.Run is not { } run) return null;
        var keep = run.FinalsKeep.GetValueOrDefault(item.Id);
        var toggle = new ToggleSwitch
        {
            IsOn = keep, OnContent = "Conservar la copia de edición", OffContent = "Liberar la copia de edición al respaldar",
            IsEnabled = !run.Loading.Contains(item.Id),
        };
        toggle.Toggled += (_, _) => { if (toggle.IsOn != keep) CatchUpState.ToggleKeep(state, item); };
        AutomationProperties.SetName(toggle, "Conservar la copia de edición");
        return toggle;
    }

    /// <summary>
    /// A closeout's options (Mac flowRunOptions `.closure`): «Ya son todas las entregas» and «Completar y liberar».
    /// Retiring a Clipper edit is not offered: on Windows the engine closes a project only without Clipper.
    /// </summary>
    static UIElement? ClosureOptions(AppState state, CatchUpItem item)
    {
        if (item.Blocked is not null || CatchUpState.Run is not { } run || !run.ClosureChoices.TryGetValue(item.Id, out var choice)) return null;
        var idle = !run.Loading.Contains(item.Id);
        var column = UI.Column(Space.S4);
        void Add(ClosureDefaults.Option option, string title)
        {
            var on = ClosureDefaults.IsOn(option, choice);
            var toggle = new ToggleSwitch
            {
                IsOn = on, OnContent = title, OffContent = title,
                IsEnabled = idle && ClosureDefaults.Enabled(option, choice),
            };
            toggle.Toggled += (_, _) => { if (toggle.IsOn != on) CatchUpState.ToggleClosure(state, item, option); };
            AutomationProperties.SetName(toggle, title);
            column.Children.Add(toggle);
        }
        Add(ClosureDefaults.Option.NoMore, "Ya son todas las entregas");
        Add(ClosureDefaults.Option.Release, "Completar y liberar (si no, sólo respaldar)");
        var finals = UI.Text($"{choice.Finals.Count} entregas elegidas · requisitos: {(choice.Required.Count == 0 ? "ninguno" : string.Join(", ", choice.Required.Select(RoleLabel)))}",
            TextRole.Muted, 12);
        finals.TextWrapping = TextWrapping.Wrap;
        column.Children.Add(finals);
        return column;
    }

    static string RoleLabel(string role) => role switch
    {
        "horizontal" => "Horizontal",
        "vertical" => "Vertical",
        "thumbnail" => "Thumbnail",
        "auxiliary" => "Auxiliar",
        _ => role,
    };

    /// <summary>What a closeout's reviewed plan does (Mac ProjectClosureSheet.review), written from the plan.</summary>
    static void ClosureEffects(JsonNode plan, Action<string, string> line)
    {
        var entries = J.Arr(plan, "entries");
        var completed = J.S(plan, "state") == "completed";
        long Size(IEnumerable<JsonNode?> list) => (long)list.Sum(e => J.D(e, "stamp", "size"));
        if (J.B(plan, "closure_backup_only"))
            line("Sólo respalda las entregas elegidas: las copias de edición siguen en su sitio.", "muted");
        else if (J.OptionalBool(plan, "closure_finish") == false)
            line("Sólo se respaldan y retiran los finales publicados elegidos. Los raws y los intermedios se conservan.", "muted");
        else
            line("Se verifican las fuentes y entregas en el respaldo. Los finales pendientes de publicar conservan su copia de edición.", "muted");
        var finals = J.Arr(plan, "closure_finals").Where(f => J.S(f, "role") != "source").ToList();
        if (finals.Count > 0) line($"{finals.Count} entregas van al respaldo o ya están en él.", "ink");
        foreach (var (category, label, role, verb) in new[]
                 {
                     ("final", "Entregas", "warning", "retira su copia de edición"),
                     ("raw", "Copias raw", "warning", "libera la copia de edición"),
                     ("intermediate", "Intermedios", "danger", "se descartan sin respaldo"),
                 })
        {
            var group = entries.Where(e => J.S(e, "category") == category).ToList();
            if (group.Count == 0) continue;
            line(completed ? $"{label}: {group.Count} archivos retirados ({Presentation.Bytes(Size(group))})."
                : $"{label}: {group.Count} archivos · {Presentation.Bytes(Size(group))} · {verb}.", completed ? "success" : role);
        }
        if (entries.Count == 0) line(completed ? "No había archivos que retirar." : "Sin archivos para retirar.", "muted");
        foreach (var blocker in J.Arr(plan, "consumers", "blockers"))
            line(blocker?.ToString() ?? "", "warning");
        if (J.Arr(plan, "consumers", "relinks").Count > 0)
            line("Clipper se reenlaza a las copias verificadas durante esta operación; sus colas deben estar libres.", "muted");
        foreach (var kept in J.Arr(plan, "preserved").Take(5))
            line("Se conserva: " + (kept?.ToString() ?? ""), "muted");
        if (J.S(plan, "metadata_backup_error") is { Length: > 0 } backupError) line(backupError, "warning");
        if (completed && J.S(plan, "metadata_backup", "path") is { Length: > 0 } receipt)
            line($"Recibo: respaldo del catálogo en {receipt}.json", "muted");
        if (!completed && entries.Any(e => J.S(e, "category") == "intermediate"))
            line("Al completar se descartan los intermedios de la lista, sin respaldo. Revisa que ninguna otra edición los necesite.", "muted");
    }

    /// <summary>What the step will do, written from its plan (never computed here).</summary>
    static UIElement Effects(CatchUpItem item, StepState stepState)
    {
        var column = UI.Column(Space.S4);
        void Line(string text, string role = "ink")
        {
            var line = UI.Colored("• " + text, role, 13);
            line.TextWrapping = TextWrapping.Wrap;
            column.Children.Add(line);
        }
        var plan = CatchUpState.Plans.GetValueOrDefault(item.Id);
        if (item.Quick)
        {
            foreach (var step in CatchUpState.ConversationUpdates(item.Payload))
                Line($"Actualiza la copia de trabajo en «{J.S(step, "destination", "label")}» ({J.Arr(step, "collections").Count} colecciones).");
            if (CatchUpState.ConversationBackup(item.Payload)) Line("Respalda las conversaciones ahora en el archivo.");
        }
        else if (item.Action == StepAction.Closure && CatchUpState.ClosurePlan(item.Id) is { } closure)
        {
            ClosureEffects(closure, (text, role) => Line(text, role));
        }
        else if (plan is not null)
        {
            if (J.S(plan, "source") is { Length: > 0 } source) Line($"Origen: {source}");
            var files = J.Arr(plan, "files").Count;
            if (files > 0) Line($"{files} archivos en el plan.");
            if (J.S(plan, "work_decision") is { Length: > 0 } work) Line(work == "skipped" ? "Sin copia de edición." : "Copia de edición en el disco de trabajo.");
            Line(J.B(plan, "cleanup") ? "Al verificar, libera el origen (se pide confirmación en este paso)." : "No borra nada del origen.",
                J.B(plan, "cleanup") ? "warning" : "muted");
            if (CatchUpState.Run?.Review is { } review)
            {
                var id = J.S(plan, "id");
                if (J.Arr(review, "plans").FirstOrDefault(p => J.S(p, "id") == id) is { } reviewed && J.S(reviewed, "kind") is { Length: > 0 } kind)
                    Line($"Revisado por el motor: {kind}.", "muted");
            }
        }
        else
        {
            Line(stepState switch
            {
                StepState.Loading => "Preparando su plan…",
                StepState.NeedsPreparing => item.Action switch
                {
                    StepAction.Card or StepAction.Stalker or StepAction.Plan => "Se elige en Ingreso: «Avanzar» abre la fuente y «Agregar al recorrido» trae su plan aquí.",
                    StepAction.Work => "Lee las copias pendientes y prepara su plan al disco de trabajo.",
                    _ => "Necesita un plan antes de aplicar.",
                },
                StepState.Outside => item.Action == StepAction.Job ? "Se atiende en Biblioteca → Actividad." : "Se copia en «Copiar al otro disco», en Biblioteca → Discos.",
                StepState.Blocked => item.Blocked ?? "No se puede preparar desde aquí.",
                _ => "Sin plan todavía.",
            }, "muted");
        }
        return column;
    }

    static UIElement StepFooter(AppState state, MainWindow shell, CatchUpItem item)
    {
        var stepState = CatchUpState.StepStateOf(item);
        var back = UI.Button("Volver", CatchUpState.Back);
        var remove = UI.Button("Quitar del recorrido", () => _ = CatchUpState.SetIncludedAsync(state, item, false), glyph: Glyphs.Cancel);
        var skip = UI.Button("Saltar este", () => CatchUpState.Skip(state));
        var advance = stepState switch
        {
            StepState.NeedsPreparing => UI.Button(item.Action is StepAction.Card or StepAction.Stalker or StepAction.Plan ? "Elegir en Ingreso" : $"Preparar «{item.Title}»",
                () => CatchUpState.Advance(state, shell), prominent: true),
            StepState.ToConfirm => UI.Button("Confirmar y seguir", () => CatchUpState.Advance(state, shell), prominent: true, glyph: Glyphs.Check),
            StepState.Loading => UI.Button("Preparando…", null, prominent: true),
            StepState.Ready => UI.Button("Avanzar", () => CatchUpState.Advance(state, shell), prominent: true),
            _ => UI.Button("Avanzar", () => CatchUpState.Skip(state), prominent: true),
        };
        advance.IsEnabled = stepState != StepState.Loading && !CatchUpState.Updating;
        return ActionFooter.Build(PageScaffold.Footer(FlowRunGate.Note(stepState), back, remove, skip, advance));
    }

    // =====================================================================================================
    // Aplicar and Resultado
    // =====================================================================================================

    /// <summary>The progress in the page itself, when the window stayed large (maximized or full screen).</summary>
    static UIElement Applying(CatchUpRun run)
    {
        var column = UI.Column(Space.S8);
        var title = ActionRun.Shown(run.Position, run.Count) ? $"Paso {run.Position} de {run.Count}: {run.CurrentTitle}" : run.CurrentTitle;
        column.Children.Add(UI.Text(title.Length > 0 ? title : "Preparando…", TextRole.Heading, 17));
        if (run.Record.Current is { Length: > 0 } current) column.Children.Add(UI.Text(current, TextRole.Muted, 12));
        var fraction = run.Overall;
        var bar = UI.Meter(fraction ?? 0, $"Progreso total {ActionRun.Percent(fraction ?? 0)} %", "info");
        bar.IsIndeterminate = fraction is null;
        bar.Height = 8;
        column.Children.Add(bar);
        column.Children.Add(UI.Text(run.Record.Line(ActionRun.Shown(run.Position, run.Count)), TextRole.Mono, 11));
        column.Children.Add(Trail(run));
        var log = Log(run);
        if (log is not null) column.Children.Add(UI.Section("Registro", log));
        return column;
    }

    /// <summary>Pasos: each step with a mark for done, running or waiting.</summary>
    internal static UIElement Trail(CatchUpRun run)
    {
        var column = UI.Column(Space.S4);
        foreach (var item in CatchUpState.StepItems())
        {
            var running = run.Current == item.Id || run.Current == CatchUpRun.PlansStep && run.BatchPlans.ContainsKey(item.Id);
            var done = run.Applied.Contains(item.Id) || run.Applied.Contains(CatchUpRun.PlansStep) && run.BatchPlans.ContainsKey(item.Id);
            var glyph = done ? Glyphs.Check : running ? Glyphs.Play : Glyphs.Info;
            var role = done ? "success" : running ? "accentText" : "muted";
            column.Children.Add(UI.Row(Space.S8, UI.Icon(glyph, 12, role), UI.Colored(item.Title, running ? "ink" : "muted", 12, strong: running)));
        }
        return UI.Section("Pasos", column);
    }

    internal static UIElement? Log(CatchUpRun run)
    {
        if (run.Record.Log.Count == 0) return null;
        var text = UI.Text(string.Join("\n", run.Record.Log.TakeLast(200).Select(l => l.Text)), TextRole.Mono, 11);
        text.IsTextSelectionEnabled = true;
        return new ScrollViewer { Content = text, MaxHeight = 240 };
    }

    internal static NuButton StopButton(CatchUpRun run)
    {
        var stop = UI.Button(run.Stopping ? "Deteniendo…" : "Detener", CatchUpState.Stop, destructive: true, shortcut: "ingest.cancel");
        stop.IsEnabled = !run.Stopping;
        return stop;
    }

    static UIElement Result(CatchUpRun run)
    {
        var column = UI.Column(Space.S8);
        foreach (var item in run.Snapshot.Values)
        {
            var outcome = CatchUpState.OutcomeOf(item);
            var (glyph, role, text) = outcome switch
            {
                StepOutcome.Done => (Glyphs.Check, "success", "Hecho"),
                StepOutcome.Applied applied => (Glyphs.Check, "success", CatchUpItems.StateLabel(applied.State, run.BatchKinds.GetValueOrDefault(item.Id) ?? "")),
                StepOutcome.Failed failed => (Glyphs.Cancel, "danger", failed.Message),
                StepOutcome.NotApplied notApplied => (Glyphs.Info, "muted", FlowRunGate.ReasonText(notApplied.Reason)),
                _ => (Glyphs.Info, "muted", ""),
            };
            var label = UI.Colored(text, role, 12);
            label.TextWrapping = TextWrapping.Wrap;
            var body = UI.Column(0, UI.Text(item.Title), label);
            // The closeout's receipt: what it retired and where the catalog backup went (Mac ReceiptLink).
            if (item.Action == StepAction.Closure && outcome is StepOutcome.Done && CatchUpState.ClosurePlan(item.Id) is { } closure)
                ClosureEffects(closure, (line, tone) =>
                {
                    var block = UI.Colored("• " + line, tone, 12);
                    block.TextWrapping = TextWrapping.Wrap;
                    body.Children.Add(block);
                });
            var row = UI.Columns(
                (UI.Icon(glyph, 16, role), new GridLength(28)),
                (body, new GridLength(1, GridUnitType.Star)));
            row.ColumnSpacing = Space.S8;
            var surface = UI.Surface(SurfaceKind.Card, row, Space.S12);
            AutomationProperties.SetName(surface, $"{item.Title}: {text}");
            column.Children.Add(surface);
        }
        if (run.Record.Summary is { Length: > 0 } summary) column.Children.Add(UI.Text(summary, TextRole.Muted, 12));
        var log = Log(run);
        if (log is not null) column.Children.Add(UI.Section("Registro", log));
        return column;
    }

    static string StateText(CatchUpItem item, StepState stepState) => stepState switch
    {
        StepState.Ready => item.Quick ? "Se aplica al final" : "Plan listo",
        StepState.Loading => "Preparando…",
        StepState.NeedsPreparing => "Falta prepararlo",
        StepState.ToConfirm => "Libera espacio: confírmalo en su página",
        StepState.Blocked => item.Blocked ?? "Bloqueado",
        _ => item.Action == StepAction.Job ? "Se atiende en Actividad" : "Se revisa aparte",
    };

    static string StateRole(StepState stepState) => stepState switch
    {
        StepState.Ready => "success",
        StepState.Loading => "muted",
        StepState.NeedsPreparing or StepState.ToConfirm => "warning",
        StepState.Blocked => "danger",
        _ => "muted",
    };
}
