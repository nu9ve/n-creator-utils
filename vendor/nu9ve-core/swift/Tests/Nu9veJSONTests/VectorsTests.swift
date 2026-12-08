import Foundation
import Testing
import Nu9veJSON

/// nu9ve-json-v1 vectors (data/json-vectors-v1.json), written by CPython's json module with
/// scripts/json-vectors.py: the reader and the writer against the oracle, without Python. The path is the same
/// in nu9ve/core and in an app's pinned copy (`vendor/nu9ve-core/`).
enum Vectors {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func load(_ path: String) -> JSONValue {
        let url = repository.appendingPathComponent(path)
        guard let data = try? Data(contentsOf: url) else {
            fatalError("Missing \(url.path): an app pins `data` with `swift` (sync-core.sh)")
        }
        // The file itself is read with the reader under test.
        do { return try JSONValue(parsing: data) } catch { fatalError("\(path): \(error)") }
    }

    static let root = load("data/json-vectors-v1.json")

    static func cases(_ key: String) -> [JSONValue] { root[key]?.arrayValue ?? [] }
}

extension JSONValue {
    func text(_ key: String) -> String { self[key]?.stringValue ?? "" }
}

@Test func vectorsAreTheContractsOwn() {
    #expect(Vectors.root.text("contract") == "nu9ve-json-v1")
    #expect(Vectors.cases("accepted").count == 48)
    #expect(Vectors.cases("rejected").count == 6)
    #expect(Vectors.cases("limits").count == 5)
    #expect(Vectors.cases("uuid5").count == 5)
}

@Test func canonicalBytesAndDigestsMatchTheOracle() throws {
    for item in Vectors.cases("accepted") {
        let name = item.text("name")
        let value = try JSONValue(parsing: item.text("input"))
        #expect(value.canonicalText == item.text("canonical"), "\(name)")
        #expect(value.digest == item.text("digest"), "\(name)")
        // Canonical text reads back to the same bytes (contract §8).
        let again = try JSONValue(parsing: value.canonicalData)
        #expect(again.canonicalData == value.canonicalData, "\(name) read back")
        #expect(again == value, "\(name) equal after reading back")
    }
}

@Test func rejectedInputsNeverReachCanonicalBytes() {
    for item in Vectors.cases("rejected") {
        let name = item.text("name")
        #expect(throws: JSONParseError.self, "\(name)") { try JSONValue(parsing: item.text("input")) }
    }
}

/// Contract §8: where the crate differs from Python today, this reader does not. Integers stay exact at any
/// size, `-0` is `0`, and Swift's parser rounds ties to even. If one stops matching, the contract's table says so.
@Test func knownLimitsOfTheCrateMatchTheOracleHere() throws {
    for item in Vectors.cases("limits") {
        let value = try JSONValue(parsing: item.text("input"))
        #expect(value.canonicalText == item.text("canonical"), "\(item.text("name"))")
        #expect(value.digest == item.text("digest"), "\(item.text("name"))")
    }
}

@Test func nameBasedIdsMatchTheOracle() throws {
    for item in Vectors.cases("uuid5") {
        let namespace = try #require(UUID(uuidString: item.text("namespace")))
        #expect(uuid5(namespace: namespace, name: item.text("name")) == item.text("uuid"), "\(item.text("name"))")
    }
    #expect(UUID.namespaceURL == UUID(uuidString: "6ba7b811-9dad-11d1-80b4-00c04fd430c8"))
    let content = try #require(Vectors.root["content_id"])
    let value = try #require(content["value"])
    #expect(value.digest == content.text("digest"))
    #expect(uuid5(namespace: .namespaceURL, name: value.digest) == content.text("uuid"))
    #expect(contentID(value) == content.text("uuid"))
}

@Test func envelopesAreTheTwoDocumentedShapes() {
    func expected(_ name: String) -> String {
        Vectors.cases("accepted").first { $0.text("name") == name }?.text("canonical") ?? ""
    }
    let ok = okEnvelope(id: 7, data: ["items": [], "total": 0])
    #expect(ok.canonicalText == expected("envelope_ok"))
    let error = errorEnvelope(id: nil, error: CodedError("read_only", "No se puede escribir."))
    #expect(error.canonicalText == expected("envelope_error"))
}

/// data/py-vectors-v1.json: CPython's own `repr` of doubles given by their bits, and `json.dumps` in the
/// contract's style.
@Test func floatsFollowPythonRepr() throws {
    let python = Vectors.load("data/py-vectors-v1.json")
    let cases = python["float"]?["repr"]?.arrayValue ?? []
    #expect(!cases.isEmpty)
    for item in cases {
        let bits = try #require(UInt64(item.text("bits"), radix: 16))
        let value = Double(bitPattern: bits)
        guard value.isFinite else { continue }
        #expect(pythonFloatRepr(value) == item.text("repr"), "\(item.text("bits"))")
    }
    let style: JSONValue = ["indent": nil, "sort_keys": true, "ensure_ascii": false, "compact": true]
    let dumps = (python["json"]?["dumps"]?.arrayValue ?? []).filter { $0["style"] == style }
    #expect(dumps.count == 16)
    for item in dumps {
        #expect(try JSONValue(parsing: item.text("value")).canonicalText == item.text("text"), "\(item.text("value"))")
    }
}
