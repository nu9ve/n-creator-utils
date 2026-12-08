import Foundation
import Testing
@testable import Nu9veCommands

/// nu9ve-commands-v1 in Swift against data/commands-examples-v1.json, written by the Python reference
/// (scripts/commands-examples.py): the same codes for every invalid catalog and the same faces for every valid one.
enum CommandExamples {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/commands-examples-v1.json")
    static let root: CommandValue = { try! JSONDecoder().decode(CommandValue.self, from: Data(contentsOf: url)) }()
    static func list(_ key: String) -> [CommandValue] { root[key]?.arrayValue ?? [] }
}

private func name(_ item: CommandValue) -> String { item["name"]?.stringValue ?? "" }
private func text(_ item: CommandValue) -> String { item["text"]?.stringValue ?? "" }

private func decode<T: Decodable>(_ type: T.Type, _ value: CommandValue?) throws -> T {
    try JSONDecoder().decode(type, from: JSONEncoder().encode(value ?? .null))
}

@Test func validCatalogsHaveNoProblem() throws {
    let cases = CommandExamples.list("valid")
    #expect(cases.count >= 3)
    for item in cases {
        #expect(CommandCatalog.problem(text(item)) == nil, "\(name(item))")
        #expect(throws: Never.self) { try CommandCatalog(validating: Data(text(item).utf8)) }
    }
}

@Test func invalidCatalogsNameTheSameProblem() {
    let cases = CommandExamples.list("invalid")
    #expect(cases.count >= 26)
    for item in cases {
        let got = CommandCatalog.problem(text(item))?.rawValue
        #expect(got == item["problem"]?.stringValue, "\(name(item))")
        do {
            _ = try CommandCatalog(validating: Data(text(item).utf8))
            Issue.record("\(name(item)) was read")
        } catch {
            #expect(error.problem.rawValue == item["problem"]?.stringValue, "\(name(item))")
        }
    }
}

@Test func facesMatchTheReference() throws {
    for item in CommandExamples.list("valid") {
        let catalog = try CommandCatalog(validating: Data(text(item).utf8))
        let faces = item["faces"]
        #expect(catalog.mcpTools == (try decode([CommandTool].self, faces?["mcp_tools"])), "\(name(item))")
        #expect(catalog.surfaceCatalog == (try decode([CommandSurfaceEntry].self, faces?["surface_catalog"])), "\(name(item))")
        #expect(catalog.flowNodes == (try decode([String].self, faces?["flow_nodes"])), "\(name(item))")
    }
}

@Test func catalogsGoBackOutAsTheyCame() throws {
    for item in CommandExamples.list("valid") {
        let catalog = try CommandCatalog(validating: Data(text(item).utf8))
        let written = try catalog.encoded()
        var original = try JSONDecoder().decode(CommandValue.self, from: Data(text(item).utf8))
        // The catalog's own unknown fields are ignored; each command's are kept.
        if case .object(var fields) = original {
            fields = fields.filter { ["contract", "revision", "commands"].contains($0.key) }
            original = .object(fields)
        }
        #expect(try JSONDecoder().decode(CommandValue.self, from: written) == original, "\(name(item))")
        #expect(catalog.problem == nil)
        #expect(try CommandCatalog(validating: written) == catalog)
    }
}

@Test func unknownFieldsOfACommandAreKept() throws {
    let item = CommandExamples.list("valid").first { text($0).contains("agent_hint") }
    let catalog = try CommandCatalog(validating: Data(text(try #require(item)).utf8))
    #expect(catalog.commands[0].extra == ["agent_hint": .string("x")])
    var command = catalog.commands[0]
    command.extra["scope"] = .string("document")
    let again = try JSONDecoder().decode(Command.self, from: JSONEncoder().encode(command))
    #expect(again.extra["scope"] == .string("document"))
    #expect(again == command)
}

@Test func encodedIsSortedWithoutEscapedSlashes() throws {
    let command = Command(
        id: "file.open", title: "Abrir a/b", group: "Archivo", kind: .trigger, level: .show,
        run: CommandRun(method: "file_open"), mcp: true)
    let catalog = CommandCatalog(revision: "1", commands: [command])
    let written = String(decoding: try catalog.encoded(), as: UTF8.self)
    #expect(written == #"{"commands":[{"group":"Archivo","id":"file.open","kind":"trigger","level":"show","mcp":true,"run":{"method":"file_open"},"title":"Abrir a/b"}],"contract":"nu9ve-commands/1","revision":"1"}"#)
}

@Test func revisionFollowsTheCommands() {
    let play = Command(id: "transport.play", title: "Reproducir", group: "Reproducción", kind: .trigger, level: .edit)
    let stop = Command(id: "transport.stop", title: "Parar", group: "Reproducción", kind: .trigger, level: .edit)
    let revision = CommandCatalog.revision(of: [play, stop])
    #expect(revision.count == CommandCatalog.revisionLength)
    #expect(revision.allSatisfy { $0.isHexDigit && !$0.isUppercase })
    #expect(revision == CommandCatalog.revision(of: [play, stop]))
    #expect(revision != CommandCatalog.revision(of: [stop, play]))
    var renamed = play
    renamed.title = "Tocar"
    #expect(revision != CommandCatalog.revision(of: [renamed, stop]))
    #expect(CommandCatalog(commands: [play, stop]).revision == revision)
    #expect(CommandCatalog(commands: [play, stop]).problem == nil)
}

@Test func typesAreStrict() {
    func catalog(_ command: String) -> String {
        #"{"contract":"nu9ve-commands/1","revision":"1","commands":[\#(command)]}"#
    }
    let base = #""id":"a.b","group":"G","kind":"trigger","level":"act""#
    let titled = base + #","title":"T""#
    #expect(CommandCatalog.problem(catalog("{\(titled),\"run\":{\"method\":\"m\"},\"mcp\":1}")) == .wrongType)
    #expect(CommandCatalog.problem(catalog("{\(titled),\"irreversible\":\"true\"}")) == .wrongType)
    #expect(CommandCatalog.problem(catalog("{\(base),\"title\":\"a\\u0007b\"}")) == .badTitle)
    #expect(CommandCatalog.problem(catalog("{\(titled),\"origin\":\"extension:a.b-c\"}")) == nil)
    #expect(CommandCatalog.problem(catalog("{\(titled),\"origin\":\"extension:\"}")) == .badOrigin)
    #expect(CommandCatalog.problem(catalog("{\(titled),\"run\":{\"method\":\"\(String(repeating: "m", count: 65))\"}}")) == .badRun)
    #expect(CommandCatalog.problem(Data([0xFF, 0xFE])) == .notJSON)
    #expect(CommandCatalog.problem(String(repeating: " ", count: CommandCatalog.maxBytes + 1)) == .tooLarge)
}
