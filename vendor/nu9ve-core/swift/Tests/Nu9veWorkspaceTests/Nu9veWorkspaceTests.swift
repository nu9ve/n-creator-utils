import CoreGraphics
import Foundation
import Nu9veCommands
import Nu9veJSON
import Nu9veWorkspace
import XCTest

/// nu9ve-workspace-v1 without a window: the tree's operations, the layout's repair, the record's bytes against
/// data/workspace-examples-v1.json, the keyboard's neighbours, the commands and the UserDefaults store.
final class MosaicNodeTests: XCTestCase {
    func testSplitBesideAndBelowMergesSameDirection() {
        let root = MosaicNode.panel("p1")
        let two = root.inserting("p2", beside: "p1", edge: .trailing)
        XCTAssertEqual(two, .split(horizontal: true, fractions: [0.5, 0.5], children: [.panel("p1"), .panel("p2")]))
        // A third panel to the right of p2 joins the same row: one split of three, not a nested one.
        let three = two.inserting("p3", beside: "p2", edge: .trailing)
        guard case .split(true, let fractions, let children) = three else { return XCTFail("a horizontal split") }
        XCTAssertEqual(children, [.panel("p1"), .panel("p2"), .panel("p3")])
        XCTAssertEqual(fractions[0], 0.5, accuracy: 1e-9)
        XCTAssertEqual(fractions[1], 0.25, accuracy: 1e-9)
        XCTAssertEqual(fractions.reduce(0, +), 1, accuracy: 1e-9)
        let below = three.inserting("p4", beside: "p1", edge: .bottom)
        XCTAssertEqual(below.node(at: [0]), .split(horizontal: false, fractions: [0.5, 0.5], children: [.panel("p1"), .panel("p4")]))
        XCTAssertEqual(below.depth, 2)
        XCTAssertEqual(below.path(to: "p4"), [0, 1])
        XCTAssertNil(below.path(to: "nope"))
        XCTAssertEqual(root.inserting("p0", beside: "p1", edge: .leading).panelIds, ["p0", "p1"])
        XCTAssertEqual(root.inserting("p9", beside: "p1", edge: .center), root)
        XCTAssertEqual(root.inserting("p9", beside: "nope", edge: .trailing), root)
        XCTAssertEqual(two.inserting("p2", beside: "p1", edge: .bottom), two, "an id already in the tree")
    }

    func testCloseGivesTheShareToSiblingsAndCollapses() {
        let tree = MosaicNode.split(horizontal: true, fractions: [0.5, 0.25, 0.25], children: [
            .panel("p1"),
            .split(horizontal: false, fractions: [0.5, 0.5], children: [.panel("p2"), .panel("p3")]),
            .panel("p4")
        ])
        guard case .split(true, let fractions, let children) = tree.removing("p3") else { return XCTFail("a row") }
        XCTAssertEqual(children, [.panel("p1"), .panel("p2"), .panel("p4")])
        XCTAssertEqual(fractions, [0.5, 0.25, 0.25])
        XCTAssertNil(MosaicNode.panel("p1").removing("p1"))
    }

    func testFittedAndNormalized() {
        XCTAssertEqual(MosaicNode.fitted([0, 1], count: 2), [0.5, 0.5])
        XCTAssertEqual(MosaicNode.fitted([.nan, 1], count: 2), [0.5, 0.5])
        XCTAssertEqual(MosaicNode.fitted([1], count: 3), [1.0 / 3, 1.0 / 3, 1.0 / 3])
        let tiny = MosaicNode.fitted([0.01, 0.99], count: 2)
        XCTAssertGreaterThanOrEqual(tiny[0], MosaicNode.minFraction * 0.9)
        XCTAssertEqual(tiny.reduce(0, +), 1, accuracy: 1e-9)
        let nested = MosaicNode.split(horizontal: true, fractions: [0.5, 0.5], children: [
            .panel("a"), .split(horizontal: true, fractions: [0.5, 0.5], children: [.panel("b"), .panel("c")])
        ])
        XCTAssertEqual(nested.normalized(), .split(horizontal: true, fractions: [0.5, 0.25, 0.25],
                                                    children: [.panel("a"), .panel("b"), .panel("c")]))
        XCTAssertNil(MosaicNode.split(horizontal: true, fractions: [], children: []).normalized())
    }

    func testMoveSwapAndDepthLimit() {
        let row = MosaicNode.panel("a").inserting("b", beside: "a", edge: .trailing).inserting("c", beside: "b", edge: .trailing)
        XCTAssertEqual(row.moving("a", to: "c", edge: .center).panelIds, ["c", "b", "a"])
        XCTAssertEqual(row.moving("a", to: "c", edge: .trailing).panelIds, ["b", "c", "a"])
        let column = row.moving("c", to: "a", edge: .bottom)
        XCTAssertEqual(column.node(at: [0])?.panelIds, ["a", "c"])
        XCTAssertEqual(row.moving("a", to: "a", edge: .leading), row)
        // Four levels deep: the deepest panel cannot be split across again.
        var deep = MosaicNode.panel("p0")
        for (index, edge) in [MosaicEdge.trailing, .bottom, .trailing, .bottom].enumerated() {
            deep = deep.inserting("p\(index + 1)", beside: "p\(index)", edge: edge)
        }
        XCTAssertEqual(deep.depth, 4)
        XCTAssertFalse(deep.canSplit("p4", edge: .trailing))
        XCTAssertTrue(deep.canSplit("p4", edge: .bottom), "the same direction merges")
        var full = MosaicNode.panel("p1")
        for index in 2...MosaicNode.maxPanels { full = full.inserting("p\(index)", beside: "p\(index - 1)", edge: .trailing) }
        XCTAssertFalse(full.canSplit("p1", edge: .trailing), "12 panels at most")
    }

    func testResizeKeepsTheLeasts() {
        let grown = MosaicNode.resized([0.5, 0.5], index: 0, delta: 0.6, minimum: 0.1)
        XCTAssertEqual(grown[0], 0.9, accuracy: 1e-9)
        XCTAssertEqual(grown[1], 0.1, accuracy: 1e-9)
        let pair = MosaicNode.resized([0.5, 0.5], index: 0, delta: -0.9, minimums: [0.2, 0.2])
        XCTAssertEqual(pair[0], 0.2, accuracy: 1e-9)
        XCTAssertEqual(MosaicNode.resized([0.5, 0.5], index: 0, delta: 0.1, minimums: [0.6, 0.6]), [0.5, 0.5])
        XCTAssertEqual(MosaicNode.resized([0.5, 0.5], index: 1, delta: 0.1, minimum: 0.1), [0.5, 0.5])
        let lengths = MosaicNode.lengths([0.1, 0.9], minimums: [120, 120], available: 600)
        XCTAssertEqual(lengths[0], 120, accuracy: 1e-9)
        XCTAssertEqual(lengths.reduce(0, +), 600, accuracy: 1e-9)
        XCTAssertEqual(MosaicNode.lengths([0.5, 0.5], minimums: [300, 100], available: 200), [150, 50])
        let tree = MosaicNode.panel("a").inserting("b", beside: "a", edge: .trailing)
        XCTAssertEqual(tree.minimumLength(horizontal: true, pane: 120, gap: 6), 246)
        XCTAssertEqual(tree.minimumLength(horizontal: false, pane: 120, gap: 6), 120)
    }

    func testEdgeAtPointAndHint() {
        let size = CGSize(width: 300, height: 300)
        XCTAssertEqual(MosaicEdge.at(CGPoint(x: 150, y: 150), in: size), .center)
        XCTAssertEqual(MosaicEdge.at(CGPoint(x: 10, y: 150), in: size), .leading)
        XCTAssertEqual(MosaicEdge.at(CGPoint(x: 290, y: 150), in: size), .trailing)
        XCTAssertEqual(MosaicEdge.at(CGPoint(x: 150, y: 5), in: size), .top)
        XCTAssertEqual(MosaicEdge.at(CGPoint(x: 150, y: 295), in: size), .bottom)
        XCTAssertEqual(MosaicEdge.at(.zero, in: .zero), .center)
        XCTAssertEqual(MosaicEdge.trailing.hintRect(in: size), CGRect(x: 150, y: 0, width: 150, height: 300))
    }

    func testCodableShape() throws {
        let tree = MosaicNode.split(horizontal: false, fractions: [0.5, 0.5], children: [.panel("a"), .panel("b")])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let text = String(decoding: try encoder.encode(tree), as: UTF8.self)
        XCTAssertEqual(text, #"{"children":[{"panel":"a"},{"panel":"b"}],"fractions":[0.5,0.5],"split":"v"}"#)
        XCTAssertEqual(try JSONDecoder().decode(MosaicNode.self, from: Data(text.utf8)), tree)
    }
}

final class MosaicGeometryTests: XCTestCase {
    /// a | b over c | d: a on the left, b and c stacked in the middle, d on the right.
    private let tree = MosaicNode.split(horizontal: true, fractions: [0.25, 0.5, 0.25], children: [
        .panel("a"), .split(horizontal: false, fractions: [0.5, 0.5], children: [.panel("b"), .panel("c")]), .panel("d")
    ])

    func testFrames() {
        let frames = tree.frames(in: CGRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertEqual(frames["a"], CGRect(x: 0, y: 0, width: 100, height: 200))
        XCTAssertEqual(frames["c"], CGRect(x: 100, y: 100, width: 200, height: 100))
        let gapped = tree.frames(in: CGRect(x: 0, y: 0, width: 412, height: 206), gap: 6)
        XCTAssertEqual(gapped["b"], CGRect(x: 106, y: 0, width: 200, height: 100))
    }

    func testNeighbours() {
        XCTAssertEqual(tree.neighbor(of: "a", .right), "b", "the same span, then the topmost")
        XCTAssertEqual(tree.neighbor(of: "c", .left), "a")
        XCTAssertEqual(tree.neighbor(of: "c", .up), "b")
        XCTAssertEqual(tree.neighbor(of: "b", .down), "c")
        XCTAssertEqual(tree.neighbor(of: "c", .right), "d")
        XCTAssertNil(tree.neighbor(of: "a", .left))
        XCTAssertNil(tree.neighbor(of: "b", .up))
        XCTAssertNil(tree.neighbor(of: "nope", .up))
    }

    func testReadingOrder() {
        XCTAssertEqual(tree.panel(after: "a"), "b")
        XCTAssertEqual(tree.panel(after: "d"), "a")
        XCTAssertEqual(tree.panel(after: "a", backwards: true), "d")
        XCTAssertEqual(tree.panel(after: nil), "a")
        XCTAssertNil(MosaicNode.panel("a").panel(after: "a"))
    }
}

final class PanelLayoutTests: XCTestCase {
    private func examples() throws -> JSONObject {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("data/workspace-examples-v1.json")
        let value = try JSONValue(parsing: Data(contentsOf: url))
        return try XCTUnwrap(value.objectValue)
    }

    func testValidExamples() throws {
        let file = try examples()
        XCTAssertEqual(file["contract"]?.stringValue, "nu9ve-workspace/1")
        let valid = try XCTUnwrap(file["valid"]?.arrayValue)
        XCTAssertGreaterThanOrEqual(valid.count, 5)
        for example in valid {
            let name = example["name"]?.stringValue ?? "?"
            let input = try XCTUnwrap(example["input"])
            let expect = try XCTUnwrap(example["expect"])
            let layout: PanelLayout
            do {
                layout = try PanelLayout(data: input.canonicalData)
            } catch {
                XCTFail("\(name): \(error)")
                continue
            }
            XCTAssertTrue(layout.isValid, name)
            XCTAssertEqual(layout.panels.map(\.id), expect["panels"]?.arrayValue?.compactMap(\.stringValue), name)
            XCTAssertEqual(layout.root?.panelIds, expect["tree"]?.arrayValue?.compactMap(\.stringValue), name)
            XCTAssertEqual(layout.focused, expect["focused"]?.stringValue, name)
            XCTAssertEqual(layout.hidden, expect["hidden"]?.arrayValue?.compactMap(\.stringValue) ?? [], name)
            XCTAssertEqual(layout.root?.depth, expect["depth"]?.numberValue?.int, name)
            if let fractions = expect["fractions"]?.arrayValue, case .split(_, let actual, _)? = layout.root {
                XCTAssertEqual(actual, fractions.compactMap { $0.numberValue?.double }, name)
            }
            let same = layout.data == input.canonicalData
            XCTAssertEqual(same, expect["same_bytes"]?.boolValue, name)
            // Written once more, the repaired layout gives the same bytes.
            XCTAssertEqual(try PanelLayout(data: layout.data).data, layout.data, name)
        }
    }

    func testInvalidExamples() throws {
        let invalid = try XCTUnwrap(try examples()["invalid"]?.arrayValue)
        var codes = Set<String>()
        for example in invalid {
            let name = example["name"]?.stringValue ?? "?"
            let text = try XCTUnwrap(example["text"]?.stringValue)
            let code = try XCTUnwrap(example["code"]?.stringValue)
            codes.insert(code)
            XCTAssertTrue(PanelLayoutProblem.codes.contains(code), name)
            do {
                _ = try PanelLayout(data: Data(text.utf8))
                XCTFail("\(name): read")
            } catch {
                XCTAssertEqual(error.code, code, name)
            }
        }
        XCTAssertEqual(codes, Set(PanelLayoutProblem.codes), "every code has an example")
    }

    func testReadFallsBackToPreset() {
        let preset = PanelLayout.single(WorkspacePanel(id: "p1", kind: "viewer"))
        XCTAssertEqual(PanelLayout.read(nil, preset: preset), preset)
        XCTAssertEqual(PanelLayout.read(Data("{".utf8), preset: preset), preset)
        XCTAssertEqual(PanelLayout.read(Data(#"{"version":2}"#.utf8), preset: preset), preset)
    }

    func testAddRemoveAndRepair() {
        var layout = PanelLayout.single(WorkspacePanel(id: "p1", kind: "viewer"))
        XCTAssertTrue(layout.add(WorkspacePanel(id: layout.nextPanelId(), kind: "timeline"), edge: .bottom))
        XCTAssertEqual(layout.panels.map(\.id), ["p1", "p2"])
        XCTAssertEqual(layout.focused, "p2")
        XCTAssertFalse(layout.add(WorkspacePanel(id: "p1", kind: "viewer")), "the id is taken")
        layout.pinned = ["p2", "p2"]
        layout = layout.normalized()
        XCTAssertEqual(layout.pinned, ["p2"])
        layout.remove("p2")
        XCTAssertEqual(layout.panels.map(\.id), ["p1"])
        XCTAssertEqual(layout.focused, "p1")
        XCTAssertEqual(layout.pinned, [])
        XCTAssertTrue(layout.isValid)
        var wrong = layout
        wrong.version = 2
        XCTAssertFalse(wrong.isValid)
    }
}

final class WorkspaceCommandTests: XCTestCase {
    func testCatalogIsValid() throws {
        let catalog = CommandCatalog(commands: WorkspaceCommand.catalog())
        XCTAssertNil(CommandCatalog.problem(try catalog.encoded()))
        XCTAssertTrue(WorkspaceCommand.catalog().allSatisfy { $0.level == .show && $0.run == nil })
        for command in WorkspaceCommand.allCases {
            if let keys = command.keys { XCTAssertNotNil(KeyShortcut(keys), command.rawValue) }
        }
    }

    func testApply() {
        var layout = PanelLayout.single(WorkspacePanel(id: "p1", kind: "viewer"))
        layout.add(WorkspacePanel(id: "p2", kind: "transcript"), beside: "p1", edge: .trailing)
        layout.add(WorkspacePanel(id: "p3", kind: "timeline"), beside: "p1", edge: .bottom)
        layout.focused = "p1"
        var maximized: String?
        XCTAssertTrue(layout.apply(.focusRight, maximized: &maximized))
        XCTAssertEqual(layout.focused, "p2")
        XCTAssertTrue(layout.apply(.focusLeft, maximized: &maximized))
        XCTAssertTrue(layout.apply(.focusDown, maximized: &maximized))
        XCTAssertEqual(layout.focused, "p3")
        XCTAssertFalse(layout.apply(.focusDown, maximized: &maximized), "at the edge nothing changes")
        XCTAssertTrue(layout.apply(.toggleMaximize, maximized: &maximized))
        XCTAssertEqual(maximized, "p3")
        XCTAssertTrue(layout.apply(.focusNext, maximized: &maximized))
        XCTAssertEqual(maximized, layout.focused, "the maximized panel follows the focus")
        XCTAssertFalse(layout.apply(.splitRight, maximized: &maximized), "no new panel without a maker")
        XCTAssertTrue(layout.apply(.splitRight, maximized: &maximized) { spec, id in
            WorkspacePanel(id: id, kind: spec.kind)
        })
        XCTAssertEqual(layout.panels.count, 4)
        XCTAssertNil(maximized)
        XCTAssertTrue(layout.apply(.equalize, maximized: &maximized))
        let focused = layout.focused
        XCTAssertTrue(layout.apply(.closePanel, maximized: &maximized))
        XCTAssertNil(layout.panel(focused))
        XCTAssertTrue(layout.isValid)
    }
}

final class DefaultsWorkspacesTests: XCTestCase {
    // By path: a suite by name leaves its empty plist in ~/Library/Preferences.
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nu9ve.workspace.tests.\(UUID().uuidString)")
    private var suite: String { folder.appendingPathComponent("suite").path }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testSaveListGetConflictAndResetOneWorkspace() async throws {
        let store = DefaultsWorkspaces<PanelLayout>(prefix: "test.workspace.v1", suiteName: suite)
        let viewer = PanelLayout.single(WorkspacePanel(id: "p1", kind: "viewer", unknown: ["lane": .string("a")]))
        let saved = try await store.save(id: nil, scope: "stage", name: "design", layout: viewer, expectedRevision: 0)
        XCTAssertEqual(saved.revision, 1)
        _ = try await store.save(id: nil, scope: "stage", name: "publish", layout: viewer, expectedRevision: 0)
        let list = try await store.list(scope: "stage")
        XCTAssertEqual(list.map(\.name), ["design", "publish"])
        let read = try await store.get(id: saved.id)
        XCTAssertEqual(read.layout, viewer, "unknown keys kept through the store")
        do {
            _ = try await store.save(id: saved.id, scope: "stage", name: "design", layout: viewer, expectedRevision: 0)
            XCTFail("a stale revision saved")
        } catch {
            XCTAssertEqual(error as? WorkspacePersistenceError, .revisionConflict(current: 1))
        }
        try await store.delete(id: saved.id, expectedRevision: 1)
        let left = try await store.list(scope: "stage")
        XCTAssertEqual(left.map(\.name), ["publish"], "reset forgets one workspace")
        do {
            _ = try await store.get(id: saved.id)
            XCTFail("a deleted workspace read")
        } catch {
            XCTAssertEqual(error as? WorkspacePersistenceError, .notFound)
        }
        let raw = try XCTUnwrap(UserDefaults(suiteName: suite)?.data(forKey: store.key(scope: "stage", name: "publish")))
        XCTAssertEqual(try JSONValue(parsing: raw).canonicalData, raw, "kept as canonical JSON")
    }
}

/// §3 «Ocultos», «Mínimos» and «Plegar»: a row of navigator, viewer and inspector, as a media editor lays it out.
final class MosaicVisibilityTests: XCTestCase {
    private let row = MosaicNode.split(
        horizontal: true, fractions: [0.2, 0.55, 0.25], children: [.panel("nav"), .panel("viewer"), .panel("inspector")])
    private let least: (String) -> CGSize = { id in
        switch id {
        case "viewer": CGSize(width: 520, height: 200)
        case "inspector": CGSize(width: 320, height: 120)
        default: CGSize(width: 220, height: 120)
        }
    }

    private var layout: PanelLayout {
        PanelLayout(
            root: row,
            panels: ["nav", "viewer", "inspector"].map { WorkspacePanel(id: $0, kind: $0) }, focused: "inspector")
    }

    func testMinimumsPerPanelAndHidden() {
        XCTAssertEqual(row.minimumLength(horizontal: true, gap: 6, minimum: least), 220 + 520 + 320 + 12)
        XCTAssertEqual(row.minimumLength(horizontal: false, gap: 6, minimum: least), 200)
        XCTAssertEqual(row.minimumLength(horizontal: true, gap: 6, hiding: ["inspector"], minimum: least), 220 + 520 + 6)
        XCTAssertEqual(row.minimumSize(gap: 6, hiding: ["nav", "inspector"], minimum: least), CGSize(width: 520, height: 200))
        XCTAssertEqual(row.minimumLength(horizontal: true, pane: 120, gap: 6), 372, "the single least still works")
    }

    func testFramesSkipHiddenAndKeepTheirShares() {
        let bounds = CGRect(x: 0, y: 0, width: 1506, height: 600)
        let all = row.frames(in: bounds, gap: 6, minimum: least)
        XCTAssertEqual(all["viewer"]?.width ?? 0, 1494 * 0.55, accuracy: 1e-6)
        let hidden = row.frames(in: bounds, gap: 6, hiding: ["inspector"], minimum: least)
        XCTAssertNil(hidden["inspector"])
        // The two shown share the room by their own shares, 0.2 : 0.55, with one gap.
        XCTAssertEqual(hidden["nav"]?.width ?? 0, 1500 * 0.2 / 0.75, accuracy: 1e-6)
        XCTAssertEqual(hidden["viewer"]?.maxX ?? 0, 1506, accuracy: 1e-6)
        // Under its least, the navigator is lifted to 220.
        let narrow = row.frames(in: CGRect(x: 0, y: 0, width: 1078, height: 600), gap: 6, minimum: least)
        XCTAssertEqual(narrow["nav"]?.width ?? 0, 220, accuracy: 1e-6)
        XCTAssertTrue(row.frames(in: bounds, hiding: ["nav", "viewer", "inspector"]).isEmpty)
    }

    func testFoldingInOrderNeverTheLast() {
        let order = ["inspector", "nav"]
        func fold(_ width: CGFloat) -> Set<String> {
            row.folding(order: order, size: CGSize(width: width, height: 600), gap: 6, minimum: least)
        }
        XCTAssertEqual(fold(1100), [])
        XCTAssertEqual(fold(1000), ["inspector"])
        XCTAssertEqual(fold(700), ["inspector", "nav"])
        XCTAssertEqual(fold(300), ["inspector", "nav"], "the viewer is not in the order: it never folds")
        XCTAssertEqual(
            row.folding(order: ["viewer", "nav", "inspector"], size: CGSize(width: 10, height: 10), gap: 6, minimum: least),
            ["viewer", "nav"], "the last panel shown stays")
        XCTAssertEqual(
            row.folding(order: order, size: CGSize(width: 700, height: 600), gap: 6, hiding: ["inspector"], minimum: least),
            ["nav"], "a hidden panel is not folded again")
        XCTAssertEqual(
            row.folding(order: order, size: CGSize(width: 1100, height: 150), gap: 6, minimum: least),
            ["inspector", "nav"], "too short folds too, and the viewer stays")
    }

    func testResizeAcrossAHiddenChild() {
        let next = MosaicNode.resized([0.2, 0.3, 0.5], first: 0, second: 2, delta: 0.1, minimums: [0, 0, 0])
        XCTAssertEqual(next[0], 0.3, accuracy: 1e-9)
        XCTAssertEqual(next[1], 0.3, accuracy: 1e-9, "the hidden one keeps its share")
        XCTAssertEqual(next[2], 0.4, accuracy: 1e-9)
        let held = MosaicNode.resized([0.2, 0.3, 0.5], first: 0, second: 2, delta: 0.5, minimums: [0, 0, 0.3])
        XCTAssertEqual(held[2], 0.3, accuracy: 1e-9)
        XCTAssertEqual(MosaicNode.resized([0.5, 0.5], first: 0, second: 0, delta: 0.1, minimums: [0, 0]), [0.5, 0.5])
    }

    func testHideKeepsThePlaceAndMovesTheFocus() throws {
        var layout = layout
        XCTAssertTrue(layout.setHidden("inspector", true))
        XCTAssertEqual(layout.hidden, ["inspector"])
        XCTAssertEqual(layout.focused, "nav", "the focus goes to the next panel shown")
        XCTAssertEqual(layout.root, row, "the tree and its shares stay")
        XCTAssertFalse(layout.setHidden("inspector", true))
        XCTAssertTrue(layout.toggleHidden("nav"))
        XCTAssertEqual(layout.focused, "viewer")
        XCTAssertFalse(layout.setHidden("viewer", true), "the last panel shown is never hidden")
        XCTAssertFalse(layout.isShown("nav"))
        XCTAssertTrue(layout.toggleHidden("inspector"))
        XCTAssertEqual(layout.hidden, ["nav"])
        // Closing the last shown panel brings back a hidden one.
        layout.remove("viewer")
        layout.remove("inspector")
        XCTAssertEqual(layout.hidden, [])
        XCTAssertEqual(layout.focused, "nav")
    }

    func testHiddenOnTheWire() throws {
        let plain = layout
        XCTAssertNil(try JSONValue(parsing: plain.data).objectValue?["hidden"], "no key without hidden panels")
        var hidden = layout
        hidden.setHidden("inspector", true)
        let read = try PanelLayout(data: hidden.data)
        XCTAssertEqual(read.hidden, ["inspector"])
        XCTAssertEqual(read.data, hidden.data)
        // Repair: ids out of the tree dropped, duplicates removed, and never all of them hidden.
        var all = layout
        all.hidden = ["ghost", "nav", "nav", "viewer", "inspector"]
        let repaired = all.normalized()
        XCTAssertEqual(repaired.hidden, ["nav", "viewer"])
        XCTAssertEqual(repaired.focused, "inspector")
    }

    func testCommandsSkipHiddenAndFolded() {
        var layout = layout
        layout.focused = "nav"
        layout.setHidden("viewer", true)
        var maximized: String?
        layout.apply(.focusNext, maximized: &maximized)
        XCTAssertEqual(layout.focused, "inspector")
        layout.apply(.focusLeft, maximized: &maximized)
        XCTAssertEqual(layout.focused, "nav", "left of the inspector, past the hidden viewer")
        layout.setHidden("viewer", false)
        layout.apply(.focusNext, maximized: &maximized, folded: ["viewer"])
        XCTAssertEqual(layout.focused, "inspector", "a folded panel is skipped too")
        XCTAssertEqual(layout.root?.neighbor(of: "viewer", .right), "inspector")
        XCTAssertNil(layout.root?.neighbor(of: "viewer", .right, hiding: ["inspector"]))
        layout.apply(.toggleMaximize, maximized: &maximized)
        XCTAssertEqual(maximized, "inspector")
        layout.setHidden("inspector", true)
        layout.apply(.equalize, maximized: &maximized)
        XCTAssertNil(maximized, "a hidden panel is not maximized")
    }
}
