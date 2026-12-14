import Foundation

/// A request the server hands to the app (nu9ve-engine-v1 §2), already checked: a string method
/// that the engine lists, and an object of params (absent is `{}`).
public struct EngineRequest: Sendable {
    public let method: String
    public let params: EngineObject
    /// The top-level `idempotency_key`, when it is a string. The app decides which methods need one
    /// and checks it for those (§6.3).
    public let idempotencyKey: String?

    public init(method: String, params: EngineObject = [:], idempotencyKey: String? = nil) {
        self.method = method
        self.params = params
        self.idempotencyKey = idempotencyKey
    }
}

/// An error a method answers (§3, §7): the app's code (`project_not_found`) or one of the suite's
/// (`invalid_params`, `engine_busy`…), a message for people, and the other fields of `error`
/// (`reason`, `retryable`, `retry_after_seconds`, the app's own). `code` and `message` win over
/// `details`. A code that is not `^[a-z_]{1,64}$`, or `not_ported` without a valid `reason`, goes out
/// as `internal_error`, so the client never reads a broken envelope.
public struct EngineRPCError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: String
    public let message: String
    public let details: EngineObject

    public init(code: String, message: String, details: EngineObject = [:]) {
        self.code = code
        self.message = message
        self.details = details
    }

    /// «Not yet, and nothing was done» (§5). `reason` is `^[a-z_]{1,40}$`: `method_unavailable`,
    /// `platform_unavailable` or the app's own. Only when the request had no effect.
    public static func notPorted(reason: String, message: String) -> EngineRPCError {
        EngineRPCError(code: "not_ported", message: message, details: ["reason": .string(reason)])
    }

    public var description: String { "\(code): \(message)" }

    /// The `error` object of the envelope.
    var object: EngineObject {
        let valid = EngineEnvelope.isToken(code, limit: 64)
            && (code != "not_ported" || details["reason"]?.stringValue.map { EngineEnvelope.isToken($0, limit: 40) } == true)
        guard valid else { return EngineServer.errorObject("internal_error", "The engine answered an invalid error.") }
        var object: EngineObject = ["code": .string(code), "message": .string(message)]
        for (key, value) in details where key != "code" && key != "message" { object[key] = value }
        return object
    }
}

/// The server side of nu9ve-engine-v1 for an engine written in Swift. The app gives its handshake
/// and one handler; the server reads and checks each request (§2), answers `engine_info` itself (§4),
/// `unknown_method` for a method it does not list, and wraps what the handler returns or throws in
/// the envelope (§3). The transports are in `EngineServerTransport.swift`: lines and frames over
/// stdin and stdout (`serve`), and one frame per connection on a Unix socket.
///
///     let server = EngineServer(info: .init(protocol: "notes/1", version: "1.4.0", native: ["note_list"])) { request in
///         switch request.method {
///         case "note_list": return .value(try EngineValue(encoding: store.notes()))
///         default: throw EngineRPCError(code: "unknown_method", message: "No such method.")
///         }
///     }
public struct EngineServer: Sendable {
    /// The size cap of a request in every mode, and of a response in frames (§1).
    public static let maxMessageBytes = 1 << 20

    /// The stdio modes a `serve` subcommand speaks (§1).
    public enum Mode: String, Sendable {
        case lines, frames
    }

    /// What a method answers.
    public enum Reply: Sendable {
        /// `data`, any JSON value, `null` included.
        case value(EngineValue)
        /// `data` already serialized (§6.1): it must be one JSON value, and in lines without raw line
        /// breaks. The server checks both and answers `internal_error` otherwise.
        case encoded(Data)

        /// `data` through `JSONEncoder`, without building an `EngineValue`.
        public static func encoding(_ value: some Encodable, encoder: JSONEncoder = JSONEncoder()) throws -> Reply {
            .encoded(try encoder.encode(value))
        }
    }

    /// The handshake (§4). `contract` and `engine` (`"swift"`) are the server's; `extra` adds the app's
    /// own fields, and loses to the contract's. `engine_info` is added to `native` when neither list has it.
    public struct Info: Sendable {
        /// The app's catalog, `<name>/<major>`.
        public var `protocol`: String
        /// The build's version, the same as `--version`.
        public var version: String
        public var capabilities: [String]
        /// Methods an oracle also answers.
        public var ported: [String]
        /// Methods only this engine has. An engine without an oracle lists everything here.
        public var native: [String]
        public var extra: EngineObject

        public init(protocol: String, version: String, capabilities: [String] = [], ported: [String] = [],
                    native: [String] = [], extra: EngineObject = [:]) {
            self.protocol = `protocol`
            self.version = version
            self.capabilities = capabilities
            self.ported = ported
            self.native = native
            self.extra = extra
        }

        /// The `data` of `engine_info`.
        public var data: EngineObject {
            func list(_ items: [String]) -> EngineValue { .array(items.map { .string($0) }) }
            var native = native
            if !ported.contains("engine_info"), !native.contains("engine_info") { native.insert("engine_info", at: 0) }
            var object: EngineObject = [
                "contract": .string(EngineInfo.contract), "protocol": .string(`protocol`), "engine": "swift",
                "version": .string(version), "capabilities": list(capabilities), "ported": list(ported), "native": list(native)
            ]
            for (key, value) in extra where object[key] == nil { object[key] = value }
            return object
        }
    }

    public typealias Handler = @Sendable (EngineRequest) async throws -> Reply

    public let info: Info
    private let handler: Handler
    private let infoData: EngineValue
    private let methods: Set<String>

    /// `info.ported` and `info.native` must not share a method (§4).
    public init(info: Info, handler: @escaping Handler) {
        precondition(Set(info.ported).isDisjoint(with: info.native), "ported and native share a method")
        self.info = info
        self.handler = handler
        infoData = .object(info.data)
        methods = Set(info.ported + info.native + ["engine_info"])
    }

    /// One request in this process, without a stream (§1, in process): the same rules as the stream
    /// modes. Returns the compact envelope without a trailing newline. A blank request is
    /// `invalid_request`; encoded data may span lines, since nothing frames it.
    public func respond(_ request: Data) async -> Data {
        guard request.count <= EngineServer.maxMessageBytes else { return EngineServer.tooLarge.bytes }
        return await answer(request).bytes
    }

    // MARK: Answering

    /// The envelope of one response, with `data` as bytes so encoded data is spliced as it is.
    struct Response {
        enum Body {
            case data(Data)
            case error(EngineObject)
        }

        let id: EngineValue
        let body: Body

        var bytes: Data {
            var out = [UInt8]()
            out.append(contentsOf: #"{"id":"#.utf8)
            EngineValue.write(id, into: &out)
            switch body {
            case .data(let data):
                out.append(contentsOf: #","ok":true,"data":"#.utf8)
                out.append(contentsOf: data)
            case .error(let error):
                out.append(contentsOf: #","ok":false,"error":"#.utf8)
                EngineValue.write(.object(error), into: &out)
            }
            out.append(0x7D)
            return Data(out)
        }

        var hasLineBreak: Bool {
            if case .data(let data) = body { return data.contains(0x0A) || data.contains(0x0D) }
            return false
        }

        static func error(_ id: EngineValue, _ code: String, _ message: String) -> Response {
            Response(id: id, body: .error(EngineServer.errorObject(code, message)))
        }
    }

    static func errorObject(_ code: String, _ message: String) -> EngineObject {
        ["code": .string(code), "message": .string(message)]
    }

    static let tooLarge = Response.error(.null, "request_too_large", "Request exceeds 1 MiB.")

    /// Reads one request and answers it. With `admitted == false` a readable request gets
    /// `engine_busy` without running (§6.5).
    func answer(_ payload: Data, admitted: Bool = true) async -> Response {
        guard let parsed = try? EngineValue(parsing: payload) else {
            return .error(.null, "invalid_request", "Expected valid UTF-8 JSON.")
        }
        guard case .object(let object) = parsed else {
            return .error(.null, "invalid_request", "Expected a request object.")
        }
        // The id goes back as it came (§2.1): the reader keeps numbers as their text.
        let id = object["id"] ?? .null
        guard EngineID(id) != nil else {
            return .error(.null, "invalid_request", "Expected an integer, string or null id.")
        }
        guard case .string(let method)? = object["method"] else {
            return .error(id, "invalid_request", "Expected a string method.")
        }
        let params: EngineObject
        switch object["params"] {
        case nil: params = [:]
        case .object(let given)?: params = given
        default: return .error(id, "invalid_params", "Expected a params object.")
        }
        if method == "engine_info" {
            guard params.isEmpty else { return .error(id, "invalid_params", "This method accepts an empty params object.") }
            return Response(id: id, body: .data(infoData.jsonData))
        }
        guard methods.contains(method) else {
            return .error(id, "unknown_method", "This engine has no method \(method).")
        }
        guard admitted else {
            var busy = EngineServer.errorObject("engine_busy", "The engine is busy; send it again later.")
            busy["retryable"] = true
            return Response(id: id, body: .error(busy))
        }
        let request = EngineRequest(method: method, params: params, idempotencyKey: object["idempotency_key"]?.stringValue)
        do {
            switch try await handler(request) {
            case .value(let value):
                return Response(id: id, body: .data(value.jsonData))
            case .encoded(let data):
                guard (try? EngineJSONParser.parse(data)) != nil else {
                    return .error(id, "internal_error", "The engine wrote invalid data.")
                }
                return Response(id: id, body: .data(data))
            }
        } catch let error as EngineRPCError {
            return Response(id: id, body: .error(error.object))
        } catch {
            // No trace in the message (§7): it may carry paths of the person.
            return .error(id, "internal_error", "The engine failed.")
        }
    }
}
