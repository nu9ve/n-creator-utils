import Foundation
import Testing
import Nu9veLights
@testable import NuunCore

// L2-nüün: «Controladores › Luces de la suite». The agent is the fake of HomeLightsTests.swift, in a temporary folder;
// its library lives in memory and behaves as the contract says (§5, §5.1). Never this Mac's agent or lights.

private func inventory() -> [String: Any] { [
    "contract": "nu9ve-lights/1", "revision": 3, "bridges": [],
    "fixtures": [
        ["id": "hue:techo", "brand": "hue", "name": "Techo", "capabilities": ["on", "brightness", "temperature"],
         "reachable": true, "state": ["on": true, "brightness": 80, "mirek": 366], "preview": "#ffc58f"],
        ["id": "hue:pie", "brand": "hue", "name": "Pie", "capabilities": ["on", "brightness", "color"],
         "reachable": true, "state": ["on": false], "preview": NSNull()],
        ["id": "kasa:letrero", "brand": "kasa", "name": "Letrero", "capabilities": ["on", "switch"],
         "reachable": true, "state": ["on": true], "preview": NSNull()]],
    "groups": [], "scenes": [], "holds": [:], "protocols": []
] }

private func suiteJSON() -> [String: Any] { [
    "contract": "nu9ve-lights/1", "layer": "suite",
    "looks": [["id": "relax", "title": "Relax", "color": "#ff8800", "states": [["target": "hue:techo", "state": ["on": true]]]],
              ["id": "aire", "title": "En el aire", "transition": "fast", "states": [["target": "suite:group:mesa", "state": ["on": true]]]],
              ["id": "leer", "title": "Leer", "scene": "hue:scene:leer", "origin": "nuun:leer", "x_extra": 1]],
    "groups": [["id": "suite:group:mesa", "title": "Mesa", "members": ["hue:pie", "kasa:letrero"]],
               ["id": "suite:group:todo", "title": "Todo", "members": ["hue:techo", "hue:pie"]]],
    "transitions": [["id": "vela", "title": "Vela", "ms": 8000]],
    "recording": ["look": "aire", "release": "slow"]
] }

private func appJSON() -> [String: Any] { [
    "contract": "nu9ve-lights/1", "layer": "app", "app": "nuun",
    "looks": [["id": "tenue", "title": "Tenue", "scene": "hue:scene:tenue"]],
    "selection": ["show": ["relax"], "favorites": ["tenue", "relax"], "x_keep": true]
] }

/// The agent's library in memory, with the rules of §5.1 for groups.
private final class Library: @unchecked Sendable {
    let lock = NSLock()
    var suite = suiteJSON()
    var app: [String: Any]? = appJSON()
    var calls: [String] = []

    func answer(_ method: String, _ params: [String: Any]) -> [String: Any] {
        lock.withLock {
            calls.append(method)
            switch method {
            case "lights": return ["data": inventory()]
            case "lights_looks":
                return ["data": ["favorites": [], "own": [], "chosen": [], "suite": [], "missing": [], "looks": [],
                                 "transitions": [["id": "cut", "title": "Corte", "ms": 0], ["id": "fast", "title": "Rápida", "ms": 300],
                                                 ["id": "slow", "title": "Lenta", "ms": 3000]]] as [String: Any]]
            case "lights_library":
                let doc: Any = params["layer"] as? String == "suite" ? suite : (app ?? NSNull())
                return ["data": ["document": doc, "problem": NSNull()]]
            case "lights_library_write":
                let doc = params["document"] as? [String: Any] ?? [:]
                if params["layer"] as? String == "suite" { suite = doc } else { app = doc }
                return ["data": ["written": true, "revision": 9]]
            case "lights_group_set":
                let g = params["group"] as? [String: Any] ?? [:]
                var groups = suite["groups"] as? [[String: Any]] ?? []
                if let i = groups.firstIndex(where: { $0["id"] as? String == g["id"] as? String }) { groups[i] = g } else { groups.append(g) }
                suite["groups"] = groups
                return ["data": ["group": g["id"] ?? "", "created": true, "revision": 10]]
            case "lights_group_delete":
                let id = params["group"] as? String ?? ""
                let users = (suite["looks"] as? [[String: Any]] ?? []).filter { look in
                    (look["states"] as? [[String: Any]] ?? []).contains { $0["target"] as? String == id }
                }
                if !users.isEmpty { return ["error": ["code": "in_use", "message": "suite.json:" + (users[0]["id"] as? String ?? "")]] }
                suite["groups"] = (suite["groups"] as? [[String: Any]] ?? []).filter { $0["id"] as? String != id }
                return ["data": ["group": id, "deleted": true, "revision": 11]]
            case "lights_groups_order":
                let order = params["order"] as? [String] ?? []
                let groups = suite["groups"] as? [[String: Any]] ?? []
                suite["groups"] = order.compactMap { id in groups.first { $0["id"] as? String == id } }
                return ["data": ["order": order, "revision": 12]]
            default: return ["error": ["code": "not_found", "message": method]]
            }
        }
    }
}

@Test func libraryReadsBothLayersAndKeepsWhatItDoesNotKnow() throws {
    let lib = SuiteLightsLibrary(suite: suiteJSON(), app: appJSON())
    #expect(lib.looks.map(\.id) == ["relax", "aire", "leer"])
    #expect(lib.groups.map(\.title) == ["Mesa", "Todo"])
    #expect(lib.own.map(\.id) == ["tenue"])
    #expect(lib.show == ["relax"] && lib.favorites == ["tenue", "relax"])
    #expect(lib.recordingLook == "aire")
    let leer = try #require(lib.look("leer")).object
    #expect(leer["scene"] as? String == "hue:scene:leer" && leer["origin"] as? String == "nuun:leer" && leer["x_extra"] as? Int == 1)
    let doc = lib.suiteDocument(over: suiteJSON())
    #expect((doc["transitions"] as? [[String: Any]])?.count == 1)
    #expect(doc["recording"] != nil && (doc["groups"] as? [[String: Any]])?.count == 2)
    let app = lib.appDocument(over: appJSON())
    #expect((app["selection"] as? [String: Any])?["x_keep"] as? Bool == true)
    #expect((app["looks"] as? [[String: Any]])?.count == 1)
    #expect(SuiteLightsLibrary.changes(from: lib, to: lib).isEmpty)
    #expect(SuiteLightsLibrary.plan(from: lib, to: lib).isEmpty)
}

@Test func draftEditsAreListedForReview() {
    let base = SuiteLightsLibrary(suite: suiteJSON(), app: appJSON())
    var draft = base
    let id = draft.addLook(title: "Relax", states: [["target": "hue:pie", "state": ["on": true]]])
    #expect(id == "relax-2")
    draft.rename(look: "relax", to: "  Calma  ")
    draft.setColor(look: "leer", "#00FF00")
    draft.moveLooks(from: [2], to: 0)
    #expect(draft.looks.map(\.id) == ["leer", "relax", "aire", "relax-2"])
    let done1 = draft.delete(look: "aire")
    #expect(!done1, "the recording look stays")
    let done2 = draft.delete(look: "relax")
    #expect(done2)
    #expect(draft.show.isEmpty && draft.favorites == ["tenue"])
    let group = draft.addGroup(title: "Mesa", members: ["hue:techo"])
    #expect(group == "suite:group:mesa-2")
    let done3 = draft.delete(group: "suite:group:mesa")
    #expect(!done3, "a look of the draft names it")
    #expect(draft.looks(using: "suite:group:mesa").map(\.id) == ["aire"])
    draft.rename(group: "suite:group:todo", to: "Toda la casa")
    draft.setFavorite("leer", true)
    #expect(SuiteLightsLibrary.changes(from: base, to: draft) == [
        .lookEdited("Leer"), .lookCreated("Relax"), .lookDeleted("Relax"), .looksReordered,
        .groupRenamed(from: "Todo", to: "Toda la casa"), .groupCreated("Mesa", members: 1),
        .favorites(["Tenue", "Leer"]), .shown([])
    ])
    var renamedOnly = base
    renamedOnly.rename(look: "relax", to: "Calma")
    #expect(SuiteLightsLibrary.changes(from: base, to: renamedOnly) == [.lookRenamed(from: "Relax", to: "Calma")])
}

@Test func planSendsLooksFirstAndOrderOnlyWhenNeeded() {
    let base = SuiteLightsLibrary(suite: suiteJSON(), app: appJSON())
    var draft = base
    draft.addGroup(title: "Estudio", members: ["hue:techo"])
    var plan = SuiteLightsLibrary.plan(from: base, to: draft)
    #expect(plan.setGroups.map(\.id) == ["suite:group:estudio"] && plan.orderGroups == nil && !plan.writeLooks)
    draft.moveGroups(from: [2], to: 0)
    plan = SuiteLightsLibrary.plan(from: base, to: draft)
    #expect(plan.orderGroups == ["suite:group:estudio", "suite:group:mesa", "suite:group:todo"])
    var deleting = base
    let done4 = deleting.delete(group: "suite:group:todo")
    #expect(done4)
    plan = SuiteLightsLibrary.plan(from: base, to: deleting)
    #expect(plan.deleteGroups == ["suite:group:todo"] && plan.orderGroups == nil && !plan.writeSelection)
    var empty = base
    empty.setMembers(group: "suite:group:todo", [])
    #expect(empty.problem == .emptyGroup("Todo"))
}

@MainActor @Test func savingWritesThroughTheAgentInOrder() async throws {
    let library = Library()
    let agent = try FakeLightsAgent { library.answer($0, $1) }
    defer { agent.stop() }
    let editor = SuiteLightsEditor(client: LightsClient(engines: agent.engines))
    await editor.load()
    #expect(editor.base?.looks.count == 3 && editor.transitions.count == 3)
    #expect(editor.litFixtures == ["hue:techo", "kasa:letrero"])
    let states = editor.capture(Set(editor.litFixtures))
    #expect(states.count == 2)
    // The look that named «Mesa» now asks for the fixtures, so «Mesa» can go; a new group and the selection too.
    editor.draft.retake(look: "aire", states: states)
    let done5 = editor.draft.delete(group: "suite:group:mesa")
    #expect(done5)
    editor.draft.addLook(title: "Noche", states: states, color: "#112233")
    editor.draft.addGroup(title: "Estudio", members: ["hue:pie", "kasa:letrero"])
    editor.draft.moveGroups(from: [1], to: 0)
    editor.draft.setShown("noche", true)
    #expect(editor.hasChanges)
    library.lock.withLock { library.calls.removeAll() }
    #expect(await editor.save())
    let calls = library.lock.withLock { library.calls }
    let writes = calls.filter { $0 != "lights_library" && $0 != "lights" && $0 != "lights_looks" }
    #expect(writes == ["lights_library_write", "lights_group_set", "lights_group_delete", "lights_groups_order", "lights_library_write"])
    let suite = library.lock.withLock { library.suite }
    #expect((suite["looks"] as? [[String: Any]])?.map { $0["id"] as? String } == ["relax", "aire", "leer", "noche"])
    #expect((suite["groups"] as? [[String: Any]])?.map { $0["id"] as? String } == ["suite:group:estudio", "suite:group:todo"])
    #expect((suite["recording"] as? [String: Any])?["look"] as? String == "aire")
    #expect((suite["transitions"] as? [[String: Any]])?.count == 1)
    let app = try #require(library.lock.withLock { library.app })
    #expect((app["selection"] as? [String: Any])?["show"] as? [String] == ["relax", "noche"])
    #expect(editor.base == editor.draft && !editor.hasChanges && editor.error == nil)
    #expect(editor.saved.contains(.lookCreated("Noche")))
}

@MainActor @Test func aChangeByAnotherAppIsNotOverwritten() async throws {
    let library = Library()
    let agent = try FakeLightsAgent { library.answer($0, $1) }
    defer { agent.stop() }
    let editor = SuiteLightsEditor(client: LightsClient(engines: agent.engines))
    await editor.load()
    editor.draft.rename(look: "relax", to: "Calma")
    library.lock.withLock {  // Stalker writes the suite layer meanwhile
        var looks = library.suite["looks"] as? [[String: Any]] ?? []
        looks[0]["title"] = "Relax de Stalker"
        library.suite["looks"] = looks
    }
    #expect(!(await editor.save()))
    #expect(editor.error?.code == "changed_elsewhere")
    let writes = library.lock.withLock { library.calls }.filter { $0.hasSuffix("_write") || $0.hasPrefix("lights_group") }
    #expect(writes.isEmpty)
    #expect(editor.base?.look("relax")?.title == "Relax de Stalker", "the library is read again")
}

@MainActor @Test func aGroupInUseElsewhereIsReported() async throws {
    let library = Library()
    library.suite["looks"] = (library.suite["looks"] as? [[String: Any]] ?? []).filter { $0["id"] as? String != "aire" }
    library.suite.removeValue(forKey: "recording")
    let agent = try FakeLightsAgent { method, params in
        // Another layer's look names «Todo»: only the agent knows (§5.1).
        if method == "lights_group_delete", params["group"] as? String == "suite:group:todo" {
            return ["error": ["code": "in_use", "message": "stalker.json:grabar"]]
        }
        return library.answer(method, params)
    }
    defer { agent.stop() }
    let editor = SuiteLightsEditor(client: LightsClient(engines: agent.engines))
    await editor.load()
    let done6 = editor.draft.delete(group: "suite:group:todo")
    #expect(done6)
    #expect(!(await editor.save()))
    #expect(editor.error?.code == "in_use" && editor.error?.message == "stalker.json:grabar")
    #expect(editor.base?.group("suite:group:todo") != nil)
}

@MainActor @Test func anInvalidSuiteFileIsNeverOverwritten() async throws {
    let agent = try FakeLightsAgent { method, params in
        if method == "lights_library", params["layer"] as? String == "suite" {
            return ["data": ["document": NSNull(), "problem": "contract: falta"]]
        }
        return Library().answer(method, params)
    }
    defer { agent.stop() }
    let editor = SuiteLightsEditor(client: LightsClient(engines: agent.engines))
    await editor.load()
    #expect(editor.base == nil && editor.error?.code == "invalid_library")
    #expect(!(await editor.save()))
    #expect(agent.params(of: "lights_library_write").isEmpty)
}
