import Foundation
import Nu9veAccount
import Nu9veAccountTesting
import NuunCore
import Testing

/// What nüün asks of the core's `SuiteAccountStore`; the store itself is tested in the core.
@MainActor @Suite(.serialized) struct NuunAccountTests {
    /// Without `includesSpace` the key and the notes of other devices would vanish from Ajustes › Cuenta.
    @Test func theAccountReadsTheSpaceAndTheNotesOfOtherDevices() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let store = SuiteAccountStore.nuun(client: AccountClient(engines: fake.engines, timeout: .seconds(5)),
                                           poll: .milliseconds(20))
        await store.refresh()
        #expect(store.phase == .signedIn && store.notice == nil)
        #expect(store.spaceSupported && store.space != nil && store.sync != nil)
    }

    @Test func aQARunHasNoAccountUnlessItBringsItsOwnFolder() {
        #expect(SuiteAccountStore.nuunClient(arguments: ["Nuun", "--qa-skins"], environment: [:]) == nil)
        #expect(SuiteAccountStore.nuunClient(arguments: ["Nuun"], environment: ["NU9VE_ENGINES_DIR": "relative"]) == nil)
        #expect(SuiteAccountStore.nuunClient(arguments: ["Nuun", "--qa-skins"],
                                             environment: ["NU9VE_ENGINES_DIR": "/tmp/nuun-account-qa"]) != nil)
    }
}
