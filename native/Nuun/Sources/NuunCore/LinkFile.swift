import CryptoKit
import Darwin
import Foundation
import Nu9veAgentLink

// Looking at a file another Mac offers, without copying it (nu9ve-link-v1 §5–§6): the app asks its own agent's link
// socket for a range and gets the bytes as they arrive. Only for looking: what enters the archive is always read,
// written and verified by the engine (transfer.rs).

/// A file of an offer of another Mac.
public struct LinkFile: Sendable, Equatable, Hashable {
    public let device: String
    public let offerID: String
    /// As the offer names it.
    public let path: String
    public let bytes: Int64
    public init(device: String, offerID: String, path: String, bytes: Int64) {
        self.device = device; self.offerID = offerID; self.path = path; self.bytes = bytes
    }
}

/// One range being read. It blocks the thread that runs it; `cancel()`, from any other, cuts it at once.
public final class LinkRead: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool { lock.withLock { cancelled } }

    public func cancel() {
        lock.withLock {
            cancelled = true
            if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        }
    }

    /// `length` bytes of `file` from `offset`, handed to `sink` as they arrive. Returns the sender's SHA-256 of the
    /// whole file when the range reaches its end (§5), which makes the sender read all of it: ask for the end apart.
    @discardableResult
    public func run(socket path: String, file: LinkFile, offset: Int64, length: Int64, seconds: Int = 30,
                    sink: (Data) -> Void) throws -> String? {
        let fd = try Self.connect(path, seconds: seconds)
        let live = lock.withLock { () -> Bool in
            guard !cancelled else { return false }
            self.fd = fd
            return true
        }
        defer { lock.withLock { self.fd = -1; close(fd) } }
        guard live else { throw AgentLinkError(code: "cancelled", message: "") }
        let request = try JSONSerialization.data(withJSONObject: ["v": 1, "device": file.device, "offer_id": file.offerID,
                                                                  "path": file.path, "offset": offset, "length": length])
        let size = UInt32(request.count).bigEndian
        try Self.write(fd, withUnsafeBytes(of: size) { Data($0) } + request)
        let header = try Self.frame(fd)
        guard (header["bytes"] as? NSNumber)?.int64Value == file.bytes, (header["length"] as? NSNumber)?.int64Value == length else {
            throw AgentLinkError(code: "changed", message: "")
        }
        var left = length
        while left > 0 {
            let part = try Self.read(fd, upTo: Int(min(left, 256 * 1024)))
            left -= Int64(part.count)
            sink(part)
        }
        return try Self.frame(fd)["sha256"] as? String
    }

    private static func connect(_ path: String, seconds: Int) throws -> Int32 {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw AgentLinkError(code: "unsafe_endpoint", message: "")
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw AgentLinkError(code: "no_agent", message: "") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentLinkError(code: "no_agent", message: "") }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
        }
        var uid = uid_t(), gid = gid_t()
        guard connected, getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
            close(fd)
            throw AgentLinkError(code: "no_agent", message: "")
        }
        return fd
    }

    private static func write(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw AgentLinkError(code: "interrupted", message: "") }
                sent += n
            }
        }
    }

    /// Whatever has arrived, up to `count` bytes; never empty.
    private static func read(_ fd: Int32, upTo count: Int) throws -> Data {
        var out = Data(count: count)
        while true {
            let n = out.withUnsafeMutableBytes { recv(fd, $0.baseAddress!, count, 0) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { throw AgentLinkError(code: "interrupted", message: "") }
            return n == count ? out : out.prefix(n)
        }
    }

    private static func exactly(_ fd: Int32, _ count: Int) throws -> Data {
        var out = Data()
        while out.count < count { out.append(try read(fd, upTo: count - out.count)) }
        return out
    }

    /// The `data` of one frame of the reply, or the error it carries.
    private static func frame(_ fd: Int32) throws -> [String: Any] {
        let size = try exactly(fd, 4).reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size <= AgentLink.maxFrame,
              let value = try JSONSerialization.jsonObject(with: exactly(fd, size)) as? [String: Any] else {
            throw AgentLinkError(code: "interrupted", message: "")
        }
        if value["ok"] as? Bool == true { return value["data"] as? [String: Any] ?? [:] }
        let error = value["error"] as? [String: Any]
        throw AgentLinkError(code: error?["code"] as? String ?? "read_failed", message: error?["message"] as? String ?? "")
    }
}

public enum LinkFiles {
    /// Where the agent hands over the bytes: its `engine_info.link.socket`.
    public static func socket(_ link: AgentLink?) async throws -> String {
        guard let link else { throw AgentLinkError(code: "no_agent", message: "") }
        let info = try JSONValue.parse(await link.call("engine_info", params: [:], capability: "link_v1", timeout: .seconds(10)))
        let path = info["link"]["socket"].string
        guard path.hasPrefix("/") else { throw AgentLinkError(code: "no_agent", message: "") }
        return path
    }

    /// A whole small file, compared with the sender's SHA-256.
    public static func small(_ link: AgentLink?, _ file: LinkFile, limit: Int64 = 2 << 20) async throws -> Data {
        guard file.bytes > 0, file.bytes <= limit else { throw AgentLinkError(code: "too_large", message: "") }
        let socket = try await socket(link)
        let read = LinkRead()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        var data = Data()
                        let sha = try read.run(socket: socket, file: file, offset: 0, length: file.bytes) { data.append($0) }
                        guard sha == SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() else {
                            throw AgentLinkError(code: "changed", message: "")
                        }
                        return data
                    })
                }
            }
        } onCancel: { read.cancel() }
    }
}
