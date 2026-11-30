import Foundation
import Testing
@testable import Nu9veLights

/// Against a real agent in QA, only when `NU9VE_LIGHTS_LIVE_ENGINES` names its registry folder (README of
/// Nu9veLights: the agent serves with `NU9VE_QA_LIGHTS` and the fake world of rust/nu9ve-mcp/tests/lights.rs).
@Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_LIGHTS_LIVE_ENGINES"] != nil))
func againstTheRealAgent() async throws {
    let folder = try #require(ProcessInfo.processInfo.environment["NU9VE_LIGHTS_LIVE_ENGINES"])
    let lights = LightsClient(engines: URL(fileURLWithPath: folder, isDirectory: true))
    #expect(lights.isAvailable)
    let all = try await lights.inventory()
    #expect(all.fixture("hue:techo") != nil)
    let started = ContinuousClock.now
    let r = try await lights.set("hue:room:sala", LightState(on: true, brightness: 33), transition: .cut, hold: "live")
    #expect(r.queued == ["hue:room:sala"])
    #expect(ContinuousClock.now - started < .milliseconds(200))
    let after = try await lights.inventory()
    #expect(after.fixture("hue:techo")?.state.brightness == 33)
    #expect(after.holds["live"]?.count == 2)
    let back = try await lights.release(hold: "live", transition: .fast)
    #expect(back.restored.count == 2)
    let batch = try await lights.events(after: all.revision, wait: .milliseconds(100))
    #expect(batch.events.contains { $0.type == "released" })
}
