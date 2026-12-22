import Darwin
import Foundation
import Nu9veEngine
import Testing
@testable import Nu9veRegistry

/// nu9ve-registry-v1 §1–§5 from Swift (the record of a live engine), and the engine on its socket as a suite client
/// reaches it: one frame per connection.
@Suite(.serialized) struct EngineRegistrationTests {
    static let info = EngineServer.Info(protocol: "test-engine/1", version: "1.2.0", capabilities: ["mcp_tools_v1"],
                                        native: ["echo"])

    static func server() -> EngineServer {
        EngineServer(info: info) { request in
            guard request.method == "echo" else { throw EngineRPCError(code: "unknown_method", message: "No.") }
            return .value(.object(request.params))
        }
    }

    /// A short folder: a socket path must fit 104 bytes.
    private func folder() throws -> URL {
        let url = URL(fileURLWithPath: "/tmp/reg-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return url
    }

    private func write(_ file: URL, pid: Int32, start: UInt64) throws {
        let record: EngineValue = [
            "contract": "nu9ve-registry/1", "app": "demo",
            "pid": .number(EngineNumber(Int64(pid))), "process_start_us": .number(EngineNumber(start)),
        ]
        try EngineRegistration.replace(file, with: record.jsonData)
    }

    @Test func theRecordNamesThisProcessAndGoesAwayOnStop() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let engines = dir.appendingPathComponent("engines", isDirectory: true)
        let socket = dir.appendingPathComponent("run/ipc")
        let host = try EngineHost(app: "demo", server: Self.server(), socket: socket, enginesDirectory: engines,
                                  appVersion: "1.2.0")
        let file = engines.appendingPathComponent("demo.json")
        #expect(host.registration?.file == file)
        let record = try EngineValue(parsing: Data(contentsOf: file))
        let me = try #require(EngineProcess.info(getpid()))
        #expect(me.uid == getuid())
        #expect(record["contract"] == "nu9ve-registry/1" && record["app"] == "demo" && record["app_version"] == "1.2.0")
        #expect(record["pid"]?.numberValue?.int64 == Int64(getpid()))
        #expect(record["process_start_us"]?.numberValue?.uint64 == me.startUS)
        #expect(record["transport"] == ["kind": "unix", "path": .string(socket.path)])
        #expect(record["engine"] == ["contract": "nu9ve-engine/1", "protocol": "test-engine/1", "engine": "swift",
                                     "version": "1.2.0"])
        #expect(record["capabilities"] == ["mcp_tools_v1"])
        #expect(record["written_at"]?.stringValue?.hasSuffix("Z") == true)
        var info = stat()
        #expect(lstat(file.path, &info) == 0 && info.st_mode & 0o777 == 0o600)
        #expect(lstat(engines.path, &info) == 0 && info.st_mode & 0o777 == 0o700)
        #expect(EngineRegistration.liveRecord(file)?.pid == getpid(), "alive by pid and start time (§4)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: engines.path) == ["demo.json"], "no temporary left")

        // A frame on the socket, as nu9ve_ipc::request sends it.
        let reply = try frame(socket.path, #"{"id":1,"method":"echo","params":{"a":1}}"#)
        #expect(reply["ok"] == true && reply["data"] == ["a": 1])

        host.stop()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // The listener removes its socket from its own queue, a moment after `stop()`.
        for _ in 0..<100 where FileManager.default.fileExists(atPath: socket.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: socket.path))
    }

    /// §5: a live record of another process of the same user is not replaced; a stale one is.
    @Test func aLiveRecordOfAnotherProcessIsNotReplaced() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("demo.json")
        let parent = try #require(EngineProcess.info(getppid()))
        try write(file, pid: getppid(), start: parent.startUS)
        #expect(throws: EngineRegistration.Failure.alreadyLive(pid: getppid())) {
            try EngineRegistration(directory: dir, app: "demo", appVersion: "1.2.0", socket: "/tmp/x", info: Self.info)
        }
        try write(file, pid: getppid(), start: parent.startUS + 1)  // the pid reused by another process
        let registration = try EngineRegistration(directory: dir, app: "demo", appVersion: "1.2.0", socket: "/tmp/x",
                                                  info: Self.info)
        #expect(try EngineValue(parsing: Data(contentsOf: file))["pid"]?.numberValue?.int64 == Int64(getpid()))
        // Replaced by someone else: unregistering leaves their record.
        try write(file, pid: getppid(), start: parent.startUS)
        registration.unregister()
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// §5: an invalid record, or one of a process that does not exist, is replaced; releasing the registration
    /// removes its own record.
    @Test func aStaleOrInvalidRecordIsReplacedAndReleasingRemovesIt() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("demo.json")
        try EngineRegistration.replace(file, with: Data("not json".utf8))
        _ = try EngineRegistration(directory: dir, app: "demo", appVersion: "1.2.0", socket: "/tmp/x", info: Self.info)
        #expect(!FileManager.default.fileExists(atPath: file.path), "released at once: deinit unregisters")
        try write(file, pid: Int32.max, start: 1)
        do {
            let registration = try EngineRegistration(directory: dir, app: "demo", appVersion: "1.2.0",
                                                      socket: "/tmp/x", info: Self.info)
            #expect(EngineRegistration.liveRecord(registration.file)?.pid == getpid())
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// §5: a record with group or other permissions is not read, so it never blocks; a group-readable folder is
    /// narrowed to 0700.
    @Test func permissionsAreChecked() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        chmod(dir.path, 0o755)
        let file = dir.appendingPathComponent("demo.json")
        let parent = try #require(EngineProcess.info(getppid()))
        try write(file, pid: getppid(), start: parent.startUS)
        chmod(file.path, 0o644)
        #expect(EngineRegistration.liveRecord(file) == nil)
        let registration = try EngineRegistration(directory: dir, app: "demo", appVersion: "1.2.0", socket: "/tmp/x",
                                                  info: Self.info)
        var info = stat()
        #expect(lstat(dir.path, &info) == 0 && info.st_mode & 0o777 == 0o700)
        #expect(lstat(file.path, &info) == 0 && info.st_mode & 0o777 == 0o600)
        registration.unregister()
    }

    @Test func aBadAppNameIsRefused() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        for app in ["", "Demo", "1demo", "demo_x", String(repeating: "a", count: 33)] {
            #expect(throws: EngineRegistration.Failure.badApp) {
                try EngineRegistration(directory: dir, app: app, appVersion: "1", socket: "/tmp/x", info: Self.info)
            }
        }
    }

    /// The host stops its listener when it cannot register: the socket does not stay served without a record.
    @Test func theHostStopsListeningWhenItCannotRegister() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let engines = dir.appendingPathComponent("engines", isDirectory: true)
        try EngineRegistration.privateFolder(engines)
        let parent = try #require(EngineProcess.info(getppid()))
        try write(engines.appendingPathComponent("demo.json"), pid: getppid(), start: parent.startUS)
        let socket = dir.appendingPathComponent("run/ipc")
        #expect(throws: EngineRegistration.Failure.alreadyLive(pid: getppid())) {
            try EngineHost(app: "demo", server: Self.server(), socket: socket, enginesDirectory: engines,
                           appVersion: "1.2.0")
        }
        for _ in 0..<100 where FileManager.default.fileExists(atPath: socket.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!FileManager.default.fileExists(atPath: socket.path))

        // Without a folder it serves and does not register.
        let host = try EngineHost(app: "demo", server: Self.server(), socket: socket, enginesDirectory: nil,
                                  appVersion: "1.2.0")
        #expect(host.registration == nil)
        host.stop()
    }

    @Test func theFolderFollowsTheEnvironmentAndQA() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(EngineRegistration.directory(environment: [:], home: home, isQA: false)?.path
            == "/Users/someone/Library/Application Support/nu9ve/engines")
        #expect(EngineRegistration.directory(environment: [:], home: home, isQA: true) == nil,
                "QA never registers in the person's folder")
        #expect(EngineRegistration.directory(environment: ["NU9VE_ENGINES_DIR": "/tmp/e"], home: home, isQA: true)?.path
            == "/tmp/e")
        #expect(EngineRegistration.directory(environment: ["NU9VE_ENGINES_DIR": "rel"], home: home, isQA: false) == nil)
        #expect(EngineRegistration.directory(environment: ["NU9VE_AGENT_DIR": "/tmp/a"], home: home, isQA: false) == nil,
                "a QA agent's environment is QA")
    }

    private func frame(_ path: String, _ request: String) throws -> EngineValue {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: Array(path.utf8))
            raw[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(connected == 0)
        let body = Array(request.utf8)
        let size = UInt32(body.count)
        let out = [UInt8(size >> 24), UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)] + body
        #expect(Darwin.write(fd, out, out.count) == out.count)
        func read(_ count: Int) -> [UInt8] {
            var buffer = [UInt8](repeating: 0, count: count), got = 0
            while got < count {
                let n = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + got, count - got) }
                if n <= 0 { break }
                got += n
            }
            return Array(buffer.prefix(got))
        }
        let length = read(4).reduce(0) { $0 << 8 | Int($1) }
        return try EngineValue(parsing: Data(read(length)))
    }
}
