import Foundation
import Testing
@testable import Nu9veAccount
import Nu9veAccountTesting
import Nu9veAgentLink
import Nu9veAgentLinkTesting

/// `SuiteAccountStore` against the fake account (an agent with cloud_v1 and an account in memory): no browser,
/// no module, no network, and never the person's account.
@MainActor @Suite(.serialized) struct SuiteAccountTests {
    func store(_ fake: FakeAccount, includesSpace: Bool = true) -> SuiteAccountStore {
        SuiteAccountStore(client: AccountClient(engines: fake.engines, timeout: .seconds(5)), includesSpace: includesSpace,
                          poll: .milliseconds(20))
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
        let home = URL(fileURLWithPath: "/Users/someone")
        func engines(isQA: Bool, _ environment: [String: String]) -> String? {
            SuiteAccountStore.defaultClient(isQA: isQA, environment: environment, home: home)?.link.engines.path
        }
        #expect(engines(isQA: true, [:]) == nil, "a QA run never shows the person's account")
        #expect(engines(isQA: false, ["NU9VE_ENGINES_DIR": "relative"]) == nil)
        #expect(engines(isQA: true, ["NU9VE_ENGINES_DIR": "/tmp/account-qa"]) == "/tmp/account-qa")
        #expect(engines(isQA: false, ["NU9VE_AGENT_DIR": "/tmp/a"]) == nil, "with a QA agent, never the person's")
        #expect(engines(isQA: false, ["NU9VE_AGENT_DIR": "/tmp/a", "NU9VE_ENGINES_DIR": "/tmp/e"]) == "/tmp/e")
        #expect(engines(isQA: false, [:]) == "/Users/someone/Library/Application Support/nu9ve/engines")
    }

    // MARK: the space's key and the notes of other devices (§5.3)

    @Test func makingTheKeyShowsTheWordsOnceAndUploadsOnlyWhenConfirmed() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.setSpace(here: "no_space")
        let s = store(fake)
        await s.refresh()
        #expect(s.space?.here == .noSpace)
        #expect(s.spaceSupported)

        await s.createSpace()
        #expect(s.creation?.words == FakeAccount.recoveryWords)
        #expect(s.space?.here == .noSpace)
        #expect(!fake.agent.received.contains { $0["method"] as? String == "cloud_space_create_confirm" })

        await s.confirmCreation()
        #expect(s.creation == nil)
        #expect(s.notice == nil)
        #expect(s.space?.here == .ready)
        #expect(s.space?.epoch == 1)
    }

    @Test func cancellingTheKeyDropsTheWordsWithoutUploading() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.setSpace(here: "no_space")
        let s = store(fake)
        await s.refresh()
        await s.createSpace()
        s.cancelCreation()
        #expect(s.creation == nil)
        await s.refresh()
        #expect(s.space?.here == .noSpace)
    }

    @Test func recoveringCountsTheWordsBeforeAskingTheAgent() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.setSpace(here: "needs_approval")
        let s = store(fake)
        await s.refresh()
        #expect(s.space?.here == .needsApproval)

        #expect(await s.recover(words: "semana obra demora") == false)
        #expect(s.notice == .message("Son 24 palabras; escribiste 3."))
        #expect(!fake.agent.received.contains { $0["method"] as? String == "cloud_space_recover" })

        let typed = FakeAccount.recoveryWords.enumerated().map { "\($0.offset + 1). \($0.element.uppercased())" }
            .joined(separator: "\n")
        #expect(SuiteAccountStore.words(in: typed) == FakeAccount.recoveryWords)
        #expect(await s.recover(words: typed))
        #expect(s.space?.here == .ready)
        let sent = fake.agent.received.last { $0["method"] as? String == "cloud_space_recover" }
        #expect((sent?["params"] as? [String: Any])?["words"] as? String == FakeAccount.recoveryWords.joined(separator: " "))
    }

    @Test func aNewDeviceIsApprovedWithTheWordsShownOrRejected() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        // A logged-in fake has the key here and an iPhone waiting.
        fake.addPending(name: "Tablet", platform: "android", thumbprint: FakeAccount.otherMachine,
                        words: ["uno", "dos", "tres", "cuatro", "cinco", "seis"])
        let s = store(fake)
        await s.refresh()
        let phone = try #require(s.space?.pending.first { $0.name == "iPhone" })
        #expect(phone.words == FakeAccount.phoneWords)

        await s.approve(phone)
        #expect(s.notice == nil)
        #expect(s.space?.pending.map(\.name) == ["Tablet"])
        #expect(s.space?.holders.map(\.name) == ["Mac de prueba", "iPhone"])

        let tablet = try #require(s.space?.pending.first)
        await s.reject(tablet)
        #expect(s.space?.pending.isEmpty == true)
        #expect(s.space?.holders.map(\.name) == ["Mac de prueba", "iPhone"])
    }

    @Test func wordsThatDoNotMatchApproveNothing() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake)
        await s.refresh()
        let shown = PendingDevice(keyThumbprint: FakeAccount.phone, name: "iPhone", platform: "ios",
                                  createdAt: "2026-12-16T18:02:00Z", words: ["uno", "dos", "tres", "cuatro", "cinco", "seis"])
        await s.approve(shown)
        #expect(s.notice == .message("Las palabras no son las de esa llave."))
        #expect(s.space?.pending.count == 1)
    }

    @Test func notesOfOtherDevicesSearchNowAndForgetARevokedOne() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.setSpace(here: "ready")
        fake.addFeed(app: "notas", items: 3)
        fake.addFeed(deviceID: "otro-telefono", name: "iPhone viejo", app: "notas", state: "paused", active: false)
        let s = store(fake)
        await s.refresh()
        #expect(s.sync?.enabled == true)
        #expect(s.sync?.lastPollAt == nil)
        #expect(s.sync?.feeds.map(\.items) == [3, 1])

        await s.syncNow()
        #expect(fake.syncNowCalls == 1)
        #expect(s.sync?.lastPollAt != nil)

        let old = try #require(s.sync?.feeds.first { !$0.device.active })
        await s.forget(old)
        #expect(s.sync?.feeds.map(\.device.name) == ["iPhone"])

        await s.setSync(enabled: false)
        #expect(s.sync?.enabled == false)
    }

    @Test func anAgentBefore012ShowsNoSpaceAndNoNotice() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.fail("cloud_space_state", code: "unknown_method", message: "cloud_space_state")
        let s = store(fake)
        await s.refresh()
        #expect(s.phase == .signedIn)
        #expect(!s.spaceSupported)
        #expect(s.space == nil)
        #expect(s.notice == nil)
    }

    // MARK: only the session and the devices

    @Test func withoutTheSpaceNothingOfItIsAsked() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake, includesSpace: false)
        await s.refresh()
        #expect(s.phase == .signedIn && s.devices.count == 2)
        #expect(s.space == nil && s.sync == nil)
        let asked = Set(fake.agent.received.compactMap { $0["method"] as? String })
        #expect(asked == ["cloud_state", "cloud_devices"])
    }

    // MARK: what a login, a failure and a logout leave

    @Test func theAppNamesTheMachineAndTestsOpenNoBrowser() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let s = store(fake, includesSpace: false)
        await s.loginFinished()
        fake.revokeThisMachineElsewhere()
        await s.refresh()
        await s.login(deviceName: "Mac de prueba", openBrowser: false)
        let sent = try #require(fake.agent.params(of: "cloud_login").first)
        #expect(sent["device_name"] as? String == "Mac de prueba" && sent["open_browser"] as? Bool == false)
        #expect(sent["restart"] as? Bool == true, "revoked: a new login, not the old one")
        fake.finishLogin()
        await s.loginFinished()
        #expect(s.phase == .signedIn && s.notice == nil)
    }

    @Test func aLoginAlsoReadsTheSpace() async throws {
        let fake = try FakeAccount()
        defer { fake.stop() }
        let s = store(fake)
        await s.login()
        fake.finishLogin()
        await s.waiting?.value
        #expect(s.phase == .signedIn)
        #expect(s.space != nil)
    }

    @Test func aLoginWhoseDevicesFailIsStillALogin() async throws {
        let fake = try FakeAccount()
        defer { fake.stop() }
        let s = store(fake)
        fake.fail("cloud_devices", code: "cloud_unreachable", message: "Sin red.")
        await s.login()
        fake.finishLogin()
        await s.waiting?.value
        #expect(s.phase == .signedIn)
        #expect(s.notice == .offline)
        #expect(s.waiting == nil)
    }

    @Test func aKeyUploadedIsDoneEvenIfTheReadingAfterFails() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.setSpace(here: "no_space")
        let s = store(fake)
        await s.refresh()
        await s.createSpace()
        fake.fail("cloud_devices", code: "cloud_unreachable", message: "Sin red.")
        await s.confirmCreation()
        #expect(s.creation == nil)
        #expect(s.notice == .offline)
    }

    @Test func aKeyThatDidNotUploadKeepsItsWords() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.setSpace(here: "no_space")
        let s = store(fake)
        await s.refresh()
        await s.createSpace()
        fake.fail("cloud_space_create_confirm", code: "cloud_unreachable", message: "Sin red.")
        await s.confirmCreation()
        #expect(s.creation?.words == FakeAccount.recoveryWords)
        #expect(s.notice == .offline)
    }

    @Test func loggingOutForgetsTheSpaceAndTheWords() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.setSpace(here: "no_space")
        let s = store(fake)
        await s.refresh()
        await s.createSpace()
        await s.logout()
        #expect(s.phase == .signedOut)
        #expect(s.space == nil && s.sync == nil && s.creation == nil)
    }
}
