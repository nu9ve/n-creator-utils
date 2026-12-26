import Foundation
import Testing
@testable import Nu9veAccount
import Nu9veAccountTesting
import Nu9veAgentLink
import Nu9veAgentLinkTesting

@Test func availabilityFollowsTheCapability() throws {
    #expect(!AccountClient(engines: URL(fileURLWithPath: "/tmp/nu9ve-account-none-\(UUID().uuidString)")).isAvailable)
    let account = try FakeAccount()
    defer { account.stop() }
    #expect(AccountClient(engines: account.engines).isAvailable)
    // An agent before 0.10.0, or without the module beside it, announces no cloud_v1.
    let old = try FakeAccount(capabilities: ["devices_v1", "lights_v1"])
    defer { old.stop() }
    let client = AccountClient(engines: old.engines)
    #expect(!client.isAvailable)
    #expect(AgentLink(engines: old.engines).record()?.version == "0.10.0")
}

@Test func withoutTheCapabilityNothingIsAsked() async throws {
    let old = try FakeAccount(capabilities: ["devices_v1"])
    defer { old.stop() }
    await #expect(throws: AccountError(code: "not_supported", message: "Este agente no sirve cloud_v1.")) {
        try await AccountClient(engines: old.engines).state()
    }
    #expect(old.agent.received.isEmpty)
}

@Test func loggingInGoesThroughTheBrowserAndBack() async throws {
    let account = try FakeAccount()
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)

    let before = try await client.state()
    #expect(!before.loggedIn && before.device == nil && before.login == nil && !before.revoked)
    await #expect(throws: AccountError.self) { try await client.devices() }

    let waiting = try await client.login(deviceName: "Mac de prueba", openBrowser: false)
    #expect(waiting.url.absoluteString.hasPrefix("http://localhost:8790/auth"))
    #expect(account.agent.params(of: "cloud_login").first?["open_browser"] as? Bool == false)
    #expect(account.agent.params(of: "cloud_login").first?["device_name"] as? String == "Mac de prueba")
    // A second login answers the one in progress.
    #expect(try await client.login() == waiting)
    if case .waiting(let w) = try await client.state().login { #expect(w == waiting) } else { Issue.record("no login") }

    let done = Task { try await client.waitForLogin(every: .milliseconds(20)) }
    try await Task.sleep(for: .milliseconds(80))
    account.finishLogin()
    let after = try await done.value
    #expect(after.loggedIn && after.login == nil)
    #expect(after.principal == "00000000-0000-4000-8000-000000000001")
    #expect(after.scopes == ["devices:manage"])
    #expect(after.device?.keyThumbprint == FakeAccount.thisMachine && after.device?.current == true)
}

@Test func aFailedLoginStaysUntilTheNext() async throws {
    let account = try FakeAccount()
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)
    _ = try await client.login(openBrowser: false)
    account.failLogin()
    let after = try await client.waitForLogin(every: .milliseconds(20))
    #expect(!after.loggedIn)
    #expect(after.login == .failed(code: "auth_error", message: "El usuario no dio su consentimiento."))
    // Cancelling with nothing in progress says so; a new login replaces the failure.
    #expect(try await client.cancelLogin() == false)
    _ = try await client.login(openBrowser: false, restart: true)
    #expect(try await client.cancelLogin() == true)
    #expect(try await client.state().login == nil)
}

@Test func devicesRenameRevokeAndLogout() async throws {
    let account = try FakeAccount(loggedIn: true)
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)

    let devices = try await client.devices()
    #expect(devices.map(\.name) == ["Mac de prueba", "PC del estudio"])
    #expect(devices.filter(\.current).map(\.id) == [FakeAccount.thisMachine])
    #expect(devices[1].platform == "windows" && devices[1].lastSeenAt != nil)

    // Without a thumbprint, this machine.
    #expect(try await client.rename("Mi Mac").name == "Mi Mac")
    #expect(account.agent.params(of: "cloud_device_rename").last?["key_thumbprint"] == nil)
    let other = try await client.rename("PC", thumbprint: FakeAccount.otherMachine)
    #expect(other.name == "PC" && !other.current)

    // A thumbprint that is not one never reaches the agent.
    await #expect(throws: AccountError(code: "invalid_params", message: "Una huella son 43 caracteres base64url.")) {
        try await client.revoke("../../etc")
    }
    #expect(account.agent.params(of: "cloud_device_revoke").isEmpty)

    let revoked = try await client.revoke(FakeAccount.otherMachine)
    #expect(revoked.keyThumbprint == FakeAccount.otherMachine && revoked.revokedAt == "2026-12-14T12:30:00Z")
    #expect(try await client.devices().count == 1)

    try await client.logout()
    #expect(try await client.state().loggedIn == false)
}

@Test func revokedElsewhereAsksToLogInAgain() async throws {
    let account = try FakeAccount(loggedIn: true)
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)
    account.revokeThisMachineElsewhere()
    let state = try await client.state()
    #expect(!state.loggedIn && state.revoked)
    do {
        _ = try await client.devices()
        Issue.record("devices without a session")
    } catch let e as AccountError {
        #expect(e.code == "device_revoked" && e.needsLogin && !e.isTransient)
    }
}

@Test func errorsOfTheCloudAndTheAgent() async throws {
    let account = try FakeAccount(loggedIn: true)
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)
    account.fail("cloud_devices", code: "cloud_unreachable", message: "Sin red.")
    do {
        _ = try await client.devices()
        Issue.record("devices without network")
    } catch let e as AccountError {
        #expect(e == AccountError(code: "cloud_unreachable", message: "Sin red.") && e.isTransient && !e.needsLogin)
    }
    account.fail("cloud_devices", code: nil)
    #expect(try await client.devices().count == 2)

    // The agent goes away.
    account.stop()
    #expect(!client.isAvailable)
    await #expect(throws: AccountError(code: "engine_unavailable", message: "El agente no está corriendo.")) {
        try await client.state()
    }
}

@Test func thumbprints() {
    #expect(AccountClient.isThumbprint(FakeAccount.thisMachine))
    #expect(AccountClient.isThumbprint(String(repeating: "A", count: 43)))
    #expect(!AccountClient.isThumbprint(String(repeating: "A", count: 42)))
    #expect(!AccountClient.isThumbprint(String(repeating: "A", count: 42) + "="))
    #expect(!AccountClient.isThumbprint(String(repeating: "A", count: 42) + "ñ"))
}

@Test func decodesWhatTheAgentAnswers() throws {
    // Copied from the real agent 0.10.0 (cloud_state with a session), with the ids replaced.
    let json = Data("""
    {"device":{"created_at":"2026-12-14T11:58:29Z","current":true,"key_thumbprint":"\(FakeAccount.thisMachine)",
    "last_seen_at":"2026-12-14T12:18:17Z","name":"Mac","platform":"macos"},"logged_in":true,"login":null,
    "principal":"00000000-0000-4000-8000-000000000001","scopes":["devices:manage"]}
    """.utf8)
    let state = try AccountState.decoder.decode(AccountState.self, from: json)
    #expect(state == AccountState(loggedIn: true, principal: "00000000-0000-4000-8000-000000000001",
                                  scopes: ["devices:manage"],
                                  device: AccountDevice(name: "Mac", platform: "macos", keyThumbprint: FakeAccount.thisMachine,
                                                        createdAt: "2026-12-14T11:58:29Z",
                                                        lastSeenAt: "2026-12-14T12:18:17Z", current: true)))
    let unknown = Data(#"{"logged_in":false,"login":{"state":"later"}}"#.utf8)
    #expect(throws: DecodingError.self) { try AccountState.decoder.decode(AccountState.self, from: unknown) }
}

// MARK: 0.12, the space and the sources of other devices (§5.3)

@Test func aWaitingPhoneIsApprovedWithItsSixWords() async throws {
    let account = try FakeAccount(loggedIn: true)
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)

    let space = try await client.spaceState()
    #expect(space.here == .ready && space.epoch == 1 && space.recovery)
    #expect(space.pending.map(\.name) == ["iPhone"] && space.pending[0].words == FakeAccount.phoneWords)

    var wrong = FakeAccount.phoneWords
    wrong.swapAt(0, 1)
    await #expect(throws: AccountError.self) { try await client.approve(FakeAccount.phone, words: wrong) }
    await #expect(throws: AccountError(code: "invalid_params", message: "Son las seis palabras que la app mostró.")) {
        try await client.approve(FakeAccount.phone, words: ["uno"])
    }
    #expect(try await client.approve(FakeAccount.phone, words: FakeAccount.phoneWords) == 1)
    let after = try await client.spaceState()
    #expect(after.pending.isEmpty && after.holders.map(\.name) == ["Mac de prueba", "iPhone"])
    do {
        _ = try await client.reject(FakeAccount.phone)
        Issue.record("rejected twice")
    } catch let e as AccountError { #expect(e.code == "not_pending") }
}

@Test func theKeyIsMadeWithItsWordsOrRecovered() async throws {
    let account = try FakeAccount(loggedIn: true)
    defer { account.stop() }
    account.setSpace(here: "no_space")
    let client = AccountClient(engines: account.engines)
    #expect(try await client.spaceState().here == .noSpace)
    let made = try await client.createSpace()
    #expect(made.words.count == 24)
    #expect(try await client.confirmSpace(token: made.token) == 1)
    #expect(try await client.spaceState().here == .ready)
    account.setSpace(here: "needs_approval")
    #expect(try await client.recoverSpace(words: FakeAccount.recoveryWords.joined(separator: " ")) == 1)
}

@Test func theSourcesOfOtherDevicesAndTheirPasses() async throws {
    let account = try FakeAccount(loggedIn: true)
    defer { account.stop() }
    account.addFeed(app: "example-app", items: 3)
    account.addFeed(deviceID: "9b2c3d4e-5f60-4a71-8b2c-d3e4f5a6b7c8", name: "iPad", app: "example-app",
                    state: "paused", active: false)
    let client = AccountClient(engines: account.engines)

    let before = try await client.syncState()
    #expect(before.enabled && before.lastPollAt == nil)
    #expect(before.feeds.map(\.state) == [.ok, .paused] && before.feeds[0].items == 3 && !before.feeds[1].device.active)
    #expect(try await client.syncNow())
    #expect(account.syncNowCalls == 1)
    #expect(try await client.syncState().lastPollAt != nil)
    #expect(try await client.forget(deviceID: "9b2c3d4e-5f60-4a71-8b2c-d3e4f5a6b7c8", app: "example-app"))
    #expect(try await client.syncState().feeds.count == 1)
    #expect(try await client.setSync(enabled: false) == false)
    #expect(AccountClient.itemsChanged.rawValue == "app.nu9ve.items.changed")
}

@Test func documentNamesOfTheAgentExamples() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../data/agent-examples-v1.json")
    let examples = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    let docs = (examples["cloud_publish"] as! [String: Any])["docs"] as! [[String: Any]]
    #expect(!docs.isEmpty)
    for d in docs {
        #expect(AccountClient.isDoc(d["doc"] as! String) == d["valid"] as! Bool, "\(d["doc"]!)")
    }
}

@Test func thisMacPublishesWhatThePersonTurnedOn() async throws {
    let account = try FakeAccount(loggedIn: true)
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)
    let doc = AccountClient.projectsSnapshot

    #expect(try await client.publishState() == PublishState.empty)
    #expect(try await client.setPublishing(app: "example-app", enabled: true, withHistory: true))
    #expect(account.agent.params(of: "cloud_publish_set").last?["history"] as? Bool == true)
    #expect(account.publishing == ["example-app": "all"])
    let apps = try await client.publishState().apps
    #expect(apps.map(\.app) == ["example-app"] && apps[0].history == .all && apps[0].state == .waiting)
    #expect(try await client.syncNow())
    let sync = try await client.syncState()
    #expect(sync.published.map(\.app) == ["example-app"] && sync.published[0].published && sync.publishError == nil)
    #expect(try await client.setPublishing(app: "example-app", enabled: false) == false)
    // `history` goes only when turning on.
    #expect(account.agent.params(of: "cloud_publish_set").last?["history"] == nil)

    let snapshot = Data(#"{"contract":"nu9ve-projects-snapshot/1","code":[]}"#.utf8)
    await #expect(throws: AccountError(code: "not_enabled", message: "Esta máquina no publica ese documento.")) {
        try await client.publishDoc(doc, json: snapshot)
    }
    await #expect(throws: AccountError.self) { try await client.publishDoc("Proyectos", json: snapshot) }
    await #expect(throws: AccountError.self) { try await client.publishDoc(doc, json: Data("[1]".utf8)) }
    #expect(try await client.setDocPublishing(doc, enabled: true))
    let first = try await client.publishDoc(doc, json: snapshot)
    #expect(first.published && first.version == 1 && !first.waiting)
    let same = try await client.publishDoc(doc, json: snapshot)
    #expect(!same.published && !same.waiting)
    account.holdDocTurns(true)
    let waiting = try await client.publishDoc(doc, json: Data(#"{"contract":"nu9ve-projects-snapshot/1","code":[1]}"#.utf8))
    #expect(!waiting.published && waiting.waiting && waiting.dueAt != nil)
    #expect(account.publishedDocs(doc)?.count == 1)
    #expect(try await client.publishState().docs.map(\.doc) == [doc])

    account.addForeignDoc(doc, document: ["contract": "nu9ve-projects-snapshot/1", "device_name": "iPhone"])
    let read = try await client.readDocs(doc)
    #expect(read.docs.count == 1 && read.refused == 0 && read.docs[0].deviceId == FakeAccount.phoneDevice)
    let other = try JSONSerialization.jsonObject(with: read.docs[0].documentUntrusted) as? [String: Any]
    #expect(other?["device_name"] as? String == "iPhone")
    #expect(try await client.setDocPublishing(doc, enabled: false) == false)
    #expect(account.publishedDocs(doc) == nil)
}

@Test func decodesWhatTheAgentAnswersAboutPublishing() throws {
    let state = try AccountState.decoder.decode(PublishState.self, from: Data("""
        {"apps":[{"app":"example-app","history":"none","seq":12,"state":"error","published_at":"2026-12-18T10:00:00Z",
        "message":"folder_behind"}],"docs":[{"doc":"nu9ve-projects-snapshot/1","version":3,"published_at":null,
        "waiting":true,"due_at":"2026-12-18T10:01:00Z"}]}
        """.utf8))
    #expect(state.apps[0].state == .error && state.apps[0].seq == 12 && state.apps[0].message == "folder_behind")
    #expect(state.docs[0].waiting && state.docs[0].dueAt == "2026-12-18T10:01:00Z" && state.docs[0].publishedAt == nil)
    // From the module alone (without the agent's fields).
    let bare = try AccountState.decoder.decode(PublishState.self, from: Data(#"{"docs":[{"doc":"a/1","version":0}]}"#.utf8))
    #expect(bare.apps.isEmpty && !bare.docs[0].waiting)
    let sync = try AccountState.decoder.decode(SyncState.self, from: Data("""
        {"enabled":true,"feeds":[],"published":[{"app":"example-app","published":false,"error":"no_device"}],
        "publish_error":{"code":"no_device","message":"no device.json"}}
        """.utf8))
    #expect(sync.published[0].error == "no_device" && sync.publishError?.code == "no_device")
}

/// An agent stopped before its thread reached `accept()` must not take the connections of the next one, whose
/// socket may have the same descriptor number.
@Test func aStoppedAgentNeverTakesTheConnectionsOfAnother() async throws {
    // Many at once: the threads start late and the descriptor numbers are reused.
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<16 {
            group.addTask {
                for _ in 0..<50 {
                    try FakeSuiteAgent { _, _ in ["data": [:]] }.stop()
                    let next = try FakeSuiteAgent { _, _ in ["data": [:]] }
                    defer { next.stop() }
                    _ = try await AgentLink(engines: next.engines).call("ping", params: [:], capability: "devices_v1", timeout: .seconds(5))
                }
            }
        }
        try await group.waitForAll()
    }
}

@Test func theLicensesOfTheAccountComeAsTheCloudGaveThem() async throws {
    let account = try FakeAccount()
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)
    await #expect(throws: AccountError.self) { try await client.licenses(product: "studio") }
    account.finishLogin()
    #expect(try await client.licenses(product: "studio").isEmpty)
    account.setLicense(id: "a", product: "studio", updatesUntil: "2027-12-14", file: "{}\n")
    account.setLicense(id: "b", product: "other", updatesUntil: "2027-12-14", file: "{}\n")
    #expect(try await client.licenses(product: "studio")
        == [AccountLicense(id: "a", product: "studio", updatesUntil: "2027-12-14", file: "{}\n")])
    #expect(try await client.licenses().count == 2)
    #expect(account.agent.params(of: "cloud_licenses").last?["product"] == nil)
    account.setLicense(id: "a", product: "studio", updatesUntil: "2027-12-14", revoked: true, file: nil)
    let revoked = try await client.licenses(product: "studio")
    #expect(revoked.first?.revoked == true && revoked.first?.file == nil)
    account.fail("cloud_licenses", code: "unknown_method")
    await #expect(throws: AccountError(code: "unknown_method", message: "")) { try await client.licenses() }
}

@Test func aLicenseWithoutAccountIsKeptInTheAccount() async throws {
    let account = try FakeAccount()
    defer { account.stop() }
    let client = AccountClient(engines: account.engines)
    await #expect(throws: AccountError.self) { try await client.claimLicense(file: "{}") }
    account.finishLogin()
    account.setClaim(id: "a", product: "studio", updatesUntil: "2027-12-07", file: "{\"signed\":1}\n")
    // A session that did not ask for it stays, and answers its own code.
    do {
        _ = try await client.claimLicense(file: "{}")
        Issue.record("claimed without the permission")
    } catch let e as AccountError { #expect(e.code == "missing_scope" && !e.needsLogin && !e.isTransient) }
    #expect(try await client.state().loggedIn)
    _ = try await client.login(openBrowser: false, restart: true, claim: true)
    #expect(account.agent.params(of: "cloud_login").last?["claim"] as? Bool == true)
    account.finishLogin()
    let kept = try await client.claimLicense(file: "{\"license\":\"ñ\"}\n")
    #expect(kept == AccountLicense(id: "a", product: "studio", updatesUntil: "2027-12-07", file: "{\"signed\":1}\n"))
    #expect(account.agent.params(of: "cloud_license_claim").last?["file"] as? String == "{\"license\":\"ñ\"}\n")
    #expect(try await client.licenses(product: "studio") == [kept])
    account.fail("cloud_license_claim", code: "already_claimed", message: "Esa licencia ya es de otra cuenta.")
    await #expect(throws: AccountError(code: "already_claimed", message: "Esa licencia ya es de otra cuenta.")) {
        try await client.claimLicense(file: "{}")
    }
    // A login like any other does not ask for it.
    _ = try await client.login(openBrowser: false)
    #expect(account.agent.params(of: "cloud_login").last?["claim"] == nil)
}
