import Darwin
import Foundation
import Nu9veEngine

// nu9ve-registry-v1 §1–§5 from Swift: the record of a live engine, `engines/<app>.json`, so a suite client finds the
// app open and talks to it on its socket. The Swift pair of `nu9ve_ipc::registry` (`Record::for_current_process`,
// `Registration`, `is_live`) and `nu9ve_ipc::process`, rule by rule.

/// Who owns a process and when it started, read from the system (registry §4).
public enum EngineProcess {
    public struct Info: Equatable, Sendable {
        public let uid: UInt32
        /// Microseconds since 1970 UTC, truncated.
        public let startUS: UInt64
    }

    /// `proc_pidinfo(pid, PROC_PIDTBSDINFO)`: `pbi_start_tvsec * 1_000_000 + pbi_start_tvusec`. Nil when there is no
    /// such process or it cannot be read.
    public static func info(_ pid: Int32) -> Info? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let (seconds, overflow) = info.pbi_start_tvsec.multipliedReportingOverflow(by: 1_000_000)
        guard !overflow else { return nil }
        return Info(uid: info.pbi_uid, startUS: seconds + info.pbi_start_tvusec)
    }
}

/// The record of one live engine, written when it already accepts connections and removed on an orderly exit (or
/// when released) if it is still this one.
public final class EngineRegistration: Sendable {
    public static let contract = "nu9ve-registry/1"
    public static let environmentKey = "NU9VE_ENGINES_DIR"
    static let maxBytes = 16 * 1024

    public enum Failure: Error, Equatable, LocalizedError {
        /// Another live engine of the same app is registered (§5): this one does not register.
        case alreadyLive(pid: Int32)
        case badApp
        case noStartTime
        case unsafeFolder
        /// The record could not be written; `errno` of the call that failed.
        case write(errno: Int32)

        public var errorDescription: String? {
            switch self {
            case .alreadyLive(let pid): "Otro motor de la misma app está registrado y vivo (pid \(pid))."
            case .badApp: "El nombre de app no cumple ^[a-z][a-z0-9-]{0,31}$."
            case .noStartTime: "No se pudo leer la hora de inicio de este proceso."
            case .unsafeFolder: "La carpeta de motores no es de este usuario o tiene permisos de grupo u otros."
            case .write(let code): "No se pudo escribir el registro del motor: \(String(cString: strerror(code)))."
            }
        }
    }

    /// `<directory>/<app>.json`.
    public let file: URL
    let pid: Int32
    let startUS: UInt64

    /// The folder of §1: `NU9VE_ENGINES_DIR` (absolute) or `<home>/Library/Application Support/nu9ve/engines/`. Nil
    /// when the variable is not absolute, and in QA without the variable: a QA run never registers in the person's
    /// folder. The app says whether it runs in QA (its own QA root); `NU9VE_AGENT_DIR` is QA too, whatever it says.
    public static func directory(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        isQA: Bool
    ) -> URL? {
        if let value = environment[environmentKey] {
            return value.hasPrefix("/") ? URL(fileURLWithPath: value, isDirectory: true) : nil
        }
        guard !isQA, environment["NU9VE_AGENT_DIR"] == nil else { return nil }
        return home.appendingPathComponent("Library/Application Support/nu9ve/engines", isDirectory: true)
    }

    /// Writes `<app>.json` for this process, serving the Unix socket at `socket` (§2, §3). `info` is the engine's
    /// `engine_info`. Creates the folder `0700`; the file is `0600`. A stale or invalid record is replaced; a live one
    /// of another process is not (`alreadyLive`).
    public init(directory: URL, app: String, appVersion: String, socket: String, info: EngineServer.Info) throws {
        guard InstalledApps.validApp(app) else { throw Failure.badApp }
        let pid = getpid()
        guard let me = EngineProcess.info(pid) else { throw Failure.noStartTime }
        try Self.privateFolder(directory)
        let file = directory.appendingPathComponent("\(app).json")
        if let other = Self.liveRecord(file), (other.pid, other.startUS) != (pid, me.startUS) {
            throw Failure.alreadyLive(pid: other.pid)
        }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        let record: EngineValue = [
            "contract": .string(Self.contract), "app": .string(app), "app_version": .string(appVersion),
            "pid": .number(EngineNumber(Int64(pid))), "process_start_us": .number(EngineNumber(me.startUS)),
            "transport": ["kind": "unix", "path": .string(socket)],
            "engine": [
                "contract": .string(EngineInfo.contract), "protocol": .string(info.protocol), "engine": "swift",
                "version": .string(info.version),
            ],
            "capabilities": .array(info.capabilities.map(EngineValue.string)),
            "written_at": .string(formatter.string(from: Date())),
        ]
        try Self.replace(file, with: record.jsonData)
        self.file = file
        self.pid = pid
        self.startUS = me.startUS
    }

    deinit { unregister() }

    /// Removes the record only if it still names this engine (§5): another one may have replaced it.
    public func unregister() {
        guard let data = Self.readPrivate(file), let record = try? EngineValue(parsing: data),
              record["pid"]?.numberValue?.int64 == Int64(pid),
              record["process_start_us"]?.numberValue?.uint64 == startUS else { return }
        unlink(file.path)
    }

    // MARK: §4 and §5

    /// The record at `file` when it is valid enough to name a process and that process is alive (§4).
    static func liveRecord(_ file: URL) -> (pid: Int32, startUS: UInt64)? {
        guard let data = readPrivate(file), let record = try? EngineValue(parsing: data),
              let pid = record["pid"]?.numberValue?.int64, let start = record["process_start_us"]?.numberValue?.uint64,
              pid > 0, pid <= Int64(Int32.max), let process = EngineProcess.info(Int32(pid)),
              process.uid == getuid(), process.startUS == start else { return nil }
        return (Int32(pid), start)
    }

    /// A regular file of this user without group or other permissions, read up to 16 KiB (§5).
    static func readPrivate(_ file: URL) -> Data? {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o077 == 0, info.st_size <= maxBytes else { return nil }
        return try? Data(contentsOf: file)
    }

    /// Creates the folder `0700`; an existing one is narrowed to `0700` and must be this user's (§5).
    static func privateFolder(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
            throw Failure.unsafeFolder
        }
        if info.st_mode & 0o077 != 0, chmod(directory.path, 0o700) != 0 { throw Failure.unsafeFolder }
    }

    /// A sibling temporary `0600`, written and synced, then renamed over `file` (nu9ve-fs, `Plain` durability).
    static func replace(_ file: URL, with data: Data) throws {
        let temporary = file.deletingLastPathComponent()
            .appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Failure.write(errno: errno) }
        var failure: Int32?
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failure = errno
                    return
                }
                offset += written
            }
        }
        if failure == nil, fsync(fd) != 0 { failure = errno }
        if close(fd) != 0, failure == nil { failure = errno }
        if failure == nil, rename(temporary.path, file.path) != 0 { failure = errno }
        if let failure {
            unlink(temporary.path)
            throw Failure.write(errno: failure)
        }
    }
}

/// An app's engine while the app runs: `EngineServer` on a Unix socket, and its record in `engines/<app>.json`
/// (registry §5: written once it accepts connections, removed when it stops).
public final class EngineHost: Sendable {
    public let listener: EngineSocketListener
    /// Nil when it serves without registering (no folder: a relative `NU9VE_ENGINES_DIR`, or QA without it).
    public let registration: EngineRegistration?

    /// Serves `server` on `socket` and registers it as `app` in `enginesDirectory`. If the record cannot be written
    /// (another live engine of the app, an unsafe folder), the listener stops and the error is thrown.
    public init(app: String, server: EngineServer, socket: URL, enginesDirectory: URL?, appVersion: String) throws {
        listener = try server.listen(socket: socket)
        do {
            registration = try enginesDirectory.map {
                try EngineRegistration(
                    directory: $0, app: app, appVersion: appVersion, socket: socket.path, info: server.info)
            }
        } catch {
            listener.stop()
            throw error
        }
    }

    /// Removes the record if it is still this engine's, then stops the listener, which removes its socket.
    public func stop() {
        registration?.unregister()
        listener.stop()
    }
}
