import Testing
@testable import NuunCore

@Suite struct ProjectFacetsTests {
    let items: [JSONValue] = [
        .object(["profile": .string("canal-a"), "kinds": .object(["camera_bundle": .number(3), "delivery": .number(1)]), "cameras": .array([.string("sony")])]),
        .object(["profile": .string("canal-a"), "kinds": .object(["stalker_session": .number(2)]), "cameras": .array([])]),
        .object(["profile": .string(""), "kinds": .object([:]), "pending_sessions": .number(1)]),
    ]

    @Test func onlyWhatSomeProjectHasIsOffered() {
        let ids = ProjectFacets.facets(items).map(\.id)
        #expect(ids.contains("profile:canal-a"))
        #expect(ids.contains("camera:sony"))
        #expect(!ids.contains { $0.hasPrefix("camera:dji") })
        // The draft counts as Stalker sessions: two projects.
        #expect(ProjectFacets.facets(items).first { $0.id == "kind:stalker_session" }?.count == 2)
    }

    @Test func aFacetFiltersAndAnEmptyOneMatchesAll() {
        #expect(items.filter { ProjectFacets.matches($0, "camera:sony") }.count == 1)
        #expect(items.filter { ProjectFacets.matches($0, "kind:stalker_session") }.count == 2)
        #expect(items.filter { ProjectFacets.matches($0, "") }.count == 3)
    }
}
