import Foundation
import Testing
import Nu9veWorkspace
@testable import NuunCore

@Suite struct HomeWorkspaceTests {
    @Test func presetPutsFlowsLeftAndControlsRight() {
        let preset = HomeWorkspace.preset
        #expect(preset.isValid)
        let columns = HomeWorkspace.columns(preset)
        #expect(columns.flows == [.stalker, .finals, .music, .conversations, .code])
        #expect(columns.controls == [.lights, .links, .devices])
        #expect(abs(HomeWorkspace.flowsFraction(preset) - HomeWorkspace.flowsShare) < 1e-9)
    }

    @Test func collapsedAndHiddenRoundTripThroughTheSavedRecord() throws {
        var layout = HomeWorkspace.settingCollapsed(HomeWorkspace.preset, "music", true)
        let hid = layout.setHidden("links", true)
        #expect(hid)
        let read = HomeWorkspace.adopted(try PanelLayout(data: layout.data))
        #expect(HomeWorkspace.isCollapsed(read, "music"))
        #expect(!HomeWorkspace.isCollapsed(read, "stalker"))
        #expect(HomeWorkspace.columns(read).controls == [.lights, .devices])
        // Opening again writes no options.
        let open = HomeWorkspace.settingCollapsed(read, "music", false)
        #expect(open.panel("music")?.options.isEmpty == true)
    }

    @Test func aLayoutOfAnotherShapeFallsBackToThePresetKeepingChoices() {
        var odd = PanelLayout(root: .split(horizontal: true, fractions: [0.5, 0.5], children: [.panel("lights"), .panel("stalker")]),
                              panels: [WorkspacePanel(id: "lights", kind: "lights"), WorkspacePanel(id: "stalker", kind: "stalker")])
        odd = HomeWorkspace.settingCollapsed(odd, "stalker", true)
        _ = odd.setHidden("lights", true)
        let adopted = HomeWorkspace.adopted(odd.normalized())
        #expect(HomeWorkspace.columns(adopted).flows == [.stalker, .finals, .music, .conversations, .code])
        #expect(HomeWorkspace.columns(adopted).controls == [.links, .devices])
        #expect(HomeWorkspace.isCollapsed(adopted, "stalker"))
    }

    @Test func aPanelInTheWrongColumnIsNotAdopted() {
        let swapped = PanelLayout(
            root: .split(horizontal: true, fractions: [0.5, 0.5], children: [
                .split(horizontal: false, fractions: [0.5, 0.5], children: [.panel("stalker"), .panel("links")]),
                .split(horizontal: false, fractions: [0.25, 0.25, 0.25, 0.25],
                       children: [.panel("lights"), .panel("music"), .panel("conversations")]),
            ]),
            panels: HomeWorkspace.Kind.allCases.map { WorkspacePanel(id: $0.rawValue, kind: $0.rawValue) }).normalized()
        #expect(HomeWorkspace.columns(HomeWorkspace.adopted(swapped)).controls == [.lights, .links, .devices])
    }

    /// 18 dic: a layout saved before Equipos existed comes back as the preset with Equipos at the foot, keeping
    /// what the person had hidden or folded.
    @Test func aLayoutFromBeforeEquiposGetsItAtTheFoot() {
        let old = PanelLayout(
            root: .split(horizontal: true, fractions: [0.6, 0.4], children: [
                .split(horizontal: false, fractions: [0.2, 0.2, 0.2, 0.2, 0.2],
                       children: ["stalker", "finals", "music", "conversations", "code"].map(MosaicNode.panel)),
                .split(horizontal: false, fractions: [0.5, 0.5], children: [.panel("lights"), .panel("links")]),
            ]),
            panels: ["stalker", "finals", "music", "conversations", "code", "lights", "links"].map { WorkspacePanel(id: $0, kind: $0) })
        var folded = HomeWorkspace.settingCollapsed(old.normalized(), "links", true)
        _ = folded.setHidden("music", true)
        let adopted = HomeWorkspace.adopted(folded)
        #expect(HomeWorkspace.columns(adopted).controls == [.lights, .links, .devices])
        #expect(HomeWorkspace.isCollapsed(adopted, "links"))
        #expect(!HomeWorkspace.columns(adopted).flows.contains(.music))
    }

    @Test func aShortWindowFoldsByOrderOnlyUntilItFits() {
        let flows: [HomeWorkspace.Kind] = [.stalker, .music, .conversations]
        // 200 + 110 + 80 + 24 = 414 fits.
        #expect(HomeWorkspace.folded(flows, collapsed: [], height: 420).isEmpty)
        // Conversations first: 200 + 110 + 40 + 24 = 374.
        #expect(HomeWorkspace.folded(flows, collapsed: [], height: 380) == [.conversations])
        #expect(HomeWorkspace.folded(flows, collapsed: [], height: 300) == [.conversations, .music])
        // Stalker never folds, and one already folded by the person is not folded again.
        #expect(HomeWorkspace.folded(flows, collapsed: [.music], height: 100) == [.conversations])
    }

    private func demand(_ kind: HomeWorkspace.Kind, _ status: CatchupChips.Status?, rows: Int, fixed: Double = 60,
                        row: Double = 30) -> HomeWorkspace.FlowDemand {
        HomeWorkspace.FlowDemand(kind: kind, status: status, rows: rows, fixed: fixed, rowHeight: row)
    }

    @Test func panelsWithNothingToDoGoToTheIdleLineAndTheRestByUrgency() {
        let demands = [demand(.stalker, .auto, rows: 9), demand(.finals, nil, rows: 0),
                       demand(.music, .blocked, rows: 1), demand(.conversations, .review, rows: 2)]
        #expect(HomeWorkspace.active(demands).map(\.kind) == [.music, .conversations, .stalker])
        #expect(HomeWorkspace.idle(demands) == [.finals])
        // Equal urgency keeps the column's order.
        #expect(HomeWorkspace.active([demand(.music, .auto, rows: 1), demand(.stalker, .auto, rows: 1)]).map(\.kind) == [.music, .stalker])
    }

    @Test func rowsFillTheHeightInTurnsAndLeaveRoomForTheMoreLine() {
        // Alone, Stalker lists what fits: 60 + 26 (more) + n·76 ≤ 500 → 5 of 9.
        let alone = HomeWorkspace.rowBudget([demand(.stalker, .auto, rows: 9, row: 76)], height: 500)
        #expect(alone.rows[.stalker] == 5)
        #expect(alone.fits)
        // All of them when they fit, without the more line.
        #expect(HomeWorkspace.rowBudget([demand(.stalker, .auto, rows: 3, row: 76)], height: 500).rows[.stalker] == 3)
        // Two panels share in turns: 2 finals rows take 60 + 60, Stalker the rest: 60 + 26 + 3·76 = 314; 120 + 12 + 314 = 446.
        let shared = HomeWorkspace.rowBudget([demand(.finals, .blocked, rows: 2), demand(.stalker, .auto, rows: 9, row: 76)], height: 450)
        #expect(shared.rows[.finals] == 2)
        #expect(shared.rows[.stalker] == 3)
    }

    @Test func aShortColumnStillListsOneRowEachAndScrolls() {
        let budget = HomeWorkspace.rowBudget([demand(.stalker, .auto, rows: 4, row: 76), demand(.music, .auto, rows: 2)], height: 100)
        #expect(budget.rows[.stalker] == 1)
        #expect(budget.rows[.music] == 1)
        #expect(!budget.fits)
        // Folded by the person: no rows.
        #expect(HomeWorkspace.rowBudget([demand(.stalker, .auto, rows: 0)], height: 100).rows[.stalker] == 0)
    }
}
