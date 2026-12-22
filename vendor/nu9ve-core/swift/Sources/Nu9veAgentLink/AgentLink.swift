import Darwin
import Foundation

/// The app's link to the agent's `suite` engine (nu9ve-agent-v1 §5): it finds the agent by the engine registry
/// (`engines/suite.json`, nu9ve-registry-v1), checks on every call that the record is alive and announces the
/// capability asked for, and sends one frame per connection (4 bytes big-endian plus JSON) on a socket of this
/// user only. A client of one capability (`Nu9veAccount` for `cloud_v1`) is built on it.
///
/// Every call blocks on a background queue, never on the caller's actor.
public struct AgentLink: Sendable {
    public static let maxFrame = 1 << 20

    /// The registry folder (nu9ve-registry-v1 §1).
    public let engines: URL

    public init(engines: URL) { self.engines = engines }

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

    /// The link to the agent of this machine, or `nil` without a registry folder.
    public static func standard() -> AgentLink? { enginesFolder().map { AgentLink(engines: $0) } }

    /// What the agent's record says, while its process lives.
    public struct Record: Sendable, Equatable {
        public let socket: String
        public let capabilities: [String]
        /// The agent's version (`app_version`), if the record has it.
        public let version: String?
    }

    /// The `suite` record, if it is alive now (registry §4).
    public func record() -> Record? {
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
        return Record(socket: path, capabilities: capabilities, version: v["app_version"] as? String)
    }

    /// The agent is there, alive, and announces `capability`.
    public func serves(_ capability: String) -> Bool { record()?.capabilities.contains(capability) ?? false }

    static func alive(pid: Int32, startUS: Int64) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        let start = Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)
        return info.pbi_uid == getuid() && start == startUS
    }

    /// The `data` of the reply to `method` as JSON bytes, or the agent's error as `AgentLinkError`. Without a
    /// live agent, `engine_unavailable`; when it does not announce `capability`, `not_supported`.
    public func call(_ method: String, params: [String: Any], capability: String, timeout: Duration) async throws -> Data {
        guard let record = record() else {
            throw AgentLinkError(code: "engine_unavailable", message: "El agente no está corriendo.")
        }
        guard record.capabilities.contains(capability) else {
            throw AgentLinkError(code: "not_supported", message: "Este agente no sirve \(capability).")
        }
        let id = "nu9ve-" + UUID().uuidString.lowercased()
        guard let request = try? JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params]),
              request.count <= Self.maxFrame else {
            throw AgentLinkError(code: "request_too_large", message: "La petición no cabe en un marco.")
        }
        let seconds = max(1, Int(timeout.components.seconds))
        let socket = record.socket
        let reply: Data = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do { continuation.resume(returning: try Self.exchange(path: socket, request: request, seconds: seconds)) } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        guard let v = try? JSONSerialization.jsonObject(with: reply) as? [String: Any], v["id"] as? String == id else {
            throw AgentLinkError(code: "connection_lost", message: "El agente respondió otra cosa.")
        }
        if v["ok"] as? Bool == true, let data = v["data"],
           let bytes = try? JSONSerialization.data(withJSONObject: data, options: [.fragmentsAllowed]) {
            return bytes
        }
        let e = v["error"] as? [String: Any] ?? [:]
        throw AgentLinkError(code: e["code"] as? String ?? "invalid_response", message: e["message"] as? String ?? "")
    }

    /// One frame out and one back, on a socket of this user only (registry §3).
    static func exchange(path: String, request: Data, seconds: Int) throws -> Data {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw AgentLinkError(code: "unsafe_endpoint", message: "El socket del agente no es un socket privado de este usuario.")
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentLinkError(code: "engine_unavailable", message: "Sin socket.") }
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw AgentLinkError(code: "engine_unavailable", message: "La ruta del socket es demasiado larga.")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
        }
        guard connected else { throw AgentLinkError(code: "engine_unavailable", message: "El agente no contesta.") }
        var uid = uid_t(), gid = gid_t()
        guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            throw AgentLinkError(code: "peer_user", message: "El agente corre como otro usuario.")
        }
        let n = UInt32(request.count)
        let frame = Data([UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)]) + request
        try frame.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let w = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if w < 0, errno == EINTR { continue }
                guard w > 0 else { throw AgentLinkError(code: "connection_lost", message: "No se pudo escribir al agente.") }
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
                        throw AgentLinkError(code: "timeout", message: "El agente no respondió a tiempo.")
                    }
                    guard r > 0 else { throw AgentLinkError(code: "connection_lost", message: "Se cerró la conexión con el agente.") }
                    got += r
                }
            }
            return out
        }
        let header = try read(4)
        let size = header.reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= maxFrame else { throw AgentLinkError(code: "connection_lost", message: "Marco de tamaño inválido.") }
        return try read(size)
    }
}

/// An error of the agent (its `code` and `message`) or of the link (`engine_unavailable`, `not_supported`,
/// `timeout`, `connection_lost`, `unsafe_endpoint`, `peer_user`, `request_too_large`, `invalid_response`).
public struct AgentLinkError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: String, message: String
    public init(code: String, message: String) { self.code = code; self.message = message }
    public var description: String { "\(code): \(message)" }
}
