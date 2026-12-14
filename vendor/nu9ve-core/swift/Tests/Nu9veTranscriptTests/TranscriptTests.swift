import Foundation
import Nu9veJSON
import Testing
@testable import Nu9veTranscript

/// nu9ve-transcript-v1, against `data/transcript-examples-v1.json`: the same cases as the reference.
private let examples: JSONValue = {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("data/transcript-examples-v1.json")
    return try! JSONValue(parsing: Data(contentsOf: url))
}()

private func cases(_ key: String) -> [JSONValue] { examples[key]!.arrayValue! }

@Test func everyDocumentGetsItsProblem() {
    for c in cases("records") {
        let pad = String(repeating: "a", count: c["pad"]!.numberValue!.int!)
        let text = c["text"]!.stringValue!.replacingOccurrences(of: "@PAD@", with: pad)
        #expect(Transcript.problem(of: Data(text.utf8)) == c["problem"]?.stringValue, "\(c["name"]!.stringValue!)")
    }
}

@Test func theNormalFormIsTheOneOfTheExamples() throws {
    for c in cases("normals") {
        let name = c["name"]!.stringValue!
        let input = try JSONValue(parsing: c["input"]!.stringValue!)
        #expect(Transcript.shapeProblem(input) == nil, "\(name)")
        let output = Transcript.normalize(input)
        #expect(Transcript.sameValue(output, c["output"]!), "\(name): \(output.canonicalText)")
        #expect(Transcript.problem(of: output) == nil, "\(name)")
    }
}

@Test func everyCaptionLineGetsItsProblem() {
    for c in cases("captions") {
        #expect(Transcript.captionProblem(Array(c["text"]!.stringValue!.utf8)) == c["problem"]?.stringValue,
                "\(c["name"]!.stringValue!)")
    }
}

@Test func aViewerShowsWhatTheExamplesSay() {
    for c in cases("views") {
        var view = Transcript.CaptionsView()
        for line in c["lines"]!.arrayValue! { view.read(Array(line.stringValue!.utf8)) }
        let name = c["name"]!.stringValue!
        #expect(view.finalTexts == c["view"]!["finals"]!.arrayValue!.map { $0.stringValue! }, "\(name)")
        #expect(view.partial?.text == c["view"]!["partial"]?.stringValue, "\(name)")
    }
}

@Test func cleanTrimsOnlyWhiteSpace() {
    #expect(Transcript.clean("\u{3000} hola\u{200B} ") == "hola\u{200B}", "U+200B is not White_Space")
    #expect(Transcript.clean("a\tb\nc", allowLines: true) == "a\tb\nc")
    #expect(Transcript.clean("a\tb\nc") == "a b c")
}
