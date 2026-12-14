import Foundation
import Synchronization

// The transports of `EngineServer` (nu9ve-engine-v1 §1, §8, §9): lines and frames on a pair of
// file handles, and one frame per connection on a Unix socket. Blocking reads and writes run on a
// dispatch queue of their own, never on the threads of Swift concurrency.

extension EngineServer {
    /// Serves NDJSON until EOF (§1, lines): one request per line, one compact line per response, in
    /// order. A blank line has no response. A line over 1 MiB is answered `request_too_large` and
    /// discarded up to its newline with bounded memory. Ends normally at EOF (the client closed stdin,
    /// §8) and when the output closes (EPIPE), without SIGPIPE.
    public func serveLines(input: FileHandle, output: FileHandle) async throws {
        let stream = ByteStream(input: input.fileDescriptor, output: output.fileDescriptor)
        while true {
            let response: Response
            switch try await stream.readLine(limit: EngineServer.maxMessageBytes) {
            case .end:
                return
            case .tooLarge:
                response = EngineServer.tooLarge
            case .line(let line):
                if line.allSatisfy({ [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D].contains($0) }) { continue }
                let answered = await answer(line)
                response = answered.hasLineBreak
                    ? .error(answered.id, "internal_error", "Expected single-line response data.")
                    : answered
            }
            guard try await stream.write(response.bytes + [0x0A]) else { return }
        }
    }

    /// Serves frames until EOF (§1, frames): four bytes of big-endian length and the UTF-8 JSON, in
    /// both directions. A length of 0 or over 1 MiB is answered `request_too_large` and its body is
    /// drained; a response over 1 MiB goes out as `response_too_large`. Ends like `serveLines`.
    public func serveFrames(input: FileHandle, output: FileHandle) async throws {
        let stream = ByteStream(input: input.fileDescriptor, output: output.fileDescriptor)
        while try await serveFrame(stream) {}
    }

    /// `serve` on stdin and stdout in the mode the app publishes (registry §10.3).
    public func serve(_ mode: Mode) async throws {
        switch mode {
        case .lines: try await serveLines(input: .standardInput, output: .standardOutput)
        case .frames: try await serveFrames(input: .standardInput, output: .standardOutput)
        }
    }

    /// Reads and answers one frame. False at EOF or when the output closed.
    func serveFrame(_ stream: ByteStream, admitted: Bool = true) async throws -> Bool {
        guard let header = try await stream.read(exactly: 4) else { return false }
        let size = header.reduce(0) { $0 << 8 | Int($1) }
        if size == 0 || size > EngineServer.maxMessageBytes {
            let response = size == 0 ? Response.error(.null, "request_too_large", "Frame must not be empty.") : EngineServer.tooLarge
            guard try await stream.write(EngineServer.frame(response)) else { return false }
            return try await stream.skip(size)
        }
        guard let payload = try await stream.read(exactly: size) else { return false }
        return try await stream.write(EngineServer.frame(await answer(payload, admitted: admitted)))
    }

    /// The frame of a response. One over 1 MiB becomes `response_too_large`, with the request's id
    /// when that still fits (an id can fill nearly a whole frame).
    static func frame(_ response: Response) -> Data {
        var bytes = response.bytes
        if bytes.count > maxMessageBytes {
            bytes = Response.error(response.id, "response_too_large", "Response exceeds 1 MiB.").bytes
            if bytes.count > maxMessageBytes {
                bytes = Response.error(.null, "response_too_large", "Response exceeds 1 MiB.").bytes
            }
        }
        let size = UInt32(bytes.count)
        return Data([UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)]) + bytes
    }

    /// Listens on a Unix socket and answers one frame per connection (§1, §9; registry §3): the
    /// shape of a live engine registered in `engines/`. The socket's folder is created if missing and
    /// must be this user's with no group or other permissions (`0700`); the socket is `0600`. Each
    /// connection is checked with `getpeereid` and closed if it is another user's, and has `ioTimeout`
    /// for each read and write. Requests on different connections run at the same time, up to
    /// `maxConnections`; one more is answered `engine_busy` without running (§6.5). A stale socket of
    /// this user at `path` is replaced; a live one, or a file that is not a socket, is `pathInUse`.
    public func listen(socket path: URL, maxConnections: Int = 16, ioTimeout: Duration = .seconds(2))
        throws(EngineSocketError) -> EngineSocketListener {
        try EngineSocketListener(server: self, path: path.path, maxConnections: maxConnections, ioTimeout: ioTimeout)
    }
}

/// Why a socket could not be served.
public enum EngineSocketError: Error, Sendable, Equatable {
    /// Not absolute, or longer than `sockaddr_un` allows (103 bytes on macOS).
    case badPath
    /// The folder is not this user's, or group or others have permissions on it.
    case unsafeFolder
    /// An engine answers there, or there is a file that is not a socket of this user.
    case pathInUse
    /// A system call failed, with its `errno`.
    case system(call: String, errno: Int32)
}

/// A Unix socket being served. `stop()` closes it and removes the socket file, if it is still this
/// one. Stopping does not wait for the requests already admitted.
public final class EngineSocketListener: Sendable {
    public let path: String
    private let source: any DispatchSourceRead
    private let stopped = Mutex(false)

    fileprivate init(server: EngineServer, path: String, maxConnections: Int, ioTimeout: Duration) throws(EngineSocketError) {
        self.path = path
        let address = try Self.address(path)
        try Self.privateFolder((path as NSString).deletingLastPathComponent)
        try Self.clear(path, address: address)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .system(call: "socket", errno: errno) }
        func fail(_ call: String) -> EngineSocketError {
            let error = EngineSocketError.system(call: call, errno: errno)
            Darwin.close(descriptor)
            return error
        }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        guard Self.withAddress(address, { bind(descriptor, $0, $1) }) == 0 else { throw fail("bind") }
        // The folder is 0700, so nobody else reaches the socket before its own mode is set.
        guard chmod(path, 0o600) == 0, Darwin.listen(descriptor, 64) == 0 else {
            let error = fail("listen")
            unlink(path)
            throw error
        }
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var identity = stat()
        lstat(path, &identity)
        let queue = DispatchQueue(label: "nu9ve.engine.socket")
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        let admission = Admission(limit: maxConnections)
        source.setEventHandler {
            while true {
                let connection = accept(descriptor, nil, nil)
                guard connection >= 0 else { return }
                Self.serve(connection, server: server, admission: admission, ioTimeout: ioTimeout)
            }
        }
        source.setCancelHandler {
            Darwin.close(descriptor)
            var now = stat()
            if lstat(path, &now) == 0, now.st_dev == identity.st_dev, now.st_ino == identity.st_ino { unlink(path) }
        }
        source.resume()
    }

    deinit { stop() }

    public func stop() {
        guard stopped.withLock({ stopped in defer { stopped = true }; return !stopped }) else { return }
        source.cancel()
    }

    private static func serve(_ connection: Int32, server: EngineServer, admission: Admission, ioTimeout: Duration) {
        // An accepted socket inherits O_NONBLOCK from the listener on macOS: it reads with a timeout instead.
        _ = fcntl(connection, F_SETFL, fcntl(connection, F_GETFL) & ~O_NONBLOCK)
        _ = fcntl(connection, F_SETFD, FD_CLOEXEC)
        var uid = uid_t(), gid = gid_t()
        guard getpeereid(connection, &uid, &gid) == 0, uid == geteuid() else {
            Darwin.close(connection)
            return
        }
        var one: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let (seconds, attoseconds) = ioTimeout.components
        var timeout = timeval(tv_sec: Int(seconds), tv_usec: Int32(attoseconds / 1_000_000_000_000))
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let admitted = admission.enter()
        Task {
            _ = try? await server.serveFrame(EngineServer.ByteStream(input: connection, output: connection), admitted: admitted)
            Darwin.close(connection)
            admission.leave()
        }
    }

    // MARK: The socket's path

    private static func address(_ path: String) throws(EngineSocketError) -> sockaddr_un {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard path.hasPrefix("/"), bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw .badPath }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return address
    }

    private static func withAddress<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// Creates the folder `0700` if missing; an existing one must be this user's, with no group or other permissions.
    private static func privateFolder(_ folder: String) throws(EngineSocketError) {
        var info = stat()
        if lstat(folder, &info) != 0 {
            guard errno == ENOENT else { throw .system(call: "lstat", errno: errno) }
            do {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                throw .system(call: "mkdir", errno: EACCES)
            }
            guard lstat(folder, &info) == 0 else { throw .system(call: "lstat", errno: errno) }
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else { throw .unsafeFolder }
    }

    /// Removes a stale socket of this user at `path`. A socket that still accepts is another engine.
    private static func clear(_ path: String, address: sockaddr_un) throws(EngineSocketError) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw .pathInUse }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw .system(call: "socket", errno: errno) }
        defer { Darwin.close(probe) }
        if withAddress(address, { connect(probe, $0, $1) }) == 0 { throw .pathInUse }
        guard unlink(path) == 0 else { throw .system(call: "unlink", errno: errno) }
    }
}

/// The connections open on one listener, shared with their tasks.
private final class Admission: Sendable {
    private let open = Mutex(0)
    let limit: Int

    init(limit: Int) { self.limit = limit }

    /// Counts one more; false when that passes the limit (it still counts until `leave`).
    func enter() -> Bool { open.withLock { open in open += 1; return open <= limit } }
    func leave() { open.withLock { $0 -= 1 } }
}

// MARK: - Bytes

extension EngineServer {
    /// Reads and writes one pair of descriptors. Used by one task at a time; the blocking calls run
    /// on its own serial queue.
    final class ByteStream: @unchecked Sendable {
        enum Line {
            case line(Data)
            case tooLarge
            case end
        }

        private let input: Int32
        private let output: Int32
        private let queue = DispatchQueue(label: "nu9ve.engine.server.io")
        /// Read and not yet taken: `buffer[start...]`.
        private var buffer: [UInt8] = []
        private var start = 0

        init(input: Int32, output: Int32) {
            self.input = input
            self.output = output
            // A write to a closed pipe or socket fails with EPIPE instead of killing the process.
            _ = fcntl(output, F_SETNOSIGPIPE, 1)
        }

        private var available: Int { buffer.count - start }

        /// Appends the next chunk. False at EOF (or a connection reset).
        private func fill() async throws -> Bool {
            if start == buffer.count {
                buffer.removeAll(keepingCapacity: true)
                start = 0
            }
            let input = input
            let (chunk, failure): ([UInt8]?, Int32) = await withCheckedContinuation { continuation in
                queue.async {
                    let size = 1 << 16
                    var bytes = [UInt8](repeating: 0, count: size)
                    while true {
                        let count = Darwin.read(input, &bytes, size)
                        if count >= 0 {
                            bytes.removeSubrange(count...)
                            return continuation.resume(returning: (bytes, 0))
                        }
                        if errno != EINTR { return continuation.resume(returning: (nil, errno)) }
                    }
                }
            }
            guard let chunk else {
                if failure == ECONNRESET { return false }
                throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
            }
            buffer.append(contentsOf: chunk)
            return !chunk.isEmpty
        }

        /// The next line without its newline, `tooLarge` once a line passed `limit` (the rest of it
        /// discarded), or `end` at EOF. A last line without a newline is still a line.
        func readLine(limit: Int) async throws -> Line {
            var line = Data()
            var tooLarge = false
            while true {
                if let newline = buffer[start...].firstIndex(of: 0x0A) {
                    if !tooLarge { line.append(contentsOf: buffer[start..<newline]) }
                    start = newline + 1
                    return tooLarge || line.count > limit ? .tooLarge : .line(line)
                }
                if !tooLarge {
                    line.append(contentsOf: buffer[start...])
                    if line.count > limit { tooLarge = true; line = Data() }
                }
                start = buffer.count
                guard try await fill() else {
                    if tooLarge { return .tooLarge }
                    return line.isEmpty ? .end : .line(line)
                }
            }
        }

        /// Exactly `count` bytes, or nil at EOF before them.
        func read(exactly count: Int) async throws -> Data? {
            while available < count {
                guard try await fill() else { return nil }
            }
            defer { start += count }
            return Data(buffer[start..<start + count])
        }

        /// Discards `count` bytes with bounded memory. False at EOF before them.
        func skip(_ count: Int) async throws -> Bool {
            var left = count
            while true {
                let taken = min(left, available)
                start += taken
                left -= taken
                if left == 0 { return true }
                guard try await fill() else { return false }
            }
        }

        /// Writes all of `data`. False when the reader is gone (EPIPE): the session ends without noise (§8).
        func write(_ data: Data) async throws -> Bool {
            let output = output
            let failure: Int32 = await withCheckedContinuation { continuation in
                queue.async {
                    data.withUnsafeBytes { raw in
                        var offset = 0
                        while offset < raw.count {
                            let written = Darwin.write(output, raw.baseAddress! + offset, raw.count - offset)
                            if written >= 0 { offset += written; continue }
                            if errno != EINTR { return continuation.resume(returning: errno) }
                        }
                        continuation.resume(returning: 0)
                    }
                }
            }
            if failure == 0 { return true }
            if failure == EPIPE || failure == ECONNRESET { return false }
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
    }
}
