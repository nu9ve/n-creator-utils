using System.Text.Json.Nodes;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Nu9ve.Theme;
using Nu9ve.WinUI;
using Nu9ve.WinUI.Controls;
using Nuun.Core.Engine;
using Nuun.Core.Library;
using Nuun.Core.Localization;
using Nuun.Ui;

namespace Nuun.Pages.Library;

/// <summary>
/// Biblioteca → Actividad: the engine's recent jobs (`jobs`), their state and what asks for the person. «Reanudar»
/// is `resume`; «Descartar aviso» and «Volver a avisar» are `dismiss_job`, a reminder choice only (the job keeps its
/// state and can still resume). A running job is read again (`job`) for its progress per destination
/// (ActivityView, JobActions and JobProgressView in Presentation.swift).
/// </summary>
public static class ActivityPage
{
    sealed record View(AppState State, MainWindow Shell, Border Header, Border Notices, Border Body);

    static View? current;
    static List<JsonObject> jobs = [];
    static readonly HashSet<string> expanded = [];
    static bool loaded;
    static bool loading;
    static bool polling;
    static string? loadError;
    static (BannerTone Tone, string Text)? notice;
    static string? resuming;
    static CancellationTokenSource? resumeCancel;

    public static UIElement Build(AppState state, MainWindow shell)
    {
        var view = new View(state, shell, new Border(), new Border(), new Border());
        current = view;
        var root = UI.Column(Space.S12, view.Header, view.Notices, view.Body);
        // Running jobs (and the one being resumed) are read again every two seconds while the page is on screen.
        var poll = DispatcherQueue.GetForCurrentThread().CreateTimer();
        poll.Interval = TimeSpan.FromSeconds(2);
        poll.IsRepeating = true;
        poll.Tick += (_, _) => _ = PollAsync();
        root.Loaded += (_, _) => { current = view; poll.Start(); _ = ReloadAsync(); };
        root.Unloaded += (_, _) => { poll.Stop(); if (current == view) current = null; };
        Render();
        return PageScaffold.Build(root, maxWidth: 980);
    }

    // ----- Drawing -----

    static void Render()
    {
        if (current is not { } view) return;
        var refresh = UI.Button(Loc.T("Actualizar"), () => _ = ReloadAsync(), glyph: "\uE72C");
        refresh.IsEnabled = !loading;
        view.Header.Child = loading
            ? PageHeader.Build(Loc.T("Actividad"), Loc.T("Operaciones recientes, su estado y lo que requiere atención"), LibraryKit.Spinner(), refresh)
            : PageHeader.Build(Loc.T("Actividad"), Loc.T("Operaciones recientes, su estado y lo que requiere atención"), refresh);
        view.Notices.Child = notice is { } shown ? Banner.Build(shown.Tone, shown.Text, () => { notice = null; Render(); }) : null;
        view.Body.Child = Body(view);
    }

    static UIElement Body(View view)
    {
        if (!view.State.Calls.IsLive) return EmptyState.Build("\uE946", LibraryKit.NoEngine);
        if (loadError is { } error && jobs.Count == 0) return EmptyState.Build("\uE7BA", error);
        if (jobs.Count == 0) return loaded ? EmptyState.Build("\uE81C", Loc.T("Sin actividad")) : (UIElement)LibraryKit.Spinner(20);
        var column = UI.Column(Space.S8);
        var waiting = jobs.Count(job => Jobs.NeedsAttention(job) && !J.B(job, "dismissed"));
        column.Children.Add(SectionHeader.Build(Loc.T("Operaciones"), jobs.Count));
        if (waiting > 0)
            column.Children.Add(UI.Text(Loc.Count(waiting, "{0} operación requiere atención.", "{0} operaciones requieren atención."), TextRole.Muted, 12));
        foreach (var job in jobs) column.Children.Add(Row(view, job));
        return column;
    }

    static UIElement Row(View view, JsonObject job)
    {
        var id = Jobs.Id(job);
        var (glyph, role) = Jobs.Icon(job);
        var title = UI.Text(Jobs.Label(job), TextRole.Body, 13);
        title.TextWrapping = TextWrapping.Wrap;
        var text = UI.Column(Space.S2, title);
        var updated = J.S(job, "updated_at");
        if (updated.Length > 0) text.Children.Add(UI.Text(Timestamps.Label(updated), TextRole.Muted, 12));
        if (Jobs.NeedsAttention(job) && J.B(job, "dismissed"))
            text.Children.Add(UI.Text(Loc.T("Aviso descartado: Inicio ya no lo recuerda; se puede reanudar igual."), TextRole.Muted, 11));
        if (Jobs.RepeatsOnResume(job))
            text.Children.Add(UI.Text(Loc.T("Reanudar fallaría igual: el origen o el plan cambió desde que se planeó. Vuelve a ingresar desde el origen."), TextRole.Muted, 11));
        if (Jobs.Running(job) || resuming == id) text.Children.Add(Progress(job));

        var details = LibraryKit.IconButton(expanded.Contains(id) ? "\uE70E" : "\uE70D", Loc.T("Detalles"), () =>
        {
            if (!expanded.Remove(id)) expanded.Add(id);
            Render();
        });
        var line = UI.Columns(
            (UI.Icon(glyph, 16, role), new GridLength(22)),
            (text, new GridLength(1, GridUnitType.Star)),
            (Actions(view, job), GridLength.Auto),
            (details, GridLength.Auto));
        var column = UI.Column(Space.S8, line);
        if (expanded.Contains(id)) column.Children.Add(Details(view, job));
        return UI.Surface(SurfaceKind.Card, column, Space.S12);
    }

    /// <summary>«Reanudar» (or «Pausar» while it runs) and the reminder choice (JobActions).</summary>
    static UIElement Actions(View view, JsonObject job)
    {
        var id = Jobs.Id(job);
        var row = UI.Row(Space.S8);
        if (resuming == id && resumeCancel is { } cancel)
        {
            row.Children.Add(UI.Button(Loc.T("Pausar"), () => cancel.Cancel(), glyph: "\uE769"));
        }
        else if (Jobs.Resumable(job))
        {
            var resume = UI.Button(Loc.T("Reanudar"), () => _ = ResumeAsync(job), prominent: Jobs.NeedsAttention(job), glyph: "\uE768");
            resume.IsEnabled = resuming is null;
            if (resuming is not null) ToolTipService.SetToolTip(resume, Loc.T("Otra operación se está reanudando."));
            row.Children.Add(resume);
        }
        if (Jobs.NeedsAttention(job) && resuming != id)
        {
            var dismissed = J.B(job, "dismissed");
            row.Children.Add(UI.Button(dismissed ? Loc.T("Volver a avisar") : Loc.T("Descartar aviso"), () => _ = DismissAsync(job, !dismissed),
                glyph: dismissed ? "\uEA8F" : "\uE7ED"));
        }
        return row;
    }

    /// <summary>Real bytes, the global line and «MEDIA 120/300» per destination; never an invented percentage.</summary>
    static UIElement Progress(JsonNode job)
    {
        var column = UI.Column(Space.S4);
        var label = Jobs.ProgressLabel(job);
        if (Jobs.ProgressFraction(job) is { } fraction)
        {
            column.Children.Add(UI.Meter(fraction, label));
            column.Children.Add(UI.Text(label, TextRole.Muted, 12));
        }
        else
        {
            column.Children.Add(UI.Row(Space.S8, LibraryKit.Spinner(), UI.Text(label, TextRole.Muted, 12)));
        }
        if (Jobs.GlobalLine(job) is { } overall) column.Children.Add(UI.Text(overall, TextRole.Muted, 12));
        var destinations = Jobs.Destinations(job);
        if (destinations.Count > 0)
        {
            var row = UI.Row(Space.S12);
            foreach (var (name, done, total) in destinations) row.Children.Add(UI.Text($"{name} {done}/{total}", TextRole.Mono, 11));
            column.Children.Add(row);
        }
        return column;
    }

    static UIElement Details(View view, JsonObject job)
    {
        var id = Jobs.Id(job);
        var column = UI.Column(Space.S4);
        if (Jobs.Detail(job) is { Length: > 0 } detail)
        {
            var why = UI.Text(detail, TextRole.Body, 12);
            why.TextWrapping = TextWrapping.Wrap;
            why.IsTextSelectionEnabled = true;
            column.Children.Add(why);
        }
        var state = Jobs.State(job);
        var recorded = J.S(job, "recorded_state");
        column.Children.Add(UI.Text(recorded.Length > 0 ? Loc.F("Estado: {0} (registrado: {1})", state, recorded) : Loc.F("Estado: {0}", state), TextRole.Muted, 12));
        var identifier = UI.Text(Loc.F("ID: {0}", id), TextRole.Mono, 11);
        identifier.IsTextSelectionEnabled = true;
        column.Children.Add(identifier);
        if (Jobs.Resumable(job))
        {
            var command = $"nu9ve media resume {id}";
            column.Children.Add(UI.Button(Loc.T("Copiar comando para reanudar"), () =>
            {
                var package = new Windows.ApplicationModel.DataTransfer.DataPackage();
                package.SetText(command);
                Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(package);
                notice = (BannerTone.Info, Loc.F("Copiado: {0}", command));
                Render();
            }, glyph: "\uE8C8"));
        }
        return column;
    }

    // ----- Reads -----

    public static async Task ReloadAsync()
    {
        if (current is not { } view || loading || !view.State.Calls.IsLive) { Render(); return; }
        loading = true;
        Render();
        try
        {
            var read = J.Arr(await view.State.Calls.ReadAsync("jobs")).Select(J.Copy).OfType<JsonObject>().ToList();
            // A running job's row has no progress: its own read adds it.
            for (var i = 0; i < read.Count; i++)
                if (Jobs.Running(read[i]) || resuming == Jobs.Id(read[i]))
                    read[i] = await JobAsync(view.State, Jobs.Id(read[i])) ?? read[i];
            jobs = read;
            loadError = null;
            loaded = true;
        }
        catch (EngineFailure failure) { loadError = Jobs.Explain(failure.Code, failure.Message); }
        finally { loading = false; }
        Render();
    }

    /// <summary>One job with its plan and progress; null when it can't be read now.</summary>
    static async Task<JsonObject?> JobAsync(AppState state, string id) =>
        await LibraryKit.TryReadAsync(state, "job", new JsonObject { ["job_id"] = id }) as JsonObject;

    /// <summary>Reads the running jobs again; when one stops running, the whole list (its state changed).</summary>
    static async Task PollAsync()
    {
        if (current is not { } view || polling || loading || !view.State.Calls.IsLive) return;
        var running = jobs.Where(job => Jobs.Running(job) || resuming == Jobs.Id(job)).Select(Jobs.Id).ToList();
        if (running.Count == 0) return;
        polling = true;
        var finished = false;
        try
        {
            foreach (var id in running)
            {
                if (await JobAsync(view.State, id) is not { } fresh) continue;
                var at = jobs.FindIndex(job => Jobs.Id(job) == id);
                if (at < 0) continue;
                // `job` has no reminder choice: keep the list's.
                fresh["dismissed"] = J.B(jobs[at], "dismissed");
                jobs[at] = fresh;
                if (!Jobs.Running(fresh) && resuming != id) finished = true;
            }
        }
        finally { polling = false; }
        if (finished) await ReloadAsync();
        else Render();
    }

    // ----- Actions -----

    static async Task ResumeAsync(JsonObject job)
    {
        if (current is not { } view || resuming is not null) return;
        var id = Jobs.Id(job);
        var cancellation = new CancellationTokenSource();
        resuming = id;
        resumeCancel = cancellation;
        notice = null;
        Render();
        try
        {
            var answer = await view.State.Calls.WriteAsync("resume", new JsonObject
            {
                ["job_id"] = id,
                // nu9ve-action/1: lowercase letters, digits and `._:-`.
                ["progress_id"] = $"nuun-resume-{Guid.NewGuid():N}",
            }, cancellation.Token);
            var state = J.S(answer, "state");
            notice = (BannerTone.Success, state.Length > 0 ? Loc.F("Reanudado: {0}.", Jobs.StateLabel(state)) : Loc.T("Operación reanudada."));
        }
        catch (OperationCanceledException) { notice = (BannerTone.Info, Jobs.Explain("cancelled", "")); }
        catch (EngineFailure failure)
        {
            notice = (failure.Code == "cancelled" ? BannerTone.Info : BannerTone.Danger, Jobs.Explain(failure.Code, failure.Message));
        }
        finally
        {
            resuming = null;
            resumeCancel = null;
        }
        await ReloadAsync();
    }

    /// <summary>The reminder choice shows at once and goes back if the engine refuses it.</summary>
    static async Task DismissAsync(JsonObject job, bool dismissed)
    {
        if (current is not { } view) return;
        var before = J.B(job, "dismissed");
        job["dismissed"] = dismissed;
        Render();
        try
        {
            await view.State.Calls.WriteAsync("dismiss_job", new JsonObject { ["job_id"] = Jobs.Id(job), ["dismissed"] = dismissed });
        }
        catch (EngineFailure failure)
        {
            job["dismissed"] = before;
            notice = (BannerTone.Danger, Jobs.Explain(failure.Code, failure.Message));
        }
        Render();
    }
}
