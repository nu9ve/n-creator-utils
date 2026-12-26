using System.Text.Json.Serialization;

namespace Nu9ve.Account;

// What the agent answers for `cloud_v1` (nu9ve-agent-v1 §5.2 to §5.4), the same types as Swift's Nu9veAccount.
// Times are UTC, ISO 8601, as text. Unknown fields are ignored.

/// <summary><c>cloud_state</c> (§5.2).</summary>
public sealed record AccountState
{
    public required bool LoggedIn { get; init; }
    /// <summary>The account's id, when logged in.</summary>
    public string? Principal { get; init; }
    public IReadOnlyList<string>? Scopes { get; init; }
    /// <summary>This machine as the account has it, or null when it is not registered (or not logged in).</summary>
    public AccountDevice? Device { get; init; }
    /// <summary>The account revoked this machine: its key is gone, and logging in again makes a new one.</summary>
    public bool Revoked { get; init; }
    /// <summary>The login in progress, the last one that failed, or null.</summary>
    public AccountLogin? Login { get; init; }
}

public enum AccountLoginState { Waiting, Failed }

/// <summary>
/// A login: waiting for the person in the browser (<see cref="Url"/>, to show in case the browser did not open, and
/// <see cref="Since"/>) or the last that failed (<see cref="Code"/>, <see cref="Message"/>).
/// </summary>
public sealed record AccountLogin
{
    public required AccountLoginState State { get; init; }
    public string? Url { get; init; }
    public string? Since { get; init; }
    public string? Code { get; init; }
    public string? Message { get; init; }

    [JsonIgnore] public bool IsWaiting => State == AccountLoginState.Waiting;

    /// <summary>The address of a waiting login, only when it is one a browser opens (http or https); else null.</summary>
    [JsonIgnore] public Uri? Address =>
        IsWaiting && Uri.TryCreate(Url, UriKind.Absolute, out var uri) && uri.Scheme is "https" or "http" ? uri : null;
}

/// <summary>A device of the account.</summary>
public sealed record AccountDevice
{
    public required string Name { get; init; }
    /// <summary><c>macos</c>, <c>windows</c>, <c>linux</c>…, as the module registered it.</summary>
    public string? Platform { get; init; }
    /// <summary>The device's identity: its key's thumbprint, 43 base64url characters.</summary>
    public required string KeyThumbprint { get; init; }
    public string? CreatedAt { get; init; }
    public string? LastSeenAt { get; init; }
    /// <summary>This machine.</summary>
    public bool Current { get; init; }
}

/// <summary><c>cloud_device_revoke</c>.</summary>
public sealed record AccountRevocation
{
    public required string KeyThumbprint { get; init; }
    public required string RevokedAt { get; init; }
}

/// <summary>A license of the account (<c>cloud_license_claim</c>).</summary>
public sealed record AccountLicense
{
    public required string Id { get; init; }
    public required string Product { get; init; }
    /// <summary><c>YYYY-MM-DD</c>: the last build date it covers.</summary>
    public required string UpdatesUntil { get; init; }
    /// <summary><c>active</c> or <c>revoked</c>.</summary>
    public required string State { get; init; }
    /// <summary>The license file as text, not checked; null when it was born revoked.</summary>
    public string? File { get; init; }

    /// <summary>Refunded or withdrawn. A state this client does not know is not a revocation.</summary>
    [JsonIgnore] public bool Revoked => State == "revoked";
}

/// <summary>Where this machine stands with the space's key.</summary>
public enum SpaceHere
{
    /// <summary>The space has no key yet: offer to make it (24 words) or to recover it.</summary>
    [JsonStringEnumMemberName("no_space")] NoSpace,
    /// <summary>The space has a key and this machine waits for another one to approve it.</summary>
    [JsonStringEnumMemberName("needs_approval")] NeedsApproval,
    [JsonStringEnumMemberName("ready")] Ready,
}

/// <summary><c>cloud_space_state</c> (§5.3).</summary>
public sealed record SpaceState
{
    public string? SpaceId { get; init; }
    public int? Epoch { get; init; }
    public required SpaceHere Here { get; init; }
    /// <summary>A device was revoked: a machine with the key makes a new epoch.</summary>
    public bool Rotate { get; init; }
    public IReadOnlyList<PendingDevice> Pending { get; init; } = [];
    public IReadOnlyList<SpaceHolder> Holders { get; init; } = [];
    /// <summary>Whether the recovery with the 24 words exists.</summary>
    public bool Recovery { get; init; }
}

/// <summary>
/// A device waiting to be approved, with the six words of its key to compare (show them numbered, with accents, and say
/// they are not a password: nu9ve-words-v1 §3).
/// </summary>
public sealed record PendingDevice
{
    public required string KeyThumbprint { get; init; }
    public required string Name { get; init; }
    public required string Platform { get; init; }
    public required string CreatedAt { get; init; }
    public required IReadOnlyList<string> Words { get; init; }
}

/// <summary>A device that holds the space's key.</summary>
public sealed record SpaceHolder
{
    public required string KeyThumbprint { get; init; }
    public required string Name { get; init; }
    public required string Platform { get; init; }
}

/// <summary><c>cloud_space_create</c>: the 24 words, shown once, and the token that confirms them. Never logged: <c>ToString</c> hides both.</summary>
public sealed record SpaceCreation
{
    public required IReadOnlyList<string> Words { get; init; }
    public required string Token { get; init; }
    public override string ToString() => "SpaceCreation";
}

/// <summary><c>cloud_device_reject</c>.</summary>
public sealed record SpaceRejection
{
    public required string KeyThumbprint { get; init; }
    public required string State { get; init; }
}

/// <summary><c>cloud_sync_state</c> (§5.3 and §5.4).</summary>
public sealed record SyncState
{
    public required bool Enabled { get; init; }
    /// <summary>Null before the first pass.</summary>
    public string? LastPollAt { get; init; }
    public string? NextPollAt { get; init; }
    public IReadOnlyList<SyncFeed> Feeds { get; init; } = [];
    /// <summary>What the last pass published: one line per app turned on.</summary>
    public IReadOnlyList<SyncPublished> Published { get; init; } = [];
    /// <summary>The publishing of the last pass failed whole, or null.</summary>
    public SyncProblem? PublishError { get; init; }
}

public sealed record SyncProblem
{
    public required string Code { get; init; }
    public string? Message { get; init; }
}

public enum SyncFeedState
{
    Ok,
    /// <summary>Something is missing; it retries.</summary>
    Gap,
    /// <summary>Until the person forgets it.</summary>
    Conflict,
    /// <summary>The device was revoked.</summary>
    Paused,
    /// <summary>With <see cref="SyncFeed.Message"/>.</summary>
    Error,
}

/// <summary>One source of another device, as this machine has it.</summary>
public sealed record SyncFeed
{
    public required SyncFeedDevice Device { get; init; }
    public required string App { get; init; }
    public required SyncFeedState State { get; init; }
    public long SeqApplied { get; init; }
    public int Items { get; init; }
    public string? LastChangeAt { get; init; }
    public int Conflicts { get; init; }
    /// <summary>Text from the module, to show as is.</summary>
    public string? Message { get; init; }
}

public sealed record SyncFeedDevice
{
    public required string DeviceId { get; init; }
    public required string Name { get; init; }
    public required string Platform { get; init; }
    public required string KeyThumbprint { get; init; }
    public required bool Active { get; init; }
}

public sealed record SyncPublished
{
    public required string App { get; init; }
    public required bool Published { get; init; }
    public long? Seq { get; init; }
    public bool? Compacted { get; init; }
    /// <summary>The error code of this app, if it failed.</summary>
    public string? Error { get; init; }
}

/// <summary><c>cloud_publish_state</c> (§5.4).</summary>
public sealed record PublishState
{
    public IReadOnlyList<PublishedApp> Apps { get; init; } = [];
    public IReadOnlyList<PublishedDoc> Docs { get; init; } = [];
    /// <summary>The apps the person turned off, to offer them again; empty when the module does not say.</summary>
    public IReadOnlyList<string> Off { get; init; } = [];
}

/// <summary><c>None</c>: from when it was turned on; <c>All</c>: with what the folder already had.</summary>
public enum PublishHistory { None, All }

/// <summary><c>Waiting</c>: nothing out yet.</summary>
public enum PublishStatus { Waiting, Ok, Error }

/// <summary>An app whose folder this machine publishes.</summary>
public sealed record PublishedApp
{
    public required string App { get; init; }
    public required PublishHistory History { get; init; }
    /// <summary>The last <c>seq</c> that went out.</summary>
    public required long Seq { get; init; }
    public required PublishStatus State { get; init; }
    public string? PublishedAt { get; init; }
    /// <summary>Text from the module, to show as is.</summary>
    public string? Message { get; init; }
}

/// <summary>A document this machine publishes.</summary>
public sealed record PublishedDoc
{
    public required string Doc { get; init; }
    public long Version { get; init; }
    public string? PublishedAt { get; init; }
    /// <summary>One waits for its turn, and goes out at <see cref="DueAt"/> by itself.</summary>
    public bool Waiting { get; init; }
    public string? DueAt { get; init; }
}

/// <summary><c>cloud_doc_publish</c>.</summary>
public sealed record DocPublication
{
    public required string Doc { get; init; }
    /// <summary>It went out now. False and not <see cref="Waiting"/>: it was the same as the last one.</summary>
    public required bool Published { get; init; }
    public long? Version { get; init; }
    public bool Waiting { get; init; }
    public string? DueAt { get; init; }
}

/// <summary><c>cloud_doc_read</c>.</summary>
public sealed record DocReading
{
    public required string Doc { get; init; }
    public required IReadOnlyList<ForeignDoc> Docs { get; init; }
    /// <summary>How many did not pass the checks.</summary>
    public int Refused { get; init; }
}

/// <summary>A document of another device: validate it with its contract before using it.</summary>
public sealed record ForeignDoc
{
    public required string DeviceId { get; init; }
    public string? Writer { get; init; }
    public required long Version { get; init; }
    public string? WrittenAt { get; init; }
    public required System.Text.Json.JsonElement DocumentUntrusted { get; init; }
}

sealed record Cancelled { [JsonPropertyName("cancelled")] public required bool Value { get; init; } }
sealed record DeviceList { public required IReadOnlyList<AccountDevice> Devices { get; init; } }
sealed record ClaimedLicense { public required AccountLicense License { get; init; } }
sealed record EpochAnswer { public required int Epoch { get; init; } }
sealed record EnabledAnswer { public required bool Enabled { get; init; } }
sealed record StartedAnswer { public required bool Started { get; init; } }
sealed record RemovedAnswer { public required bool Removed { get; init; } }

/// <summary>The agent's JSON is snake_case. Generated, so a trimmed app keeps it.</summary>
[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.SnakeCaseLower, UseStringEnumConverter = true, RespectNullableAnnotations = true)]
[JsonSerializable(typeof(AccountState)), JsonSerializable(typeof(AccountLogin)), JsonSerializable(typeof(AccountDevice))]
[JsonSerializable(typeof(AccountRevocation)), JsonSerializable(typeof(SpaceState)), JsonSerializable(typeof(SpaceCreation))]
[JsonSerializable(typeof(SpaceRejection)), JsonSerializable(typeof(SyncState)), JsonSerializable(typeof(PublishState))]
[JsonSerializable(typeof(DocPublication)), JsonSerializable(typeof(DocReading)), JsonSerializable(typeof(Cancelled))]
[JsonSerializable(typeof(DeviceList)), JsonSerializable(typeof(EpochAnswer)), JsonSerializable(typeof(EnabledAnswer))]
[JsonSerializable(typeof(StartedAnswer)), JsonSerializable(typeof(RemovedAnswer)), JsonSerializable(typeof(ClaimedLicense))]
sealed partial class AccountJson : JsonSerializerContext;
