import Darwin
import Foundation

/// A fake agent for the tests of an app with a controller (nu9ve-surface-v1): a Unix socket in
/// `<folder>/runtime/surface` that records the frames it gets and sends what the test asks. One client at
/// a time. It never opens CoreMIDI: the app's tests use it instead of the real agent and the controller.
///
/// Give it a short folder (`/tmp/<app>-<id>`): Unix socket paths end at 104 bytes.
public final class FakeAgent: @unchecked Sendable {
    public let path: String
    private let listener: Int32
    private let lock = NSLock()
    private var client: Int32 = -1
    private var frames: [[String: Any]] = []
    private var stopped = false
    private var ended = false

    /// `mode` is the socket's: anything but `0600` (or tighter) is a socket the client must not trust.
    public init(folder: URL, mode: mode_t = 0o600) throws {
        let runtime = folder.appendingPathComponent("runtime")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        path = runtime.appendingPathComponent("surface").path
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = Self.address(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(listener, 4) == 0 else {
            close(listener)
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        chmod(path, mode)
        Thread.detachNewThread { [self] in
            accept()
            lock.withLock { ended = true }
        }
    }

    private static func address(_ path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        return address
    }

    /// The only one that closes `listener` and the client's descriptor: closed by `stop()`, their numbers could
    /// already be another socket's when this thread uses them, and it would take that one's connections.
    private func accept() {
        defer { close(listener) }
        while true {
            let fd = Darwin.accept(listener, nil, nil)
            guard fd >= 0 else { return }
            let serving = lock.withLock { () -> Bool in
                if !stopped { client = fd }
                return !stopped
            }
            guard serving else { close(fd); return }
            var header = [UInt8](repeating: 0, count: 4)
            while recv(fd, &header, 4, MSG_WAITALL) == 4 {
                let size = header.reduce(0) { $0 << 8 | Int($1) }
                var payload = [UInt8](repeating: 0, count: size)
                guard recv(fd, &payload, size, MSG_WAITALL) == size else { break }
                if let m = try? JSONSerialization.jsonObject(with: Data(payload)) as? [String: Any] { lock.withLock { frames.append(m) } }
            }
            lock.withLock { client = -1; close(fd) }
        }
    }

    /// Sends one frame to the connected client.
    public func send(_ message: [String: Any]) {
        guard let payload = try? JSONSerialization.data(withJSONObject: message) else { return }
        let n = payload.count
        let frame = [UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] + [UInt8](payload)
        lock.withLock {
            guard client >= 0 else { return }
            _ = frame.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
        }
    }

    /// Every frame received, in order.
    public var received: [[String: Any]] { lock.withLock { frames } }
    public func types() -> [String] { received.compactMap { $0["type"] as? String } }
    public func clear() { lock.withLock { frames = [] } }
    /// The accepting thread has ended (after `stop`).
    public var finished: Bool { lock.withLock { ended } }

    /// The agent goes away: its file is removed and its socket closes. On macOS closing a listening socket
    /// does not wake a thread blocked in `accept()`, and a test process left that way never exits (it stayed
    /// in state U on the M1, 2026-11-30, and an app's installer took it for the app): a connection of its own
    /// wakes it, and the thread ends and closes the socket.
    public func stop() {
        let first = lock.withLock { () -> Bool in
            defer { stopped = true }
            if !stopped, client >= 0 { shutdown(client, SHUT_RDWR) }
            return !stopped
        }
        guard first else { return }
        let wake = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = Self.address(path)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(wake, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(wake)
        unlink(path)
    }
}
