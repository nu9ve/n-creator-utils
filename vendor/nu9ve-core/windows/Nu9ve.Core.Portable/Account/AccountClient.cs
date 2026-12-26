using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization.Metadata;
using Nu9ve.Agent;
using Nu9ve.Engine;

namespace Nu9ve.Account;

/// <summary>
/// The app side of the suite account (nu9ve-agent-v1 §5.2 to §5.4, <c>cloud_v1</c>), the pair of <c>AccountClient</c> in
/// Swift's <c>Nu9veAccount</c>: logging in in the system browser, the account's devices, the key of the person's files,
/// the notes of other devices and what this machine publishes.
///
/// The app never holds a token or a key: the agent runs its account module for each call. Without the agent, or with one
/// that does not announce <c>cloud_v1</c>, <see cref="IsAvailable"/> is false and the app shows no account. A method an
/// older agent does not know answers <c>unknown_method</c>.
/// </summary>
/// <param name="timeout">How long a call waits. The agent waits up to 60 s for the network or the module; 75 s by default.</param>
public sealed class AccountClient(IAgentLink link, TimeSpan? timeout = null)
{
    public const string Capability = "cloud_v1";

    /// <summary>The snapshot of this machine's projects (nu9ve-projects-v1).</summary>
    public const string ProjectsSnapshot = "nu9ve-projects-snapshot/1";

    public TimeSpan Timeout { get; } = timeout ?? TimeSpan.FromSeconds(75);

    /// <summary>The agent is there, alive, and serves the account.</summary>
    public bool IsAvailable => link.Serves(Capability);

    // The session and the devices (§5.2)

    /// <summary>Who is logged in, this machine as the account sees it, and the login in progress or the last that failed.</summary>
    public async Task<AccountState> StateAsync(CancellationToken cancel = default)
    {
        var state = await CallAsync("cloud_state", [], AccountJson.Default.AccountState, cancel).ConfigureAwait(false);
        return state.Login is null ? state : state with { Login = Checked(state.Login, "cloud_state") };
    }

    /// <summary>
    /// Starts a login in the system browser, or answers the one in progress (unless <paramref name="restart"/>). It does
    /// not wait for the person: <see cref="WaitForLoginAsync"/> does. Without <paramref name="deviceName"/>, the module
    /// uses the computer's name. <paramref name="claim"/> also asks for what <see cref="ClaimLicenseAsync"/> needs (agent
    /// 0.22); give it with <paramref name="restart"/>, since a login in progress may not ask for it.
    /// </summary>
    public async Task<AccountLogin> LoginAsync(string? deviceName = null, bool openBrowser = true, bool restart = false, bool claim = false, CancellationToken cancel = default)
    {
        var p = new JsonObject { ["open_browser"] = openBrowser };
        if (deviceName is not null) p["device_name"] = deviceName;
        if (restart) p["restart"] = true;
        if (claim) p["claim"] = true;
        var login = Checked(await CallAsync("cloud_login", p, AccountJson.Default.AccountLogin, cancel).ConfigureAwait(false), "cloud_login");
        return login.IsWaiting ? login : throw Invalid("cloud_login no respondió un login en curso.");
    }

    /// <summary>
    /// Asks <see cref="StateAsync"/> until the login in progress ends: the state after it, logged in or with a failed
    /// <see cref="AccountState.Login"/>. Cancelling stops asking, not the login: <see cref="CancelLoginAsync"/> does that.
    /// </summary>
    public async Task<AccountState> WaitForLoginAsync(TimeSpan? every = null, CancellationToken cancel = default)
    {
        while (true)
        {
            var now = await StateAsync(cancel).ConfigureAwait(false);
            if (now.Login is not { IsWaiting: true }) return now;
            await Task.Delay(every ?? TimeSpan.FromSeconds(1), cancel).ConfigureAwait(false);
        }
    }

    /// <summary>Stops the login in progress. True if there was one.</summary>
    public async Task<bool> CancelLoginAsync(CancellationToken cancel = default) =>
        (await CallAsync("cloud_login_cancel", [], AccountJson.Default.Cancelled, cancel).ConfigureAwait(false)).Value;

    /// <summary>Closes this machine's session. The machine stays registered in the account.</summary>
    public Task LogoutAsync(CancellationToken cancel = default) => DataAsync("cloud_logout", [], cancel);

    /// <summary>The account's devices, with <see cref="AccountDevice.Current"/> on this one.</summary>
    public async Task<IReadOnlyList<AccountDevice>> DevicesAsync(CancellationToken cancel = default) =>
        (await CallAsync("cloud_devices", [], AccountJson.Default.DeviceList, cancel).ConfigureAwait(false)).Devices;

    /// <summary>Renames a device; without <paramref name="thumbprint"/>, this machine.</summary>
    public Task<AccountDevice> RenameAsync(string name, string? thumbprint = null, CancellationToken cancel = default)
    {
        var p = new JsonObject { ["name"] = name };
        if (thumbprint is not null) p["key_thumbprint"] = Thumbprint(thumbprint);
        return CallAsync("cloud_device_rename", p, AccountJson.Default.AccountDevice, cancel);
    }

    /// <summary>Revokes a device. Revoking this machine also erases its key and session here.</summary>
    public Task<AccountRevocation> RevokeAsync(string thumbprint, CancellationToken cancel = default) =>
        CallAsync("cloud_device_revoke", new() { ["key_thumbprint"] = Thumbprint(thumbprint) }, AccountJson.Default.AccountRevocation, cancel);

    /// <summary>
    /// Keeps a license without account in this one (<c>cloud_license_claim</c>, agent 0.22): the same license, signed for
    /// the account. It goes to one account only, so the app asks the person first; then it checks the signature with its own
    /// keys, and that the id and the product are the same, before replacing its file. <c>missing_scope</c>: this session
    /// cannot, and <see cref="LoginAsync"/> with <c>restart</c> and <c>claim</c> gives one that can.
    /// </summary>
    public async Task<AccountLicense> ClaimLicenseAsync(string file, CancellationToken cancel = default) =>
        (await CallAsync("cloud_license_claim", new() { ["file"] = file }, AccountJson.Default.ClaimedLicense, cancel).ConfigureAwait(false)).License;

    // The space's key and the notes of other devices (§5.3)

    /// <summary>The space's key on this machine, the devices waiting to be approved and who holds the key.</summary>
    public Task<SpaceState> SpaceStateAsync(CancellationToken cancel = default) =>
        CallAsync("cloud_space_state", [], AccountJson.Default.SpaceState, cancel);

    /// <summary>
    /// Makes the space's key and gives its 24 words, once. Nothing is uploaded until <see cref="ConfirmSpaceAsync"/>;
    /// without it in 10 minutes, it is dropped.
    /// </summary>
    public Task<SpaceCreation> CreateSpaceAsync(CancellationToken cancel = default) =>
        CallAsync("cloud_space_create", [], AccountJson.Default.SpaceCreation, cancel);

    /// <summary>The person said they kept the 24 words: uploads epoch 1 and the recovery. Answers the epoch.</summary>
    public Task<int> ConfirmSpaceAsync(string token, CancellationToken cancel = default) =>
        EpochAsync("cloud_space_create_confirm", new() { ["token"] = token }, cancel);

    /// <summary>This machine takes the space's key from the 24 words the person typed. Answers the epoch.</summary>
    public Task<int> RecoverSpaceAsync(string words, CancellationToken cancel = default) =>
        EpochAsync("cloud_space_recover", new() { ["words"] = words }, cancel);

    /// <summary>
    /// Approves a waiting device. <paramref name="words"/> are the six this app showed for it: if they are not that
    /// key's, the agent answers <c>words_mismatch</c> and does nothing.
    /// </summary>
    public Task<int> ApproveAsync(string thumbprint, IReadOnlyList<string> words, CancellationToken cancel = default)
    {
        if (words.Count != 6) throw new AccountException(EngineErrorCodes.InvalidParams, "Son las seis palabras que la app mostró.");
        return EpochAsync("cloud_device_approve",
            new() { ["key_thumbprint"] = Thumbprint(thumbprint), ["words"] = new JsonArray([.. words.Select(w => (JsonNode?)w)]) }, cancel);
    }

    /// <summary>Rejects a waiting device in the space: it gets no key. Revoking it from the account is <see cref="RevokeAsync"/>.</summary>
    public Task<SpaceRejection> RejectAsync(string thumbprint, CancellationToken cancel = default) =>
        CallAsync("cloud_device_reject", new() { ["key_thumbprint"] = Thumbprint(thumbprint) }, AccountJson.Default.SpaceRejection, cancel);

    /// <summary>Whether this machine brings the sources of other devices, when it last looked and the state of each.</summary>
    public Task<SyncState> SyncStateAsync(CancellationToken cancel = default) =>
        CallAsync("cloud_sync_state", [], AccountJson.Default.SyncState, cancel);

    /// <summary>Turns bringing the sources on or off on this machine.</summary>
    public async Task<bool> SetSyncAsync(bool enabled, CancellationToken cancel = default) =>
        (await CallAsync("cloud_sync_set", new() { ["enabled"] = enabled }, AccountJson.Default.EnabledAnswer, cancel).ConfigureAwait(false)).Enabled;

    /// <summary>A pass now, without waiting for it. False when one is already running.</summary>
    public async Task<bool> SyncNowAsync(CancellationToken cancel = default) =>
        (await CallAsync("cloud_sync_now", [], AccountJson.Default.StartedAnswer, cancel).ConfigureAwait(false)).Started;

    /// <summary>Removes a source's replica and its cursor on this machine (a revoked device, or after a conflict).</summary>
    public async Task<bool> ForgetAsync(string deviceId, string app, CancellationToken cancel = default) =>
        (await CallAsync("cloud_sync_forget", new() { ["device_id"] = deviceId, ["app"] = app }, AccountJson.Default.RemovedAnswer, cancel).ConfigureAwait(false)).Removed;

    // What this machine publishes (§5.4)

    /// <summary>The apps and documents this machine publishes and how far, without the network.</summary>
    public Task<PublishState> PublishStateAsync(CancellationToken cancel = default) =>
        CallAsync("cloud_publish_state", [], AccountJson.Default.PublishState, cancel);

    /// <summary>
    /// Turns publishing an app's folder on or off. <paramref name="withHistory"/> also publishes what the folder already
    /// had. Turning it off takes its source out of the cloud (other machines keep their copy).
    /// </summary>
    public async Task<bool> SetPublishingAsync(string app, bool enabled, bool withHistory = false, CancellationToken cancel = default)
    {
        var p = new JsonObject { ["app"] = app, ["enabled"] = enabled };
        if (enabled && withHistory) p["history"] = true;
        return (await CallAsync("cloud_publish_set", p, AccountJson.Default.EnabledAnswer, cancel).ConfigureAwait(false)).Enabled;
    }

    /// <summary>Turns publishing a document on or off. Off takes it out of the cloud and drops the one waiting.</summary>
    public async Task<bool> SetDocPublishingAsync(string doc, bool enabled, CancellationToken cancel = default) =>
        (await CallAsync("cloud_doc_set", new() { ["doc"] = Doc(doc), ["enabled"] = enabled }, AccountJson.Default.EnabledAnswer, cancel).ConfigureAwait(false)).Enabled;

    /// <summary>
    /// Publishes <paramref name="document"/>, whole, as this machine's <paramref name="doc"/>, now or when its minute
    /// ends. <c>not_enabled</c> if the person did not turn it on.
    /// </summary>
    public Task<DocPublication> PublishDocAsync(string doc, JsonObject document, CancellationToken cancel = default) =>
        CallAsync("cloud_doc_publish", new() { ["doc"] = Doc(doc), ["document"] = document.DeepClone() }, AccountJson.Default.DocPublication, cancel);

    /// <summary><paramref name="doc"/> as each other device of the space published it.</summary>
    public Task<DocReading> ReadDocsAsync(string doc, CancellationToken cancel = default) =>
        CallAsync("cloud_doc_read", new() { ["doc"] = Doc(doc) }, AccountJson.Default.DocReading, cancel);

    /// <summary>A device's key thumbprint: 43 base64url characters (§5.2).</summary>
    public static bool IsThumbprint(string s) => s.Length == 43 && s.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_');

    /// <summary>A document's name, <c>^[a-z][a-z0-9.-]{0,63}/[0-9]{1,6}$</c>.</summary>
    public static bool IsDoc(string doc)
    {
        var at = doc.IndexOf('/');
        if (at is < 1 or > 64 || !char.IsAsciiLetterLower(doc[0])) return false;
        return doc[..at].All(c => char.IsAsciiLetterLower(c) || char.IsAsciiDigit(c) || c is '-' or '.')
            && doc.Length - at - 1 is >= 1 and <= 6 && doc[(at + 1)..].All(char.IsAsciiDigit);
    }

    static string Thumbprint(string s) =>
        IsThumbprint(s) ? s : throw new AccountException(EngineErrorCodes.InvalidParams, "Una huella son 43 caracteres base64url.");

    static string Doc(string doc) =>
        IsDoc(doc) ? doc : throw new AccountException(EngineErrorCodes.InvalidParams, "Un documento se llama <nombre>/<versión>.");

    static AccountException Invalid(string message) => new(EngineErrorCodes.InvalidResponse, message);

    /// <summary>A login that waits has an address a browser opens: anything else is never handed to the system.</summary>
    static AccountLogin Checked(AccountLogin login, string method) =>
        !login.IsWaiting || login.Address is not null ? login : throw Invalid($"{method}: el login no trae una dirección web.");

    async Task<int> EpochAsync(string method, JsonObject p, CancellationToken cancel) =>
        (await CallAsync(method, p, AccountJson.Default.EpochAnswer, cancel).ConfigureAwait(false)).Epoch;

    async Task<T> CallAsync<T>(string method, JsonObject p, JsonTypeInfo<T> type, CancellationToken cancel) where T : class
    {
        var data = await DataAsync(method, p, cancel).ConfigureAwait(false);
        try
        {
            return data.Deserialize(type) ?? throw Invalid($"{method}: sin datos.");
        }
        catch (JsonException e)
        {
            // The path says which field; the text of the value never goes into a message (words, tokens).
            throw Invalid($"{method}: {e.Path ?? "$"}");
        }
    }

    async Task<JsonNode?> DataAsync(string method, JsonObject p, CancellationToken cancel)
    {
        try
        {
            return await link.CallAsync(method, p, Capability, Timeout, cancel).ConfigureAwait(false);
        }
        catch (EngineException e)
        {
            throw new AccountException(e.Code, e.Message);
        }
    }
}

/// <summary>
/// An error of the account (§5.2: <c>not_logged_in</c>, <c>device_revoked</c>, <c>cloud_unreachable</c>,
/// <c>auth_error</c>, <c>cloud_error</c>, <c>cloud_module_error</c>…) or of the link to the agent. A <c>cloud_error</c>
/// message comes from the cloud: show it as text, nothing more.
/// </summary>
public sealed class AccountException(string code, string message) : Exception(message)
{
    public string Code { get; } = code;

    /// <summary>The person has to log in (again).</summary>
    public bool NeedsLogin => Code is "not_logged_in" or "device_revoked";

    /// <summary>No network, or the cloud or the agent did not answer: trying later may work.</summary>
    public bool IsTransient => Code is "cloud_unreachable" or EngineErrorCodes.Timeout or EngineErrorCodes.EngineUnavailable
        or EngineErrorCodes.ConnectionLost or EngineErrorCodes.EngineBusy or EngineErrorCodes.ResponseTimeout;

    public override string ToString() => $"{Code}: {Message}";
}
