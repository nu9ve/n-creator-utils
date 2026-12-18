import Foundation
import Testing
import Nu9veAccount
import Nu9veAccountTesting
@testable import NuunCore

/// «Publicar mis proyectos» (P1b) against the core's fake account (agent 0.14, `cloud_v1` 0.13 in memory) and a
/// recording delivery for the minute's turn: never the person's account or repos. The snapshots are made up here;
/// the engine's own is tested in code_projects.rs.
@MainActor @Suite(.serialized) struct ProjectsPublishingTests {
    final class Recorder: ProjectsDelivery, @unchecked Sendable {
        var switched: [Bool] = []
        var published: [JSONValue] = []
        func setPublishing(_ enabled: Bool) async throws { switched.append(enabled) }
        func publish(_ snapshot: JSONValue) async throws -> ProjectsOutcome { published.append(snapshot); return .published }
        func state() async throws -> ProjectsDocState? { nil }
    }

    final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_766_001_600) }

    func defaults() -> UserDefaults {
        let name = "nuun.tests.projects.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func snapshot(_ state: String, at: Int = 0) -> JSONValue {
        .object(["contract": .string("nu9ve-projects-snapshot/1"), "device_id": .string("5577236d-8f1e-4c2b-9a3d-0e1f2a3b4c5d"),
                 "device_name": .string("M1"), "taken_at": .string("2026-12-18T10:00:0\(at)Z"),
                 "code": .array([.object(["id": .string("a1"), "name": .string("notas"), "service": .string("none"),
                                          "state": .string(state), "ahead": .number(0), "behind": .number(0),
                                          "changes": .number(state == "changes" ? 1 : 0), "conflicts": .number(0)])])])
    }

    func publisher(_ fake: FakeAccount, _ store: UserDefaults, clock: Clock = Clock()) -> ProjectsPublisher {
        ProjectsPublisher(delivery: AgentProjectsDelivery(client: AccountClient(engines: fake.engines, timeout: .seconds(5))),
                          defaults: store, clock: { clock.now }, gap: 60)
    }

    func calls(_ fake: FakeAccount, _ method: String) -> Int {
        fake.agent.received.filter { $0["method"] as? String == method }.count
    }

    @Test func onPublishesThroughTheAgent() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let clock = Clock(), store = defaults()
        let p = publisher(fake, store, clock: clock)
        await p.setEnabled(true) { snapshot("no_remote") }
        #expect(p.enabled && store.bool(forKey: ProjectsPublisher.enabledKey))
        #expect(p.problem == nil)
        #expect(p.publishedAt != nil)
        #expect(fake.publishedDocs(AccountClient.projectsSnapshot)?.count == 1)
        // A change after the minute goes out; the daily pass hands it over again even unchanged (the agent says
        // it was the same, and nothing new goes out).
        clock.now += 61
        await p.offer { snapshot("changes") }
        #expect(fake.publishedDocs(AccountClient.projectsSnapshot)?.count == 2)
        clock.now += 61
        let before = calls(fake, "cloud_doc_publish")
        await p.offer(daily: true) { snapshot("changes", at: 9) }
        #expect(calls(fake, "cloud_doc_publish") == before + 1)
        #expect(p.problem == nil)
        await p.refresh()
        #expect(p.dueAt == nil)
    }

    @Test func offByDefaultAndOffAgainDeliverNothing() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let clock = Clock(), store = defaults()
        let p = publisher(fake, store, clock: clock)
        #expect(!p.enabled)
        var taken = 0
        await p.offer { taken += 1; return snapshot("no_remote") }
        await p.offer(daily: true) { taken += 1; return snapshot("no_remote") }
        #expect(taken == 0)
        #expect(calls(fake, "cloud_doc_publish") == 0 && calls(fake, "cloud_doc_set") == 0)

        await p.setEnabled(true) { snapshot("no_remote") }
        await p.setEnabled(false) { taken += 1; return snapshot("changes") }
        #expect(!p.enabled && !store.bool(forKey: ProjectsPublisher.enabledKey))
        // Off takes it out of the agent, and nothing more is handed over.
        #expect(fake.publishedDocs(AccountClient.projectsSnapshot) == nil)
        clock.now += 120
        await p.offer(daily: true) { taken += 1; return snapshot("changes") }
        #expect(taken == 0)
        #expect(calls(fake, "cloud_doc_publish") == 1)
    }

    @Test func waitingForTheTurnIsNotAnError() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.holdDocTurns(true)
        let p = publisher(fake, defaults())
        await p.setEnabled(true) { snapshot("no_remote") }
        #expect(p.enabled)
        #expect(p.problem == nil)
        #expect(p.dueAt == "2026-12-18T10:01:00Z")
        #expect(fake.publishedDocs(AccountClient.projectsSnapshot)?.isEmpty == true)
    }

    @Test func anAgentWithoutDocumentsLeavesTheSwitchOff() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        fake.fail("cloud_doc_set", code: "unknown_method", message: "cloud_doc_set")
        let store = defaults()
        let p = publisher(fake, store)
        var taken = 0
        await p.setEnabled(true) { taken += 1; return snapshot("no_remote") }
        #expect(p.unsupported)
        #expect(!p.enabled && !store.bool(forKey: ProjectsPublisher.enabledKey))
        #expect(taken == 0)
        #expect(calls(fake, "cloud_doc_publish") == 0)
    }

    @Test func offInTheAgentButOnHereIsSaidAgain() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let store = defaults()
        store.set(true, forKey: ProjectsPublisher.enabledKey)
        let p = publisher(fake, store)
        #expect(p.enabled)
        // The agent never heard of it (another install): `not_enabled`, said again once, then handed over.
        await p.offer { snapshot("no_remote") }
        #expect(p.problem == nil)
        #expect(fake.publishedDocs(AccountClient.projectsSnapshot)?.count == 1)
    }

    @Test func atMostOncePerMinuteFromNuun() async {
        let recorder = Recorder(), clock = Clock()
        let p = ProjectsPublisher(delivery: recorder, defaults: defaults(), clock: { clock.now }, gap: 60)
        await p.setEnabled(true) { snapshot("no_remote") }
        #expect(recorder.published.count == 1)
        clock.now += 10
        await p.offer { snapshot("changes") }
        #expect(recorder.published.count == 1)
        #expect(p.waiting != nil)
        p.waiting?.cancel(); p.waiting = nil
        clock.now += 60
        await p.offer { snapshot("no_remote", at: 5) }
        #expect(recorder.published.count == 1)
        await p.offer { snapshot("changes") }
        #expect(recorder.published.count == 2)
        // Without an agent there is nothing to deliver to.
        let store = defaults()
        store.set(true, forKey: ProjectsPublisher.enabledKey)
        #expect(!ProjectsPublisher(delivery: nil, defaults: store).enabled)
    }
}
