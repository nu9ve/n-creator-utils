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
}
