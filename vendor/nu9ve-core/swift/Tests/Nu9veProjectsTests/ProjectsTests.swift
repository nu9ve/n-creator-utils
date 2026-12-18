import Foundation
import Nu9veJSON
import Testing
import Nu9veProjects

/// nu9ve-projects-v1 against `data/projects-examples-v1.json`: the same cases as the crate `nu9ve-projects`.
private let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")
private let examples: JSONValue = try! JSONValue(parsing: Data(contentsOf: data.appendingPathComponent("projects-examples-v1.json")))
private func cases(_ key: String) -> [JSONValue] { examples[key]!.arrayValue! }

@Test func remotesHaveTheSameKeys() {
    for c in cases("remotes") {
        let url = c["url"]!.stringValue!
        let got = Nu9veProjects.remoteKey(url)
        #expect(got?.key == c["key"]!.stringValue, "\(url)")
        #expect(got?.service == c["service"]!.stringValue, "\(url)")
    }
    for c in cases("hosts") {
        #expect(Nu9veProjects.service(host: c["host"]!.stringValue!) == c["service"]!.stringValue!)
    }
}

@Test func snapshotsHaveTheSameProblems() {
    for c in cases("snapshots") {
        let problem = Nu9veProjects.problem(Data(c["text"]!.stringValue!.utf8))
        #expect(problem?.code == c["problem"]!.stringValue, "\(c["name"]!.stringValue!)")
        #expect(problem?.at == c["at"]!.stringValue, "\(c["name"]!.stringValue!)")
    }
}

@Test func aValidSnapshotReadsIntoTypes() throws {
    let snapshot = try Nu9veProjects.parse(Data(cases("snapshots")[0]["text"]!.stringValue!.utf8))
    #expect(snapshot.deviceName == "M1")
    #expect(snapshot.code.count == 7)
    let first = snapshot.code[0]
    #expect(first.key == "github.com/ana/notas")
    #expect(first.state == "ahead" && first.ahead == 2 && first.changes == 3)
    #expect(first.lastCommit?.subject == "Índice por fecha")
    // Two clones of one remote: the same key, two ids.
    #expect(snapshot.code[5].key == first.key && snapshot.code[5].id != first.id)
    #expect(snapshot.code[3].key == nil && snapshot.code[2].branch == nil)
    #expect(snapshot.media.first?.pending == 4)
    let bad = cases("snapshots").first { !$0["problem"]!.isNull }!
    #expect(throws: Nu9veProjects.Problem.self) { try Nu9veProjects.parse(Data(bad["text"]!.stringValue!.utf8)) }
}
