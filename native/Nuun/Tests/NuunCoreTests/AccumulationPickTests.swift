import Foundation
import Testing
@testable import NuunCore

/// Acumulados (2026-12-09): mark single folders instead of a whole group.
struct AccumulationPickTests {
    private func finding(_ id: String, action: String = "trash", used: String = "2026-01-01T00:00:00Z",
                         repo: String = "") -> JSONValue {
        .object(["id": .string(id), "action": .string(action), "last_used_at": .string(used),
                 "repo_activity_at": .string(repo)])
    }
    private func group(_ id: String, _ ids: [String]) -> JSONValue {
        .object(["id": .string(id), "ids": .array(ids.map(JSONValue.string))])
    }
    private var plan: JSONValue {
        .object(["selections": .array([group("previous_builds", ["a", "b", "c"]), group("everything", ["a", "b", "c", "d"])])])
    }

    @Test func theWholeGroupAsksForTheGroup() {
        let request = AccumulationPick.request(marked: ["a", "b", "c"], group: "previous_builds", plan: plan)
        #expect(request == .init(selection: "previous_builds", ids: nil))
    }

    @Test func unmarkingOneNarrowsEverythingToTheMarks() {
        let request = AccumulationPick.request(marked: ["c", "a"], group: "previous_builds", plan: plan)
        #expect(request == .init(selection: "everything", ids: ["a", "c"]))
        let loose = AccumulationPick.request(marked: ["d"], group: "", plan: plan)
        #expect(loose == .init(selection: "everything", ids: ["d"]))
    }

    @Test func nothingMarkedIsNoRequest() {
        #expect(AccumulationPick.request(marked: [], group: "previous_builds", plan: plan) == nil)
    }

    @Test func manualFindingsAreNeverMarkedAndMarksFollowTheScan() {
        #expect(!AccumulationPick.markable(finding("m", action: "manual")))
        let kept = AccumulationPick.kept(["a", "m", "gone"], findings: [finding("a"), finding("m", action: "manual")])
        #expect(kept == ["a"])
    }

    @Test func inUseLooksAtTheFolderAndItsRepo() {
        let now = ISO8601DateFormatter().date(from: "2026-12-09T00:00:00Z")!
        #expect(!AccumulationPick.inUse(finding("a"), days: 14, now: now))
        #expect(AccumulationPick.inUse(finding("a", used: "2026-12-01T00:00:00Z"), days: 14, now: now))
        #expect(AccumulationPick.inUse(finding("a", repo: "2026-12-08T10:00:00Z"), days: 14, now: now))
    }
}
