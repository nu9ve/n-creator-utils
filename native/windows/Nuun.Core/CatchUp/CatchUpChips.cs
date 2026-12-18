using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.CatchUp;

/// <summary>A kind of «Poner al día» row: one chip each, in this order (NuunCore/CatchupChips.swift `Kind`).</summary>
public enum CatchUpKind { Card, Stalker, Missions, Finals, Work, Closure, Music, Conversations, WorkCopy, Plan, Job }

/// <summary>
/// How a row stands before the run: it prepares on its own (green), it needs the person (amber) or it cannot go yet
/// (red). From the least to the most urgent: a chip takes the worst of its rows.
/// </summary>
public enum CatchUpStatus { Auto = 0, Review = 1, Blocked = 2 }

/// <summary>One row of «Poner al día» as the chips see it. <see cref="Checked"/>: in the batch (what «Poner al día · N» counts).</summary>
public sealed record CatchUpEntry(string Id, CatchUpKind Kind, CatchUpStatus Status, bool Checked);

/// <summary>The rows of one kind, in the list's order, with the worst status of its rows.</summary>
public sealed record CatchUpChip(CatchUpKind Kind, IReadOnlyList<string> Ids, CatchUpStatus Status, int Checked)
{
    public int Count => Ids.Count;

    /// <summary>«3», or «2/3» when only some of its rows are checked.</summary>
    public string CountLabel => Checked == Count || Checked == 0 ? Count.ToString(System.Globalization.CultureInfo.InvariantCulture) : $"{Checked}/{Count}";
}

/// <summary>«N se preparan solos · N por revisar · N bloqueados», by row.</summary>
public readonly record struct CatchUpSummary(int Auto, int Review, int Blocked)
{
    public bool IsEmpty => Auto + Review + Blocked == 0;

    public string Text
    {
        get
        {
            var parts = new List<string>();
            if (Auto > 0) parts.Add(Loc.F("{0} se preparan solos", Auto));
            if (Review > 0) parts.Add(Loc.F("{0} por revisar", Review));
            if (Blocked > 0) parts.Add(Loc.Count(Blocked, "{0} bloqueado", "{0} bloqueados"));
            return parts.Count == 0 ? Loc.T("Todo al día") : string.Join(" · ", parts);
        }
    }

    /// <summary>The theme role of the state: success when all is well, danger with a blocked row, warning with one to review.</summary>
    public string Role => IsEmpty ? "success" : Blocked > 0 ? "danger" : Review > 0 ? "warning" : "success";
}

/// <summary>
/// «Poner al día» as one row of fixed height (Mac CatchupChips, 2026-12-08): every pending thing is the same catch-up
/// with another icon, so Inicio groups the rows by kind into chips with a count and a state color. What runs is still
/// decided inside the run; a chip only opens it at its kind. Pure, so the grouping and the summary test without a window.
/// </summary>
public static class CatchUpChips
{
    /// <summary>The chips of a list: one per kind present, in <see cref="CatchUpKind"/> order.</summary>
    public static IReadOnlyList<CatchUpChip> Chips(IEnumerable<CatchUpEntry> entries)
    {
        var all = entries.ToList();
        var chips = new List<CatchUpChip>();
        foreach (var kind in Enum.GetValues<CatchUpKind>())
        {
            var rows = all.Where(e => e.Kind == kind).ToList();
            if (rows.Count == 0) continue;
            chips.Add(new(kind, rows.Select(r => r.Id).ToList(), rows.Max(r => r.Status), rows.Count(r => r.Checked)));
        }
        return chips;
    }

    public static CatchUpSummary Summarize(IEnumerable<CatchUpEntry> entries)
    {
        int auto = 0, review = 0, blocked = 0;
        foreach (var entry in entries)
        {
            switch (entry.Status)
            {
                case CatchUpStatus.Auto: auto++; break;
                case CatchUpStatus.Review: review++; break;
                default: blocked++; break;
            }
        }
        return new(auto, review, blocked);
    }

    /// <summary>
    /// Where a chip opens the run: its first checked row that is not blocked, else its first row that is not blocked;
    /// null when all of its rows are blocked (the chip then opens the fix).
    /// </summary>
    public static string? Target(CatchUpChip chip, IEnumerable<CatchUpEntry> entries)
    {
        var byId = entries.GroupBy(e => e.Id).ToDictionary(g => g.Key, g => g.First());
        var rows = chip.Ids.Where(byId.ContainsKey).Select(id => byId[id]).Where(e => e.Status != CatchUpStatus.Blocked).ToList();
        return (rows.FirstOrDefault(r => r.Checked) ?? rows.FirstOrDefault())?.Id;
    }

    /// <summary>
    /// Whether a mounted card is a pending row (U8, 2026-12-17): only when nüün knows what to do with it, by its family,
    /// its device or the project it last went to. A USB stick it does not recognize, or one read without hints (no
    /// destination online), stays in Ingreso → Entrada to inspect by hand.
    /// </summary>
    public static bool CardActionable(JsonNode? hint)
    {
        var family = J.S(hint, "family");
        return (family.Length > 0 && family != "generic") || J.S(hint, "device", "label").Length > 0
            || J.S(hint, "device", "model").Length > 0 || J.S(hint, "last_project").Length > 0;
    }

    /// <summary>The name of a kind on its chip.</summary>
    public static string Name(CatchUpKind kind) => kind switch
    {
        CatchUpKind.Card => "SD",
        CatchUpKind.Stalker => "Stalker",
        CatchUpKind.Missions => Loc.T("Misiones"),
        CatchUpKind.Finals => Loc.T("Finales"),
        CatchUpKind.Work => Loc.T("Copias"),
        CatchUpKind.Closure => Loc.T("Cierres"),
        CatchUpKind.Music => Loc.T("Tandas"),
        CatchUpKind.Conversations => Loc.T("Conversaciones"),
        CatchUpKind.WorkCopy => Loc.T("Entre discos"),
        CatchUpKind.Plan => Loc.T("Planes"),
        _ => Loc.T("Actividad"),
    };

    /// <summary>The Segoe Fluent Icons glyph of a kind (the Mac's SF Symbol in the comment).</summary>
    public static string Glyph(CatchUpKind kind) => kind switch
    {
        CatchUpKind.Card => "\uE7F1",           // sdcard
        CatchUpKind.Stalker => "\uE7C8",        // record.circle
        CatchUpKind.Missions => "\uE707",       // map
        CatchUpKind.Finals => "\uE714",         // film
        CatchUpKind.Work => "\uE8F4",           // externaldrive.badge.plus
        CatchUpKind.Closure => "\uE930",        // checkmark.seal
        CatchUpKind.Music => "\uE8D6",          // music.note.list
        CatchUpKind.Conversations => "\uE8BD",  // bubble.left.and.text.bubble.right
        CatchUpKind.WorkCopy => "\uE8AB",       // arrow.triangle.2.circlepath
        CatchUpKind.Plan => "\uE80F",           // tray.full
        _ => "\uE81C",                          // clock.arrow.circlepath
    };

    /// <summary>The theme role of a status: green, amber or red.</summary>
    public static string Role(CatchUpStatus status) => status switch
    {
        CatchUpStatus.Auto => "success",
        CatchUpStatus.Review => "warning",
        _ => "danger",
    };
}
