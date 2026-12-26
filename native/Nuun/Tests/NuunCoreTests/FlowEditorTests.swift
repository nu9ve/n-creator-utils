import CoreGraphics
import Foundation
import Testing
@testable import NuunCore

private func json(_ text: String) -> JSONValue { try! JSONValue.parse(Data(text.utf8)) }

private let camera = json(#"""
{"id": "camera", "title": "Video de cámara", "stages": [
  [{"id": "card", "kind": "source"}], [{"id": "assign", "kind": "action"}],
  [{"id": "archive", "kind": "copy", "disk": "archive", "off": false, "options": {"volume": null}},
   {"id": "work", "kind": "copy", "disk": "work", "off": false, "options": {"volume": null, "off": false, "start": "all", "absent": "defer"}}],
  [{"id": "clean_card", "kind": "exit", "off": false, "options": {"off": false, "start": true}}]]}
"""#)
private let work = camera["stages"].array[2].array[1]
private let clean = camera["stages"].array[3].array[0]

@Suite struct FlowRulesTests {
    @Test func aPresetChangesNothingInIngest() {
        let rules = FlowRules(camera)
        #expect(!rules.isVariant && rules.base == "camera" && rules.source == "card")
        #expect(rules.archive == nil && rules.work == nil && rules.editingStart == nil && rules.cleanStart == nil)
        #expect(rules.copiesForEditing && rules.cleansCard && !rules.waitsForWork && rules.defaults.isEmpty)
    }
    @Test func aVariantSaysOnlyWhatItChanges() {
        let rules = FlowRules(json(#"""
        {"id": "v-1", "base": "camera", "title": "Bodas", "revision": 3, "defaults": {"project": "boda", "city": ""},
         "blocks": {"work": {"start": "some", "absent": "wait"}, "clean_card": {"off": true}},
         "stages": [[{"id": "card", "kind": "source"}],
          [{"id": "archive", "kind": "copy", "disk": "archive", "options": {"volume": "a"}},
           {"id": "work", "kind": "copy", "disk": "work", "options": {"volume": null, "off": false, "start": "some", "absent": "wait"}}],
          [{"id": "clean_card", "kind": "exit", "off": true, "options": {"off": true, "start": true}}]]}
        """#))
        #expect(rules.isVariant && rules.base == "camera" && rules.revision == 3)
        #expect(rules.archive == "a" && rules.work == nil)
        #expect(rules.editingStart == "some" && rules.waitsForWork)
        #expect(!rules.cleansCard && rules.cleanStart == nil)
        #expect(rules.defaults == ["project": "boda"])
    }
    @Test func theSourceSaysItsPreset() {
        func preset(_ kind: String = "card", _ family: String = "", _ cameras: [String] = [], photos: Bool = false) -> String {
            FlowRules.preset(sourceKind: kind, family: family, cameras: cameras, photosOnly: photos)
        }
        #expect(preset("stalker") == "stalker")
        #expect(preset("card", "h6") == "audio")
        #expect(preset("card", "dji", ["dji-drone", "dji-drone"], photos: true) == "drone")
        #expect(preset("card", "dji", ["dji-drone", "dji-action"]) == "camera")
        #expect(preset("card", "canon", ["canon"], photos: true) == "photos")
        #expect(preset() == "camera")
    }
    @Test func theRequestNamesTheFlowAndNeverLeavesTheWorkDiskToIt() {
        let both = FlowRules.request(flow: "camera", archiveOnly: false, skipWork: false, deferWork: true, work: "W", clean: true)
        #expect(both == ["flow": .string("camera"), "work": .string("W"), "clean": .bool(true)])
        let pending = FlowRules.request(flow: "camera", archiveOnly: true, skipWork: false, deferWork: true, work: "W", clean: false)
        #expect(pending["work"] == .string("W") && pending["work_decision"] == .string("pending") && pending["confirm_archive_only"] == .bool(true))
        let only = FlowRules.request(flow: "stalker", archiveOnly: true, skipWork: true, deferWork: true, work: "W", clean: nil)
        #expect(only == ["flow": .string("stalker"), "work": .null, "confirm_archive_only": .bool(true)])
        let skipped = FlowRules.request(flow: "camera", archiveOnly: true, skipWork: false, deferWork: false, work: "W", clean: false)
        #expect(skipped["work"] == .null && skipped["work_decision"] == nil)
    }
}

@Suite struct FlowEditingTests {
    private func session() -> FlowEditing { FlowEditing(FlowDraft(camera, newTitle: "Mía"), places: [:]) }

    @Test func editingAPresetStartsAVariantAndKeepsOnlyTheChanges() {
        var edit = session()
        #expect(edit.draft.id == nil && edit.draft.base == "camera" && !edit.isDirty)
        edit.set("off", .bool(true), preset: work)
        #expect(edit.draft.isOff(work) && edit.isDirty)
        #expect(edit.draft.request["flow"]?["blocks"] == json(#"{"work": {"off": true}}"#))
        #expect(edit.draft.request["revision"] == nil)
        // Back to the preset's value: nothing left to keep.
        edit.set("off", .bool(false), preset: work)
        #expect(edit.draft.blocks.isEmpty && !edit.isDirty)
        #expect(edit.draft.value("start", of: work) == .string("all"))
    }
    @Test func undoAndRedoCoverOptionsPlacesAndWholeWords() {
        var edit = session()
        edit.set("start", .bool(false), preset: clean)
        edit.place(["card": CGPoint(x: 10, y: 0)])
        for title in ["B", "Bo", "Boda"] { edit.rename(title) }
        edit.undo()
        #expect(edit.draft.title == "Mía" && edit.state.places["card"] == CGPoint(x: 10, y: 0))
        edit.undo()
        #expect(edit.state.places.isEmpty && edit.draft.blocks["clean_card"] == ["start": .bool(false)])
        edit.undo()
        #expect(!edit.isDirty && !edit.canUndo)
        edit.redo(); edit.redo(); edit.redo()
        #expect(edit.draft.title == "Boda" && !edit.canRedo)
        // A new change forgets what was undone.
        edit.undo(); edit.setDefault("project", "x")
        #expect(!edit.canRedo && edit.draft.defaults == ["project": "x"])
    }
    @Test func connectingIsOneChangeAndKeepsOnlyWhatDiffers() {
        let preset = FlowGraph(stages: [["card"], ["assign"], ["archive", "work"], ["clean_card"]])
        var edit = session()
        edit.set("off", .bool(true), preset: work)
        let lean = FlowGraph(nodes: ["card", "assign", "archive", "clean_card"],
                             links: [NodeLink("card", "assign"), NodeLink("assign", "archive"), NodeLink("archive", "clean_card")])
        edit.connect(lean, preset: preset, places: ["card": .zero, "work": .zero])
        // The node that went took its options and its place.
        #expect(edit.draft.graph == lean && edit.draft.blocks.isEmpty && edit.state.places == ["card": .zero])
        #expect(edit.draft.request["flow"]?["graph"]["edges"].array.count == 3)
        edit.undo()
        #expect(edit.draft.graph == nil && edit.draft.isOff(work))
        edit.redo()
        // Connected as the preset again, in any order: nothing to keep.
        edit.connect(FlowGraph(nodes: preset.nodes.reversed(), links: preset.links.reversed()), preset: preset, places: [:])
        #expect(edit.draft.graph == nil && !edit.isDirty && edit.draft.request["flow"]?["graph"] == .null)
    }
    @Test func movingANodeIsNotAnUnsavedChange() {
        var edit = session()
        edit.place(["card": .zero])
        #expect(edit.canUndo && !edit.isDirty)
        edit.place(["card": .zero])
        edit.undo()
        #expect(!edit.canUndo)
    }
}

@Suite struct FlowGraphTests {
    @Test func theAnswerOfTheEngineSaysWhatTheCanvasOffers() {
        let graph = FlowGraph(stages: [["card"], ["archive"]])
        let check = FlowCheck(json(#"""
        {"problems": [{"block": "clean_card", "code": "cleans_early", "other": "work", "fix": {"nodes": ["card"], "edges": []}},
                      {"block": "", "code": "no_title"}],
         "targets": {"card": ["archive"], "archive": []},
         "additions": [{"node": "type", "from": null, "to": null, "graph": {"nodes": ["card", "type"], "edges": [["card", "type"]]}},
                       {"node": "type", "from": "card", "to": "archive", "graph": {"nodes": ["card", "type"], "edges": []}}],
         "removals": {"work": {"nodes": ["card"], "edges": []}}}
        """#), of: graph)
        #expect(check.problems[0].other == "work" && check.problems[0].fix?.nodes == ["card"] && check.problems[1].fix == nil)
        #expect(check.targets["card"] == ["archive"] && check.removals["work"] != nil)
        #expect(check.addition("type", from: nil, to: nil)?.graph.links == [NodeLink("card", "type")])
        #expect(check.addition("type", from: "card", to: "archive") != nil && check.addition("type", from: "card", to: nil) == nil)
        #expect(FlowGraph(.null) == nil && graph.json["edges"].array.count == 1)
    }
    @Test func theFilterReadsOnlyALiveCopyForEditing() {
        func rules(_ type: String, off: Bool = false) -> FlowRules {
            FlowRules(json(#"{"id": "v", "base": "camera", "stages": [[{"id": "card", "kind": "source"}], [{"id": "archive", "kind": "copy", "disk": "archive"}, {"id": "type", "kind": "filter", "options": \#(type)}], [{"id": "work", "kind": "copy", "disk": "work", "off": \#(off)}]]}"#))
        }
        let video = #"{"video": true, "photo": false, "audio": false, "photos": "both"}"#
        #expect(rules(video).filter?.kinds == ["video"] && rules(video, off: true).filter == nil)
        #expect(rules(#"{"video": true, "photo": true, "audio": true, "photos": "both"}"#).filter == nil)
        #expect(FlowRules(camera).filter == nil)
        let raw = FlowFilter(kinds: ["photo"], photos: "raw")
        #expect(raw.passes(["A/1.JPG", "A/1.CR3"]) && !raw.passes(["A/1.JPG"]) && !raw.passes(["A/1.MP4"]))
        #expect(FlowFilter(kinds: ["photo"], photos: "jpg").passes(["1.jpg"]) && FlowFilter(kinds: ["audio"], photos: "both").passes(["1.WAV"]))
    }
}

@Suite struct NodeCanvasTests {
    private let node = CGSize(width: 100, height: 50)

    @Test func columnsFollowTheConnections() {
        let links = [NodeLink("a", "b"), NodeLink("a", "c"), NodeLink("c", "d"), NodeLink("b", "e"), NodeLink("d", "e")]
        #expect(NodeLayout.stages(["a", "b", "e", "c", "d"], links) == [["a"], ["b", "c"], ["d"], ["e"]])
        #expect(NodeLayout.stages(["a", "b"], [NodeLink("a", "b"), NodeLink("b", "a")]) == [["a", "b"]])
    }
    @Test func aNewNodeCoversNothing() {
        let gap = CGSize(width: 20, height: 10)
        let places = ["a": CGPoint.zero, "b": CGPoint(x: 120, y: 0), "c": CGPoint(x: 240, y: 0)]
        let made = NodeLayout.inserting("n", at: CGPoint(x: 120, y: 0), in: places, node: node, gap: gap)
        #expect(made["n"] == CGPoint(x: 120, y: 0) && made["a"] == .zero)
        #expect(made["b"] == CGPoint(x: 240, y: 0) && made["c"] == CGPoint(x: 360, y: 0))
        // In an empty place nothing moves.
        #expect(NodeLayout.inserting("n", at: CGPoint(x: 60, y: 200), in: places, node: node, gap: gap).filter { $0.key != "n" } == places)
    }
    @Test func aClickNearALineFindsIt() {
        let curve = NodeCurve(from: .zero, to: CGPoint(x: 100, y: 60))
        #expect(curve.point(at: 0) == .zero && curve.point(at: 1) == CGPoint(x: 100, y: 60) && curve.point(at: 0.5) == CGPoint(x: 50, y: 30))
        #expect(curve.distance(to: CGPoint(x: 50, y: 33)) < 4 && curve.distance(to: CGPoint(x: 50, y: 80)) > 20)
    }

    @Test func zoomKeepsThePointUnderTheFingers() {
        let view = NodeViewport(scale: 1, offset: CGPoint(x: 30, y: 10))
        let anchor = CGPoint(x: 200, y: 100)
        let closer = view.zoomed(to: 1.6, at: anchor)
        #expect(closer.scale == 1.6)
        #expect(abs(closer.inCanvas(anchor).x - view.inCanvas(anchor).x) < 0.001)
        #expect(view.zoomed(to: 9, at: anchor).scale == 2)
        #expect(view.zoomed(to: 0, at: anchor).scale == 0.35)
        #expect(view.inCanvas(view.inView(CGPoint(x: 7, y: 9))) == CGPoint(x: 7, y: 9))
    }
    @Test func everythingFitsAndNeverGrows() {
        let places = NodeLayout.columns([["a"], ["b", "c"], ["d"]], node: node, gap: CGSize(width: 20, height: 10))
        #expect(places["a"] == .zero && places["b"] == CGPoint(x: 120, y: -30) && places["c"] == CGPoint(x: 120, y: 30))
        let box = NodeLayout.bounds(places.values, node: node)
        #expect(box == CGRect(x: -50, y: -55, width: 340, height: 110))
        let small = NodeViewport.fitting(box, in: CGSize(width: 218, height: 400))
        #expect(small.scale == 0.5 && small.inView(CGPoint(x: box.midX, y: box.midY)) == CGPoint(x: 109, y: 200))
        #expect(NodeViewport.fitting(box, in: CGSize(width: 2000, height: 2000)).scale == 1)
        #expect(NodeViewport.fitting(.null, in: .zero) == NodeViewport())
    }
    @Test func aMovedNodeSticksToTheLineOfAnother() {
        let (point, guides) = NodeLayout.snapped(CGPoint(x: 103, y: 40), to: [CGPoint(x: 100, y: 0), CGPoint(x: 300, y: 90)], within: 5)
        #expect(point == CGPoint(x: 100, y: 40) && guides == [NodeGuide(vertical: true, at: 100)])
        #expect(NodeLayout.snapped(CGPoint(x: 50, y: 50), to: [CGPoint](), within: 5).guides.isEmpty)
    }
    @Test func arrowsGoToTheNearestNodeThatWay() {
        let places = NodeLayout.columns([["a"], ["b", "c"], ["d"]], node: node, gap: CGSize(width: 20, height: 10))
        #expect(NodeLayout.neighbor(of: "a", .right, in: places) == "b")
        #expect(NodeLayout.neighbor(of: "b", .down, in: places) == "c")
        #expect(NodeLayout.neighbor(of: "d", .left, in: places) == "b")
        #expect(NodeLayout.neighbor(of: "a", .left, in: places) == nil)
    }
}
