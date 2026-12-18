import Foundation
import Testing
import Nu9veAccount
import Nu9veAccountTesting
@testable import NuunCore

/// «Publicar mis proyectos» (P1b) against a recording delivery and the core's fake account: never the person's account
/// or repos. The snapshots are made up here; the engine's own is tested in code_projects.rs.
@MainActor @Suite(.serialized) struct ProjectsPublishingTests {
    final class Recorder: ProjectsDelivery, @unchecked Sendable {
        var switched: [Bool] = []
        var published: [JSONValue] = []
        func setPublishing(_ enabled: Bool) async throws { switched.append(enabled) }
        func publish(_ snapshot: JSONValue) async throws { published.append(snapshot) }
    }

    final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_766_001_600) }

    func defaults() -> UserDefaults {
        let name = "nuun.tests.projects.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func snapshot(_ state: String, at: Int = 0) -> JSONValue {
        .object(["contract": .string("nu9ve-projects-snapshot/1"), "taken_at": .string("2026-12-18T10:00:0\(at)Z"),
                 "code": .array([.object(["id": .string("a1"), "state": .string(state)])])])
    }

    @Test func offByDefaultNothingIsTakenNorDelivered() async {
        let recorder = Recorder()
        let p = ProjectsPublisher(delivery: recorder, defaults: defaults())
        #expect(!p.enabled)
        var taken = 0
        await p.offer { taken += 1; return snapshot("clean") }
        await p.offer(daily: true) { taken += 1; return snapshot("clean") }
        #expect(taken == 0)
        #expect(recorder.published.isEmpty && recorder.switched.isEmpty)
    }

    @Test func onPublishesAtOnceThenOnlyWhatChangedAtMostOncePerMinute() async {
        let recorder = Recorder(), clock = Clock(), store = defaults()
        let p = ProjectsPublisher(delivery: recorder, defaults: store, clock: { clock.now }, gap: 60)
        await p.setEnabled(true) { snapshot("clean") }
        #expect(p.enabled && store.bool(forKey: ProjectsPublisher.enabledKey))
        #expect(recorder.switched == [true])
        #expect(recorder.published.count == 1)

        // Inside the minute: it waits, nothing goes now.
        clock.now += 10
        await p.offer { snapshot("ahead") }
        #expect(recorder.published.count == 1)
        #expect(p.waiting != nil)
        p.waiting?.cancel(); p.waiting = nil

        // After the minute: the same repos (another taken_at) are not sent again; a change is.
        clock.now += 60
        await p.offer { snapshot("clean", at: 5) }
        #expect(recorder.published.count == 1)
        await p.offer { snapshot("ahead") }
        #expect(recorder.published.count == 2)

        // The daily pass sends even what did not change.
        clock.now += 120
        await p.offer(daily: true) { snapshot("ahead", at: 9) }
        #expect(recorder.published.count == 3)

        // Off: the agent is told, and nothing more goes.
        await p.setEnabled(false) { snapshot("behind") }
        #expect(recorder.switched == [true, false])
        clock.now += 120
        await p.offer { snapshot("behind") }
        #expect(recorder.published.count == 3)
        #expect(!store.bool(forKey: ProjectsPublisher.enabledKey))
    }

    @Test func theSwitchIsRememberedOnThisMac() async {
        let store = defaults()
        store.set(true, forKey: ProjectsPublisher.enabledKey)
        #expect(ProjectsPublisher(delivery: Recorder(), defaults: store).enabled)
        // Without an agent there is nothing to deliver to.
        #expect(!ProjectsPublisher(delivery: nil, defaults: store).enabled)
    }

    @Test func anAgentWithoutDocumentsLeavesTheSwitchOff() async throws {
        let fake = try FakeAccount(loggedIn: true)
        defer { fake.stop() }
        let delivery = AgentProjectsDelivery(client: AccountClient(engines: fake.engines, timeout: .seconds(5)))
        let p = ProjectsPublisher(delivery: delivery, defaults: defaults())
        var taken = 0
        await p.setEnabled(true) { taken += 1; return snapshot("clean") }
        #expect(p.unsupported)
        #expect(!p.enabled)
        #expect(taken == 0)
        #expect(fake.agent.received.contains { $0["method"] as? String == "cloud_doc_set" })
        #expect(!fake.agent.received.contains { $0["method"] as? String == "cloud_doc_publish" })
    }
}
