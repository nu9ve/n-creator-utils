using Nu9ve.Engine;

namespace Nu9ve.Account;

public enum AccountPhase
{
    /// <summary>Not read yet.</summary>
    Unknown,
    SignedOut,
    /// <summary>A login waits for the person in the browser: <see cref="SuiteAccountStore.Login"/>.</summary>
    Waiting,
    SignedIn,
}

public enum AccountNoticeKind
{
    /// <summary>The account removed this machine: log in again.</summary>
    Revoked,
    /// <summary>The last login failed, with its message.</summary>
    LoginFailed,
    /// <summary>No network, or the cloud or the agent did not answer. Retrying may work.</summary>
    Offline,
    /// <summary>A recovery needs 24 words and the person typed <see cref="AccountNotice.Count"/>.</summary>
    WordCount,
    /// <summary>Any other error. A <c>cloud_error</c> message is the cloud's text: shown as is, nothing more.</summary>
    Message,
}

/// <summary>The one line over the page; <see cref="AccountTexts.Notice"/> gives its words.</summary>
public sealed record AccountNotice(AccountNoticeKind Kind, string Message = "", int Count = 0);

/// <summary>
/// What an app's «Cuenta» page shows of the suite account and what it asks the agent (nu9ve-agent-v1 §5.2), the pair of
/// Swift's <c>SuiteAccountStore</c>. Every call goes through <see cref="AccountClient"/>; without an agent that announces
/// <c>cloud_v1</c>, <see cref="IsAvailable"/> is false and the app shows no account.
///
/// By default it reads the session and the devices only. With <see cref="IncludesSpace"/> it also reads the key of the
/// person's files, the notes of other devices (§5.3) and what this machine publishes (§5.4).
///
/// Used from the UI thread: its methods come back to the thread that called them, and <see cref="Changed"/> is raised there.
/// They do not throw for an error of the account: it goes to <see cref="Notice"/>.
/// </summary>
public sealed class SuiteAccountStore
{
    readonly AccountClient? client;
    readonly TimeSpan poll;
    CancellationTokenSource? waiting;
    Task finished = Task.CompletedTask;
    int working;

    /// <param name="client">Null: no account.</param>
    public SuiteAccountStore(AccountClient? client, bool includesSpace = false, TimeSpan? poll = null)
    {
        this.client = client;
        this.poll = poll ?? TimeSpan.FromSeconds(1);
        IncludesSpace = includesSpace;
        IsAvailable = client?.IsAvailable ?? false;
    }

    public bool IncludesSpace { get; }
    /// <summary>The agent is alive and announces <c>cloud_v1</c>. Read at the start and on each <see cref="RefreshAsync"/>.</summary>
    public bool IsAvailable { get; private set; }
    public AccountPhase Phase { get; private set; }
    public AccountState? State { get; private set; }
    /// <summary>The login that waits, while <see cref="AccountPhase.Waiting"/>.</summary>
    public AccountLogin? Login { get; private set; }
    public IReadOnlyList<AccountDevice> Devices { get; private set; } = [];
    public AccountNotice? Notice { get; private set; }
    public bool Busy => working > 0;
    /// <summary>The space's key on this machine and the devices waiting for it; null before reading it or without a session.</summary>
    public SpaceState? Space { get; private set; }
    /// <summary>The notes of other devices this machine brings.</summary>
    public SyncState? Sync { get; private set; }
    /// <summary>What this machine publishes; null before reading it, or with an agent before 0.14.</summary>
    public PublishState? Publishing { get; private set; }
    /// <summary>False when the agent does not know the space (before 0.12): the page says so and asks nothing.</summary>
    public bool SpaceSupported { get; private set; } = true;
    /// <summary>The 24 words of a key being made, shown once until the person confirms or cancels.</summary>
    public SpaceCreation? Creation { get; private set; }

    /// <summary>This machine, as the account has it.</summary>
    public AccountDevice? ThisMachine => State?.Device ?? Devices.FirstOrDefault(d => d.Current);

    /// <summary>Something to redraw changed.</summary>
    public event Action? Changed;

    /// <summary>
    /// Whether this run may show the account: a QA run without its own <c>NU9VE_ENGINES_DIR</c> never does, so its
    /// captures never show the person's (§5.2).
    /// </summary>
    public static bool MayShow(bool isQA) =>
        !isQA || Environment.GetEnvironmentVariable(EngineRegistryRecord.EnvironmentVariable) is not null;

    /// <summary>Reads again whether the agent serves the account (a file read, no call), for showing the page at all.</summary>
    public void CheckAvailability()
    {
        IsAvailable = client?.IsAvailable ?? false;
        Changed?.Invoke();
    }

    /// <summary>
    /// Asks for a pass over the other devices' notes now, for a page that shows them as it opens. Quiet: with no agent,
    /// no session or the sync off there is nothing to do.
    /// </summary>
    public async Task SyncNowQuietlyAsync()
    {
        if (!IsAvailable || client is null) return;
        try { await client.SyncNowAsync(); }
        catch (AccountException) { }
    }

    // Reading

    /// <summary>
    /// The state and, with a session, the devices (and the space, with <see cref="IncludesSpace"/>). Picks up a login
    /// still waiting: the page was closed meanwhile.
    /// </summary>
    public async Task RefreshAsync()
    {
        if (client is null || !client.IsAvailable)
        {
            IsAvailable = false;
            StopWaiting();
            Phase = AccountPhase.Unknown;
            State = null;
            Login = null;
            Notice = null;
            ForgetSession();
            Changed?.Invoke();
            return;
        }
        IsAvailable = true;
        try
        {
            var now = await client.StateAsync();
            Apply(now);
            if (now.LoggedIn) await ReadSessionAsync(client, CancellationToken.None);
        }
        catch (AccountException e) { Show(e); }
        Changed?.Invoke();
    }

    async Task ReadSessionAsync(AccountClient client, CancellationToken cancel)
    {
        var devices = await client.DevicesAsync(cancel);
        cancel.ThrowIfCancellationRequested();
        Devices = devices;
        if (!IncludesSpace) return;
        try
        {
            var space = await client.SpaceStateAsync(cancel);
            cancel.ThrowIfCancellationRequested();
            Space = space;
            SpaceSupported = true;
            var sync = await client.SyncStateAsync(cancel);
            cancel.ThrowIfCancellationRequested();
            Sync = sync;
        }
        catch (AccountException e) when (e.Code == EngineErrorCodes.UnknownMethod)
        {
            // An agent before 0.12: nothing to show, no notice.
            SpaceSupported = false;
            Space = null;
            Sync = null;
            return;
        }
        try
        {
            var publishing = await client.PublishStateAsync(cancel);
            cancel.ThrowIfCancellationRequested();
            Publishing = publishing;
        }
        catch (AccountException e) when (e.Code == EngineErrorCodes.UnknownMethod) { Publishing = null; }
    }

    /// <summary>What only a session has. The words of a key being made leave memory with it.</summary>
    void ForgetSession()
    {
        Devices = [];
        Space = null;
        Sync = null;
        Publishing = null;
        Creation = null;
    }

    void Apply(AccountState now)
    {
        State = now;
        if (now.Login is { IsWaiting: true } login)
        {
            Phase = AccountPhase.Waiting;
            Login = login;
            if (waiting is null) StartWaiting();
        }
        else
        {
            Phase = now.LoggedIn ? AccountPhase.SignedIn : AccountPhase.SignedOut;
            Login = null;
        }
        if (!now.LoggedIn) ForgetSession();
        Notice = now.Revoked ? new(AccountNoticeKind.Revoked)
            : now.Login is { IsWaiting: false } failed && !now.LoggedIn ? new(AccountNoticeKind.LoginFailed, failed.Message ?? "")
            : null;
    }

    void Show(AccountException e)
    {
        if (e.NeedsLogin)
        {
            StopWaiting();
            Phase = AccountPhase.SignedOut;
            Login = null;
            ForgetSession();
            Notice = e.Code == "device_revoked" ? new(AccountNoticeKind.Revoked) : null;
        }
        else Notice = e.IsTransient ? new(AccountNoticeKind.Offline) : new(AccountNoticeKind.Message, e.Message.Length > 0 ? e.Message : e.Code);
    }

    // Logging in

    /// <summary>
    /// Opens the login in the system browser and waits for the person to come back. <paramref name="openBrowser"/> false
    /// is for tests. After a revocation it starts anew instead of answering a login already in progress, and so it does with
    /// <paramref name="claim"/>, which also asks for what <see cref="AccountClient.ClaimLicenseAsync"/> needs.
    /// </summary>
    public async Task LoginAsync(string? deviceName = null, bool openBrowser = true, bool claim = false)
    {
        if (client is null) return;
        using var _ = Work();
        Notice = null;
        try
        {
            Login = await client.LoginAsync(deviceName, openBrowser, restart: claim || State?.Revoked == true, claim: claim);
            Phase = AccountPhase.Waiting;
            StartWaiting();
        }
        catch (AccountException e) { Show(e); }
    }

    /// <summary>Waits until the login in progress ends and its session is read; at once without one. For tests.</summary>
    public Task LoginFinishedAsync() => finished;

    /// <summary>A login waits for the person.</summary>
    public bool IsWaiting => waiting is not null;

    void StartWaiting()
    {
        if (client is null) return;
        StopWaiting();
        waiting = new CancellationTokenSource();
        finished = WaitAsync(client, waiting);
    }

    async Task WaitAsync(AccountClient client, CancellationTokenSource mine)
    {
        try
        {
            var now = await client.WaitForLoginAsync(poll, mine.Token);
            mine.Token.ThrowIfCancellationRequested();
            // The session first: the devices may fail (no network) with the login already done. `waiting` stays until they
            // are read, so leaving the account meanwhile cancels that too.
            Apply(now);
            Changed?.Invoke();
            if (now.LoggedIn) await ReadSessionAsync(client, mine.Token);
        }
        catch (OperationCanceledException) { }
        catch (AccountException e) { if (!mine.IsCancellationRequested) Show(e); }
        if (mine.IsCancellationRequested) return;
        if (ReferenceEquals(waiting, mine)) waiting = null;
        Changed?.Invoke();
    }

    void StopWaiting()
    {
        waiting?.Cancel();
        waiting = null;
    }

    /// <summary>Stops the login in progress, here and in the agent.</summary>
    public Task CancelLoginAsync()
    {
        StopWaiting();
        return ActAsync(c => c.CancelLoginAsync());
    }

    /// <summary>Closes this machine's session; the machine stays in the account.</summary>
    public Task LogoutAsync()
    {
        StopWaiting();
        return ActAsync(c => c.LogoutAsync());
    }

    // Devices

    public Task RenameAsync(AccountDevice device, string name)
    {
        name = name.Trim();
        return name.Length == 0 || name == device.Name ? Task.CompletedTask : ActAsync(c => c.RenameAsync(name, device.KeyThumbprint));
    }

    /// <summary>Revokes a device. Revoking this machine takes it out of the account: its key and session go away here.</summary>
    public Task RevokeAsync(AccountDevice device) => ActAsync(c => c.RevokeAsync(device.KeyThumbprint));

    // The space's key (§5.3)

    /// <summary>Makes the key and keeps its 24 words to show; nothing is uploaded until <see cref="ConfirmCreationAsync"/>.</summary>
    public async Task CreateSpaceAsync()
    {
        if (client is null) return;
        using var _ = Work();
        Notice = null;
        try { Creation = await client.CreateSpaceAsync(); }
        catch (AccountException e) { Show(e); }
    }

    /// <summary>
    /// The person said they kept the 24 words: the agent uploads the key, and the words leave memory here. If the upload
    /// fails they stay, to try again.
    /// </summary>
    public Task ConfirmCreationAsync() => Creation?.Token is not { } token ? Task.CompletedTask : ActAsync(async c =>
    {
        await c.ConfirmSpaceAsync(token);
        Creation = null;
    });

    /// <summary>Drops the words without uploading; the agent forgets the key after 10 minutes.</summary>
    public void CancelCreation()
    {
        Creation = null;
        Changed?.Invoke();
    }

    /// <summary>
    /// This machine takes the key from the 24 words the person typed. True when the agent took them; when they are not
    /// 24, false without asking it.
    /// </summary>
    public async Task<bool> RecoverAsync(string typed)
    {
        var words = WordsIn(typed);
        if (words.Count == 24) return await ActAsync(c => c.RecoverSpaceAsync(string.Join(' ', words)));
        Notice = new(AccountNoticeKind.WordCount, Count: words.Count);
        Changed?.Invoke();
        return false;
    }

    /// <summary>The words of a recovery as typed: lowercase, split by spaces, commas, periods, new lines or numbers.</summary>
    public static IReadOnlyList<string> WordsIn(string text) =>
        new string([.. text.ToLowerInvariant().Select(c => char.IsWhiteSpace(c) || char.IsNumber(c) || c is ',' or '.' ? ' ' : c)])
            .Split(' ', StringSplitOptions.RemoveEmptyEntries);

    /// <summary>Approves a waiting device with the six words the page showed for it.</summary>
    public Task ApproveAsync(PendingDevice device) => ActAsync(c => c.ApproveAsync(device.KeyThumbprint, device.Words));

    /// <summary>Rejects a waiting device in the space: it gets no key. Revoking it from the account is a separate step.</summary>
    public Task RejectAsync(PendingDevice device) => ActAsync(c => c.RejectAsync(device.KeyThumbprint));

    // The notes of other devices (§5.3) and what this machine publishes (§5.4)

    /// <summary>«Buscar ahora»: a pass now, then reads the state again.</summary>
    public Task SyncNowAsync() => ActAsync(c => c.SyncNowAsync());

    public Task SetSyncAsync(bool enabled) => ActAsync(c => c.SetSyncAsync(enabled));

    /// <summary>Removes a source's replica and its cursor from this machine (a revoked device, or after a conflict).</summary>
    public Task ForgetAsync(SyncFeed feed) => ActAsync(c => c.ForgetAsync(feed.Device.DeviceId, feed.App));

    public Task SetPublishingAsync(string app, bool enabled, bool withHistory = false) =>
        ActAsync(c => c.SetPublishingAsync(app, enabled, withHistory));

    /// <summary>Runs one action and reads everything again. True if the action itself went well, whatever the reading says.</summary>
    async Task<bool> ActAsync(Func<AccountClient, Task> body)
    {
        if (client is null) return false;
        using var _ = Work();
        try { await body(client); }
        catch (AccountException e)
        {
            Show(e);
            return false;
        }
        await RefreshAsync();
        return true;
    }

    /// <summary><see cref="Busy"/> until it is disposed, and <see cref="Changed"/> at both ends.</summary>
    Working Work()
    {
        working++;
        Changed?.Invoke();
        return new Working(this);
    }

    readonly struct Working(SuiteAccountStore store) : IDisposable
    {
        public void Dispose()
        {
            store.working--;
            store.Changed?.Invoke();
        }
    }
}
