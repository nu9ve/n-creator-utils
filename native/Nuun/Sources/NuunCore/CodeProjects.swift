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
            return ra != rb ? ra < rb : a["name"].string.localizedStandardCompare(b["name"].string) == .orderedAscending
        }
    }
}
