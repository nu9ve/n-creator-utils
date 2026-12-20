namespace Nu9ve.ActionProgress;

/// <summary>How the action is seen, which sets how often it is read (nu9ve-action-v1 §4).</summary>
public enum ActionViewSize
{
    /// <summary>On screen or in the compact panel: every 0.75 s, within the contract's 0.5 to 1 s.</summary>
    Screen,
    /// <summary>Only the indicator: every 5 s, the slowest the contract allows.</summary>
    Indicator,
}

/// <summary>
/// Reads one action until it ends, like ActionMonitor in Nu9veAction. The app gives it how to ask its engine:
/// <c>fetch</c> sends <c>action_progress</c> with the id and returns the reply's <c>data</c> as UTF-8 bytes. A failed fetch
/// is not the end: the view keeps the last snapshot and the heartbeat says when it is silent.
/// <see cref="Start"/> on the UI thread: each read comes back to it, so <see cref="Changed"/> is raised there.
/// </summary>
public sealed class ActionMonitor : IDisposable
{
    readonly Func<string, CancellationToken, Task<byte[]>> fetch;
    readonly Func<double> clock;
    readonly ActionWatch watch;
    CancellationTokenSource? reading;

    public string ProgressId { get; }
    public ActionSnapshot Snapshot { get; private set; } = ActionSnapshot.Preparing;
    /// <summary>The last fetch that failed, for the app's log; cleared by the next reply.</summary>
    public string? LastFetchError { get; private set; }
    public ActionViewSize Size { get; set; }
    public bool IsReading => reading is not null;

    /// <summary>Raised after each read that changed the snapshot, and when a fetch fails.</summary>
    public event EventHandler<ActionSnapshot>? Changed;

    /// <param name="clock">Seconds since 1970; a test passes a fixed one.</param>
    public ActionMonitor(string progressId, Func<string, CancellationToken, Task<byte[]>> fetch,
        ActionViewSize size = ActionViewSize.Screen, Func<double>? clock = null)
    {
        ProgressId = progressId;
        this.fetch = fetch;
        Size = size;
        this.clock = clock ?? ActionWatch.Now;
        watch = new ActionWatch(progressId);
    }

    public static TimeSpan Interval(ActionViewSize size) =>
        size == ActionViewSize.Indicator ? TimeSpan.FromSeconds(5) : TimeSpan.FromMilliseconds(750);

    /// <summary>Starts reading; a second call does nothing while it reads.</summary>
    public void Start()
    {
        if (reading is not null) return;
        reading = new CancellationTokenSource();
        _ = Loop(reading.Token);
    }

    public void Stop()
    {
        reading?.Cancel();
        reading?.Dispose();
        reading = null;
    }

    public void Dispose() => Stop();

    async Task Loop(CancellationToken token)
    {
        try
        {
            while (!token.IsCancellationRequested)
            {
                await ReadOnceAsync(token);
                if (Snapshot.Display.IsFinished()) break;
                await Task.Delay(Interval(Size), token);
            }
        }
        catch (OperationCanceledException)
        {
        }
        if (!token.IsCancellationRequested) Stop();
    }

    /// <summary>One read now, for a test or for a refresh the person asked for.</summary>
    public async Task ReadOnceAsync(CancellationToken token = default)
    {
        try
        {
            var data = await fetch(ProgressId, token);
            var before = Snapshot;
            Snapshot = watch.Read(data, clock());
            LastFetchError = null;
            if (!Equals(before, Snapshot)) Changed?.Invoke(this, Snapshot);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception error)
        {
            LastFetchError = error.Message;
            Changed?.Invoke(this, Snapshot);
        }
    }
}
