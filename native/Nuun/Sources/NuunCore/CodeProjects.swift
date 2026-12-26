import Foundation

// Biblioteca → Proyectos → Código (C1, docs/features/code-projects.md): what `code_projects` returns, sorted and
// filtered without a window. A filter is offered only when some repo is in it, as the other Projects filters.

public enum CodeProjects {
    public enum Filter: String, CaseIterable, Sendable {
        case all, active, push, pull, changes, attention, clean
    }

    /// A repo with no commit in this long is dormant (21 dic): of 150 repos on the M1, 113 had none in six months
    /// (tutorial clones, old forks). Nothing fetches it by itself and Inicio leaves it out; «Actualizar todo» and
    /// its own «Traer» still do. A repo without commits yet is not dormant.
    public static let dormantAfter: TimeInterval = 180 * 86_400

    public static func isDormant(_ repo: JSONValue, now: Date = Date()) -> Bool {
        let last = lastCommit(repo)
        return last > 0 && now.timeIntervalSince1970 - last > dormantAfter
    }

    static func number(_ repo: JSONValue, _ key: String) -> Int { Int(repo[key].double) }

    /// Commits to push, by the last fetch.
    public static func toPush(_ repo: JSONValue) -> Int { number(repo, "ahead") }
    /// Commits to pull, by the last fetch.
    public static func toPull(_ repo: JSONValue) -> Int { number(repo, "behind") }
    /// Staged, unstaged and untracked paths.
    public static func changes(_ repo: JSONValue) -> Int { number(repo, "staged") + number(repo, "unstaged") + number(repo, "untracked") }
    /// What nüün cannot settle by itself: a conflict, git failing, or a branch with no upstream.
    public static func needsAttention(_ repo: JSONValue) -> Bool {
        ["conflict", "error", "no_upstream"].contains(repo["state"].string)
    }

    public static func matches(_ repo: JSONValue, _ filter: Filter) -> Bool {
        switch filter {
        case .all: true
        case .active: !isDormant(repo)
        case .push: toPush(repo) > 0
        case .pull: toPull(repo) > 0
        case .changes: changes(repo) > 0
        case .attention: needsAttention(repo)
        case .clean: repo["state"].string == "clean"
        }
    }

    /// The filters with some repo, plus `all` and the chosen one; `active` only when it leaves some repo out.
    public static func offered(_ repos: [JSONValue], chosen: Filter) -> [(Filter, Int)] {
        Filter.allCases.compactMap { filter in
            let count = repos.filter { matches($0, filter) }.count
            // «Activos» says something only when some repo is dormant; otherwise it is «Todos» again.
            if filter == .active && count == repos.count && chosen != .active { return nil }
            return filter == .all || filter == chosen || count > 0 ? (filter, count) : nil
        }
    }

    /// How the list orders the repos (18 dic): by the last commit by default, what needs something first, the most
    /// uncommitted changes (21 dic), or by name.
    public enum Order: String, CaseIterable, Sendable {
        case recent, pending, changes, name
    }

    /// Seconds since 1970 of the last commit; 0 without one.
    public static func lastCommit(_ repo: JSONValue) -> Double { repo["last_commit"]["time"].double }

    public static func sorted(_ repos: [JSONValue], by order: Order) -> [JSONValue] {
        switch order {
        case .pending: return sorted(repos)
        case .name: return repos.sorted { byName($0, $1) }
        case .changes:
            return repos.sorted { a, b in
                let (ca, cb) = (changes(a), changes(b))
                if ca != cb { return ca > cb }
                let (ta, tb) = (lastCommit(a), lastCommit(b))
                return ta != tb ? ta > tb : byName(a, b)
            }
        case .recent:
            return repos.sorted { a, b in
                let (ta, tb) = (lastCommit(a), lastCommit(b))
                return ta != tb ? ta > tb : byName(a, b)
            }
        }
    }

    static func byName(_ a: JSONValue, _ b: JSONValue) -> Bool {
        a["name"].string.localizedStandardCompare(b["name"].string) == .orderedAscending
    }

    /// The one thing Inicio offers for a repo (18 dic): commit first when there are changes, since pushing would leave
    /// them out; then pull when it is only behind, push when it is only ahead; anything else is looked at in the view.
    public enum Step: Equatable, Sendable { case commit, pull, push, look }

    public static func step(_ repo: JSONValue) -> Step {
        let state = repo["state"].string
        if changes(repo) > 0 && state != "conflict" { return .commit }
        if toPull(repo) > 0 && toPush(repo) == 0 && state != "conflict" { return .pull }
        if toPush(repo) > 0 && toPull(repo) == 0 && state != "no_upstream" { return .push }
        return .look
    }

    /// What needs something first (attention, then to pull, to push, changes), then by the last commit and name.
    public static func sorted(_ repos: [JSONValue]) -> [JSONValue] {
        func rank(_ repo: JSONValue) -> Int {
            if needsAttention(repo) { return 0 }
            if toPull(repo) > 0 { return 1 }
            if toPush(repo) > 0 { return 2 }
            if changes(repo) > 0 { return 3 }
            return 4
        }
        // Within a rank, the most recently committed first (21 dic): alphabetical put an old clone ahead of today's work.
        return repos.sorted { a, b in
            let (ra, rb) = (rank(a), rank(b))
            if ra != rb { return ra < rb }
            let (ta, tb) = (lastCommit(a), lastCommit(b))
            return ta != tb ? ta > tb : byName(a, b)
        }
    }

    /// A group's line: how many of its repos are to pull, to push, with changes or to check (C3).
    public struct Summary: Equatable, Sendable {
        public var pull = 0, push = 0, changes = 0, attention = 0
        public var isEmpty: Bool { pull + push + changes + attention == 0 }
    }

    public static func summary(_ repos: [JSONValue]) -> Summary {
        var s = Summary()
        for repo in repos {
            if toPull(repo) > 0 { s.pull += 1 }
            if toPush(repo) > 0 { s.push += 1 }
            if changes(repo) > 0 { s.changes += 1 }
            if needsAttention(repo) { s.attention += 1 }
        }
        return s
    }

    /// `github.com/owner/repo` → `github.com/owner`; a path key has no owner.
    static func owner(_ repo: JSONValue) -> String? {
        let key = repo["key"].string
        guard !key.hasPrefix("/") else { return nil }
        let parts = key.split(separator: "/")
        return parts.count >= 3 ? parts.dropLast().joined(separator: "/") : nil
    }

    static func parent(_ repo: JSONValue) -> String {
        (repo["path"].string as NSString).deletingLastPathComponent
    }

    /// Repos that seem to go with the chosen ones (same folder, or same owner on the remote) and are in no group.
    /// Suggestions only: nothing is added by itself (decided 17 dic).
    public static func suggestions(for chosen: Set<String>, in repos: [JSONValue]) -> [String] {
        let picked = repos.filter { chosen.contains($0["key"].string) }
        guard !picked.isEmpty else { return [] }
        let parents = Set(picked.map(parent))
        let owners = Set(picked.compactMap(owner))
        return sorted(repos).filter { repo in
            !chosen.contains(repo["key"].string) && repo["group"] == .null
                && (parents.contains(parent(repo)) || owner(repo).map(owners.contains) == true)
        }.map(\.["key"].string)
    }
}

/// Código, fase 2 de la revisión del 18 dic: what piles up in a repo, from the last Acumulados scan
/// (`code_projects_accumulations`) and from git (`local_branches`, `worktrees` in `code_projects`). Old builds are
/// the one thing with an action; the rest is only named.
public struct CodeRepoPiles: Equatable, Sendable {
    /// Finding ids of every build but the newest of each folder, for `storage_accumulations_release_plan`.
    public var oldBuildIDs: [String] = []
    public var oldBuildBytes: Double = 0
    /// Builds kept: the newest of each folder.
    public var keptBuilds = 0
    /// Everything else by kind (node_modules, target/, .git…), biggest first: label, bytes, in use in the last days.
    public var other: [Other] = []
    public var localBranches: [String] = []
    public var extraWorktrees = 0
    public var prunableWorktrees = 0

    public struct Other: Equatable, Sendable {
        public var kind: String, label: String, bytes: Double, inUse: Bool
    }

    public var otherBytes: Double { other.reduce(0) { $0 + $1.bytes } }
    public var isEmpty: Bool { oldBuildIDs.isEmpty && other.isEmpty && localBranches.isEmpty && extraWorktrees == 0 }

    public init(repo: JSONValue, accumulations: JSONValue) {
        let mine = accumulations["repos"][repo["path"].string]
        oldBuildIDs = mine["old_builds"]["ids"].array.map(\.string)
        oldBuildBytes = mine["old_builds"]["bytes"].double
        keptBuilds = Int(mine["old_builds"]["kept"].double)
        if case .object(let kinds) = mine["other"] {
            other = kinds.values.map { Other(kind: $0["kind"].string, label: $0["label"].string, bytes: $0["bytes"].double, inUse: $0["in_use"].bool) }
                .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.kind < $1.kind }
        }
        localBranches = repo["local_branches"].array.map(\.["name"].string)
        extraWorktrees = Int(repo["worktrees"]["extra"].double)
        prunableWorktrees = Int(repo["worktrees"]["prunable"].double)
    }
}

extension CodeProjects {
    /// Every folder that holds `path`, the outermost first: what «Toda la carpeta…» offers for .gitignore.
    public static func folders(of path: String) -> [String] {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return [] }
        return (1..<parts.count).map { parts[0..<$0].joined(separator: "/") }
    }

    /// The name's ending as the engine reads it: none for `.env` or a name without a dot.
    public static func ending(of path: String) -> String? {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ending = String(name[name.index(after: dot)...])
        return ending.isEmpty ? nil : ending
    }
}
