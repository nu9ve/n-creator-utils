import Foundation
import Testing
@testable import NuunCore

@Suite struct CodeProjectsTests {
    func repo(_ name: String, _ state: String, ahead: Int = 0, behind: Int = 0, untracked: Int = 0) -> JSONValue {
        .object(["name": .string(name), "state": .string(state), "ahead": .number(Double(ahead)),
                 "behind": .number(Double(behind)), "untracked": .number(Double(untracked))])
    }

    @Test func onlyFiltersWithSomeRepoAreOffered() {
        let repos = [repo("core", "ahead", ahead: 2), repo("web", "clean")]
        let offered = CodeProjects.offered(repos, chosen: .all).map(\.0)
        #expect(offered == [.all, .push, .clean])
        #expect(CodeProjects.offered(repos, chosen: .pull).map(\.0).contains(.pull))
    }

    @Test func whatNeedsSomethingComesFirst() {
        let repos = [repo("a", "clean"), repo("b", "ahead", ahead: 1), repo("c", "behind", behind: 1),
                     repo("d", "error"), repo("e", "changes", untracked: 3)]
        #expect(CodeProjects.sorted(repos).map(\.["name"].string) == ["d", "c", "b", "e", "a"])
        #expect(CodeProjects.matches(repo("x", "diverged", ahead: 1, behind: 2), .pull))
    }

    func committed(_ repo: JSONValue, _ time: Double) -> JSONValue {
        guard case .object(var fields) = repo else { return repo }
        fields["last_commit"] = .object(["time": .number(time), "subject": .string("x")])
        return .object(fields)
    }

    @Test func theListOrdersByTheLastCommitByDefault() {
        let repos = [committed(repo("old", "clean"), 100), committed(repo("new", "clean"), 300),
                     repo("never", "clean"), committed(repo("mid", "ahead", ahead: 1), 200)]
        #expect(CodeProjects.sorted(repos, by: .recent).map(\.["name"].string) == ["new", "mid", "old", "never"])
        #expect(CodeProjects.sorted(repos, by: .name).map(\.["name"].string) == ["mid", "never", "new", "old"])
        #expect(CodeProjects.sorted(repos, by: .pending).first?["name"].string == "mid")
    }

    /// 21 dic: six months without a commit is dormant; «Activos» is offered only when it leaves something out.
    @Test func dormantReposAreLeftOutOfActive() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fresh = committed(repo("fresh", "behind", behind: 1), now.timeIntervalSince1970 - 86_400)
        let old = committed(repo("tinygrad", "behind", behind: 14_405), now.timeIntervalSince1970 - 400 * 86_400)
        #expect(!CodeProjects.isDormant(fresh, now: now) && CodeProjects.isDormant(old, now: now))
        #expect(!CodeProjects.isDormant(repo("empty", "clean"), now: now))
        #expect(!CodeProjects.offered([repo("a", "clean")], chosen: .all).map(\.0).contains(.active))
    }

    @Test func pendingTiesGoByTheLastCommitAndChangesHasItsOwnOrder() {
        let repos = [committed(repo("alpha", "changes", untracked: 14), 100), committed(repo("zeta", "changes", untracked: 2), 300),
                     committed(repo("mid", "changes", untracked: 7), 200)]
        #expect(CodeProjects.sorted(repos).map(\.["name"].string) == ["zeta", "mid", "alpha"])
        #expect(CodeProjects.sorted(repos, by: .changes).map(\.["name"].string) == ["alpha", "mid", "zeta"])
    }

    @Test func changesAreCommittedBeforeAPush() {
        #expect(CodeProjects.step(repo("a", "ahead", ahead: 2, untracked: 1)) == .commit)
        #expect(CodeProjects.step(repo("b", "changes", untracked: 4)) == .commit)
        #expect(CodeProjects.step(repo("c", "ahead", ahead: 2)) == .push)
        #expect(CodeProjects.step(repo("d", "behind", behind: 1)) == .pull)
        #expect(CodeProjects.step(repo("e", "diverged", ahead: 1, behind: 1)) == .look)
        #expect(CodeProjects.step(repo("f", "conflict", untracked: 1)) == .look)
        #expect(CodeProjects.step(repo("g", "no_upstream", ahead: 1)) == .look)
    }

    func at(_ key: String, _ path: String, group: String? = nil) -> JSONValue {
        .object(["name": .string((path as NSString).lastPathComponent), "key": .string(key), "path": .string(path),
                 "state": .string("clean"), "group": group.map(JSONValue.string) ?? .null])
    }

    @Test func suggestionsShareAFolderOrAnOwnerAndAreNeverInAGroup() {
        let repos = [at("github.com/nu9ve/core", "/u/code/core"), at("github.com/nu9ve/inner-core", "/u/ai/inner-core"),
                     at("/u/code/notes", "/u/code/notes"), at("github.com/fractos/web", "/u/fractos/web"),
                     at("github.com/nu9ve/stalker", "/u/apps/stalker", group: "g1")]
        #expect(CodeProjects.suggestions(for: ["github.com/nu9ve/core"], in: repos) == ["github.com/nu9ve/inner-core", "/u/code/notes"])
        #expect(CodeProjects.suggestions(for: [], in: repos).isEmpty)
    }

    @Test func aGroupSaysHowManyNeedSomething() {
        let s = CodeProjects.summary([repo("a", "ahead", ahead: 1), repo("b", "diverged", ahead: 1, behind: 2), repo("c", "clean")])
        #expect(s == CodeProjects.Summary(pull: 1, push: 2, changes: 0, attention: 0))
    }

    @Test func pilesKeepOldBuildsApartFromTheRest() {
        let repo: JSONValue = .object(["path": .string("/c/app"),
                                       "local_branches": .array([.object(["name": .string("spike")])]),
                                       "worktrees": .object(["extra": .number(2), "prunable": .number(1)])])
        let acc: JSONValue = .object(["repos": .object(["/c/app": .object([
            "old_builds": .object(["ids": .array([.string("a"), .string("b")]), "bytes": .number(300), "kept": .number(1)]),
            "other": .object([
                "node-modules": .object(["kind": .string("node-modules"), "label": .string("node_modules/"), "bytes": .number(50), "in_use": .bool(true)]),
                "rust": .object(["kind": .string("rust"), "label": .string("Rust target/"), "bytes": .number(900), "in_use": .bool(false)]),
            ]),
        ])])])
        let piles = CodeRepoPiles(repo: repo, accumulations: acc)
        #expect(piles.oldBuildIDs == ["a", "b"] && piles.oldBuildBytes == 300 && piles.keptBuilds == 1)
        #expect(piles.other.map(\.kind) == ["rust", "node-modules"] && piles.otherBytes == 950)
        #expect(piles.localBranches == ["spike"] && piles.extraWorktrees == 2 && piles.prunableWorktrees == 1)
        #expect(CodeRepoPiles(repo: .object(["path": .string("/c/other")]), accumulations: acc).isEmpty)
        #expect(CodeRepoPiles(repo: repo, accumulations: .null).oldBuildIDs.isEmpty)
    }

    /// «Toda la carpeta…» of the commit sheet: every folder above a file, and the ending only when there is one.
    @Test func whatGitignoreCanTakeFromAFile() {
        #expect(CodeProjects.folders(of: ".cache/a/b.txt") == [".cache", ".cache/a"])
        #expect(CodeProjects.folders(of: "solo.txt").isEmpty)
        #expect(CodeProjects.ending(of: "a/b.tar.gz") == "gz")
        #expect(CodeProjects.ending(of: ".env") == nil && CodeProjects.ending(of: "a.b/Makefile") == nil && CodeProjects.ending(of: "x.") == nil)
    }
}
