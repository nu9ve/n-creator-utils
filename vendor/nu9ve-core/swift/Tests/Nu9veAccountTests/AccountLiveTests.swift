import Foundation
import Testing
@testable import Nu9veAccount

/// Against a real agent with its account module, only when `NU9VE_ACCOUNT_LIVE_ENGINES` names its registry folder
/// and that machine is logged in. It only reads (`cloud_state`, `cloud_devices`): it never logs in, renames or revokes.
@Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_ACCOUNT_LIVE_ENGINES"] != nil))
func againstTheRealAgent() async throws {
    let folder = try #require(ProcessInfo.processInfo.environment["NU9VE_ACCOUNT_LIVE_ENGINES"])
    let account = AccountClient(engines: URL(fileURLWithPath: folder, isDirectory: true))
    #expect(account.isAvailable)
    let state = try await account.state()
    #expect(state.loggedIn && state.principal != nil && state.login == nil)
    let this = try #require(state.device)
    #expect(this.current && AccountClient.isThumbprint(this.keyThumbprint))
    let devices = try await account.devices()
    #expect(devices.filter(\.current).map(\.id) == [this.id])
}
