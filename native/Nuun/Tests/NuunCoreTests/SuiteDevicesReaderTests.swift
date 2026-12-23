import Foundation
import Nu9veAccount
import Nu9veAccountTesting
import NuunCore
import Testing

/// Inicio › Equipos fills by itself (22 dic), against the core's fake account: no network and never the person's.
@MainActor @Suite(.serialized) struct SuiteDevicesReaderTests {
    func reader(_ fake: FakeAccount, missing: Bool = false, delay: Duration = .milliseconds(20))
        -> (SuiteAccountStore, SuiteDevicesReader) {
        let store = SuiteAccountStore.nuun(client: AccountClient(engines: fake.engines, timeout: .seconds(5)), poll: .milliseconds(20))
        return (store, SuiteDevicesReader(store: store, delays: [delay], firstTries: 3) { missing })
    }

    func until(_ condition: () -> Bool) async throws {
        for _ in 0..<250 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }

    /// The defect: the session was read, the agent was replaced, and the devices failed with nobody asking again.
    @Test func aReadCutByTheAgentsUpdateIsRepeatedByItself() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let (store, reader) = reader(fake)
        fake.fail("cloud_devices", code: "connection_lost")
        reader.start()
        try await until { store.notice == .offline }
        #expect(store.devices.isEmpty && !reader.settled)
        fake.fail("cloud_devices", code: nil)
        await reader.finished()
        #expect(store.devices.count == 2 && store.space != nil && reader.settled && !reader.searching)
    }

    /// The space alone failing is repeated too, with the devices already there.
    @Test func aMissingSpaceIsReadAgain() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let (store, reader) = reader(fake)
        fake.fail("cloud_space_state", code: "cloud_unreachable")
        reader.start()
        try await until { store.notice == .offline }
        #expect(store.devices.count == 2)
        fake.fail("cloud_space_state", code: nil)
        await reader.finished()
        #expect(store.space != nil && reader.settled)
    }

    @Test func withoutTheAgentTheDevicesAlreadyReadStay() async throws {
        let fake = try FakeAccount(loggedIn: true)
        let (store, reader) = reader(fake, missing: true)
        reader.start()
        await reader.finished()
        #expect(store.devices.count == 2)
        fake.stop()
        reader.start()
        await reader.finished()
        #expect(!store.isAvailable && store.devices.count == 2)
    }

    /// Asking does not wait for a long pause between tries.
    @Test func askingAgainReadsAtOnce() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let (store, reader) = reader(fake, delay: .seconds(3600))
        fake.fail("cloud_devices", code: "cloud_unreachable")
        reader.start()
        try await until { store.notice == .offline }
        try await Task.sleep(for: .milliseconds(100))
        fake.fail("cloud_devices", code: nil)
        reader.start()
        await reader.finished()
        #expect(store.devices.count == 2)
    }

    @Test func withoutASessionItReadsOnceAndStops() async throws {
        let fake = try FakeAccount()
        defer { fake.stop() }
        let (store, reader) = reader(fake)
        reader.start()
        await reader.finished()
        #expect(store.state?.loggedIn == false && reader.settled)
    }

    /// Before the first answer nothing is known: the panel does not say «Sin sesión».
    @Test func notReadYetSaysNothingOfTheSession() {
        let summary = SuiteDevices.summary(available: true, state: nil, devices: [], space: nil, sync: nil, agent: .unavailable)
        #expect(summary.access.isEmpty && summary.rows.isEmpty)
    }
}
