#if os(macOS)
import AppKit
import Nu9veTheme
import Nu9veWorkspace
import Nu9veWorkspaceUI
import NuMacShell
import SwiftUI
import XCTest

/// A store in memory, with revisions as `DefaultsWorkspaces` keeps them.
actor MemoryWorkspaces: WorkspacePersistence {
    struct Row { var scope: String; var name: String; var revision: Int; var layout: PanelLayout }
    var rows: [String: Row] = [:]
    var saves = 0
    var deletes = 0

    func list(scope: String) async throws -> [WorkspaceEntry] {
        rows.filter { $0.value.scope == scope }.map {
            WorkspaceEntry(id: $0.key, scope: scope, name: $0.value.name, revision: $0.value.revision)
        }
    }

    func get(id: String) async throws -> SavedWorkspace<PanelLayout> {
        guard let row = rows[id] else { throw WorkspacePersistenceError.notFound }
        return SavedWorkspace(id: id, revision: row.revision, layout: row.layout)
    }

    func save(id: String?, scope: String, name: String, layout: PanelLayout, expectedRevision: Int) async throws
        -> SavedWorkspace<PanelLayout>
    {
        let key = id ?? "\(scope)/\(name)"
        let current = rows[key]?.revision ?? 0
        guard current == expectedRevision else { throw WorkspacePersistenceError.revisionConflict(current: current) }
        saves += 1
        rows[key] = Row(scope: scope, name: name, revision: current + 1, layout: layout)
        return SavedWorkspace(id: key, revision: current + 1, layout: layout)
    }

    func delete(id: String, expectedRevision: Int) async throws {
        deletes += 1
        rows[id] = nil
    }

    func bump(_ id: String) {
        rows[id]?.revision += 1
    }
}

@MainActor final class WorkspaceModelTests: XCTestCase {
    private let preset: PanelLayout = {
        var layout = PanelLayout.single(WorkspacePanel(id: "p1", kind: "viewer"))
        layout.add(WorkspacePanel(id: "p2", kind: "transcript"), beside: "p1", edge: .trailing)
        layout.focused = "p1"
        return layout
    }()

    private func eventually(_ what: String, _ condition: () async -> Bool) async {
        for _ in 0..<200 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("never: \(what)")
    }

    func testOpensPresetSavesAfterDelayAndReopens() async {
        let store = MemoryWorkspaces()
        let model = WorkspaceModel(persistence: store)
        model.saveDelay = .milliseconds(20)
        await model.open(scope: "stage", name: "design", preset: preset)
        XCTAssertTrue(model.isPreset)
        XCTAssertEqual(model.layout, preset)
        model.apply(.focusRight)
        XCTAssertEqual(model.layout.focused, "p2")
        XCTAssertEqual(model.saveState, .pending)
        await eventually("saved") { await store.saves == 1 }
        await eventually("state saved") { model.saveState == .saved }

        let other = WorkspaceModel(persistence: store)
        await other.open(scope: "stage", name: "design", preset: preset)
        XCTAssertFalse(other.isPreset)
        XCTAssertEqual(other.layout.focused, "p2")
    }

    func testConflictSavesThisEditOnTheirRevision() async {
        let store = MemoryWorkspaces()
        let model = WorkspaceModel(persistence: store)
        model.saveDelay = .milliseconds(10)
        await model.open(scope: "stage", name: "design", preset: preset)
        model.apply(.focusRight)
        await model.flush()
        await store.bump("stage/design")
        model.apply(.focusLeft)
        await model.flush()
        let row = await store.rows["stage/design"]
        XCTAssertEqual(row?.layout.focused, "p1")
        XCTAssertEqual(row?.revision, 3)
    }

    func testResetForgetsOnlyThisWorkspace() async {
        let store = MemoryWorkspaces()
        let model = WorkspaceModel(persistence: store)
        await model.open(scope: "stage", name: "publish", preset: preset)
        model.apply(.closePanel)
        await model.flush()
        await model.open(scope: "stage", name: "design", preset: preset)
        model.apply(.equalize)
        model.apply(.closePanel)
        await model.flush()
        model.apply(.reset)
        XCTAssertEqual(model.layout, preset)
        XCTAssertNil(model.maximized)
        await eventually("deleted") { await store.deletes == 1 }
        let names = await store.rows.values.map(\.name)
        XCTAssertEqual(names, ["publish"])
    }

    func testWithoutStoreChangesAreLocal() {
        let model = WorkspaceModel(preset: preset, persistence: nil)
        XCTAssertEqual(model.saveState, .local)
        model.apply(.toggleMaximize)
        XCTAssertEqual(model.maximized, "p1")
        model.change { $0.remove("p1") }
        XCTAssertNil(model.maximized, "a maximized panel that goes away is no longer maximized")
    }
}

@MainActor final class MosaicViewTests: XCTestCase {
    private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 640, height: 400)) -> NSHostingView<V> {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        return host
    }

    func testStyleFollowsTheSkin() {
        let roles = ThemeRoles(skin: .terminal, dark: true, base: ThemeColor(0.2, 0.8, 0.4))
        let terminal = MosaicStyle(skin: .terminal, roles: roles)
        XCTAssertEqual(terminal.radius, 0)
        let glass = MosaicStyle(skin: .glass, roles: ThemeRoles(skin: .glass, dark: false, base: ThemeColor(0.2, 0.4, 0.9)))
        XCTAssertEqual(glass.radius, 10)
        XCTAssertNotEqual(glass.line, terminal.line)
        let surface = SkinSurface(skin: .gothic, roles: ThemeRoles(skin: .gothic, dark: true, base: ThemeColor(0.6, 0.1, 0.1)))
        XCTAssertEqual(MosaicStyle(surface: surface).radius, 2)
    }

    func testWorkspaceLaysOutEveryPanelWithTheRegistry() {
        var layout = PanelLayout.single(WorkspacePanel(id: "p1", kind: "viewer"))
        layout.add(WorkspacePanel(id: "p2", kind: "transcript", title: "Transcripción"), beside: "p1", edge: .trailing)
        layout.add(WorkspacePanel(id: "p3", kind: "unknown"), beside: "p1", edge: .bottom)
        let model = WorkspaceModel(preset: layout, persistence: nil)
        let registry = PanelRegistry([
            PanelRenderer(kind: "viewer", title: "Visor", symbol: "play.rectangle") { context in
                Text(verbatim: "visor \(context.panel.id)")
            },
            PanelRenderer(kind: "transcript", title: "Transcript", symbol: "text.alignleft", closable: false) { _ in
                Text(verbatim: "transcript")
            }
        ])
        XCTAssertEqual(registry.title(of: layout.panels[0]), "Visor")
        XCTAssertEqual(registry.title(of: layout.panels[1]), "Transcripción")
        XCTAssertEqual(registry.title(of: layout.panels[2]), "unknown")
        let view = MosaicWorkspaceView(model: model, registry: registry)
            .environment(\.mosaicStyle, MosaicStyle(skin: .classicMac, roles: ThemeRoles(skin: .classicMac, dark: false, base: ThemeColor(0.3, 0.3, 0.3))))
        let hosted = host(view)
        XCTAssertGreaterThan(hosted.fittingSize.width, 0)
        model.maximized = "p2"
        hosted.layoutSubtreeIfNeeded()
        let empty = host(MosaicWorkspaceView(model: WorkspaceModel(persistence: nil), registry: registry))
        XCTAssertGreaterThan(empty.frame.width, 0)
    }

    func testTreeViewAndSidePaneLayOut() {
        let tree = MosaicNode.panel("a").inserting("b", beside: "a", edge: .trailing)
        var released: [[Double]] = []
        let view = HStack(spacing: 0) {
            SidePane(edge: .leading, key: "tests.\(UUID().uuidString)", width: 200, range: 150...300,
                     store: UserDefaults(suiteName: "nu9ve.workspace.ui.tests")) { Color.gray }
            MosaicTreeView(tree, setFractions: { fractions, _ in released.append(fractions) }) { id in
                Text(verbatim: id)
            }
        }
        let hosted = host(view, size: CGSize(width: 800, height: 300))
        XCTAssertEqual(hosted.frame.width, 800)
        XCTAssertTrue(released.isEmpty)
    }

    func testHiddenAndFoldedPanelsInTheWorkspace() {
        var layout = PanelLayout(
            root: .split(
                horizontal: true, fractions: [0.6, 0.4], children: [.panel("viewer"), .panel("inspector")]),
            panels: [WorkspacePanel(id: "viewer", kind: "viewer"), WorkspacePanel(id: "inspector", kind: "inspector")],
            focused: "viewer")
        layout = layout.normalized()
        let model = WorkspaceModel(preset: layout, persistence: nil)
        let registry = PanelRegistry([
            PanelRenderer(kind: "viewer", title: "Visor", symbol: "play.rectangle", minimumWidth: 520) { _ in Color.black },
            PanelRenderer(kind: "inspector", title: "Inspector", symbol: "slider.horizontal.3", minimumWidth: 320,
                          foldOrder: 0) { _ in Color.gray }
        ])
        XCTAssertEqual(registry.foldOrder(layout), ["inspector"])
        XCTAssertEqual(registry.minimumSize(of: layout.panels[1], pane: 120), CGSize(width: 320, height: 120))
        let hosted = host(MosaicWorkspaceView(model: model, registry: registry), size: CGSize(width: 700, height: 400))
        hosted.layoutSubtreeIfNeeded()
        XCTAssertEqual(model.folded, ["inspector"], "520 + 6 + 320 do not fit in 700")
        XCTAssertFalse(model.isShown("inspector"))
        hosted.frame.size.width = 1000
        hosted.layoutSubtreeIfNeeded()
        XCTAssertEqual(model.folded, [])
        XCTAssertTrue(model.toggleHidden("inspector"))
        XCTAssertEqual(model.layout.hidden, ["inspector"])
        XCTAssertEqual(model.layout.root, layout.root, "hidden, it keeps its place and share")
        XCTAssertFalse(model.setHidden("viewer", true), "the last panel shown stays")
        XCTAssertTrue(model.toggleHidden("inspector"))
        XCTAssertTrue(model.isShown("inspector"))
    }
}
#endif
