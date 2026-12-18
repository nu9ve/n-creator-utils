using System.Text.Json.Nodes;
using Nuun.Core.Library;

namespace Nuun.Core.CatchUp;

/// <summary>
/// A project's closeout as a step of «Poner al día», prepared without its sheet (NuunCore/ClosureDefaults.swift,
/// decided by the user on 2026-12-06). The finals start as the sheet starts them: the saved selection, or the engine's
/// suggestions that are published or a vertical not yet archived. What the step does depends on the project's state:
/// declared complete (or everything chosen published and covering every required kind) completes and releases;
/// otherwise it only backs up, which moves nothing. A step that releases stops in the run until the person goes on.
/// On Windows the engine plans a closeout only without Clipper configured, so retiring a Clipper edit and sending its
/// editorial folder to the Recycle Bin are never asked for here.
/// </summary>
public static class ClosureDefaults
{
    public sealed record Choice(IReadOnlyList<JsonNode?> Finals, IReadOnlyList<string> Required, bool NoMore, bool Release,
        IReadOnlyList<string> GroupRoles)
    {
        public bool AllPublished => Finals.Count > 0 && Finals.All(f => J.B(f, "published"));

        public IReadOnlySet<string> SelectedTypes =>
            Finals.Select(f => J.S(f, "role")).Concat(GroupRoles).Where(r => r is not ("auxiliary" or "")).ToHashSet(StringComparer.Ordinal);

        /// <summary>The sheet's «Preparar revisión…»: the list is declared complete and covers every required kind.</summary>
        public bool CanComplete => NoMore && Required.Count > 0 && Required.All(SelectedTypes.Contains);

        /// <summary>It moves something besides copying: the run stops on it until the person goes on.</summary>
        public bool Releases => Release;
    }

    /// <summary>The options of the step, in the order of their switches.</summary>
    public enum Option { NoMore, Release }

    static string Key(JsonNode? value) => J.S(value, "volume_id") + "|" + J.S(value, "path");

    /// <summary>The finals the sheet would start with (`ProjectClosureSheet.load`).</summary>
    public static IReadOnlyList<JsonNode?> Finals(JsonNode? settings, IReadOnlyList<JsonNode?> candidates, IReadOnlyList<JsonNode?> deliveries)
    {
        var picked = new Dictionary<string, JsonObject>(StringComparer.Ordinal);
        foreach (var item in J.Arr(settings, "finals"))
        {
            if (J.Copy(item) is not JsonObject value) continue;
            if (!value.ContainsKey("published")) value["published"] = J.B(settings, "published");
            var candidate = candidates.FirstOrDefault(c => Key(c) == Key(item));
            if (candidate is not null && J.B(candidate, "publication_changed")) value["published"] = J.B(candidate, "published");
            picked[Key(item)] = value;
        }
        // The same file moved into the published folder: follow it.
        foreach (var moved in deliveries.Where(d => J.S(d, "state") == "moved"))
        {
            if (!picked.Remove(Key(moved), out var old)) continue;
            old["path"] = J.S(moved, "current_path");
            old["published"] = true;
            picked[J.S(moved, "volume_id") + "|" + J.S(moved, "current_path")] = old;
        }
        if (J.S(settings, "updated_at").Length == 0)
        {
            foreach (var candidate in candidates)
            {
                if (!J.B(candidate, "suggested")) continue;
                if (!(J.B(candidate, "published") || J.S(candidate, "role") == "vertical" && !J.B(candidate, "archived"))) continue;
                if (!picked.ContainsKey(Key(candidate)) && J.Copy(candidate) is JsonObject copy) picked[Key(candidate)] = copy;
            }
        }
        return picked.OrderBy(p => p.Key, StringComparer.Ordinal).Select(p => (JsonNode?)p.Value).ToList();
    }

    /// <summary>
    /// A closeout of this project left halfway (2026-12-07): its reviewed plan stopped in `applying` and it releases
    /// files, so part of it may be done. The run resumes that same plan instead of planning again.
    /// </summary>
    public static JsonNode? Interrupted(IEnumerable<JsonNode?> plans, string project)
    {
        if (project.Length == 0) return null;
        return plans.Where(p => J.S(p, "closure_project_id") == project && J.S(p, "state") == "applying"
                && (J.Arr(p, "entries").Count > 0 || J.Arr(p, "clipper_retirements").Count > 0))
            .OrderBy(p => J.S(p, "created_at"), StringComparer.Ordinal)
            .LastOrDefault();
    }

    /// <summary>The step's starting choice, or null when there is nothing to choose from.</summary>
    public static Choice? Start(JsonNode? settings, IReadOnlyList<JsonNode?> candidates, IReadOnlyList<JsonNode?> deliveries, IReadOnlyList<JsonNode?> group)
    {
        var finals = Finals(settings, candidates, deliveries);
        if (finals.Count == 0) return null;
        var choice = new Choice(finals, J.Strings(settings, "required").Order(StringComparer.Ordinal).ToList(), J.B(settings, "no_more"), false,
            group.SelectMany(g => J.Arr(g, "finals")).Select(f => J.S(f, "role")).ToList());
        // Everything chosen is published and covers every required kind: the project is finished even if nobody
        // pressed «Ya son todas» (asked by the user, 2026-12-06).
        if (choice.AllPublished && (choice with { NoMore = true }).CanComplete) choice = choice with { NoMore = true };
        return choice with { Release = choice.CanComplete };
    }

    public static bool Enabled(Option option, Choice choice) => option switch
    {
        Option.Release => choice.CanComplete,
        _ => true,
    };

    public static bool IsOn(Option option, Choice choice) => option switch
    {
        Option.NoMore => choice.NoMore,
        _ => choice.Release,
    };

    /// <summary>
    /// One press on an option. «Ya son todas» declares the project finished: the requirements become the chosen kinds
    /// when they do not cover them (the sheet's «Usar los tipos elegidos»), and release follows.
    /// </summary>
    public static Choice Toggle(Option option, Choice choice)
    {
        if (!Enabled(option, choice)) return choice;
        if (option == Option.Release) return choice with { Release = !choice.Release };
        var next = choice with { NoMore = !choice.NoMore };
        if (next.NoMore && !next.CanComplete) next = next with { Required = next.SelectedTypes.Order(StringComparer.Ordinal).ToList() };
        return next with { Release = next.CanComplete };
    }

    /// <summary>`closure_save` for this choice (the person's decisions as the sheet saves them).</summary>
    public static JsonObject SaveParameters(Choice choice, string projectId)
    {
        var finals = new JsonArray();
        foreach (var final in choice.Finals) finals.Add(J.Copy(final));
        return new JsonObject
        {
            ["project_id"] = projectId, ["required"] = J.Array(choice.Required), ["no_more"] = choice.NoMore,
            ["published"] = false, ["finals"] = finals, ["profile_default"] = false,
        };
    }

    /// <summary>`closure_plan` for this choice, without the destinations and the review id.</summary>
    public static JsonObject PlanParameters(Choice choice, string projectId) => new()
    {
        ["project_id"] = projectId, ["release_work"] = choice.Release, ["backup_only"] = !choice.Release,
        ["retire_clipper"] = false, ["trash_editor"] = false,
    };
}
