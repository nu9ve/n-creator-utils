import Foundation
import Testing
@testable import Nu9veEngine

/// The Swift server of nu9ve-engine-v1: a small engine with the methods the tests need.
enum TestEngine {
    static let info = EngineServer.Info(
        protocol: "test-engine/1", version: "0.1.0", capabilities: ["test_v1"], ported: ["echo"],
        native: ["fail", "not_ported", "crash", "big", "encoded", "multiline", "wait"],
        extra: ["engine": "python", "contract": "other/9", "state_schema": 3])

    static func server(_ gate: Gate? = nil) -> EngineServer {
        EngineServer(info: info) { request in
            switch request.method {
            case "echo":
                var echoed = request.params
                if let key = request.idempotencyKey { echoed["key"] = .string(key) }
                return .value(.object(echoed))
            case "fail":
                throw EngineRPCError(code: "project_not_found", message: "No project.", details: ["retryable": false, "code": "ignored"])
            case "not_ported":
                throw EngineRPCError.notPorted(reason: "platform_unavailable", message: "Not on this platform.")
            case "crash":
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "/Users/someone/secret"])
            case "big":
                return .value(.string(String(repeating: "a", count: request.params["bytes"]?.numberValue?.int ?? 0)))
            case "encoded":
                return try .encoding(["n": 1.5])
            case "multiline":
                return .encoded(Data("{\n\"a\": 1\n}".utf8))
            case "wait":
                await gate?.wait()
                return .value("done")
            default:
                throw EngineRPCError(code: "Bad Code", message: "Listed but not handled.")
            }
        }
    }

    static func envelope(_ data: Data) throws -> EngineEnvelope {
        try EngineEnvelope.parse(data).get()
    }

    static func ask(_ request: String, _ server: EngineServer = server()) async throws -> EngineEnvelope {
        try envelope(await server.respond(Data(request.utf8)))
    }
}

/// Opens once `open()` is called; `wait()` before that suspends.
final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private(set) var arrived = 0

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.withLock {
                arrived += 1
                if isOpen { continuation.resume() } else { waiting.append(continuation) }
            }
        }
    }

    func open() {
        let waiting = lock.withLock { isOpen = true; defer { self.waiting = [] }; return self.waiting }
        waiting.forEach { $0.resume() }
    }

    var count: Int { lock.withLock { arrived } }
}

extension EngineEnvelope {
    var code: String? { if case .error(let error) = body { return error["code"]?.stringValue }; return nil }
    var error: EngineObject? { if case .error(let error) = body { return error }; return nil }
    var data: EngineValue? { if case .data(let value, _) = body { return value }; return nil }
}

@Test func serverEngineInfo() async throws {
    let envelope = try await TestEngine.ask(#"{"id":"handshake","method":"engine_info"}"#)
    #expect(envelope.id == .string("handshake"))
    let info = try EngineInfo.parse(try #require(envelope.data)).get()
    // The contract's fields win over the app's; the app's own ones stay.
    #expect(info.contract == "nu9ve-engine/1")
    #expect(info.engine == "swift")
    #expect(info.protocol == "test-engine/1")
    #expect(info.version == "0.1.0")
    #expect(info.capabilities == ["test_v1"])
    #expect(info.ported == ["echo"])
    #expect(info.native.first == "engine_info")
    #expect(info.fields["state_schema"] == 3)
    let withParams = try await TestEngine.ask(#"{"id":1,"method":"engine_info","params":{"x":1}}"#)
    #expect(withParams.code == "invalid_params")
}

@Test func serverMethodRoundTrip() async throws {
    let envelope = try await TestEngine.ask(
        #"{"id":18446744073709551616,"method":"echo","params":{"title":"Día","n":1.0,"big":18446744073709551617},"idempotency_key":"k-1","later":true}"#)
    #expect(envelope.id == .integer("18446744073709551616"))
    #expect(envelope.data?.jsonText == #"{"title":"Día","n":1.0,"big":18446744073709551617,"key":"k-1"}"#)
    let encoded = try await TestEngine.ask(#"{"id":2,"method":"encoded"}"#)
    #expect(encoded.data == ["n": .number(EngineNumber(1.5)!)])
}

@Test func serverUnknownMethod() async throws {
    let envelope = try await TestEngine.ask(#"{"id":3,"method":"no_such_method"}"#)
    #expect(envelope.id == .integer("3"))
    #expect(envelope.code == "unknown_method")
}

@Test func serverErrors() async throws {
    let failed = try await TestEngine.ask(#"{"id":4,"method":"fail"}"#)
    #expect(failed.error == ["code": "project_not_found", "message": "No project.", "retryable": false])
    let notPorted = try await TestEngine.ask(#"{"id":5,"method":"not_ported"}"#)
    #expect(notPorted.code == "not_ported")
    #expect(notPorted.error?["reason"] == "platform_unavailable")
    // Any other thrown error is internal_error, without its text (it may carry paths).
    let crashed = try await TestEngine.ask(#"{"id":6,"method":"crash"}"#)
    #expect(crashed.code == "internal_error")
    #expect(crashed.error?["message"]?.stringValue?.contains("Users") == false)
    // A code outside the contract's shape, or not_ported without a reason, never reaches the client.
    let badCode = try await TestEngine.ask(#"{"id":7,"method":"wait"}"#, EngineServer(info: TestEngine.info) { _ in
        throw EngineRPCError(code: "not_ported", message: "No reason.")
    })
    #expect(badCode.code == "internal_error")
    let unhandled = try await TestEngine.ask(#"{"id":8,"method":"wait"}"#, EngineServer(info: TestEngine.info) { _ in
        throw EngineRPCError(code: "Bad Code", message: "x")
    })
    #expect(unhandled.code == "internal_error")
    let invalidData = try await TestEngine.ask(#"{"id":9,"method":"wait"}"#, EngineServer(info: TestEngine.info) { _ in
        .encoded(Data("{oops".utf8))
    })
    #expect(invalidData.code == "internal_error")
}

@Test func serverInProcessOversize() async throws {
    let request = #"{"id":1,"method":"echo","params":{"pad":""# + String(repeating: "a", count: 1 << 20) + #""}}"#
    let envelope = try await TestEngine.ask(request)
    #expect(envelope.id == .null)
    #expect(envelope.code == "request_too_large")
    // Encoded data may span lines in process: nothing frames it.
    #expect(try await TestEngine.ask(#"{"id":2,"method":"multiline"}"#).data == ["a": 1])
}

// MARK: Streams

/// Runs one stream mode over files: the input is written whole first, so the server ends at its EOF.
enum StreamRun {
    static func lines(_ input: Data, _ server: EngineServer = TestEngine.server()) async throws -> [Data] {
        let output = try await run(input) { try await server.serveLines(input: $0, output: $1) }
        return output.split(separator: 0x0A, omittingEmptySubsequences: false).dropLast().map { Data($0) }
    }

    static func frames(_ input: Data, _ server: EngineServer = TestEngine.server()) async throws -> [Data] {
        var output = try await run(input) { try await server.serveFrames(input: $0, output: $1) }
        var frames: [Data] = []
        while output.count >= 4 {
            let size = output.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            #expect(size > 0 && size <= EngineServer.maxMessageBytes)
            frames.append(Data(output.dropFirst(4).prefix(size)))
            output = Data(output.dropFirst(4 + size))
        }
        #expect(output.isEmpty)
        return frames
    }

    static func frame(_ payload: Data) -> Data {
        let size = UInt32(payload.count)
        return Data([UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)]) + payload
    }

    static func run(_ input: Data, _ serve: (FileHandle, FileHandle) async throws -> Void) async throws -> Data {
        let inputPath = Fixture.temporaryPath("in"), outputPath = Fixture.temporaryPath("out")
        defer { try? FileManager.default.removeItem(atPath: inputPath); try? FileManager.default.removeItem(atPath: outputPath) }
        FileManager.default.createFile(atPath: inputPath, contents: input)
        FileManager.default.createFile(atPath: outputPath, contents: nil)
        let reading = try FileHandle(forReadingFrom: URL(fileURLWithPath: inputPath))
        let writing = try FileHandle(forWritingTo: URL(fileURLWithPath: outputPath))
        try await serve(reading, writing)
        try reading.close()
        try writing.close()
        return try Data(contentsOf: URL(fileURLWithPath: outputPath))
    }
}

/// The 20 engine cases of data/engine-examples-v1.json: the request of each, and the response it
/// must get (nil: none). In frames and in process a blank request is `invalid_request` (§1).
enum ExampleCases {
    struct Case {
        let name: String
        let request: Data
        let response: EngineValue?
    }

    static var all: [Case] {
        EngineExamples.list("server").flatMap { item -> [Case] in
            var request = item.text("request")
            if let pad = item["pad_bytes"]?.numberValue?.int {
                request = request.replacingOccurrences(of: "<pad>", with: String(repeating: "a", count: pad))
            }
            // `nil` alone would read as JSON null here: EngineValue is ExpressibleByNilLiteral.
            let response = item["response"]?.isNull == false ? item["response"] : Optional<EngineValue>.none
            var cases = [Case(name: item.text("name"), request: Data(request.utf8), response: response)]
            if let then = item["then"] {
                cases.append(Case(name: item.text("name") + " (then)", request: Data(then.text("request").utf8), response: then["response"]))
            }
            return cases
        }
    }

    static let blank: EngineValue = ["id": "null", "ok": false, "code": "invalid_request"]

    static func check(_ name: String, _ bytes: Data, _ want: EngineValue) throws {
        let envelope = try TestEngine.envelope(bytes)
        let id = try #require(EngineID(try EngineValue(parsing: want.text("id"))), "\(name)")
        #expect(envelope.id == id, "\(name): id \(envelope.id)")
        #expect(envelope.ok == (want["ok"]?.boolValue ?? false), "\(name): ok")
        if let data = envelope.data {
            #expect((try? EngineInfo.parse(data).get()) != nil, "\(name): engine_info")
        } else {
            #expect(envelope.code == want.text("code"), "\(name): code")
        }
    }
}

@Test func serverExamplesInLines() async throws {
    let cases = ExampleCases.all
    #expect(cases.count == 21)
    let input = cases.reduce(into: Data()) { $0 += $1.request + [0x0A] }
    let wanted = cases.filter { $0.response != nil }
    let output = try await StreamRun.lines(input)
    #expect(output.count == wanted.count)
    for (item, line) in zip(wanted, output) { try ExampleCases.check(item.name, line, item.response!) }
}

@Test func serverExamplesInFrames() async throws {
    let cases = ExampleCases.all
    let input = cases.reduce(into: Data()) { $0 += StreamRun.frame($1.request) }
    let output = try await StreamRun.frames(input)
    #expect(output.count == cases.count)
    for (item, frame) in zip(cases, output) { try ExampleCases.check(item.name, frame, item.response ?? ExampleCases.blank) }
}

@Test func serverExamplesInProcess() async throws {
    let server = TestEngine.server()
    for item in ExampleCases.all {
        try ExampleCases.check(item.name, await server.respond(item.request), item.response ?? ExampleCases.blank)
    }
}

@Test func serverReadsTheExampleFrames() async throws {
    let item = try #require(EngineExamples.list("frames").first { $0.text("name") == "engine_info" })
    let hex = Array(item.text("hex").utf8)
    let bytes = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(decoding: hex[$0..<$0 + 2], as: UTF8.self), radix: 16)! })
    #expect(bytes == StreamRun.frame(Data(item.text("payload").utf8)))
    let output = try await StreamRun.frames(bytes)
    #expect(try TestEngine.envelope(try #require(output.first)).id == .integer("1"))
}

@Test func serverLinesRules() async throws {
    let oversize = #"{"id":1,"method":"echo","params":{"pad":""# + String(repeating: "a", count: 1 << 20) + #""}}"#
    let input = Data((oversize + "\n" + #"{"id":2,"method":"multiline"}"# + "\n\n \r\n" + #"{"id":3,"method":"echo"}"#).utf8)
    let output = try await StreamRun.lines(input)
    #expect(output.count == 3)
    #expect(try TestEngine.envelope(output[0]).code == "request_too_large")
    // Encoded data with a raw line break would break the line: it goes out as internal_error.
    let multiline = try TestEngine.envelope(output[1])
    #expect(multiline.id == .integer("2"))
    #expect(multiline.code == "internal_error")
    // The last line, without its newline before EOF, is still answered.
    #expect(try TestEngine.envelope(output[2]).data == [:])
}

@Test func serverFramesRules() async throws {
    var input = StreamRun.frame(Data(#"{"id":1,"method":"big","params":{"bytes":2000000}}"#.utf8))
    input += Data([0, 0, 0, 0])
    input += Data([0x7F, 0xFF, 0xFF, 0xFF]) + Data(repeating: 0x61, count: 10)
    let output = try await StreamRun.frames(input)
    #expect(output.count == 3)
    let big = try TestEngine.envelope(output[0])
    #expect(big.id == .integer("1"))
    #expect(big.code == "response_too_large")
    #expect(try TestEngine.envelope(output[1]).code == "request_too_large")
    // An oversized frame cut short by EOF: answered, then the session ends.
    #expect(try TestEngine.envelope(output[2]).code == "request_too_large")
    // A response just under the cap goes out whole.
    let fits = try await StreamRun.frames(StreamRun.frame(Data(#"{"id":2,"method":"big","params":{"bytes":1000000}}"#.utf8)))
    #expect(try TestEngine.envelope(try #require(fits.first)).data?.stringValue?.count == 1_000_000)
}

@Test func serverEndsAtEOFAndWhenTheOutputCloses() async throws {
    // EOF: closing the input is how the client stops the engine (§8).
    let input = Pipe(), output = Pipe()
    let server = TestEngine.server()
    let serving = Task { try await server.serveLines(input: input.fileHandleForReading, output: output.fileHandleForWriting) }
    try input.fileHandleForWriting.write(contentsOf: Data(#"{"id":1,"method":"echo","params":{"a":1}}"#.utf8 + [0x0A]))
    try input.fileHandleForWriting.close()
    try await serving.value
    try output.fileHandleForWriting.close()
    let line = try #require(try output.fileHandleForReading.readToEnd())
    #expect(try TestEngine.envelope(Data(line.dropLast())).data == ["a": 1])

    // The output closed (EPIPE): the session ends quietly, without SIGPIPE.
    for frames in [false, true] {
        let input = Pipe(), output = Pipe()
        try output.fileHandleForReading.close()
        let request = Data(#"{"id":1,"method":"echo"}"#.utf8)
        try input.fileHandleForWriting.write(contentsOf: frames ? StreamRun.frame(request) : request + [0x0A])
        if frames {
            try await server.serveFrames(input: input.fileHandleForReading, output: output.fileHandleForWriting)
        } else {
            try await server.serveLines(input: input.fileHandleForReading, output: output.fileHandleForWriting)
        }
        try input.fileHandleForWriting.close()
    }
}

// MARK: Socket

enum SocketClient {
    /// Connects, sends one frame and reads the answer: what a client of a registered engine does.
    /// The blocking calls run on a dispatch queue, so they never hold a thread the server's tasks need.
    static func call(_ path: String, _ request: String) async throws -> EngineEnvelope {
        let (reply, closed) = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try exchange(path, request) })
            }
        }
        // One frame per connection: the engine closes after answering.
        #expect(closed)
        return try TestEngine.envelope(reply)
    }

    static func exchange(_ path: String, _ request: String) throws -> (Data, Bool) {
        let descriptor = try connect(path)
        defer { close(descriptor) }
        let frame = StreamRun.frame(Data(request.utf8))
        try frame.withUnsafeBytes { raw in
            guard write(descriptor, raw.baseAddress, raw.count) == raw.count else { throw POSIXError(.EIO) }
        }
        let header = try read(descriptor, 4)
        let size = header.reduce(0) { $0 << 8 | Int($1) }
        let reply = try read(descriptor, size)
        return (reply, try read(descriptor, 1).isEmpty)
    }

    static func connect(_ path: String) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: Array(path.utf8))
            raw[path.utf8.count] = 0
        }
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let result = withUnsafePointer(to: address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { close(descriptor); throw POSIXError(.ECONNREFUSED) }
        return descriptor
    }

    /// Up to `count` bytes; fewer only at EOF.
    static func read(_ descriptor: Int32, _ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            let n = bytes.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress! + got, count - got) }
            if n < 0 { throw POSIXError(.EIO) }
            if n == 0 { break }
            got += n
        }
        return Data(bytes[0..<got])
    }

    /// A short private folder: `sockaddr_un` holds 103 bytes.
    static func folder() -> String {
        "/tmp/nu9ve-\(UUID().uuidString.prefix(8))/ipc"
    }
}

@Test func serverOnAUnixSocket() async throws {
    let folder = SocketClient.folder()
    defer { try? FileManager.default.removeItem(atPath: (folder as NSString).deletingLastPathComponent) }
    let path = folder + "/engine.sock"
    let listener = try TestEngine.server().listen(socket: URL(fileURLWithPath: path))
    var info = stat()
    #expect(lstat(folder, &info) == 0 && info.st_mode & 0o777 == 0o700)
    #expect(lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK && info.st_mode & 0o777 == 0o600)

    let handshake = try await SocketClient.call(path, #"{"id":1,"method":"engine_info"}"#)
    #expect(try EngineInfo.parse(try #require(handshake.data)).get().engine == "swift")
    #expect(try await SocketClient.call(path, #"{"id":2,"method":"echo","params":{"b":2}}"#).data == ["b": 2])
    #expect(try await SocketClient.call(path, #"{"id":3,"method":"nope"}"#).code == "unknown_method")

    // A second engine on a live socket is refused; after stop, the file is gone and the path is free.
    #expect(throws: EngineSocketError.pathInUse) { try TestEngine.server().listen(socket: URL(fileURLWithPath: path)) }
    listener.stop()
    #expect(await eventually { access(path, F_OK) != 0 })
    let again = try TestEngine.server().listen(socket: URL(fileURLWithPath: path))
    #expect(try await SocketClient.call(path, #"{"id":4,"method":"echo"}"#).ok)
    again.stop()
}

@Test func serverSocketReplacesAStaleOneAndChecksTheFolder() async throws {
    let folder = SocketClient.folder()
    defer { try? FileManager.default.removeItem(atPath: (folder as NSString).deletingLastPathComponent) }
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    let path = folder + "/engine.sock"
    #expect(throws: EngineSocketError.unsafeFolder) { try TestEngine.server().listen(socket: URL(fileURLWithPath: path)) }
    chmod(folder, 0o700)
    // A stale socket (nobody accepts on it) is replaced; a regular file is not touched.
    let stale = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
    _ = withUnsafePointer(to: address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(stale, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    close(stale)
    let listener = try TestEngine.server().listen(socket: URL(fileURLWithPath: path))
    #expect(try await SocketClient.call(path, #"{"id":1,"method":"engine_info"}"#).ok)
    listener.stop()
    let file = folder + "/file.sock"
    FileManager.default.createFile(atPath: file, contents: Data())
    #expect(throws: EngineSocketError.pathInUse) { try TestEngine.server().listen(socket: URL(fileURLWithPath: file)) }
    #expect(throws: EngineSocketError.badPath) { try TestEngine.server().listen(socket: URL(fileURLWithPath: "/tmp/" + String(repeating: "x", count: 120))) }
}

@Test func serverSocketAnswersBusyPastItsConnections() async throws {
    let folder = SocketClient.folder()
    defer { try? FileManager.default.removeItem(atPath: (folder as NSString).deletingLastPathComponent) }
    let path = folder + "/engine.sock"
    let gate = Gate()
    let listener = try TestEngine.server(gate).listen(socket: URL(fileURLWithPath: path), maxConnections: 1)
    defer { listener.stop() }
    let first = Task { try await SocketClient.call(path, #"{"id":1,"method":"wait"}"#) }
    #expect(await eventually { gate.count == 1 })
    let busy = try await SocketClient.call(path, #"{"id":2,"method":"wait"}"#)
    #expect(busy.id == .integer("2"))
    #expect(busy.code == "engine_busy")
    #expect(busy.error?["retryable"] == true)
    #expect(gate.count == 1)
    gate.open()
    #expect(try await first.value.data == "done")
    #expect(try await SocketClient.call(path, #"{"id":3,"method":"wait"}"#).data == "done")
}

@Test func clientTalksToTheSwiftServer() async throws {
    // The fixture's `server` mode is EngineServer.serve(.lines) in its own process, as an app's `serve` runs it.
    let client = Fixture.client { $0.arguments = ["server"] }
    let info = try await client.start()
    #expect(info.engine == "swift")
    #expect(info.native == ["engine_info", "pid"])
    let reply = try #require(try await client.call("echo", ["a": "ñ", "big": .number(EngineNumber(text: "18446744073709551617")!)]).value)
    #expect(String(decoding: reply.bytes, as: UTF8.self) == #"{"a":"ñ","big":18446744073709551617}"#)
    let pid = try #require(client.processIdentifier)
    // Closing stdin ends the engine (§8).
    client.stop()
    #expect(await eventually { kill(pid, 0) != 0 })
}
