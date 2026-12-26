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
    @Test func movingANodeIsNotAnUnsavedChange() {
        var edit = session()
        edit.place(["card": .zero])
        #expect(edit.canUndo && !edit.isDirty)
        edit.place(["card": .zero])
        edit.undo()
        #expect(!edit.canUndo)
    }
}

@Suite struct NodeCanvasTests {
    private let node = CGSize(width: 100, height: 50)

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
