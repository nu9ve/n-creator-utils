import Foundation
import Testing
@testable import Nu9veSurface

@Suite struct SuitePageLinkTests {
    private func page(_ enabled: String, _ app: String) -> Data {
        Data(#"{"schemaVersion":1,"suitePage":{\#(enabled)"devices":[{"match":"Launchpad Pro","mappings":[{"control":"left-1","action":"suite.app.open","argument":{"app":"other"}},{"control":"pad-1-8","action":"suite.app.action","argument":{"app":"\#(app)","action":"recording.toggle"}}]}]}}"#.utf8)
    }

    @Test func onlyAnEnabledPageThatSendsThisAppAnActionLinksIt() {
        #expect(SuitePageLink.sendsActions(to: "recorder", suiteJSON: page(#""enabled":true,"#, "recorder")))
        #expect(SuitePageLink.sendsActions(to: "recorder", suiteJSON: page("", "recorder")), "on unless it says off")
        #expect(!SuitePageLink.sendsActions(to: "recorder", suiteJSON: page(#""enabled":false,"#, "recorder")))
        #expect(!SuitePageLink.sendsActions(to: "other", suiteJSON: page("", "recorder")), "opening an app is not an action")
        #expect(!SuitePageLink.sendsActions(to: "recorder", suiteJSON: Data("{".utf8)))
        #expect(!SuitePageLink.sendsActions(to: "recorder", suiteJSON: Data(#"{"schemaVersion":1}"#.utf8)))
    }

    @Test func theFileIsReadNextToTheMaps() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nu9ve-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = SuitePageLink.url(controllers: dir)
        #expect(url.lastPathComponent == "suite.json")
        #expect(!SuitePageLink.sendsActions(to: "recorder", suiteFile: url), "missing")
        try page("", "recorder").write(to: url)
        #expect(SuitePageLink.sendsActions(to: "recorder", suiteFile: url))
    }
}
