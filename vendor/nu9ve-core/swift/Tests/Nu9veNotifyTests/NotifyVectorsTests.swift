import Foundation
import Testing
@testable import Nu9veNotify

/// data/notify-vectors-v1.json, the same file the crate nu9ve-notify runs.
enum NotifyVectors {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/notify-vectors-v1.json")
    nonisolated(unsafe) static let root: [String: Any] = {
        try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()
    static func list(_ key: String) -> [[String: Any]] { root[key] as! [[String: Any]] }
}

private func scalars(_ text: String?) -> [Unicode.Scalar]? { text.map { Array($0.unicodeScalars) } }
private func date(_ step: [String: Any]) -> Date { Date(timeIntervalSince1970: (step["t"] as? Double) ?? 0) }
private func optionalString(_ value: Any?) -> String? { value as? String }

private func limits(_ testCase: [String: Any]) -> NotificationLimits {
    let defaults = NotifyVectors.root["defaults"] as! [String: Any]
    let overrides = testCase["limits"] as? [String: Any] ?? [:]
    func pick(_ key: String) -> Any { overrides[key] ?? defaults[key]! }
    return NotificationLimits(
        perWindow: pick("per_window") as! Int,
        window: pick("window_s") as! Double,
        expiry: pick("expiry_s") as! Double,
        retries: pick("retries_s") as! [Double],
        history: pick("history") as! Int
    )
}

@Test func theDefaultsAreTheContracts() {
    #expect(limits([:]) == NotificationLimits())
}

@Test func queue() throws {
    let cases = NotifyVectors.list("queue")
    #expect(cases.count >= 10)
    for testCase in cases {
        let name = testCase["name"] as! String
        var queue = NotificationQueue(limits: limits(testCase))
        for (index, step) in (testCase["steps"] as! [[String: Any]]).enumerated() {
            let now = date(step)
            let place: Comment = "\(name), step \(index)"
            switch step["op"] as! String {
            case "offer":
                let plan = NotificationPlan(id: step["id"] as! String, title: step["title"] as! String, body: "b", sound: true)
                let kind = optionalString(step["kind"])
                let offered: Offered
                if let gate = step["gate"] as? [String: Bool] {
                    offered = queue.offer(
                        plan, kind: kind,
                        gate: NotificationGate(enabled: gate["enabled"]!, wanted: gate["wanted"]!, frontmost: gate["frontmost"]!),
                        now: now
                    )
                } else {
                    offered = queue.enqueue(plan, kind: kind, now: now)
                }
                #expect(offered.rawValue == step["expect"] as? String, place)
            case "due":
                let plan = queue.due(now: now)
                let expected = step["expect"] as? [String: String]
                #expect(plan?.id == expected?["id"], place)
                #expect(plan?.title == expected?["title"], place)
            case "finish":
                let fault = (step["fault"] as? [String: Any]).map {
                    NotificationFault(code: $0["code"] as! String, retryable: $0["retryable"] as! Bool)
                }
                queue.finish(step["id"] as! String, fault: fault, now: now)
            case "withhold":
                queue.withhold(step["id"] as! String, reason: step["reason"] as! String)
            case "withhold_waiting":
                queue.withholdWaiting(reason: step["reason"] as! String)
            case "next_due":
                #expect(queue.nextDue()?.timeIntervalSince1970 == step["expect"] as? Double, place)
            case "withheld_in_window":
                #expect(queue.withheldInWindow(now: now, reason: step["reason"] as! String) == step["expect"] as? Int, place)
            case "state":
                let expected = step["expect"] as! [[String: Any]]
                #expect(queue.deliveries.count == expected.count, place)
                for (delivery, want) in zip(queue.deliveries, expected) {
                    #expect(delivery.id == want["id"] as? String, place)
                    #expect(delivery.kind == optionalString(want["kind"]), place)
                    #expect(delivery.status.rawValue == want["status"] as? String, place)
                    #expect(delivery.reason == optionalString(want["reason"]), place)
                    #expect(delivery.attempts == want["attempts"] as? Int, place)
                }
            case let other:
                Issue.record("\(place): unknown op \(other)")
            }
        }
    }
}

@Test func cleanObservedText() {
    let cases = NotifyVectors.list("clean")
    #expect(cases.count >= 10)
    for testCase in cases {
        let got = NotificationText.clean(testCase["text"] as! String, limit: testCase["limit"] as! Int)
        #expect(scalars(got) == scalars(testCase["expect"] as? String), "\(testCase["text"]!)")
    }
}

@Test func plan() {
    for testCase in NotifyVectors.list("plan") {
        let p = testCase["plan"] as! [String: Any]
        let plan = NotificationPlan(
            id: p["id"] as! String, title: p["title"] as! String, body: p["body"] as! String,
            sound: p["sound"] as! Bool, version: p["version"] as! Int
        )
        let fault = plan.check()
        #expect(fault?.code == optionalString(testCase["expect"]), "\(testCase["name"]!)")
        #expect(fault?.retryable != true)
    }
}

@Test func permission() {
    for testCase in NotifyVectors.list("permission") {
        let permission = NotificationPermission(rawValue: testCase["permission"] as! String)
        #expect(permission != nil)
        #expect(permission?.withholdReason == optionalString(testCase["expect"]))
    }
}

@Test func activationNeedsThePrefixAndTheAppRule() {
    let valid = { (rest: String) in !rest.isEmpty && rest.count <= 128 && !rest.contains(" ") }
    #expect(NotificationText.activation("app.action.job-1", prefix: "app.action.", valid: valid) == "job-1")
    #expect(NotificationText.activation("app.action.", prefix: "app.action.", valid: valid) == nil)
    #expect(NotificationText.activation("app.action.Bad Id", prefix: "app.action.", valid: valid) == nil)
    #expect(NotificationText.activation("other.action.x", prefix: "app.action.", valid: valid) == nil)
}
