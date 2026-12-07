import Testing
@testable import NuunCore

/// ClosureDefaults (2026-12-06): a closeout prepared as a run step, by the project's state.
struct ClosureDefaultsTests {
    private func final(_ path: String, role: String, published: Bool, suggested: Bool = true, archived: Bool = false) -> JSONValue {
        .object(["volume_id": .string("v"), "path": .string(path), "role": .string(role),
                 "published": .bool(published), "suggested": .bool(suggested), "archived": .bool(archived)])
    }
    private func settings(required: [String] = [], noMore: Bool = false, finals: [JSONValue] = [], saved: Bool = false) -> JSONValue {
        .object(["required": .array(required.map(JSONValue.string)), "no_more": .bool(noMore),
                 "finals": .array(finals), "updated_at": .string(saved ? "2026-12-01T00:00:00Z" : "")])
    }

    @Test func unpublishedVerticalsOfANewProjectOnlyBackUp() {
        // The e64 case: suggested verticals waiting for publication, nothing declared yet.
        let candidates = [final("02_shorts/a.mp4", role: "vertical", published: false),
                          final("02_shorts/b.mp4", role: "vertical", published: false),
                          final("other.mp4", role: "vertical", published: false, suggested: false)]
        let choice = ClosureDefaults.choice(settings: settings(), candidates: candidates, deliveries: [], group: [])!
        #expect(choice.finals.count == 2)
        #expect(!choice.release && !choice.retireClipper && !choice.trashEditor)
        let plan = ClosureDefaults.planParams(choice, projectID: .string("p"))
        #expect(plan["backup_only"] == .bool(true) && plan["release_work"] == .bool(false))
        #expect(plan["retire_clipper"] == .bool(false))
    }

    @Test func allPublishedAndDeclaredCompletesRetiresAndTrashes() {
        let finals = [final("h.mp4", role: "horizontal", published: true), final("v.mp4", role: "vertical", published: true)]
        let choice = ClosureDefaults.choice(settings: settings(required: ["horizontal"], noMore: true, finals: finals, saved: true),
                                            candidates: [], deliveries: [], group: [])!
        #expect(choice.release && choice.retireClipper && choice.trashEditor)
        let plan = ClosureDefaults.planParams(choice, projectID: .string("p"))
        #expect(plan["backup_only"] == .bool(false) && plan["retire_clipper"] == .bool(true) && plan["trash_editor"] == .bool(true))
    }

    @Test func everythingPublishedAndCoveredIsFinishedWithoutDeclaringIt() {
        // el-repositorio-de-nu9ve on 6 dic: all uploaded, «Ya son todas» never pressed. It releases, retires and trashes.
        let finals = [final("h.mp4", role: "horizontal", published: true), final("v.mp4", role: "vertical", published: true),
                      final("t.png", role: "thumbnail", published: true)]
        let choice = ClosureDefaults.choice(settings: settings(required: ["horizontal", "thumbnail", "vertical"], finals: finals, saved: true),
                                            candidates: [], deliveries: [], group: [])!
        #expect(choice.noMore && choice.release && choice.retireClipper && choice.trashEditor)
        // A vertical still waiting, or a required kind missing, keeps it a backup.
        let waiting = [final("h.mp4", role: "horizontal", published: true), final("v.mp4", role: "vertical", published: false)]
        let backup = ClosureDefaults.choice(settings: settings(required: ["horizontal", "vertical"], finals: waiting, saved: true),
                                            candidates: [], deliveries: [], group: [])!
        #expect(!backup.noMore && !backup.release)
        let missing = ClosureDefaults.choice(settings: settings(required: ["horizontal", "vertical"], finals: [finals[1]], saved: true),
                                             candidates: [], deliveries: [], group: [])!
        #expect(!missing.noMore && !missing.release)
    }

    @Test func declaredWithVerticalsWaitingRetiresButKeepsTheEditorialFolder() {
        let finals = [final("h.mp4", role: "horizontal", published: true), final("v.mp4", role: "vertical", published: false)]
        let choice = ClosureDefaults.choice(settings: settings(required: ["horizontal"], noMore: true, finals: finals, saved: true),
                                            candidates: [], deliveries: [], group: [])!
        #expect(choice.release && choice.retireClipper && !choice.trashEditor)
        // «Esperar a que se publiquen» holds the retirement back.
        let waiting = ClosureDefaults.toggle(.waitForPublication, choice)
        #expect(!waiting.mayRetire && ClosureDefaults.planParams(waiting, projectID: .null)["retire_clipper"] == .bool(false))
    }

    @Test func aMissingRequiredKindCannotComplete() {
        let finals = [final("v.mp4", role: "vertical", published: true)]
        let choice = ClosureDefaults.choice(settings: settings(required: ["horizontal", "vertical"], noMore: true, finals: finals, saved: true),
                                            candidates: [], deliveries: [], group: [])!
        #expect(!choice.canComplete && !choice.release)
        #expect(!ClosureDefaults.enabled(.release, choice))
        #expect(ClosureDefaults.toggle(.release, choice) == choice)
        // A linked project's horizontal covers it.
        let group: [JSONValue] = [.object(["finals": .array([.object(["role": .string("horizontal")])])])]
        let linked = ClosureDefaults.choice(settings: settings(required: ["horizontal", "vertical"], noMore: true, finals: finals, saved: true),
                                            candidates: [], deliveries: [], group: group)!
        #expect(linked.canComplete && linked.release)
    }

    @Test func declaringAllInOnePressUsesTheChosenKinds() {
        let candidates = [final("a.mp4", role: "vertical", published: true), final("b.mp4", role: "horizontal", published: true)]
        let choice = ClosureDefaults.choice(settings: settings(), candidates: candidates, deliveries: [], group: [])!
        #expect(!choice.release)
        let finished = ClosureDefaults.toggle(.noMore, choice)
        #expect(finished.noMore && finished.required == ["horizontal", "vertical"])
        #expect(finished.release && finished.retireClipper && finished.trashEditor)
        // And back: only backing up again.
        let undone = ClosureDefaults.toggle(.noMore, finished)
        #expect(!undone.noMore && !undone.release && !undone.retireClipper)
    }

    @Test func turningOffReleaseTurnsOffWhatDependsOnIt() {
        let finals = [final("h.mp4", role: "horizontal", published: true)]
        let choice = ClosureDefaults.choice(settings: settings(required: ["horizontal"], noMore: true, finals: finals, saved: true),
                                            candidates: [], deliveries: [], group: [])!
        let backup = ClosureDefaults.toggle(.release, choice)
        #expect(!backup.release && !backup.retireClipper && !backup.trashEditor)
        #expect(!ClosureDefaults.enabled(.retireClipper, backup))
        let noTrash = ClosureDefaults.toggle(.retireClipper, choice)
        #expect(noTrash.release && !noTrash.retireClipper && !noTrash.trashEditor)
    }

    @Test func savedSelectionFollowsAMovedFinalAndNothingToChooseIsNil() {
        let saved = final("02_shorts/a.mp4", role: "vertical", published: false)
        let moved: JSONValue = .object(["volume_id": .string("v"), "path": .string("02_shorts/a.mp4"),
                                        "current_path": .string("03_subidos/a.mp4"), "state": .string("moved")])
        let finals = ClosureDefaults.finals(settings: settings(finals: [saved], saved: true), candidates: [], deliveries: [moved])
        #expect(finals.count == 1 && finals[0]["path"].string == "03_subidos/a.mp4" && finals[0]["published"].bool)
        #expect(ClosureDefaults.choice(settings: settings(), candidates: [], deliveries: [], group: []) == nil)
    }

    @Test func aCloseoutLeftHalfwayIsTheOneTheRunResumes() {
        // 7 dic: el-repositorio-de-nu9ve stopped in `applying` after removing its finals; planning again failed.
        func plan(_ id: String, _ project: String, _ state: String, _ created: String, releases: Bool = true) -> JSONValue {
            .object(["id": .string(id), "closure_project_id": .string(project), "state": .string(state),
                     "created_at": .string(created),
                     "entries": .array(releases ? [.object(["path": .string("a.mov")])] : [])])
        }
        let plans = [plan("old", "p", "applying", "2026-12-06T23:00:00Z"), plan("stuck", "p", "applying", "2026-12-07T06:13:00Z"),
                     plan("done", "p", "completed", "2026-12-07T07:00:00Z"), plan("review", "p", "review", "2026-12-07T08:00:00Z"),
                     plan("other", "q", "applying", "2026-12-07T09:00:00Z")]
        #expect(ClosureDefaults.interrupted(plans, project: "p")?["id"].string == "stuck")
        #expect(ClosureDefaults.interrupted(plans, project: "z") == nil)
        #expect(ClosureDefaults.interrupted(plans, project: "") == nil)
        // A backup-only closeout moved nothing: it is planned again (la-fabula-del-dron, 7 dic).
        #expect(ClosureDefaults.interrupted([plan("backup", "b", "applying", "2026-12-07T06:03:00Z", releases: false)], project: "b") == nil)
        // One that only retires a Clipper edit may have retired it already: resumed.
        let retire: JSONValue = .object(["id": .string("r"), "closure_project_id": .string("c"), "state": .string("applying"),
                                         "entries": .array([]), "clipper_retirements": .array([.object([:])])])
        #expect(ClosureDefaults.interrupted([retire], project: "c")?["id"].string == "r")
    }
}
