namespace Nu9ve.ActionProgress;

// nu9ve-action-v1 §4: what the common view shows from the records it reads, one read at a time. It is `client_view` of
// the reference (scripts/action-examples.py) and ActionWatch of swift/Sources/Nu9veAction, plus the time left, which
// the vectors do not pin because it is smoothed.

/// <summary>What the view shows for an action.</summary>
public enum ActionDisplay
{
    /// <summary>No record yet: «Preparando».</summary>
    Preparing,
    Running,
    /// <summary>The heartbeat is more than 60 s old: «Sin señal de la acción desde hace N s».</summary>
    NoSignal,
    /// <summary>The engine forgot an action whose record the view had seen.</summary>
    Gone,
    Complete,
    CompleteWithWarnings,
    Failed,
    Cancelled,
}

/// <summary>The state of the time left.</summary>
public enum ActionEta
{
    /// <summary>Before 5 s and 2 %, without a total, or finished.</summary>
    None,
    Shown,
    /// <summary>More than 15 s without progress: «ETA pendiente».</summary>
    Pending,
}

public static class ActionDisplays
{
    /// <summary>The reference's word: <c>no_signal</c>, <c>complete_with_warnings</c>…</summary>
    public static string Code(this ActionDisplay display) => display switch
    {
        ActionDisplay.NoSignal => "no_signal",
        ActionDisplay.CompleteWithWarnings => "complete_with_warnings",
        _ => display.ToString().ToLowerInvariant(),
    };

    public static string Code(this ActionEta eta) => eta.ToString().ToLowerInvariant();

    public static bool IsFinished(this ActionDisplay display) =>
        display is ActionDisplay.Gone or ActionDisplay.Complete or ActionDisplay.CompleteWithWarnings or ActionDisplay.Failed or ActionDisplay.Cancelled;
}

/// <summary>What the view shows after a read.</summary>
public sealed record ActionSnapshot(ActionDisplay Display, int? Percent, double? Fraction, ActionEta Eta)
{
    /// <summary>Seconds left while <see cref="Eta"/> is <see cref="ActionEta.Shown"/>.</summary>
    public double? SecondsLeft { get; init; }
    /// <summary>Seconds since the last heartbeat, for «Sin señal».</summary>
    public double? SilentSeconds { get; init; }
    /// <summary>Seconds since the action started.</summary>
    public double? ElapsedSeconds { get; init; }
    public bool? Resumable { get; init; }
    /// <summary>The problem of the last read when it was not valid: the view kept the previous one.</summary>
    public string? Ignored { get; init; }
    /// <summary>The last valid record, for the names, the log and the closing.</summary>
    public ActionRecord? Record { get; init; }

    public static readonly ActionSnapshot Preparing = new(ActionDisplay.Preparing, null, null, ActionEta.None);

    /// <summary>Whether the view offers «Cancelar»: the action runs (or is silent) and the engine says it can stop it now.</summary>
    public bool CanCancel => !Display.IsFinished() && Record?.Cancellable == true;

    /// <summary>What the closing offers once it ended without success: «Reanudar» (true), «Reintentar» (false) or nothing (null).</summary>
    public bool? OffersResume => Display is ActionDisplay.Failed or ActionDisplay.Cancelled ? Resumable == true : null;
}

/// <summary>The reads of one action, in order. Feed it each reply; it keeps what §4 needs between them.</summary>
public sealed class ActionWatch
{
    public const double EtaAfterSeconds = 5.0;
    public const double EtaAfterFraction = 0.02;
    public const double EtaPendingSeconds = 15.0;
    public const double NoSignalSeconds = 60.0;
    /// <summary>The weight of a new observation in the smoothed time left.</summary>
    public const double Smoothing = 0.3;

    public string ProgressId { get; }
    public ActionSnapshot Snapshot { get; private set; } = ActionSnapshot.Preparing;
    double? best;
    bool seenRecord;
    double? smoothedLeft;
    double? lastProgressed;

    public ActionWatch(string progressId) => ProgressId = progressId;

    /// <summary>The data of an <c>action_progress</c> reply, read at <paramref name="now"/> (seconds since 1970).</summary>
    public ActionSnapshot Read(ReadOnlyMemory<byte> data, double now)
    {
        var record = ActionRecord.Read(data, ProgressId, out var problem);
        Snapshot = record is null ? Snapshot with { Ignored = problem } : View(record, now);
        return Snapshot;
    }

    /// <summary>The same for the text of the reply.</summary>
    public ActionSnapshot Read(string data, double now) => Read(System.Text.Encoding.UTF8.GetBytes(data), now);

    /// <summary>The same for the current time.</summary>
    public ActionSnapshot Read(ReadOnlyMemory<byte> data) => Read(data, Now());

    /// <summary>Seconds since 1970 now.</summary>
    public static double Now() => (DateTime.UtcNow - DateTime.UnixEpoch).TotalSeconds;

    ActionSnapshot View(ActionRecord record, double now)
    {
        if (record.State == ActionState.Unknown)
            return new ActionSnapshot(seenRecord ? ActionDisplay.Gone : ActionDisplay.Preparing, null, null, ActionEta.None);
        seenRecord = true;
        if (record.Fraction is { } fraction) best = Math.Max(best ?? fraction, fraction);
        int? percent = record.Fraction is null || best is null ? null : (int)(best.Value * 100);
        var shownFraction = record.Fraction is null ? null : best;
        switch (record.State)
        {
            case ActionState.Complete:
                var warned = record.Outcome is { Warnings.Length: > 0 };
                return new ActionSnapshot(warned ? ActionDisplay.CompleteWithWarnings : ActionDisplay.Complete,
                    record.Fraction is null ? null : 100, record.Fraction is null ? null : 1, ActionEta.None) { Record = record };
            case ActionState.Failed:
            case ActionState.Cancelled:
                return new ActionSnapshot(record.State == ActionState.Failed ? ActionDisplay.Failed : ActionDisplay.Cancelled,
                    percent, shownFraction, ActionEta.None) { Resumable = record.Resumable, Record = record };
        }
        var elapsed = now - record.StartedAt;
        var silent = now - record.UpdatedAt;
        var display = silent > NoSignalSeconds ? ActionDisplay.NoSignal : ActionDisplay.Running;
        var eta = ActionEta.None;
        if (best is { } b && elapsed >= EtaAfterSeconds && b >= EtaAfterFraction)
            eta = now - record.ProgressedAt > EtaPendingSeconds ? ActionEta.Pending : ActionEta.Shown;
        // Smoothed only on a new observation of progress: a repaint without progress does not move it.
        if (eta == ActionEta.Shown && best is { } seen && seen > 0 && record.ProgressedAt != lastProgressed)
        {
            var pace = (record.ProgressedAt - record.StartedAt) / seen;
            var raw = Math.Max(0, pace * (1 - seen) - (now - record.ProgressedAt));
            smoothedLeft = smoothedLeft is { } previous ? Smoothing * raw + (1 - Smoothing) * previous : raw;
            lastProgressed = record.ProgressedAt;
        }
        return new ActionSnapshot(display, percent, shownFraction, eta)
        {
            SecondsLeft = eta == ActionEta.Shown ? smoothedLeft : null,
            SilentSeconds = silent,
            ElapsedSeconds = elapsed,
            Record = record,
        };
    }
}

/// <summary>
/// A run of several steps, each its own action (nu9ve-action-v1 §4.1): «Paso 2 de 6» and how far the whole run is. The
/// steps behind count whole and the one in hand by its own fraction; a position past the count makes the count grow. A
/// run of one step is not shown: its total is the step's.
/// </summary>
public readonly record struct ActionRun(int Position, int Count)
{
    /// <summary>The count shown: never less than the step in hand, nor than 1.</summary>
    public int Steps => Math.Max(Math.Max(Count, Position), 1);

    /// <summary>Whether the run has a total of its own to show.</summary>
    public bool IsShown => Steps > 1;

    /// <summary>The whole run's fraction while the step in hand goes at <paramref name="step"/> (null without a total counts 0).</summary>
    public double Fraction(double? step)
    {
        var done = (double)Math.Max(Position - 1, 0) + Math.Min(Math.Max(step ?? 0, 0), 1);
        return Math.Min(done / Steps, 1);
    }

    /// <summary>The percent on screen: truncated, as the bar (§4).</summary>
    public int Percent(double? step) => (int)(Fraction(step) * 100);
}
