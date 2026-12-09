import Foundation
import Testing
import Nu9veWorkspace
@testable import NuunCore

@Suite struct HomeWorkspaceTests {
    @Test func presetPutsFlowsLeftAndControlsRight() {
        let preset = HomeWorkspace.preset
        #expect(preset.isValid)
        let columns = HomeWorkspace.columns(preset)
        #expect(columns.flows == [.stalker, .music, .conversations])
        #expect(columns.controls == [.lights, .links])
        #expect(abs(HomeWorkspace.flowsFraction(preset) - HomeWorkspace.flowsShare) < 1e-9)
    }

    @Test func collapsedAndHiddenRoundTripThroughTheSavedRecord() throws {
        var layout = HomeWorkspace.settingCollapsed(HomeWorkspace.preset, "music", true)
        let hid = layout.setHidden("links", true)
        #expect(hid)
        let read = HomeWorkspace.adopted(try PanelLayout(data: layout.data))
        #expect(HomeWorkspace.isCollapsed(read, "music"))
        #expect(!HomeWorkspace.isCollapsed(read, "stalker"))
        #expect(HomeWorkspace.columns(read).controls == [.lights])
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
        #expect(HomeWorkspace.columns(adopted).flows == [.stalker, .music, .conversations])
        #expect(HomeWorkspace.columns(adopted).controls == [.links])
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
        #expect(HomeWorkspace.columns(HomeWorkspace.adopted(swapped)).controls == [.lights, .links])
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
}
