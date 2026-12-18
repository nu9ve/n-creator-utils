import Foundation

// Biblioteca → Proyectos → Código (C1, docs/features/code-projects.md): what `code_projects` returns, sorted and
// filtered without a window. A filter is offered only when some repo is in it, as the other Projects filters.

public enum CodeProjects {
    public enum Filter: String, CaseIterable, Sendable {
        case all, push, pull, changes, attention, clean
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
        case .push: toPush(repo) > 0
        case .pull: toPull(repo) > 0
        case .changes: changes(repo) > 0
        case .attention: needsAttention(repo)
        case .clean: repo["state"].string == "clean"
        }
    }

    /// The filters with some repo, plus `all` and the chosen one.
    public static func offered(_ repos: [JSONValue], chosen: Filter) -> [(Filter, Int)] {
        Filter.allCases.compactMap { filter in
            let count = repos.filter { matches($0, filter) }.count
            return filter == .all || filter == chosen || count > 0 ? (filter, count) : nil
        }
    }

    /// How the list orders the repos (18 dic): by the last commit by default, what needs something first, or by name.
    public enum Order: String, CaseIterable, Sendable {
        case recent, pending, name
    }

    /// Seconds since 1970 of the last commit; 0 without one.
    public static func lastCommit(_ repo: JSONValue) -> Double { repo["last_commit"]["time"].double }

    public static func sorted(_ repos: [JSONValue], by order: Order) -> [JSONValue] {
        switch order {
        case .pending: return sorted(repos)
        case .name: return repos.sorted { byName($0, $1) }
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

    /// What needs something first (attention, then to pull, to push, changes), then by name.
    public static func sorted(_ repos: [JSONValue]) -> [JSONValue] {
        func rank(_ repo: JSONValue) -> Int {
            if needsAttention(repo) { return 0 }
            if toPull(repo) > 0 { return 1 }
            if toPush(repo) > 0 { return 2 }
            if changes(repo) > 0 { return 3 }
            return 4
        }
        return repos.sorted { a, b in
            let (ra, rb) = (rank(a), rank(b))
            return ra != rb ? ra < rb : byName(a, b)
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
