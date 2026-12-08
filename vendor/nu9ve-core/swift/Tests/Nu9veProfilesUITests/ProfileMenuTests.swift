import Foundation
import Nu9veEngine
import Nu9veProfiles
import Nu9veProfilesUI
import SwiftUI
import Testing

// What the picker shows, from a document with two apps (`alpha`, `beta`) and a profile in neither.

private let document: EngineValue = try! EngineValue(parsing: Data("""
{"contract":"nu9ve-profile/1","device_id":null,"updated_at":"2026-11-25T20:00:00Z","profiles":[
 {"profile_id":"zed","display_name":"Zed","kind":"person","created_at":"2026-11-25T18:00:00Z","apps":{
   "alpha":{"library":"/tmp/a/zed","default":false,"last_used_at":"2026-11-25T18:00:00Z"}}},
 {"profile_id":"crew","display_name":"Equipo","kind":"team","created_at":"2026-11-25T18:00:00Z","apps":{
   "alpha":{"library":"/tmp/a/crew","default":false,"last_used_at":"2026-11-25T19:00:00Z"}}},
 {"profile_id":"e64","display_name":"Eva","kind":"person","created_at":"2026-11-25T18:00:00Z","apps":{
   "alpha":{"library":"/tmp/a/e64","default":true,"last_used_at":null},
   "beta":{"library":"/tmp/b/e64","default":true}}},
 {"profile_id":"papa","display_name":"Papá","kind":"viewer","created_at":"2026-11-25T18:00:00Z","apps":{
   "beta":{"library":"/tmp/b/papa","default":false}}},
 {"profile_id":"solo","display_name":"Solo","kind":"robot","created_at":"2026-11-25T18:00:00Z","apps":{}}
]}
""".utf8))

@Test func rowsFollowTheListingAndMarkTheOpenOne() {
    let state = ProfileMenuState(document: document, app: "alpha", currentID: "crew")
    // §6: the default first, then the most recent, then by id.
    #expect(state.rows.map(\.id) == ["e64", "crew", "zed"])
    #expect(state.rows.map(\.isCurrent) == [false, true, false])
    #expect(state.current?.displayName == "Equipo")
    #expect(state.labelSymbol == "person.2.circle")
    // The others keep the file's order and leave out the app's own.
    #expect(state.others.map(\.id) == ["papa", "solo"])
    #expect(state.canSwitch)
}

@Test func anUnknownCurrentMarksNothing() {
    let state = ProfileMenuState(document: document, app: "beta", currentID: "zed")
    #expect(state.rows.map(\.id) == ["e64", "papa"])
    #expect(state.rows.allSatisfy { !$0.isCurrent })
    #expect(state.current == nil)
    #expect(state.labelSymbol == "person.crop.circle.badge.questionmark")
    #expect(state.others.map(\.id) == ["zed", "crew", "solo"])
}

@Test func noFileGivesNoProfiles() {
    let state = ProfileMenuState(document: nil, app: "alpha", currentID: nil, problem: "Sin archivo")
    #expect(state.rows.isEmpty && state.others.isEmpty)
    #expect(!state.listsProfiles(hidingSingle: false))
    #expect(!state.canSwitch)
}

@Test func theListHidesOnlyWhenThereIsNothingToChoose() {
    let one = [ProfileChoice(id: "e64", displayName: "Eva", kind: "person")]
    #expect(!ProfileMenuState(profiles: one, currentID: "e64").listsProfiles(hidingSingle: true))
    #expect(ProfileMenuState(profiles: one, currentID: "e64").listsProfiles(hidingSingle: false))
    #expect(ProfileMenuState(profiles: one, currentID: nil).listsProfiles(hidingSingle: true))
    let two = one + [ProfileChoice(id: "crew", displayName: "Equipo", kind: "team")]
    #expect(ProfileMenuState(profiles: two, currentID: "e64").listsProfiles(hidingSingle: true))
}

@Test func othersAlreadyInTheListAreLeftOut() {
    let eva = ProfileChoice(id: "e64", displayName: "Eva", kind: "person")
    let papa = ProfileChoice(id: "papa", displayName: "Papá", kind: "viewer")
    let state = ProfileMenuState(profiles: [eva], currentID: "e64", others: [papa, eva], blocker: "Grabando")
    #expect(state.others == [papa])
    #expect(!state.canSwitch)
}

@Test func kindsAndInitials() {
    #expect(ProfileChoice.symbol(kind: "person") == "person.crop.circle")
    #expect(ProfileChoice.symbol(kind: "team") == "person.2.circle")
    #expect(ProfileChoice.symbol(kind: "viewer") == "eye.circle")
    #expect(ProfileChoice.symbol(kind: "robot") == "person.crop.circle")
    #expect(ProfileChoice(id: "e", displayName: "élan", kind: "person").initial == "É")
    #expect(ProfileChoice(id: "e", displayName: "", kind: "person").initial == "?")
    let listed = Nu9veProfiles.forApp(document, app: "beta")
    #expect(listed.map(ProfileChoice.init).map(\.displayName) == ["Eva", "Papá"])
}

#if os(macOS)
import AppKit

@MainActor
@Test func theMenuLaysOutOffscreen() {
    let states = [
        ProfileMenuState(document: document, app: "alpha", currentID: "crew"),
        ProfileMenuState(document: document, app: "alpha", currentID: nil, blocker: "Grabando"),
        ProfileMenuState(document: nil, app: "alpha", currentID: nil, problem: "Sin archivo"),
    ]
    for state in states {
        for showsName in [true, false] {
            let view = ProfileMenu(state, showsName: showsName, switchTo: { _ in }, adopt: { _ in }, create: {},
                                   manage: {}) { Button("Ajustes…") {} }
            let host = NSHostingView(rootView: view.fixedSize())
            host.frame = NSRect(x: 0, y: 0, width: 400, height: 60)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width > 0 && host.fittingSize.height > 0, "\(state.currentID ?? "-") \(showsName)")
            #expect(host.fittingSize.width < 400)
        }
    }
    // The items alone, as an app puts them in its own menu.
    let items = NSHostingView(rootView: VStack { ProfileMenuItems(states[0], hidingSingle: true, switchTo: { _ in }) })
    items.layoutSubtreeIfNeeded()
    #expect(items.fittingSize.height > 0)
}
#endif
