import Darwin
import Foundation

/// The app side of nu9ve-lights-v1: the client of the agent's `suite` engine for the suite's lights (§8).
///
/// The agent is the only owner of the bridges: an app never talks to one itself. It finds the agent by
/// the engine registry (`engines/suite.json`, nu9ve-registry-v1), checks that its record is alive and has
/// `lights_v1`, and sends one frame per connection (4 bytes big-endian plus JSON). Without the agent, or
/// with one before 0.4.0, `isAvailable` is false and the app shows no Lights.
///
/// Every call blocks on a background queue, never on the caller's actor. `watch()` follows the changes with
/// `lights_events`, which waits in the agent up to 20 s: no timer runs while the lights do not change.
public final class LightsClient: Sendable {
    public static let capability = "lights_v1"
    public static let maxFrame = 1 << 20

    /// The registry folder (nu9ve-registry-v1 §1).
    public let engines: URL
    /// How long a call waits for the agent, beyond what `lights_events` itself waits.
    public let timeout: Duration

    public init(engines: URL, timeout: Duration = .seconds(5)) {
        self.engines = engines; self.timeout = timeout
    }

    /// `NU9VE_ENGINES_DIR` (absolute) or `~/Library/Application Support/nu9ve/engines`. Nil with `NU9VE_AGENT_DIR` and
    /// no `NU9VE_ENGINES_DIR`: a QA agent, and whatever runs with it, never sees the person's (registry §1).
    public static func enginesFolder(environment: [String: String] = ProcessInfo.processInfo.environment,
                                     home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        if let over = environment["NU9VE_ENGINES_DIR"] {
            return over.hasPrefix("/") ? URL(fileURLWithPath: over, isDirectory: true) : nil
        }
        guard environment["NU9VE_AGENT_DIR"] == nil else { return nil }
        return home.appendingPathComponent("Library/Application Support/nu9ve/engines", isDirectory: true)
    }

    /// A client for the agent of this machine, or `nil` without a registry folder.
    public static func standard() -> LightsClient? { enginesFolder().map { LightsClient(engines: $0) } }

    // MARK: the agent's record

    struct Record: Sendable { let socket: String, capabilities: [String] }

    /// The `suite` record, if it is alive now (registry §4): checked on every call.
    func record() -> Record? {
        let url = engines.appendingPathComponent("suite.json")
        guard let data = try? Data(contentsOf: url), data.count <= 16 * 1024,
              let v = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              v["contract"] as? String == "nu9ve-registry/1", v["app"] as? String == "suite",
              let pid = (v["pid"] as? NSNumber)?.int32Value, pid > 0,
              let start = (v["process_start_us"] as? NSNumber)?.int64Value,
              let transport = v["transport"] as? [String: Any], transport["kind"] as? String == "unix",
              let path = transport["path"] as? String, path.hasPrefix("/"),
              let capabilities = v["capabilities"] as? [String] else { return nil }
        guard Self.alive(pid: pid, startUS: start) else { return nil }
        return Record(socket: path, capabilities: capabilities)
    }

    /// The agent is there, alive, and serves lights.
    public var isAvailable: Bool { record()?.capabilities.contains(Self.capability) ?? false }

    static func alive(pid: Int32, startUS: Int64) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        let start = Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)
        return info.pbi_uid == getuid() && start == startUS
    }

    // MARK: methods (§8)

    public func inventory() async throws -> LightsInventory {
        try await call("lights", [:], as: LightsInventory.self)
    }

    /// What the app sees in a profile: favorites, its own, the suite's chosen and the rest (§5).
    public func looks(app: String, profileID: String? = nil) async throws -> LightsView {
        var p: [String: Any] = ["app": app]
        if let profileID { p["profile_id"] = profileID }
        return try await call("lights_looks", p, as: LightsView.self)
    }

    /// Puts a look of the app's view. With `hold`, it is temporary: `release(hold:)` gives back what was there.
    public func setLook(_ look: String, app: String, profileID: String? = nil, transition: LightsTransition? = nil,
                        hold: String? = nil) async throws -> LightsResult {
        var p: [String: Any] = ["app": app, "look": look]
        if let profileID { p["profile_id"] = profileID }
        if let transition { p["transition"] = transition.json }
        if let hold { p["hold"] = hold }
        return try await call("lights_look_set", p, as: LightsResult.self)
    }

    /// Recalls a scene of a bridge by its id (`hue:scene:…`).
    public func recall(scene: String, app: String? = nil, transition: LightsTransition? = nil,
                       hold: String? = nil) async throws -> LightsResult {
        var p: [String: Any] = ["scene": scene]
        if let app { p["app"] = app }
        if let transition { p["transition"] = transition.json }
        if let hold { p["hold"] = hold }
        return try await call("lights_look_set", p, as: LightsResult.self)
    }

    /// One fixture, room, zone or suite group to one state.
    public func set(_ target: String, _ state: LightState, app: String? = nil, transition: LightsTransition? = nil,
                    hold: String? = nil) async throws -> LightsResult {
        var p: [String: Any] = ["target": target, "state": state.json]
        if let app { p["app"] = app }
        if let transition { p["transition"] = transition.json }
        if let hold { p["hold"] = hold }
        return try await call("lights_set", p, as: LightsResult.self)
    }

    /// Releases a hold (§6). Without a transition, «Lenta».
    public func release(hold: String, transition: LightsTransition? = nil) async throws -> LightsRelease {
        var p: [String: Any] = ["hold": hold]
        if let transition { p["transition"] = transition.json }
        return try await call("lights_look_release", p, as: LightsRelease.self)
    }

    /// Pairs a Hue bridge the agent found; the person pressed its button. `link_button` means not yet.
    public func pair(bridge: String) async throws {
        _ = try await raw("lights_pair", ["bridge": bridge])
    }

    /// A layer's file as it is (JSON), or `nil` when there is none; `problem` when it is not valid.
    public func library(_ layer: LightsLayer) async throws -> (document: Data?, problem: String?) {
        let out = try await raw("lights_library", layer.params)
        let document = (out["document"]).flatMap { $0 is NSNull ? nil : try? JSONSerialization.data(withJSONObject: $0) }
        return (document, out["problem"] as? String)
    }

    /// Writes a layer's whole file through the agent, its only writer (§5). `document` is its JSON.
    public func writeLibrary(_ layer: LightsLayer, document: Data) async throws {
        guard let object = try? JSONSerialization.jsonObject(with: document) as? [String: Any] else {
            throw LightsError(code: "invalid_params", message: "document no es un objeto JSON.")
        }
        var p = layer.params
        p["document"] = object
        _ = try await raw("lights_library_write", p)
    }

    /// `lights_group_set` (§5.1): creates a group of the suite (`suite:group:<name>`, members of any brand) or
    /// replaces the one with `id` where it is. `true` when it was created.
    @discardableResult
    public func setGroup(id: String, title: String, members: [String]) async throws -> Bool {
        let r = try await raw("lights_group_set", ["group": ["id": id, "title": title, "members": members]])
        return r["created"] as? Bool ?? false
    }

    /// `lights_group_delete` (§5.1): `in_use`, with the looks that name it, if any look does.
    public func deleteGroup(_ id: String) async throws {
        _ = try await raw("lights_group_delete", ["group": id])
    }

    /// `lights_groups_order` (§5.1): every group of the suite, once, in the new order.
    public func orderGroups(_ ids: [String]) async throws {
        _ = try await raw("lights_groups_order", ["order": ids])
    }

    /// The hold the agent takes while this machine records (§6.1): no app can take or release it.
    public static let recordingHold = "suite:recording"

    /// The events after `after`, waiting up to `wait` in the agent (at most 20 s).
    public func events(after: UInt64, wait: Duration = .seconds(15)) async throws -> LightsEvents {
        let ms = min(20_000, max(0, Int(wait.components.seconds * 1000 + wait.components.attoseconds / 1_000_000_000_000_000)))
        return try await call("lights_events", ["after": after, "wait_ms": ms], as: LightsEvents.self,
                              extra: wait)
    }

    /// Follows the lights: the inventory first, then each batch of events; again the inventory after a
    /// `reset` or an `inventory` event. Without the agent it yields `.unavailable` and looks again every
    /// `retry`. The stream ends when the task that reads it is cancelled.
    public func watch(retry: Duration = .seconds(2)) -> AsyncStream<LightsUpdate> {
        AsyncStream { continuation in
            let task = Task { [self] in
                var revision: UInt64?
                while !Task.isCancelled {
                    do {
                        guard let after = revision else {
                            let inventory = try await self.inventory()
                            revision = inventory.revision
                            continuation.yield(.inventory(inventory))
                            continue
                        }
                        let batch = try await self.events(after: after)
                        if batch.reset || batch.events.contains(where: { $0.type == "inventory" || $0.type == "library" }) {
                            revision = nil
                            if !batch.reset { continuation.yield(.events(batch.events)) }
                            continue
                        }
                        revision = batch.revision
                        if !batch.events.isEmpty { continuation.yield(.events(batch.events)) }
                    } catch {
                        revision = nil
                        continuation.yield(.unavailable(error as? LightsError))
                        try? await Task.sleep(for: retry)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: transport

    func call<T: Decodable & Sendable>(_ method: String, _ params: [String: Any], as type: T.Type,
                                       extra: Duration = .zero) async throws -> T {
        let data = try await rawData(method, params, extra: extra)
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw LightsError(code: "invalid_response", message: "\(method): \(error)")
        }
    }

    func raw(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let data = try await rawData(method, params, extra: .zero)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// The `data` of the reply as JSON bytes, or the engine's error.
    func rawData(_ method: String, _ params: [String: Any], extra: Duration) async throws -> Data {
        guard let record = record() else {
            throw LightsError(code: "engine_unavailable", message: "El agente no está corriendo.")
        }
        guard record.capabilities.contains(Self.capability) else {
            throw LightsError(code: "not_supported", message: "Este agente no sirve luces (lights_v1).")
        }
        let id = "nu9ve-" + UUID().uuidString.lowercased()
        let envelope: [String: Any] = ["id": id, "method": method, "params": params]
        guard let request = try? JSONSerialization.data(withJSONObject: envelope), request.count <= Self.maxFrame else {
            throw LightsError(code: "request_too_large", message: "La petición no cabe en un marco.")
        }
        let seconds = Double((timeout + extra).components.seconds)
        let reply: Data = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try Self.exchange(path: record.socket, request: request, seconds: seconds)) } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        guard let v = try? JSONSerialization.jsonObject(with: reply) as? [String: Any], v["id"] as? String == id else {
            throw LightsError(code: "connection_lost", message: "El agente respondió otra cosa.")
        }
        if v["ok"] as? Bool == true, let data = v["data"], let bytes = try? JSONSerialization.data(withJSONObject: data, options: [.fragmentsAllowed]) {
            return bytes
        }
        let e = v["error"] as? [String: Any] ?? [:]
        throw LightsError(code: e["code"] as? String ?? "invalid_response", message: e["message"] as? String ?? "")
    }

    /// One frame out and one back, on a socket of this user only (registry §3).
    static func exchange(path: String, request: Data, seconds: Double) throws -> Data {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw LightsError(code: "unsafe_endpoint", message: "El socket del agente no es un socket privado de este usuario.")
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw LightsError(code: "engine_unavailable", message: "Sin socket.") }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: Int(seconds), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw LightsError(code: "engine_unavailable", message: "La ruta del socket es demasiado larga.")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
        }
        guard connected else { throw LightsError(code: "engine_unavailable", message: "El agente no contesta.") }
        var uid = uid_t(), gid = gid_t()
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            throw LightsError(code: "peer_user", message: "El agente corre como otro usuario.")
        }
        let n = UInt32(request.count)
        let frame = Data([UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)]) + request
        try frame.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let w = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if w < 0, errno == EINTR { continue }
                guard w > 0 else { throw LightsError(code: "connection_lost", message: "No se pudo escribir al agente.") }
                offset += w
            }
        }
        func read(_ count: Int) throws -> Data {
            var out = Data(count: count)
            var got = 0
            try out.withUnsafeMutableBytes { raw in
                while got < count {
                    let r = recv(fd, raw.baseAddress!.advanced(by: got), count - got, 0)
                    if r < 0, errno == EINTR { continue }
                    if r < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                        throw LightsError(code: "timeout", message: "El agente no respondió a tiempo.")
                    }
                    guard r > 0 else { throw LightsError(code: "connection_lost", message: "Se cerró la conexión con el agente.") }
                    got += r
                }
            }
            return out
        }
        let header = try read(4)
        let size = header.reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= maxFrame else { throw LightsError(code: "connection_lost", message: "Marco de tamaño inválido.") }
        return try read(size)
    }
}

/// An error of the contract (§8) or of the transport (`engine_unavailable`, `timeout`…).
public struct LightsError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: String, message: String
    public init(code: String, message: String) { self.code = code; self.message = message }
    public var description: String { "\(code): \(message)" }
}

/// What `watch()` yields.
public enum LightsUpdate: Sendable {
    case inventory(LightsInventory)
    case events([LightsEvent])
    case unavailable(LightsError?)
}

/// A transition by id (`cut`, `fast`, `slow`, or one the app sees) or in milliseconds.
public enum LightsTransition: Sendable, Equatable {
    case id(String)
    case milliseconds(Int)
    public static let cut = LightsTransition.id("cut"), fast = LightsTransition.id("fast"), slow = LightsTransition.id("slow")
    var json: Any {
        switch self {
        case .id(let s): s
        case .milliseconds(let ms): ms
        }
    }
}

/// A layer of the library (§5).
public enum LightsLayer: Sendable, Equatable {
    case suite
    case app(String)
    case profile(String, app: String)
    var params: [String: Any] {
        switch self {
        case .suite: ["layer": "suite"]
        case .app(let a): ["layer": "app", "app": a]
        case .profile(let p, let a): ["layer": "profile", "app": a, "profile_id": p]
        }
    }
}
