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
}
