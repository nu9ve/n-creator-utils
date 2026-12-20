using System.Text.Json;

namespace Nu9ve.ActionProgress;

// nu9ve-action-v1 §3: the record of a long action, read from the data of an `action_progress` reply.
// ActionRecord.Read validates with the same checks, in the same order, as the reference (scripts/action-examples.py)
// and as ActionRecord in swift/Sources/Nu9veAction, so a record gives the same problem in Python, Swift and C#.

/// <summary>The common stages of §3.2, in the order they usually come.</summary>
public enum ActionStage { Preparing, Listing, Scanning, Reviewing, Copying, Verifying, Rendering, Analyzing, Releasing, Writing, Finishing }

/// <summary>The state of a record. <see cref="Unknown"/> is the reply for an id the engine does not know (§2).</summary>
public enum ActionState { Running, Complete, Failed, Cancelled, Unknown }

/// <summary>The unit of the overall measure (§3.1).</summary>
public enum ActionUnit { Bytes, Files, Items, Seconds, Work }

/// <summary>The codes of the contract's words.</summary>
public static class ActionCodes
{
    public static string Code(this ActionStage stage) => stage.ToString().ToLowerInvariant();
    public static string Code(this ActionState state) => state.ToString().ToLowerInvariant();
    public static string Code(this ActionUnit unit) => unit.ToString().ToLowerInvariant();
    public static bool IsFinished(this ActionState state) => state is ActionState.Complete or ActionState.Failed or ActionState.Cancelled;

    public static ActionStage? Stage(string code) =>
        Enum.GetValues<ActionStage>().Select(stage => (ActionStage?)stage).FirstOrDefault(stage => stage!.Value.Code() == code);
    public static ActionState? State(string code) =>
        Enum.GetValues<ActionState>().Select(state => (ActionState?)state).FirstOrDefault(state => state!.Value.Code() == code);
    public static ActionUnit? Unit(string code) =>
        Enum.GetValues<ActionUnit>().Select(unit => (ActionUnit?)unit).FirstOrDefault(unit => unit!.Value.Code() == code);
}

/// <summary>A phase or a step: <c>{index, count, label}</c>, and <c>fraction</c> for a step.</summary>
public sealed record ActionCounter(long Index, long Count, string Label, double? Fraction);

/// <summary>The file in hand.</summary>
public sealed record ActionCurrent(string Name, string From, string To, string Action, long? FileDone, long? FileTotal)
{
    /// <summary><c>file_done / file_total</c>, or null when the file is not measured.</summary>
    public double? Fraction => FileDone is { } done && FileTotal is { } total && total > 0 ? Math.Min(1, (double)done / total) : null;
}

/// <summary>One line of the short log the engine writes. <see cref="Id"/> is its position, stable while the log only grows at the end.</summary>
public sealed record ActionLogEntry(int Id, string At, string Kind, string Name, string Target, string? Text);

/// <summary>A warning of a finished action, or its error.</summary>
public sealed record ActionMessage(string Code, string Message);

/// <summary>What a finished action did (§3.4).</summary>
public sealed record ActionOutcome(string Summary, ActionMessage[] Warnings, string? Receipt);

/// <summary>Why a record is not valid: the reference's problems.</summary>
public static class ActionRecordProblems
{
    public const string NotJson = "not_json";
    public const string NotAnObject = "not_an_object";
    public const string TooLarge = "too_large";
    public const string BadContract = "bad_contract";
    public const string OtherProgressId = "other_progress_id";
    public const string UnknownWithFields = "unknown_with_fields";
    public const string BadState = "bad_state";
    public const string BadAction = "bad_action";
    public const string BadLabel = "bad_label";
    public const string BadStage = "bad_stage";
    public const string BadPhase = "bad_phase";
    public const string BadStep = "bad_step";
    public const string BadOverall = "bad_overall";
    public const string DoneOverTotal = "done_over_total";
    public const string BadUnit = "bad_unit";
    public const string BadFiles = "bad_files";
    public const string BadCurrent = "bad_current";
    public const string BadLog = "bad_log";
    public const string BadCancellable = "bad_cancellable";
    public const string BadInstant = "bad_instant";
    public const string InstantsOutOfOrder = "instants_out_of_order";
    public const string FullWhileRunning = "full_while_running";
    public const string ClosingWhileRunning = "closing_while_running";
    public const string StillWorkingAfterEnd = "still_working_after_end";
    public const string BadOutcome = "bad_outcome";
    public const string CompleteWithoutOutcome = "complete_without_outcome";
    public const string ErrorOnComplete = "error_on_complete";
    public const string CompleteNotFull = "complete_not_full";
    public const string BadResumable = "bad_resumable";
    public const string BadError = "bad_error";
    public const string ErrorOnCancelled = "error_on_cancelled";
}

/// <summary>A valid record. Unknown fields are kept out: an app's own fields do not reach the common view.</summary>
public sealed record ActionRecord
{
    /// <summary>The contract string of every record.</summary>
    public const string Contract = "nu9ve-action/1";
    /// <summary>What an engine that serves <c>action_progress</c> lists in <c>engine_info</c> and in its registry record.</summary>
    public const string Capability = "action_progress_v1";
    public const string Method = "action_progress";
    public const int MaxRecordBytes = 256 * 1024;
    public const int MaxLog = 60;
    public const int MaxWarnings = 20;
    public const long MaxSafe = 9_007_199_254_740_991;

    public required string ProgressId { get; init; }
    public required ActionState State { get; init; }
    public string Action { get; init; } = "";
    public string? Label { get; init; }
    /// <summary>A common stage, or <c>&lt;app&gt;.&lt;stage&gt;</c>.</summary>
    public string Stage { get; init; } = "preparing";
    public ActionCounter? Phase { get; init; }
    public ActionCounter? Step { get; init; }
    public long OverallDone { get; init; }
    public long? OverallTotal { get; init; }
    public ActionUnit Unit { get; init; } = ActionUnit.Items;
    public long? FilesDone { get; init; }
    public long? FilesTotal { get; init; }
    public ActionCurrent? Current { get; init; }
    public ActionLogEntry[] Log { get; init; } = Array.Empty<ActionLogEntry>();
    public bool Cancellable { get; init; }
    /// <summary>Seconds since 1970, from the three instants.</summary>
    public double StartedAt { get; init; }
    public double ProgressedAt { get; init; }
    public double UpdatedAt { get; init; }
    /// <summary>The instants as written, so two records of one action compare exactly.</summary>
    public string StartedAtText { get; init; } = "";
    public string UpdatedAtText { get; init; } = "";
    public ActionOutcome? Outcome { get; init; }
    public ActionMessage? Error { get; init; }
    public bool? Resumable { get; init; }

    /// <summary>The common stage, or null for an app's own one.</summary>
    public ActionStage? CommonStage => ActionCodes.Stage(Stage);

    /// <summary><c>overall_done / overall_total</c>, or null when the total is not known (an indeterminate bar).</summary>
    public double? Fraction => OverallTotal is { } total && total > 0 ? (double)OverallDone / total : null;

    /// <summary>The record of an <c>unknown</c> reply.</summary>
    public static ActionRecord Unknown(string progressId) => new() { ProgressId = progressId, State = ActionState.Unknown };

    /// <summary>Whether <paramref name="id"/> can be a <c>progress_id</c> (§1): <c>^[a-z0-9][a-z0-9._:-]{0,127}$</c>.</summary>
    public static bool IsProgressId(string id) => ActionPatterns.ProgressId(id);

    /// <summary>The <c>action_progress</c> request's params (§2): null when they are right, otherwise <c>invalid_params</c>.</summary>
    public static string? ParamsProblem(JsonElement? parameters)
    {
        if (parameters is not { ValueKind: JsonValueKind.Object } p) return "invalid_params";
        return p.EnumerateObject().Count() == 1 && p.TryGetProperty("progress_id", out var id) && id.ValueKind == JsonValueKind.String
               && ActionPatterns.ProgressId(id.GetString()!)
            ? null
            : "invalid_params";
    }

    /// <summary>
    /// Reads and validates the data of an <c>action_progress</c> reply for <paramref name="progressId"/>. The record, or
    /// null with the reference's problem.
    /// </summary>
    public static ActionRecord? Read(ReadOnlyMemory<byte> utf8, string progressId, out string? problem)
    {
        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(utf8);
        }
        catch (JsonException)
        {
            problem = ActionRecordProblems.NotJson;
            return null;
        }
        using (doc)
        {
            if (doc.RootElement.ValueKind != JsonValueKind.Object)
            {
                problem = ActionRecordProblems.NotAnObject;
                return null;
            }
            if (utf8.Length > MaxRecordBytes)
            {
                problem = ActionRecordProblems.TooLarge;
                return null;
            }
            try
            {
                var record = Parse(doc.RootElement, progressId);
                problem = null;
                return record;
            }
            catch (RecordException e)
            {
                problem = e.Problem;
                return null;
            }
            catch (InvalidOperationException)
            {
                // A string with a lone surrogate cannot be read as text.
                problem = ActionRecordProblems.NotJson;
                return null;
            }
        }
    }

    /// <summary>The same for the text of the reply's <c>data</c>.</summary>
    public static ActionRecord? Read(string text, string progressId, out string? problem) =>
        Read(System.Text.Encoding.UTF8.GetBytes(text), progressId, out problem);

    sealed class RecordException(string problem) : Exception(problem)
    {
        public string Problem { get; } = problem;
    }

    static RecordException Fail(string problem) => new(problem);

    static ActionRecord Parse(JsonElement record, string progressId)
    {
        if (Str(record, "contract") != Contract) throw Fail(ActionRecordProblems.BadContract);
        if (Str(record, "progress_id") != progressId) throw Fail(ActionRecordProblems.OtherProgressId);
        var stateText = Str(record, "state");
        if (stateText == "unknown")
        {
            var keys = Keys(record);
            if (!keys.SetEquals(new[] { "contract", "progress_id", "state" })) throw Fail(ActionRecordProblems.UnknownWithFields);
            return Unknown(progressId);
        }
        if (stateText is null || ActionCodes.State(stateText) is not { } state || state == ActionState.Unknown)
            throw Fail(ActionRecordProblems.BadState);
        if (Str(record, "action") is not { } action || !ActionPatterns.Word(action)) throw Fail(ActionRecordProblems.BadAction);
        string? label = null;
        if (record.TryGetProperty("label", out var labelValue))
        {
            if (labelValue.ValueKind != JsonValueKind.String || !ShortText(labelValue.GetString()!, 200)) throw Fail(ActionRecordProblems.BadLabel);
            label = labelValue.GetString();
        }
        if (Str(record, "stage") is not { } stage || !(ActionCodes.Stage(stage) is not null || ActionPatterns.AppStage(stage)))
            throw Fail(ActionRecordProblems.BadStage);
        var phase = record.TryGetProperty("phase", out var phaseValue) ? Counter(phaseValue, step: false) : null;
        var step = record.TryGetProperty("step", out var stepValue) ? Counter(stepValue, step: true) : null;
        if (!record.TryGetProperty("overall_done", out var doneValue) || Count(doneValue) is not { } done) throw Fail(ActionRecordProblems.BadOverall);
        if (!record.TryGetProperty("overall_total", out var totalValue)) throw Fail(ActionRecordProblems.BadOverall);
        long? total = null;
        if (totalValue.ValueKind != JsonValueKind.Null)
        {
            if (Count(totalValue) is not { } value) throw Fail(ActionRecordProblems.BadOverall);
            total = value;
        }
        if (total is > 0 && done > total) throw Fail(ActionRecordProblems.DoneOverTotal);
        if (Str(record, "unit") is not { } unitText || ActionCodes.Unit(unitText) is not { } unit) throw Fail(ActionRecordProblems.BadUnit);
        long? filesDone = null, filesTotal = null;
        foreach (var key in new[] { "files_done", "files_total" })
        {
            if (!record.TryGetProperty(key, out var value)) continue;
            if (Count(value) is not { } files) throw Fail(ActionRecordProblems.BadFiles);
            if (key == "files_done") filesDone = files; else filesTotal = files;
        }
        if (filesDone is { } fd && filesTotal is { } ft && fd > ft) throw Fail(ActionRecordProblems.BadFiles);
        var current = record.TryGetProperty("current", out var currentValue) ? CurrentFile(currentValue) : null;
        var log = record.TryGetProperty("log", out var logValue) ? LogEntries(logValue) : Array.Empty<ActionLogEntry>();
        if (!record.TryGetProperty("cancellable", out var cancellableValue) || Boolean(cancellableValue) is not { } cancellable)
            throw Fail(ActionRecordProblems.BadCancellable);
        if (Str(record, "started_at") is not { } startedText || ActionInstant.Parse(startedText) is not { } started
            || ActionInstant.Parse(Str(record, "progressed_at") ?? "") is not { } progressed
            || Str(record, "updated_at") is not { } updatedText || ActionInstant.Parse(updatedText) is not { } updated)
            throw Fail(ActionRecordProblems.BadInstant);
        if (!(started <= progressed && progressed <= updated)) throw Fail(ActionRecordProblems.InstantsOutOfOrder);
        var parsed = new ActionRecord
        {
            ProgressId = progressId, State = state, Action = action, Label = label, Stage = stage, Phase = phase, Step = step,
            OverallDone = done, OverallTotal = total, Unit = unit, FilesDone = filesDone, FilesTotal = filesTotal,
            Current = current, Log = log, Cancellable = cancellable, StartedAt = started, ProgressedAt = progressed,
            UpdatedAt = updated, StartedAtText = startedText, UpdatedAtText = updatedText,
        };
        var full = total is > 0;
        if (state == ActionState.Running)
        {
            if (full && done == total) throw Fail(ActionRecordProblems.FullWhileRunning);
            if (new[] { "outcome", "error", "resumable" }.Any(key => record.TryGetProperty(key, out _)))
                throw Fail(ActionRecordProblems.ClosingWhileRunning);
            return parsed;
        }
        // §3.4: a finished record
        if (cancellable || (record.TryGetProperty("current", out var stillCurrent) && Truthy(stillCurrent)))
            throw Fail(ActionRecordProblems.StillWorkingAfterEnd);
        if (record.TryGetProperty("outcome", out var outcomeValue)) parsed = parsed with { Outcome = ParseOutcome(outcomeValue) };
        if (state == ActionState.Complete)
        {
            if (parsed.Outcome is null) throw Fail(ActionRecordProblems.CompleteWithoutOutcome);
            if (record.TryGetProperty("error", out _) || record.TryGetProperty("resumable", out _)) throw Fail(ActionRecordProblems.ErrorOnComplete);
            if (full && done != total) throw Fail(ActionRecordProblems.CompleteNotFull);
            return parsed;
        }
        if (!record.TryGetProperty("resumable", out var resumableValue) || Boolean(resumableValue) is not { } resumable)
            throw Fail(ActionRecordProblems.BadResumable);
        parsed = parsed with { Resumable = resumable };
        if (state == ActionState.Failed)
        {
            if (!record.TryGetProperty("error", out var error) || error.ValueKind != JsonValueKind.Object
                || !Keys(error).SetEquals(new[] { "code", "message" })
                || Str(error, "code") is not { } code || !ActionPatterns.Word(code)
                || Str(error, "message") is not { } message || !ShortText(message, 500))
                throw Fail(ActionRecordProblems.BadError);
            parsed = parsed with { Error = new ActionMessage(code, message) };
        }
        else if (record.TryGetProperty("error", out _))
        {
            throw Fail(ActionRecordProblems.ErrorOnCancelled);
        }
        return parsed;
    }

    static ActionCounter Counter(JsonElement value, bool step)
    {
        var problem = step ? ActionRecordProblems.BadStep : ActionRecordProblems.BadPhase;
        if (value.ValueKind != JsonValueKind.Object) throw Fail(problem);
        var keys = Keys(value);
        var allowed = step ? new[] { "index", "count", "label", "fraction" } : new[] { "index", "count", "label" };
        if (!keys.IsSubsetOf(allowed) || !keys.IsSupersetOf(new[] { "index", "count", "label" })) throw Fail(problem);
        if (Integer(value.GetProperty("index")) is not { } index || Integer(value.GetProperty("count")) is not { } count
            || index < 1 || index > count || count > MaxSafe)
            throw Fail(problem);
        if (Str(value, "label") is not { } label || !ShortText(label, 200)) throw Fail(problem);
        double? fraction = null;
        if (value.TryGetProperty("fraction", out var raw) && raw.ValueKind != JsonValueKind.Null)
        {
            if (raw.ValueKind != JsonValueKind.Number || !raw.TryGetDouble(out var number) || number < 0 || number > 1) throw Fail(problem);
            fraction = number;
        }
        return new ActionCounter(index, count, label, fraction);
    }

    static ActionCurrent CurrentFile(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Object || Str(value, "name") is not { } name || !ShortText(name, 255) || name.Contains('/'))
            throw Fail(ActionRecordProblems.BadCurrent);
        var texts = new Dictionary<string, string>();
        foreach (var key in new[] { "from", "to", "action" })
        {
            if (!value.TryGetProperty(key, out var text)) continue;
            if (text.ValueKind != JsonValueKind.String) throw Fail(ActionRecordProblems.BadCurrent);
            texts[key] = text.GetString()!;
        }
        var sizes = new Dictionary<string, long>();
        foreach (var key in new[] { "file_done", "file_total" })
        {
            if (!value.TryGetProperty(key, out var size)) continue;
            if (Count(size) is not { } bytes) throw Fail(ActionRecordProblems.BadCurrent);
            sizes[key] = bytes;
        }
        if (sizes.TryGetValue("file_done", out var fileDone) && sizes.TryGetValue("file_total", out var fileTotal) && fileDone > fileTotal)
            throw Fail(ActionRecordProblems.BadCurrent);
        return new ActionCurrent(name, texts.GetValueOrDefault("from", ""), texts.GetValueOrDefault("to", ""),
            texts.GetValueOrDefault("action", ""),
            sizes.TryGetValue("file_done", out var d) ? d : null, sizes.TryGetValue("file_total", out var t) ? t : null);
    }

    static ActionLogEntry[] LogEntries(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Array || value.GetArrayLength() > MaxLog) throw Fail(ActionRecordProblems.BadLog);
        var entries = new List<ActionLogEntry>();
        foreach (var line in value.EnumerateArray())
        {
            if (line.ValueKind != JsonValueKind.Object || Str(line, "at") is not { } at || ActionInstant.Parse(at) is null
                || Str(line, "kind") is not { } kind || !ActionPatterns.Word(kind) || Str(line, "name") is not { } name)
                throw Fail(ActionRecordProblems.BadLog);
            foreach (var key in new[] { "target", "text" })
                if (line.TryGetProperty(key, out var extra) && extra.ValueKind != JsonValueKind.String) throw Fail(ActionRecordProblems.BadLog);
            entries.Add(new ActionLogEntry(entries.Count, at, kind, name, Str(line, "target") ?? "", Str(line, "text")));
        }
        return entries.ToArray();
    }

    static ActionOutcome ParseOutcome(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Object || Str(value, "summary") is not { } summary || !ShortText(summary, 500))
            throw Fail(ActionRecordProblems.BadOutcome);
        var warnings = new List<ActionMessage>();
        if (value.TryGetProperty("warnings", out var list))
        {
            if (list.ValueKind != JsonValueKind.Array || list.GetArrayLength() > MaxWarnings) throw Fail(ActionRecordProblems.BadOutcome);
            foreach (var item in list.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object || !Keys(item).SetEquals(new[] { "code", "message" })
                    || Str(item, "code") is not { } code || !ActionPatterns.Word(code)
                    || Str(item, "message") is not { } message || !ShortText(message, 500))
                    throw Fail(ActionRecordProblems.BadOutcome);
                warnings.Add(new ActionMessage(code, message));
            }
        }
        string? receipt = null;
        if (value.TryGetProperty("receipt", out var raw) && raw.ValueKind != JsonValueKind.Null)
        {
            if (raw.ValueKind != JsonValueKind.String || !IsAbsolutePath(raw.GetString()!)) throw Fail(ActionRecordProblems.BadOutcome);
            receipt = raw.GetString();
        }
        return new ActionOutcome(summary, warnings.ToArray(), receipt);
    }

    // MARK: JSON helpers

    static HashSet<string> Keys(JsonElement obj) => obj.EnumerateObject().Select(p => p.Name).ToHashSet(StringComparer.Ordinal);

    static string? Str(JsonElement obj, string name) =>
        obj.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;

    /// <summary>An integer that is not a boolean nor written with a fraction or exponent.</summary>
    static long? Integer(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Number) return null;
        var raw = value.GetRawText();
        if (raw.AsSpan().IndexOfAny('.', 'e', 'E') >= 0) return null;
        return value.TryGetInt64(out var number) ? number : null;
    }

    /// <summary>A count of §3.1: an integer from 0 to 2^53 − 1.</summary>
    static long? Count(JsonElement value) => Integer(value) is { } number && number >= 0 && number <= MaxSafe ? number : null;

    static bool? Boolean(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.True => true,
        JsonValueKind.False => false,
        _ => null,
    };

    /// <summary>Like Python's truthiness, for the <c>current</c> of a finished record.</summary>
    static bool Truthy(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.Null or JsonValueKind.Undefined or JsonValueKind.False => false,
        JsonValueKind.Object => value.EnumerateObject().Any(),
        JsonValueKind.Array => value.GetArrayLength() > 0,
        JsonValueKind.String => value.GetString()!.Length > 0,
        JsonValueKind.Number => value.TryGetDouble(out var number) && number != 0,
        _ => true,
    };

    /// <summary>Between 1 and <paramref name="limit"/> code points, without NUL.</summary>
    static bool ShortText(string text, int limit)
    {
        var count = 0;
        foreach (var rune in text.EnumerateRunes())
        {
            if (rune.Value == 0) return false;
            count++;
        }
        return count > 0 && count <= limit;
    }

    static bool IsAbsolutePath(string path) =>
        path.StartsWith('/')
        || (path.Length >= 3 && char.IsAsciiLetter(path[0]) && path[1] == ':' && path[2] is '\\' or '/');
}

/// <summary>§3.3 and §3.4 between two valid records of one action, read in this order.</summary>
public static class ActionSteps
{
    /// <summary>Null, or the rule the second record breaks: <c>running_after_end</c>, <c>updated_went_back</c>, <c>fraction_went_back</c>.</summary>
    public static string? Problem(ActionRecord before, ActionRecord after)
    {
        if (before.State == ActionState.Unknown || after.State == ActionState.Unknown) return null;
        if (after.StartedAtText != before.StartedAtText) return null; // another action with the same id (§1)
        if (before.State != ActionState.Running && after.State == ActionState.Running) return "running_after_end";
        if (after.UpdatedAt < before.UpdatedAt) return "updated_went_back";
        if (before.Fraction is { } a && after.Fraction is { } b && b < a) return "fraction_went_back";
        return null;
    }
}

/// <summary>The instants of the contract: RFC 3339 in UTC with <c>Z</c> and an optional fraction of a second.</summary>
public static class ActionInstant
{
    /// <summary>Seconds since 1970, or null when the text is not such an instant.</summary>
    public static double? Parse(string text)
    {
        if (text.Length < 20 || text[^1] != 'Z') return null;
        int? Digits(int from, int to)
        {
            var value = 0;
            for (var i = from; i < to; i++)
            {
                if (i >= text.Length || text[i] is < '0' or > '9') return null;
                value = value * 10 + (text[i] - '0');
            }
            return value;
        }
        if (text[4] != '-' || text[7] != '-' || text[10] != 'T' || text[13] != ':' || text[16] != ':') return null;
        if (Digits(0, 4) is not { } year || Digits(5, 7) is not { } month || Digits(8, 10) is not { } day
            || Digits(11, 13) is not { } hour || Digits(14, 16) is not { } minute || Digits(17, 19) is not { } second)
            return null;
        var fraction = 0.0;
        if (text.Length > 20)
        {
            var count = text.Length - 21;
            if (text[19] != '.' || count is < 1 or > 9 || Digits(20, 20 + count) is not { } value) return null;
            fraction = value / Math.Pow(10, count);
        }
        if (month is < 1 or > 12 || hour >= 24 || minute >= 60 || second >= 60 || year < 1) return null;
        if (day < 1 || day > DateTime.DaysInMonth(year, month)) return null;
        var instant = new DateTime(year, month, day, hour, minute, second, DateTimeKind.Utc);
        return (instant - DateTime.UnixEpoch).TotalSeconds + fraction;
    }
}

static class ActionPatterns
{
    static bool Lower(char c) => c is >= 'a' and <= 'z';
    static bool Digit(char c) => c is >= '0' and <= '9';

    /// <summary><c>^[a-z0-9][a-z0-9._:-]{0,127}$</c></summary>
    public static bool ProgressId(string text)
    {
        if (text.Length is 0 or > 128 || !(Lower(text[0]) || Digit(text[0]))) return false;
        foreach (var c in text.AsSpan(1))
            if (!(Lower(c) || Digit(c) || c is '.' or '_' or ':' or '-')) return false;
        return true;
    }

    /// <summary><c>^[a-z][a-z0-9_]{0,63}$</c>: actions, kinds and codes.</summary>
    public static bool Word(string text) => Word(text.AsSpan(), 64);

    static bool Word(ReadOnlySpan<char> text, int max)
    {
        if (text.Length == 0 || text.Length > max || !Lower(text[0])) return false;
        foreach (var c in text[1..])
            if (!(Lower(c) || Digit(c) || c == '_')) return false;
        return true;
    }

    /// <summary><c>^[a-z][a-z0-9-]{0,31}\.[a-z][a-z0-9_]{0,63}$</c></summary>
    public static bool AppStage(string text)
    {
        var dot = text.IndexOf('.');
        if (dot < 0 || text.IndexOf('.', dot + 1) >= 0) return false;
        var app = text.AsSpan(0, dot);
        if (app.Length is 0 or > 32 || !Lower(app[0])) return false;
        foreach (var c in app[1..])
            if (!(Lower(c) || Digit(c) || c == '-')) return false;
        return Word(text.AsSpan(dot + 1), 64);
    }
}
