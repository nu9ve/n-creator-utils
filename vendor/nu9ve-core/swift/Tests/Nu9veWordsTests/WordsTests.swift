import CryptoKit
import Foundation
import Nu9veJSON
import Testing
@testable import Nu9veWords

/// nu9ve-words-v1 against `data/words-examples-v1.json`: the same cases as the crate `nu9ve-words`.
private let data = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("data")
private let examples: JSONValue = try! JSONValue(parsing: Data(contentsOf: data.appendingPathComponent("words-examples-v1.json")))
private func cases(_ key: String) -> [JSONValue] { examples[key]!.arrayValue! }
private func bytes(_ hex: String) -> [UInt8] {
    stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! }
}

@Test func theListInsideIsTheListOfTheContract() throws {
    let text = Nu9veWords.list.joined(separator: "\n") + "\n"
    let file = try Data(contentsOf: data.appendingPathComponent("bip39-es.txt"))
    #expect(Data(text.utf8) == file)
    #expect(SHA256.hash(data: file).map { String(format: "%02x", $0) }.joined() == examples["list_sha256"]!.stringValue!)
    #expect(Set(Nu9veWords.stripped.map { String($0.prefix(4)) }).count == 2048)
}

@Test func keysBecomeTheirWordsAndBack() throws {
    for c in cases("keys") {
        let key = bytes(c["hex"]!.stringValue!)
        let words = c["words"]!.arrayValue!.map { $0.stringValue! }
        #expect(Nu9veWords.words(for: key) == words)
        #expect(try Nu9veWords.key(from: words.joined(separator: " ")) == key)
    }
    #expect(Nu9veWords.words(for: [UInt8](repeating: 0, count: 31)) == nil)
}

@Test func whatAPersonTypesIsReadAsTheExamplesSay() {
    for c in cases("readable") {
        #expect((try? Nu9veWords.key(from: c["text"]!.stringValue!)) == bytes(c["hex"]!.stringValue!),
                "\(c["name"]!.stringValue!)")
    }
    for c in cases("unreadable") {
        do {
            _ = try Nu9veWords.key(from: c["text"]!.stringValue!)
            Issue.record("read: \(c["name"]!.stringValue!)")
        } catch {
            #expect(error.code == c["problem"]!.stringValue!, "\(c["name"]!.stringValue!)")
            if case .unknownWord(let position) = error {
                #expect(position == c["position"]!.numberValue!.int!)
            }
        }
    }
}

@Test func accentsComeOffAlsoAsCombiningMarks() throws {
    let key = bytes(cases("readable")[0]["hex"]!.stringValue!)
    let combining = cases("readable")[0]["text"]!.stringValue!.decomposedStringWithCanonicalMapping.uppercased()
    #expect(try Nu9veWords.key(from: combining) == key)
}

@Test func fingerprintsAreSixWords() {
    for c in cases("fingerprints") {
        #expect(Nu9veWords.fingerprint(of: bytes(c["hex"]!.stringValue!)) == c["words"]!.arrayValue!.map { $0.stringValue! })
    }
}
