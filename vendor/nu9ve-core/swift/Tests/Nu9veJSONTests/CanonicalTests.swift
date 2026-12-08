import CryptoKit
import Foundation
import Testing
@testable import Nu9veJSON

@Test func floatsFollowPythonReprByHand() {
    // Values and their `repr` in CPython 3.9+, the same table as the crate's.
    let cases: [(Double, String)] = [
        (1.0, "1.0"), (0.1, "0.1"), (0.6, "0.6"), (-0.0, "-0.0"), (0.0, "0.0"), (1e-7, "1e-07"),
        (0.0001, "0.0001"), (0.00001, "1e-05"), (1e16, "1e+16"), (1.5e16, "1.5e+16"),
        (1234567890123456.0, "1234567890123456.0"), (12345678901234567.0, "1.2345678901234568e+16"),
        (0.12345678901234568, "0.12345678901234568"), (1.5e300, "1.5e+300"), (-2.5e-310, "-2.5e-310"),
        (123.456, "123.456"), (100.0, "100.0"), (1e22, "1e+22"), (5e-324, "5e-324"), (-1e100, "-1e+100"),
        (9007199254740993.0, "9007199254740992.0"), (0.001, "0.001"), (123456789012345.67, "123456789012345.67")
    ]
    for (value, expected) in cases {
        #expect(pythonFloatRepr(value) == expected, "\(value)")
    }
    #expect(pythonFloatRepr(.nan) == "NaN")
    #expect(pythonFloatRepr(-.infinity) == "-Infinity")
}

@Test func valuesBuiltInSwiftWriteCanonically() throws {
    let value: JSONValue = ["b": [1, .double(2.0)!, "ñ"], "a": ["z": nil, "y": true], "Á": "x"]
    #expect(value.canonicalText == #"{"a":{"y":true,"z":null},"b":[1,2.0,"ñ"],"Á":"x"}"#)
    #expect(canonical(value) == Data(value.canonicalText.utf8))
    #expect(canonicalText(value) == value.canonicalText)
    #expect(digest(["a": 1]) == "015abd7f5cc57a2dd94b7590f04ad8084273905ee33ec5cebeae62276a97f862")
    #expect(JSONValue.double(.nan) == nil)
    #expect(JSONValue.double(.infinity) == nil)
    #expect(JSONValue.uint64(.max).canonicalText == "18446744073709551615")
    #expect(JSONValue.int64(.min).canonicalText == "-9223372036854775808")
}

@Test func stringsUsePythonEscapes() {
    let value: JSONValue = .string("a\"b\\c\n\r\t\u{08}\u{0c}\u{01}\u{1f}/\u{7f}\u{2028}é😀")
    #expect(value.canonicalText == "\"a\\\"b\\\\c\\n\\r\\t\\b\\f\\u0001\\u001f/\u{7f}\u{2028}é😀\"")
}

@Test func keysAndStringsAreBytesNotCanonicalEquivalence() throws {
    // Swift's String says "é" == "e\u{301}"; the contract says they are two keys with two digests.
    let value = try JSONValue(parsing: "{\"\u{e9}\": 1, \"e\u{301}\": 2}")
    #expect(value.objectValue?.count == 2)
    #expect(value.canonicalText == "{\"e\u{301}\":2,\"\u{e9}\":1}")
    #expect(JSONValue.string("\u{e9}") != JSONValue.string("e\u{301}"))
    #expect(JSONValue.string("\u{e9}").digest != JSONValue.string("e\u{301}").digest)
    // The last of two equal keys wins and keeps the first place.
    var object: JSONObject = ["a": 1, "b": 2]
    object["a"] = 3
    #expect(object.keys == ["a", "b"])
    object["a"] = nil
    #expect(object.keys == ["b"])
}

@Test func numbersKeepTheirKind() throws {
    #expect(try JSONValue(parsing: "1").numberValue?.isInteger == true)
    #expect(try JSONValue(parsing: "1.0").numberValue?.isInteger == false)
    #expect(try JSONValue(parsing: "1").numberValue != JSONValue(parsing: "1.0").numberValue)
    #expect(try JSONValue(parsing: "-0.0") != JSONValue(parsing: "0.0"))
    #expect(try JSONValue(parsing: "-0").canonicalText == "0")
    #expect(try JSONValue(parsing: "123456789012345678901234567890").canonicalText == "123456789012345678901234567890")
    #expect(try JSONValue(parsing: "1e-400").canonicalText == "0.0")
    #expect(try JSONValue(parsing: "18446744073709551615").numberValue?.uint64 == .max)
    #expect(JSONNumber(integerText: "007") == nil)
    #expect(JSONNumber(integerText: "1.0") == nil)
}

@Test func theReaderRejectsWhatIsNotJSON() {
    let bad = [
        "", " ", "[1,]", "{\"a\":1,}", "[01]", "[1.]", "[.5]", "[+1]", "[1e]", "\"\u{01}\"", "\"\\x\"", "nul",
        "[1] 2", "\u{feff}[]", "[NaN]", "[-Infinity]", "[1E400]", "[-1e400]", "\"\\ud800\\u0041\"", "\"\\udfff\"",
        "{1:2}", "'a'", "[" + String(repeating: "1", count: 4301) + "]",
        String(repeating: "[", count: 130) + String(repeating: "]", count: 130)
    ]
    for text in bad {
        #expect(throws: JSONParseError.self, "\(text.prefix(40))") { try JSONValue(parsing: text) }
    }
    #expect(throws: JSONParseError.self) { try JSONValue(parsing: Data([0x22, 0xFF, 0x22])) }
    #expect(throws: Never.self) { try JSONValue(parsing: String(repeating: "[", count: 128) + String(repeating: "]", count: 128)) }
    #expect(throws: Never.self) { try JSONValue(parsing: "[" + String(repeating: "1", count: 4300) + "]") }
}

@Test func hashesMatchKnownVectorsAndCryptoKit() {
    #expect(sha256Hex(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(sha256Hex([UInt8]()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    #expect(hexString(PlainSHA1.hash(Array("abc".utf8))) == "a9993e364706816aba3e25717850c26c9cd0d89d")
    #expect(hexString(PlainSHA1.hash(Array(repeating: UInt8(ascii: "a"), count: 1000))) == "291e9a6c66994949b57ba5e650361e98fc36b1ba")
    // Every length around the padding boundaries, then a long message.
    var generator = SystemRandomNumberGenerator()
    for length in Array(0...200) + [1000, 4096, 100_003] {
        let bytes = (0..<length).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        #expect(sha256Hex(bytes) == hexString(CryptoKit.SHA256.hash(data: bytes)), "\(length)")
        #expect(hexString(PlainSHA1.hash(bytes)) == hexString(Insecure.SHA1.hash(data: bytes)), "\(length)")
    }
}

@Test func uidsAreVersion4AndDiffer() {
    let a = uid()
    let b = uid()
    #expect(a != b)
    let parts = a.split(separator: "-")
    #expect(parts.map(\.count) == [8, 4, 4, 4, 12])
    #expect(parts[2].hasPrefix("4"))
    #expect("89ab".contains(parts[3].first!))
    #expect(a.allSatisfy { $0 == "-" || ("0"..."9").contains($0) || ("a"..."f").contains($0) })
}

@Test func requireThrowsTheCodedError() {
    #expect(throws: CodedError("read_only", "no")) { try require(false, "read_only", "no") }
    #expect(throws: Never.self) { try require(true, "read_only", "no") }
}
