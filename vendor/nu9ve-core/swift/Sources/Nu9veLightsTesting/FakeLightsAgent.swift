import Darwin
import Foundation

/// A fake agent for the tests of an app that shows the suite's lights (nu9ve-lights-v1 §8): the `suite`
/// engine's socket and its registry record in `<folder>/engines/suite.json`, answering one frame per
/// connection with what `answer` says for each method, and keeping every request it got. It never talks to
/// a bridge: the app's tests point `LightsClient(engines:)` at `engines` instead of the real agent.
///
/// Give it a short folder (`/tmp/<app>-<id>`): Unix socket paths end at 104 bytes. Its name differs from
/// `Nu9veSurfaceTesting.FakeAgent` so a test target can import both.
public final class FakeLightsAgent: @unchecked Sendable {
    public let folder: URL
    /// The folder to give `LightsClient(engines:)`.
    public let engines: URL
    /// The socket.
    public let path: String
    private let listener: Int32
    private let lock = NSLock()
    private var requests: [[String: Any]] = []
    private var stopped = false
    private let answer: @Sendable (_ method: String, _ params: [String: Any]) -> [String: Any]

    /// `answer` gives `["data": …]` or `["error": ["code": …, "message": …]]`. `capabilities` go in the
    /// record (without `lights_v1` the app must not show Lights); `startUS` other than this process's start
    /// makes a record of a process that is gone; `socketMode` other than `0600` is a socket the client must
    /// refuse. `folder` defaults to a new one under `/tmp`, and `stop()` removes it.
    public init(
        folder: URL? = nil,
        capabilities: [String] = ["devices_v1", "lights_v1"],
        startUS: Int64? = nil,
        socketMode: mode_t = 0o600,
        answer: @escaping @Sendable (_ method: String, _ params: [String: Any]) -> [String: Any]
    ) throws {
        self.folder = folder ?? URL(fileURLWithPath: "/tmp/nu9ve-lights-\(UUID().uuidString.prefix(8))", isDirectory: true)
        engines = self.folder.appendingPathComponent("engines")
        try FileManager.default.createDirectory(at: engines, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        path = self.folder.appendingPathComponent("suite.sock").path
        self.answer = answer
        guard path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) else {
            throw POSIXError(.ENAMETOOLONG)
        }
        unlink(path)
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = Self.address(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(listener, 8) == 0 else {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            close(listener)
            throw POSIXError(code)
        }
        chmod(path, socketMode)
        let record: [String: Any] = [
            "contract": "nu9ve-registry/1", "app": "suite", "app_version": "0.4.0", "pid": Int(getpid()),
            "process_start_us": startUS ?? Self.ownStartUS(), "transport": ["kind": "unix", "path": path],
            "engine": ["contract": "nu9ve-engine/1", "protocol": "nu9ve-suite/1", "engine": "rust", "version": "0.4.0"],
            "capabilities": capabilities, "written_at": "2026-11-29T20:00:00Z"
        ]
        try JSONSerialization.data(withJSONObject: record).write(to: engines.appendingPathComponent("suite.json"))
        Thread.detachNewThread { [self] in serve() }
    }

    /// When this process started, in microseconds: what the registry record says of a live agent.
    public static func ownStartUS() -> Int64 {
        var info = proc_bsdinfo()
        _ = proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        return Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec)
    }

    private static func address(_ path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        return address
    }

    /// The only one that closes `listener`: closed by `stop()`, its number could already be another socket's
    /// when this thread reaches `accept()`, and it would take that one's connections.
    private func serve() {
        defer { close(listener) }
        while true {
            let fd = accept(listener, nil, nil)
            if fd < 0 || lock.withLock({ stopped }) {
                if fd >= 0 { close(fd) }
                return
            }
            Thread.detachNewThread { [self] in
                defer { close(fd) }
                var header = [UInt8](repeating: 0, count: 4)
                guard recv(fd, &header, 4, MSG_WAITALL) == 4 else { return }
                let size = header.reduce(0) { $0 << 8 | Int($1) }
                var payload = [UInt8](repeating: 0, count: size)
                guard recv(fd, &payload, size, MSG_WAITALL) == size,
                      let m = try? JSONSerialization.jsonObject(with: Data(payload)) as? [String: Any] else { return }
                lock.withLock { requests.append(m) }
                var reply = answer(m["method"] as? String ?? "", m["params"] as? [String: Any] ?? [:])
                reply["id"] = m["id"]
                reply["ok"] = reply["error"] == nil
                guard let out = try? JSONSerialization.data(withJSONObject: reply) else { return }
                let n = out.count
                let frame = [UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)] + [UInt8](out)
                _ = frame.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            }
        }
    }

    /// Every request received (`id`, `method`, `params`), in order.
    public var received: [[String: Any]] { lock.withLock { requests } }

    /// The `params` of every request for `method`, in order.
    public func params(of method: String) -> [[String: Any]] {
        received.filter { $0["method"] as? String == method }.map { $0["params"] as? [String: Any] ?? [:] }
    }

    /// The agent goes away: its folder is removed and its socket closes. On macOS closing a listening socket
    /// does not wake a thread blocked in `accept()`, and a test process left that way never exits: a
    /// connection of its own wakes it, and the thread ends and closes the socket.
    public func stop() {
        let first = lock.withLock { () -> Bool in
            defer { stopped = true }
            return !stopped
        }
        guard first else { return }
        let wake = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = Self.address(path)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(wake, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        close(wake)
        try? FileManager.default.removeItem(at: folder)
    }
}
