import Foundation
import Nu9veJSON
import Testing
@testable import Nu9veSealed

/// nu9ve-sealed-v1 against `data/sealed-examples-v1.json`: the same cases as the crate `nu9ve-sealed`.
private let examples: JSONValue = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data/sealed-examples-v1.json")
    return try! JSONValue(parsing: Data(contentsOf: url))
}()

private func cases(_ key: String) -> [JSONValue] { examples[key]!.arrayValue! }
private func b64(_ value: JSONValue?) -> [UInt8] { Nu9veSealed.unbase64url(value!.stringValue!)! }

private let keys: [String: [UInt8]] = Dictionary(uniqueKeysWithValues: cases("keys").map {
    ("\($0["keyring"]!.stringValue!)#\($0["epoch"]!.numberValue!.int64!)", b64($0["key"]))
})
private func key(_ keyring: String, _ epoch: Int64) -> [UInt8]? { keys["\(keyring)#\(epoch)"] }

@Test func everyValidObjectOpensAndSealsToTheSameBytes() throws {
    for c in cases("valid") {
        let name = c["name"]!.stringValue!
        let sealed = b64(c["sealed"])
        let (header, plaintext) = try Nu9veSealed.open(sealed, keys: key)
        #expect(plaintext == b64(c["plaintext"]), "\(name)")
        #expect(Nu9veSealed.objectID(sealed) == c["object_id"]!.stringValue!, "\(name)")
        let again = Nu9veSealed.seal(plaintext, key: key(header.keyring, header.epoch)!, keyring: header.keyring,
                                     epoch: header.epoch, chunk: c["chunk"]!.numberValue!.int!, salt: b64(c["salt"]))
        #expect(again == sealed, "\(name)")
    }
}

@Test func everyInvalidObjectSaysItsProblem() {
    for c in cases("invalid") {
        do {
            _ = try Nu9veSealed.open(b64(c["sealed"]), keys: key)
            Issue.record("opened: \(c["name"]!.stringValue!)")
        } catch {
            #expect(error.code == c["problem"]!.stringValue!, "\(c["name"]!.stringValue!)")
        }
    }
}

@Test func aNewObjectHasItsOwnSaltAndOpens() throws {
    let k = [UInt8](repeating: 7, count: 32)
    let one = Nu9veSealed.seal(Array("Comprar cuerdas".utf8), key: k, keyring: "test", epoch: 1)
    let two = Nu9veSealed.seal(Array("Comprar cuerdas".utf8), key: k, keyring: "test", epoch: 1)
    #expect(one != two)
    #expect(try Nu9veSealed.open(one, keys: { _, _ in k }).plaintext == Array("Comprar cuerdas".utf8))
}
