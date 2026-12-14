import Foundation
import Testing
@testable import Nu9veMIDI

// data/midi/class-vectors-v1.json: classes, discovery and the resolved layers (controller-map §7). nu9ve-midi
// (Rust) is the reference and writes `expected`; Nu9veMIDI passes the same cases.

private let dataURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data/midi")

private func vectors() throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(contentsOf: dataURL.appendingPathComponent("class-vectors-v1.json"))) as! [String: Any]
}

private func message(_ hex: String) -> MIDIMessage {
    MIDIMessage.parse(hex.split(separator: " ").map { UInt8($0, radix: 16)! })!
}

private func discover(_ messages: Any?) -> MIDIProfile {
    var d = MIDIDiscovery()
    for m in messages as! [String] { d.feed(message(m)) }
    return d.profile
}

/// A JSON value with sorted keys, to compare what Swift and Rust encode differently (hex numbers, key order).
private func canonical(_ any: Any) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: any, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
}

private func json<T: Encodable>(_ value: T) -> Any {
    try! JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: .fragmentsAllowed)
}

private func resolvedJSON(_ r: MIDIResolution.Resolved) -> [String: Any] {
    var out: [String: Any] = ["action": r.mapping.action, "layer": r.layer.rawValue]
    if let c = r.mapping.control { out["control"] = c }
    if let k = r.mapping.key { out["key"] = ["kind": k.kind.rawValue, "channel": Int(k.channel), "number": Int(k.number)] }
    if let a = r.mapping.argument { out["argument"] = a } else if let o = r.mapping.argumentObject { out["argument"] = json(o) }
    if let c = r.mapping.color { out["color"] = c.rawValue }
    return out
}

@Suite struct ClassVectorsTests {
    @Test func detect() throws {
        for case let c as [String: Any] in try vectors()["detect"] as! [Any] {
            let name = c["profile"] as! String
            var profile = try MIDIProfile.fromJSON(Data(contentsOf: dataURL.appendingPathComponent("\(name).json")))
            let expected = c["expected"] as! [String: String]
            #expect(profile.deviceClass.rawValue == expected["class"], "\(name)")
            profile.class = nil
            #expect(profile.deviceClass.rawValue == expected["detected"], "\(name)")
        }
    }

    @Test func discovery() throws {
        for case let c as [String: Any] in try vectors()["discovery"] as! [Any] {
            let p = discover(c["messages"])
            let expected = c["expected"] as! [String: Any]
            #expect(p.class?.rawValue == expected["class"] as? String, "\(c["name"]!)")
            let got = p.controls.map { ["id": $0.id, "label": $0.label, "mode": json($0.mode)] as [String: Any] }
            #expect(canonical(got) == canonical(expected["controls"]!), "\(c["name"]!)")
        }
    }

    @Test func resolve() throws {
        let profiles = MIDIProfile.bundled()
        #expect(profiles.count == 5)
        for case let c as [String: Any] in try vectors()["resolve"] as! [Any] {
            let name = c["name"] as! String
            let file = try JSONDecoder().decode(MIDIMapFile.self, from: JSONSerialization.data(withJSONObject: c["map"]!))
            let catalog = try JSONDecoder().decode([MIDICatalogItem].self, from: JSONSerialization.data(withJSONObject: c["catalog"]!))
            let discovered = c["discovered"].map(discover)
            let port = c["port"] as! String
            let r = MIDIResolution.resolve(file, port: port, profiles: profiles, discovered: discovered, catalog: catalog)
            guard let expected = c["expected"] as? [String: Any] else {
                #expect(r == nil, "\(name)")
                continue
            }
            guard let r else { Issue.record("\(name): nothing resolved"); continue }
            #expect(r.deviceClass.rawValue == expected["class"] as? String, "\(name)")
            #expect(r.profile == expected["profile"] as? String, "\(name)")
            #expect(canonical(r.mappings.map(resolvedJSON)) == canonical(expected["mappings"]!), "\(name)")
            let plain = r.deviceMap(port: port)
            let expectedPlain = expected["deviceMap"] as! [String: Any]
            #expect(plain.profile == expectedPlain["profile"] as? String, "\(name)")
            #expect(plain.mappings.count == (expectedPlain["mappings"] as! [Any]).count, "\(name)")
            #expect(!plain.mappings.contains { $0.action == MIDIResolution.none }, "\(name)")
        }
    }

    @Test func aMapFileWithClassesRoundTrips() throws {
        var file = MIDIMapFile(enabled: true)
        file.classes = [MIDIClassEntry(.dj, mappings: [MIDIClassMapping(role: "deck-1-volume", action: "track.fader")]),
                        MIDIClassEntry(.generic, auto: false)]
        let again = try MIDIMapFile.decode(file.encoded())
        #expect(again == file)
    }
}
