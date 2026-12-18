using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;
using Nuun.Core.Library;
using Nuun.Core.Localization;

namespace Nuun.Core.CatchUp;

/// <summary>
/// An Inicio panel (NuunCore/HomeWorkspace.swift `Kind`). The flows go on the left; the controls on the right. Luces and
/// Equipos need the suite's agent, which does not run on Windows yet (windows-parity §4), so they are not here.
/// </summary>
public enum HomePanel { Stalker, Finals, Music, Conversations, Code, Links }

/// <summary>What a flow panel has to show in Inicio (`HomeWorkspace.FlowDemand`).</summary>
/// <param name="Status">Null: nothing to do, the panel is «al día».</param>
/// <param name="Rows">The rows it would list open; zero when folded.</param>
/// <param name="Fixed">Its height without rows: padding, header, banners.</param>
public sealed record FlowDemand(HomePanel Kind, CatchUpStatus? Status, int Rows, double Fixed, double RowHeight);

/// <summary>
/// Inicio as two columns (Mac HomeWorkspace, 2026-12-08; U8, 2026-12-17): flows on the left at 62 %, controls on the
/// right, the split dragged and remembered with the hidden and folded panels; one column under 860. A flow panel with
/// nothing to do goes to one line «Al día»; the ones with something to do come first by urgency and share the height.
/// Pure: the window saves <see cref="Serialize"/> where it keeps its preferences.
/// </summary>
public sealed class HomeLayout
{
    /// <summary>Under this width the two columns become one.</summary>
    public const double NarrowWidth = 860;
    /// <summary>The flows' share of the width in the preset.</summary>
    public const double FlowsShare = 0.62;
    /// <summary>Neither column gets narrower than this when the divider is dragged.</summary>
    public const double MinimumColumn = 300;
    /// <summary>A folded panel: its header line.</summary>
    public const double CollapsedHeight = 40;
    /// <summary>The «Ver las N» line under a panel that lists fewer rows than it has.</summary>
    public const double MoreLineHeight = 26;
    /// <summary>The «Al día» line.</summary>
    public const double IdleLineHeight = 30;
    public const string FileName = "home.json";

    public static readonly IReadOnlyList<HomePanel> Flows = [HomePanel.Stalker, HomePanel.Finals, HomePanel.Music, HomePanel.Conversations, HomePanel.Code];
    public static readonly IReadOnlyList<HomePanel> Controls = [HomePanel.Links];

    public double FlowsFraction { get; private set; } = FlowsShare;
    readonly HashSet<HomePanel> hidden = [];
    readonly HashSet<HomePanel> collapsed = [];

    public bool IsPreset => Math.Abs(FlowsFraction - FlowsShare) < 0.0001 && hidden.Count == 0 && collapsed.Count == 0;

    public bool IsHidden(HomePanel panel) => hidden.Contains(panel);
    public bool IsCollapsed(HomePanel panel) => collapsed.Contains(panel);

    public void SetHidden(HomePanel panel, bool value) { if (value) hidden.Add(panel); else hidden.Remove(panel); }
    public void SetCollapsed(HomePanel panel, bool value) { if (value) collapsed.Add(panel); else collapsed.Remove(panel); }

    /// <summary>The flows' share, kept so neither column is narrower than <see cref="MinimumColumn"/> in <paramref name="width"/>.</summary>
    public void SetFlowsFraction(double fraction, double width)
    {
        var least = width > 0 ? Math.Min(0.5, MinimumColumn / width) : 0.25;
        FlowsFraction = Math.Clamp(fraction, least, 1 - least);
    }

    public void Reset()
    {
        FlowsFraction = FlowsShare;
        hidden.Clear();
        collapsed.Clear();
    }

    /// <summary>The panels of each column in reading order, hidden ones left out.</summary>
    public (IReadOnlyList<HomePanel> Flows, IReadOnlyList<HomePanel> Controls) Columns() =>
        (Flows.Where(p => !hidden.Contains(p)).ToList(), Controls.Where(p => !hidden.Contains(p)).ToList());

    public static HomeLayout Parse(string? json)
    {
        var layout = new HomeLayout();
        if (string.IsNullOrWhiteSpace(json)) return layout;
        JsonNode? node;
        try { node = JsonNode.Parse(json); }
        catch (JsonException) { return layout; }
        var fraction = J.D(node, "flows");
        if (fraction > 0.05 && fraction < 0.95) layout.FlowsFraction = fraction;
        foreach (var name in J.Strings(node, "hidden")) if (Enum.TryParse<HomePanel>(name, true, out var panel)) layout.hidden.Add(panel);
        foreach (var name in J.Strings(node, "collapsed")) if (Enum.TryParse<HomePanel>(name, true, out var panel)) layout.collapsed.Add(panel);
        return layout;
    }

    public string Serialize()
    {
        var node = new JsonObject
        {
            ["flows"] = Math.Round(FlowsFraction, 4),
            ["hidden"] = J.Array(hidden.Select(Id).Order(StringComparer.Ordinal)),
            ["collapsed"] = J.Array(collapsed.Select(Id).Order(StringComparer.Ordinal)),
        };
        return node.ToJsonString();
    }

    static string Id(HomePanel panel) => panel.ToString().ToLower(CultureInfo.InvariantCulture);

    public static string Name(HomePanel panel) => panel switch
    {
        HomePanel.Stalker => "Stalker",
        HomePanel.Finals => Loc.T("Finales"),
        HomePanel.Music => Loc.T("Tandas"),
        HomePanel.Conversations => Loc.T("Conversaciones"),
        HomePanel.Code => Loc.T("Código"),
        _ => Loc.T("Notas rápidas"),
    };

    /// <summary>The panels with something to do, the most urgent first; equal ones keep the column's order.</summary>
    public static IReadOnlyList<FlowDemand> Active(IReadOnlyList<FlowDemand> demands) =>
        demands.Select((d, i) => (d, i)).Where(x => x.d.Status is not null)
            .OrderByDescending(x => (int)x.d.Status!.Value).ThenBy(x => x.i).Select(x => x.d).ToList();

    /// <summary>The panels with nothing to do, in the column's order: the «Al día» line.</summary>
    public static IReadOnlyList<HomePanel> Idle(IReadOnlyList<FlowDemand> demands) =>
        demands.Where(d => d.Status is null).Select(d => d.Kind).ToList();

    /// <summary>
    /// How many rows each panel lists in <paramref name="height"/>: one row at a time to each panel in turn, the most
    /// urgent first, while the next row fits, so the space goes where there is something to do. A panel that lists fewer
    /// rows than it has needs room for its «Ver las N» line. Each panel lists at least one row even when the column is
    /// too short; then the column scrolls (<c>Fits</c> false).
    /// </summary>
    public static (IReadOnlyDictionary<HomePanel, int> Rows, bool Fits) RowBudget(IReadOnlyList<FlowDemand> demands, double height, double gap = 12)
    {
        var rows = demands.ToDictionary(d => d.Kind, _ => 0);
        double Used() => demands.Sum(d =>
        {
            var shown = rows[d.Kind];
            return d.Fixed + shown * d.RowHeight + (shown < d.Rows ? MoreLineHeight : 0);
        }) + gap * Math.Max(0, demands.Count - 1);
        var progress = true;
        while (progress)
        {
            progress = false;
            foreach (var demand in demands)
            {
                if (rows[demand.Kind] >= demand.Rows) continue;
                rows[demand.Kind]++;
                if (Used() <= height) progress = true;
                else rows[demand.Kind]--;
            }
        }
        foreach (var demand in demands) if (demand.Rows > 0 && rows[demand.Kind] == 0) rows[demand.Kind] = 1;
        return (rows, Used() <= height);
    }
}
