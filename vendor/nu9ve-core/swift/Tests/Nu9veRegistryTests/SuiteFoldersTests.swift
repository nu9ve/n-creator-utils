import Foundation
import Nu9veRegistry
import Testing

@Suite("Suite folders") struct SuiteFoldersTests {
    private let root = URL(fileURLWithPath: "/tmp/qa/nu9ve", isDirectory: true)

    @Test func theAgentsFourGoTogether() {
        let environment = SuiteFolder.environment(under: root, base: ["HOME": "/Users/x"])
        #expect(environment == [
            "HOME": "/Users/x", "NU9VE_AGENT_DIR": "/tmp/qa/nu9ve/agent", "NU9VE_ENGINES_DIR": "/tmp/qa/nu9ve/engines",
            "NU9VE_INSTALLED_DIR": "/tmp/qa/nu9ve/installed", "NU9VE_DEVICE_FILE": "/tmp/qa/nu9ve/device.json",
        ])
    }

    @Test func oneGivenFromOutsideStays() {
        let environment = SuiteFolder.environment(under: root, base: ["NU9VE_ENGINES_DIR": "/elsewhere"])
        #expect(environment["NU9VE_ENGINES_DIR"] == "/elsewhere")
        #expect(environment["NU9VE_AGENT_DIR"] == "/tmp/qa/nu9ve/agent")
    }

    @Test func anAppAddsTheOnesItUses() {
        let environment = SuiteFolder.environment(under: root, folders: SuiteFolder.allCases, base: [:])
        #expect(environment.count == SuiteFolder.allCases.count)
        #expect(environment["NU9VE_VOLUMES_DIR"] == "/tmp/qa/nu9ve/volumes")
        #expect(environment["NU9VE_CONTROLLERS_DIR"] == "/tmp/qa/nu9ve/controllers")
        #expect(environment["NU9VE_RECORDING_DIR"] == "/tmp/qa/nu9ve/recording")
    }

    @Test func theSuiteIsBesideAGivenAgent() {
        #expect(SuiteFolder.suite(in: ["NU9VE_AGENT_DIR": "/tmp/qa/nu9ve/agent"])?.path == "/tmp/qa/nu9ve")
        #expect(SuiteFolder.suite(in: ["NU9VE_AGENT_DIR": "agent"]) == nil)
        #expect(SuiteFolder.suite(in: [:]) == nil)
    }

    /// The registry finds the folders this environment names.
    @Test func theRegistryLooksThere() {
        let environment = SuiteFolder.environment(under: root, base: [:])
        #expect(InstalledApps.directory(environment: environment)?.path == "/tmp/qa/nu9ve/installed")
    }
}
