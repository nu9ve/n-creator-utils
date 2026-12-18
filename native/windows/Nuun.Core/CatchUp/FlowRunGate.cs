using Nuun.Core.Localization;
namespace Nuun.Core.CatchUp;

/// <summary>A step of the run, as the gate sees it (NuunCore/FlowRunGate.swift `StepState`).</summary>
public enum StepState
{
    /// <summary>Its plan is in the batch and reviewed, or it is a quick step that can run now.</summary>
    Ready,
    /// <summary>Its plan is being read or prepared.</summary>
    Loading,
    /// <summary>Checked, without a plan: it has to be prepared before Aplicar.</summary>
    NeedsPreparing,
    /// <summary>Its plan is ready and releases or retires: the person goes on from its page before Aplicar.</summary>
    ToConfirm,
    /// <summary>It cannot be planned from here; it is shown with how to fix it and does not hold the run.</summary>
    Blocked,
    /// <summary>It is looked at on its own screen (a job in Actividad) and never applies in the run.</summary>
    Outside,
}

/// <summary>The main action of Revisar.</summary>
public abstract record GatePrimary
{
    /// <summary>Open this step's page; <see cref="Remaining"/> checked steps still need a visit.</summary>
    public sealed record Visit(string Id, int Remaining) : GatePrimary;
    /// <summary>Something is being read; nothing to press yet.</summary>
    public sealed record Wait : GatePrimary;
    /// <summary>Every checked step is ready: apply these many.</summary>
    public sealed record Apply(int Count) : GatePrimary;
    /// <summary>Nothing in the run can apply.</summary>
    public sealed record Nothing : GatePrimary;
}

/// <summary>Why a step was not applied, for Resultado.</summary>
public enum NotAppliedReason { NotPrepared, Blocked, Stopped, Outside }

/// <summary>How a step ended: every row of Resultado says something.</summary>
public abstract record StepOutcome
{
    /// <summary>A quick step that ran well.</summary>
    public sealed record Done : StepOutcome;
    /// <summary>A plan of the batch that ran, with the engine's job state (`completed`, `source_retained`…).</summary>
    public sealed record Applied(string State) : StepOutcome;
    public sealed record Failed(string Message) : StepOutcome;
    public sealed record NotApplied(NotAppliedReason Reason) : StepOutcome;
}

/// <summary>
/// What a run of «Poner al día» may do now, and what each step ended as (decided by the user, 2026-12-06): a step
/// that was checked is meant to run, so the run never applies part of what was checked and leaves the rest in
/// silence. A step without a plan, or whose plan releases space, is visited one by one in the run's order
/// («Paso 3 de 7»). Aplicar comes only when every checked step is ready; a blocked one does not hold the others.
/// </summary>
public static class FlowRunGate
{
    /// <summary>The steps that still need a visit, in the run's order.</summary>
    public static IReadOnlyList<string> Pending(IReadOnlyList<(string Id, StepState State)> steps) =>
        steps.Where(s => s.State is StepState.NeedsPreparing or StepState.ToConfirm).Select(s => s.Id).ToList();

    public static GatePrimary Primary(IReadOnlyList<(string Id, StepState State)> steps)
    {
        var pending = Pending(steps);
        if (pending.Count > 0) return new GatePrimary.Visit(pending[0], pending.Count);
        if (steps.Any(s => s.State == StepState.Loading)) return new GatePrimary.Wait();
        var ready = steps.Count(s => s.State == StepState.Ready);
        return ready > 0 ? new GatePrimary.Apply(ready) : new GatePrimary.Nothing();
    }

    /// <summary>
    /// The step to visit after <paramref name="current"/>: the next one in the run's order that needs a visit, then from
    /// the start for one left behind. Null when none needs a visit.
    /// </summary>
    public static string? Next(string? current, IReadOnlyList<(string Id, StepState State)> steps)
    {
        var pending = Pending(steps).ToHashSet();
        if (pending.Count == 0) return null;
        var ids = steps.Select(s => s.Id).ToList();
        var at = current is null ? -1 : ids.IndexOf(current);
        var start = at < 0 ? 0 : at + 1;
        foreach (var id in ids.Skip(start).Concat(ids.Take(start)))
            if (pending.Contains(id) && id != current) return id;
        return current is not null && pending.Contains(current) ? current : null;
    }

    /// <summary>«Paso 3 de 7»: the step's place among all the run's steps.</summary>
    public static (int Index, int Count)? Position(string id, IReadOnlyList<(string Id, StepState State)> steps)
    {
        for (var i = 0; i < steps.Count; i++)
            if (steps[i].Id == id) return (i + 1, steps.Count);
        return null;
    }

    /// <param name="quick">It is a quick step; <paramref name="quickOutcome"/> is "" when it ran well, a message when it failed, null if it did not run.</param>
    /// <param name="inBatch">Its plan went in the batch; <paramref name="batchState"/>/<paramref name="batchError"/> are its row of the batch result.</param>
    public static StepOutcome Outcome(StepState state, bool quick, string? quickOutcome, bool inBatch, string? batchState, string? batchError)
    {
        if (quick)
        {
            if (quickOutcome is null) return new StepOutcome.NotApplied(state == StepState.Blocked ? NotAppliedReason.Blocked : NotAppliedReason.Stopped);
            return quickOutcome.Length == 0 ? new StepOutcome.Done() : new StepOutcome.Failed(quickOutcome);
        }
        if (inBatch)
        {
            if (batchError is not null) return new StepOutcome.Failed(batchError);
            if (!string.IsNullOrEmpty(batchState)) return new StepOutcome.Applied(batchState);
            return new StepOutcome.NotApplied(NotAppliedReason.Stopped);
        }
        return state switch
        {
            StepState.Blocked => new StepOutcome.NotApplied(NotAppliedReason.Blocked),
            StepState.Outside => new StepOutcome.NotApplied(NotAppliedReason.Outside),
            StepState.NeedsPreparing => new StepOutcome.NotApplied(NotAppliedReason.NotPrepared),
            _ => new StepOutcome.NotApplied(NotAppliedReason.Stopped),
        };
    }

    public static string ReasonText(NotAppliedReason reason) => reason switch
    {
        NotAppliedReason.NotPrepared => Loc.T("Sin aplicar · faltaba prepararlo"),
        NotAppliedReason.Blocked => Loc.T("Sin aplicar · bloqueado"),
        NotAppliedReason.Stopped => Loc.T("Sin aplicar · se detuvo antes"),
        _ => Loc.T("Se atiende aparte"),
    };

    /// <summary>What a step page says under its options (FlowRunStepPage.note).</summary>
    public static string Note(StepState state) => state switch
    {
        StepState.Loading => Loc.T("Preparando el plan; nada se mueve todavía."),
        StepState.NeedsPreparing => Loc.T("Este paso se prepara en su pantalla: «Avanzar» la abre, y al agregarlo vuelves aquí."),
        StepState.ToConfirm => Loc.T("Este plan libera espacio o retira archivos. Revísalo y «Avanzar» lo confirma; se aplica con todo al final."),
        StepState.Ready => Loc.T("Listo. Se aplica con todo al final."),
        _ => Loc.T("Este paso no se aplica en el recorrido."),
    };
}
