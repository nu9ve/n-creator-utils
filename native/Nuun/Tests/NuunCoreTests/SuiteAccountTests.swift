import Foundation
import Testing
import Nu9veAccount
import Nu9veAccountTesting
@testable import NuunCore

/// Ajustes › Cuenta against the core's fake account (an agent with cloud_v1 and an account in memory): no browser,
/// no module, no network, and never the person's account.
@MainActor @Suite(.serialized) struct SuiteAccountTests {
    func store(_ fake: FakeAccount) -> SuiteAccountStore {
        SuiteAccountStore(client: AccountClient(engines: fake.engines, timeout: .seconds(5)), poll: .milliseconds(20))
    }

    @Test func loginWaitsForTheBrowserAndComesBackWithDevices() async throws {
        let fake = try FakeAccount()
        defer { fake.stop() }
        let s = store(fake)
        #expect(s.isAvailable)
        await s.refresh()
        #expect(s.phase == .signedOut)
        #expect(s.devices.isEmpty)

        await s.login()
        guard case .waiting(let w) = s.phase else { Issue.record("no login waiting: \(s.phase)"); return }
        #expect(w.url.absoluteString.hasPrefix("http://localhost:8790/auth"))
        #expect(s.waiting != nil)

        fake.finishLogin()
        await s.waiting?.value
        #expect(s.phase == .signedIn)
        #expect(s.notice == nil)
        #expect(s.state?.principal == "00000000-0000-4000-8000-000000000001")
        #expect(s.thisMachine?.keyThumbprint == FakeAccount.thisMachine)
        // A new login registers only this machine in the fake account.
        #expect(s.devices.count == 1)
        #expect(s.devices.filter(\.current).map(\.keyThumbprint) == [FakeAccount.thisMachine])
    }

    @Test func cancellingTheLoginStopsWaitingHereAndInTheAgent() async throws {
        let fake = try FakeAccount()
        defer { fake.stop() }
        let s = store(fake)
        await s.login()
        await s.cancelLogin()
        #expect(s.waiting == nil)
        #expect(s.phase == .signedOut)
        #expect(fake.agent.received.contains { $0["method"] as? String == "cloud_login_cancel" })
    }

    @Test func aFailedLoginShowsItsMessage() async throws {
        let fake = try FakeAccount()
        defer { fake.stop() }
        let s = store(fake)
        await s.login()
        fake.failLogin(message: "El usuario no dio su consentimiento.")
        await s.waiting?.value
        #expect(s.phase == .signedOut)
        #expect(s.notice == .loginFailed("El usuario no dio su consentimiento."))
    }

    @Test func aMachineRevokedElsewhereAsksToLogInAgain() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake)
        await s.refresh()
        #expect(s.phase == .signedIn)
        fake.revokeThisMachineElsewhere()
        await s.refresh()
        #expect(s.phase == .signedOut)
        #expect(s.notice == .revoked)
        #expect(s.devices.isEmpty)
    }

    @Test func aDeviceCallThatNeedsLoginGoesBackToSignedOut() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake)
        await s.refresh()
        let other = try #require(s.devices.first { !$0.current })
        fake.fail("cloud_device_rename", code: "device_revoked", message: "La cuenta revocó esta máquina.")
        await s.rename(other, to: "Otro nombre")
        #expect(s.phase == .signedOut)
        #expect(s.notice == .revoked)
    }

    @Test func aNetworkErrorIsOfflineAndRetryingRecovers() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake)
        fake.fail("cloud_devices", code: "cloud_unreachable", message: "Sin red.")
        await s.refresh()
        #expect(s.phase == .signedIn)
        #expect(s.notice == .offline)
        fake.fail("cloud_devices", code: nil)
        await s.refresh()
        #expect(s.notice == nil)
        #expect(s.devices.count == 2)
    }

    @Test func aCloudErrorIsShownAsItsText() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake)
        await s.refresh()
        fake.fail("cloud_device_rename", code: "cloud_error", message: "El nombre ya existe.")
        await s.rename(s.devices[0], to: "Repetido")
        #expect(s.notice == .message("El nombre ya existe."))
        #expect(s.phase == .signedIn)
    }

    @Test func renameRevokeAndLogout() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake)
        await s.refresh()
        let other = try #require(s.devices.first { !$0.current })
        await s.rename(other, to: "  PC grande ")
        #expect(s.devices.first { $0.id == other.id }?.name == "PC grande")

        await s.revoke(other)
        #expect(s.devices.map(\.keyThumbprint) == [FakeAccount.thisMachine])
        #expect(s.phase == .signedIn)

        await s.logout()
        #expect(s.phase == .signedOut)
        #expect(s.devices.isEmpty)
    }

    @Test func revokingThisMachineTakesItOutOfTheAccount() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake)
        await s.refresh()
        let me = try #require(s.thisMachine)
        await s.revoke(me)
        #expect(s.phase == .signedOut)
        #expect(s.devices.isEmpty)
    }

    @Test func anAgentWithoutCloudHasNoSection() async throws {
        let fake = try FakeAccount(capabilities: ["devices_v1", "lights_v1"])
        defer { fake.stop() }
        let s = store(fake)
        #expect(!s.isAvailable)
        await s.refresh()
        #expect(!s.isAvailable)
        #expect(s.phase == .unknown)
        #expect(fake.agent.received.isEmpty)
    }

    @Test func noAgentAndQARunsHaveNoSection() {
        #expect(!SuiteAccountStore(client: nil).isAvailable)
        #expect(SuiteAccountStore.defaultClient(arguments: ["Nuun", "--qa-skins"], environment: [:]) == nil)
        #expect(SuiteAccountStore.defaultClient(arguments: ["Nuun"], environment: ["NU9VE_ENGINES_DIR": "relative"]) == nil)
        let folder = SuiteAccountStore.defaultClient(arguments: ["Nuun", "--qa-skins"], environment: ["NU9VE_ENGINES_DIR": "/tmp/nuun-account-qa"])
        #expect(folder?.link.engines.path == "/tmp/nuun-account-qa")
    }
}

/// Ajustes › Cuenta against a real agent with its account module, only when `NU9VE_ACCOUNT_LIVE_ENGINES` names its
/// registry folder and that machine is logged in. It only reads (`cloud_state`, `cloud_devices`): it never logs in,
/// renames, revokes or logs out.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_ACCOUNT_LIVE_ENGINES"] != nil))
func accountAgainstTheRealAgent() async throws {
    let folder = try #require(ProcessInfo.processInfo.environment["NU9VE_ACCOUNT_LIVE_ENGINES"])
    let s = SuiteAccountStore(client: AccountClient(engines: URL(fileURLWithPath: folder, isDirectory: true)))
    #expect(s.isAvailable)
    await s.refresh()
    #expect(s.phase == .signedIn)
    #expect(s.notice == nil)
    #expect(s.state?.principal != nil)
    let this = try #require(s.thisMachine)
    #expect(s.devices.filter(\.current).map(\.id) == [this.id])
    print("live account: phase=signedIn devices=\(s.devices.count) this=\(this.name) (\(this.platform))")
}
