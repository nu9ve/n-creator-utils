import Darwin
import Foundation
import Nu9veEngine
import Security

/// Installed apps that are not running, and how a client launches their engine
/// (contracts/nu9ve-registry-v1.md §10). The Swift pair of `nu9ve_ipc::installed`.
///
/// The record says where the app is; the command line is fixed by the contract
/// (`<engine> serve [--profile <id>]`). Nothing read from the file is run as given.
///
/// Swift has no live-registry reader yet (§10.3 step 1): `Nu9veEngine` speaks stdio only, so a
/// Swift client launches the installed engine. A Rust client uses `nu9ve_ipc::installed::find`.
public enum InstalledApps {
    public static let contract = "nu9ve-installed/1"
    public static let environmentKey = "NU9VE_INSTALLED_DIR"
    static let maxBytes = 16 * 1024

    /// §10.1: the folder, or nil when there is none. A relative override disables it, and so does
    /// `NU9VE_AGENT_DIR` without an override: a QA agent, and whatever runs with it, never sees the person's (§1).
    public static func directory(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let override = environment[environmentKey] {
            return override.hasPrefix("/") ? URL(fileURLWithPath: override, isDirectory: true) : nil
        }
        guard environment["NU9VE_AGENT_DIR"] == nil else { return nil }
        guard let home = environment["HOME"], home.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/nu9ve/installed", isDirectory: true)
    }

    // MARK: Reading

    /// §10.1: a record read from `<fileName>`, or the code of its first problem.
    public static func parse(fileName: String, data: Data) -> Result<InstalledApp, InstalledProblem> {
        guard data.count <= maxBytes else { return .failure(.code("too_large")) }
        guard let value = try? EngineValue(parsing: data) else { return .failure(.code("not_json")) }
        guard case .object(let map) = value else { return .failure(.code("not_object")) }
        let fields: [(String, (EngineValue) -> Bool)] = [
            ("contract", { $0.stringValue != nil }), ("app", { $0.stringValue != nil }),
            ("app_version", { $0.stringValue != nil }), ("bundle", { $0.stringValue != nil }),
            ("engine", { $0.stringValue != nil }), ("serve", { $0.stringValue != nil }),
            ("profile_arg", { $0.boolValue != nil }), ("team_id", { $0.stringValue != nil || $0.isNull }),
            ("written_at", { $0.stringValue != nil }),
        ]
        for (key, fits) in fields {
            guard let field = map[key] else { return .failure(.code("missing_field")) }
            guard fits(field) else { return .failure(.code("wrong_type")) }
        }
        func text(_ key: String) -> String { map[key]?.stringValue ?? "" }
        guard text("contract") == contract else { return .failure(.code("unknown_contract")) }
        let app = text("app")
        guard validApp(app) else { return .failure(.code("bad_app")) }
        guard fileName == app + ".json" else { return .failure(.code("app_mismatch")) }
        let version = text("app_version")
        guard (1...64).contains(version.unicodeScalars.count), !hasControl(version) else {
            return .failure(.code("bad_version"))
        }
        let bundle = text("bundle")
        guard validBundle(bundle) else { return .failure(.code("bad_bundle")) }
        let engine = text("engine")
        guard validEngine(engine) else { return .failure(.code("bad_engine")) }
        guard let serve = InstalledApp.Serve(rawValue: text("serve")) else { return .failure(.code("bad_serve")) }
        let team = map["team_id"]?.stringValue
        if let team, !validTeam(team), !windowsPublisher(team) { return .failure(.code("bad_team_id")) }
        let written = text("written_at")
        guard validUTC(written) else { return .failure(.code("bad_time")) }
        // An unknown color is ignored, not the record.
        let color = map["color"]?.stringValue.flatMap { InstalledApp.colors.contains($0) ? $0 : nil }
        return .success(InstalledApp(
            app: app, appVersion: version, bundle: bundle, engine: engine, serve: serve,
            profileArgument: map["profile_arg"]?.boolValue ?? false, teamID: team, writtenAt: written,
            color: color))
    }

    /// One app's record: nil when it has no file (or the folder is not private), else the record or why not.
    public static func read(app: String, in directory: URL) -> Result<InstalledApp, InstalledProblem>? {
        guard validApp(app) else { return nil }
        let path = directory.appendingPathComponent(app + ".json").path
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        guard privateFolder(directory.path) else { return nil }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            return .failure(.code("unsafe_permissions"))
        }
        guard let handle = FileHandle(forReadingAtPath: path),
              let data = try? handle.read(upToCount: maxBytes + 1) else {
            return .failure(.code("unreadable"))
        }
        try? handle.close()
        return parse(fileName: app + ".json", data: data)
    }

    // MARK: Finding

    /// §10.3 step 2 and §10.4: the engine to launch as a child, or why there is none.
    public static func find(
        app: String, profile: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Result<InstalledLaunch, InstalledMissing> {
        guard let directory = directory(environment: environment) else { return .failure(.notInstalled) }
        return find(app: app, profile: profile, in: directory)
    }

    public static func find(app: String, profile: String?, in directory: URL) -> Result<InstalledLaunch, InstalledMissing> {
        let record: InstalledApp
        switch read(app: app, in: directory) {
        case nil: return .failure(.notInstalled)
        case .failure(let problem)?: return .failure(.invalid(problem.code))
        case .success(let found)?: record = found
        }
        let arguments: [String]
        switch record.arguments(profile: profile) {
        case .failure(let problem): return .failure(.rejected(problem.code))
        case .success(let found): arguments = found
        }
        switch check(record) {
        case .failure(let problem) where problem.code == "bundle_missing": return .failure(.notInstalled)
        case .failure(let problem): return .failure(.rejected(problem.code))
        case .success(let executable):
            return .success(InstalledLaunch(
                executable: executable, arguments: arguments, serve: record.serve,
                signed: record.teamID != nil, appVersion: record.appVersion))
        }
    }

    /// §10.4: the real path of the engine, or the first reason not to run it.
    public static func check(_ record: InstalledApp) -> Result<URL, InstalledProblem> {
        var info = stat()
        guard let bundle = realPath(record.bundle), stat(bundle, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            return .failure(.code("bundle_missing"))
        }
        let joined = record.bundle + (record.bundle.hasSuffix("/") ? "" : "/") + record.engine
        guard lstat(joined, &info) == 0, let engine = realPath(joined) else { return .failure(.code("engine_missing")) }
        guard engine.hasPrefix(bundle + "/") else { return .failure(.code("engine_outside_bundle")) }
        guard stat(engine, &info) == 0 else { return .failure(.code("engine_missing")) }
        let mode = info.st_mode
        guard mode & S_IFMT == S_IFREG, mode & 0o111 != 0, mode & 0o022 == 0,
              info.st_uid == 0 || info.st_uid == getuid() else {
            return .failure(.code("engine_unsafe"))
        }
        if let team = record.teamID, !validTeam(team) { return .failure(.code("unsupported")) }
        if let team = record.teamID, let problem = signatureProblem(bundle: bundle, team: team) {
            return .failure(.code(problem))
        }
        return .success(URL(fileURLWithPath: engine))
    }

    /// §10.4: why the code at `bundle` (a bundle or an executable) has no valid signature of `team`, strict and with
    /// its resources: `signature_invalid`, `team_mismatch` or nil. It reads all of it: not on the main actor.
    public static func signatureProblem(bundle: String, team: String) -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: bundle) as CFURL, [], &code) == errSecSuccess,
              let code else { return "signature_invalid" }
        let strict = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, strict, nil) == errSecSuccess else { return "signature_invalid" }
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" as CFString
        guard SecRequirementCreateWithString(text, [], &requirement) == errSecSuccess, let requirement else {
            return "signature_invalid"
        }
        switch SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) {
        case errSecSuccess: return nil
        case errSecCSReqFailed: return "team_mismatch"
        default: return "signature_invalid"
        }
    }

    // MARK: Publishing

    public enum PublishResult: Equatable, Sendable {
        case written
        case unchanged
        /// Not written: a build that does not run from an installed bundle and has no explicit folder (§10.2).
        case skipped
    }

    /// §10.2: the running app writes its own record, each time it starts. `engine` is relative to the
    /// bundle. Writes only when something but `written_at` changed. The team is read from this process's
    /// own signature, never passed in.
    @discardableResult
    public static func publish(
        app: String, engine: String, serve: InstalledApp.Serve, profileArgument: Bool, color: String? = nil,
        bundle: Bundle = .main, environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> PublishResult {
        let explicit = environment[environmentKey] != nil
        guard let directory = directory(environment: environment) else { return .skipped }
        let path = bundle.bundleURL.standardizedFileURL.path
        if !explicit && !isInstalledLocation(path, home: environment["HOME"]) { return .skipped }
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let record = InstalledApp(
            app: app, appVersion: version, bundle: path, engine: engine, serve: serve,
            profileArgument: profileArgument, teamID: ownTeamID(), writtenAt: utcNow(),
            color: color.flatMap { InstalledApp.colors.contains($0) ? $0 : nil })
        return try publish(record, in: directory)
    }

    /// The same, with every field given: for installers and tests.
    public static func publish(_ record: InstalledApp, in directory: URL) throws -> PublishResult {
        if case .success(var current)? = read(app: record.app, in: directory) {
            current.writtenAt = record.writtenAt
            if current == record { return .unchanged }
        }
        guard case .success = parse(fileName: record.app + ".json", data: record.jsonData) else {
            throw InstalledProblem.code("invalid")
        }
        try createPrivateFolder(directory.path)
        let target = directory.appendingPathComponent(record.app + ".json").path
        let temporary = directory.appendingPathComponent(".\(record.app).json.\(UUID().uuidString.prefix(8)).tmp").path
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let data = record.jsonData
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        close(fd)
        guard written == data.count, rename(temporary, target) == 0 else {
            unlink(temporary)
            throw POSIXError(.EIO)
        }
        return .written
    }

    /// An `.app` right inside `/Applications` or `~/Applications`, or one folder below: where an installed
    /// app lives. A build folder, DerivedData or a tool inside another app (a test runner in Xcode) is not.
    static func isInstalledLocation(_ path: String, home: String?) -> Bool {
        guard path.hasSuffix(".app") else { return false }
        var roots = ["/Applications"]
        if let home, home.hasPrefix("/") { roots.append((home.hasSuffix("/") ? String(home.dropLast()) : home) + "/Applications") }
        let parent = (path as NSString).deletingLastPathComponent
        return roots.contains { parent == $0 || (parent as NSString).deletingLastPathComponent == $0 }
    }

    /// The team of this process's signature, or nil when ad hoc or unsigned.
    public static func ownTeamID() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return (dictionary[kSecCodeInfoTeamIdentifier as String] as? String).flatMap { validTeam($0) ? $0 : nil }
    }

    // MARK: Rules

    static func hasControl(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value < 0x20 || (0x7f..<0xa0).contains($0.value) }
    }

    static func validApp(_ app: String) -> Bool {
        let bytes = Array(app.utf8)
        guard (1...32).contains(bytes.count), (0x61...0x7a).contains(bytes[0]) else { return false }
        return bytes.allSatisfy { (0x61...0x7a).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2d }
    }

    static func validProfile(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        guard (1...32).contains(bytes.count), bytes[0] != 0x2d else { return false }
        return bytes.allSatisfy { (0x61...0x7a).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2d }
    }

    static func validBundle(_ bundle: String) -> Bool {
        let bytes = Array(bundle.utf8)
        let posix = bundle.hasPrefix("/")
        let drive = bytes.count >= 3 && ((0x41...0x5a).contains(bytes[0]) || (0x61...0x7a).contains(bytes[0]))
            && bytes[1] == 0x3a && bytes[2] == 0x5c
        let unc = bundle.hasPrefix("\\\\")
        let parts = bundle.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "\\" }
        return (posix || drive || unc) && bundle.unicodeScalars.count <= 1024 && !hasControl(bundle)
            && !parts.contains { $0 == "." || $0 == ".." }
    }

    static func validEngine(_ engine: String) -> Bool {
        (1...512).contains(engine.unicodeScalars.count) && !hasControl(engine) && !engine.contains("\\")
            && !engine.hasPrefix("/")
            && !engine.split(separator: "/", omittingEmptySubsequences: false).contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    /// Windows' publisher id, the `team_id` of an app there (§10.6): 13 of `0-9a-z` without `i`, `l`, `o` and `u`.
    static func windowsPublisher(_ team: String) -> Bool {
        let bytes = Array(team.utf8)
        return bytes.count == 13 && bytes.allSatisfy {
            (0x30...0x39).contains($0) || ((0x61...0x7a).contains($0) && ![0x69, 0x6c, 0x6f, 0x75].contains($0))
        }
    }

    static func validTeam(_ team: String) -> Bool {
        let bytes = Array(team.utf8)
        return bytes.count == 10 && bytes.allSatisfy { (0x41...0x5a).contains($0) || (0x30...0x39).contains($0) }
    }

    static func validUTC(_ text: String) -> Bool {
        text.wholeMatch(of: /\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?Z/) != nil
    }

    static func utcNow() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date())
    }

    static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func privateFolder(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid()
            && info.st_mode & 0o077 == 0
    }

    static func createPrivateFolder(_ path: String) throws {
        try FileManager.default.createDirectory(
            atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        if lstat(path, &info) == 0, info.st_mode & 0o077 != 0 { chmod(path, 0o700) }
        guard privateFolder(path) else { throw POSIXError(.EACCES) }
    }
}

/// One installed app (§10.1).
public struct InstalledApp: Equatable, Sendable {
    public enum Serve: String, Sendable { case lines, frames }

    public var app: String
    public var appVersion: String
    public var bundle: String
    /// Relative to `bundle`, `/`-separated.
    public var engine: String
    public var serve: Serve
    public var profileArgument: Bool
    public var teamID: String?
    public var writtenAt: String
    /// §10.1: the app's own color, one of `colors`, for what shows it among others (the suite page of
    /// nu9ve-surface-v1 §12), or nil.
    public var color: String?

    /// The nine colors of nu9ve-controller-map-v1 §2.
    public static let colors: Set<String> = ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink", "white"]

    public init(app: String, appVersion: String, bundle: String, engine: String, serve: Serve,
                profileArgument: Bool, teamID: String?, writtenAt: String, color: String? = nil) {
        self.app = app
        self.appVersion = appVersion
        self.bundle = bundle
        self.engine = engine
        self.serve = serve
        self.profileArgument = profileArgument
        self.teamID = teamID
        self.writtenAt = writtenAt
        self.color = color
    }

    /// §10.3 without touching the disk: the arguments after the executable.
    public func arguments(profile: String?) -> Result<[String], InstalledProblem> {
        guard let profile else { return .success(["serve"]) }
        guard InstalledApps.validProfile(profile) else { return .failure(.code("bad_profile_id")) }
        guard profileArgument else { return .failure(.code("profile_unsupported")) }
        return .success(["serve", "--profile", profile])
    }

    var jsonData: Data {
        var object: EngineObject = [
            "contract": .string(InstalledApps.contract), "app": .string(app), "app_version": .string(appVersion),
            "bundle": .string(bundle), "engine": .string(engine), "serve": .string(serve.rawValue),
            "profile_arg": .bool(profileArgument), "team_id": teamID.map(EngineValue.string) ?? .null,
            "written_at": .string(writtenAt),
        ]
        if let color { object["color"] = .string(color) }
        return EngineValue.object(object).jsonData
    }
}

/// A code of §10.1 or §10.4.
public enum InstalledProblem: Error, Equatable, Sendable {
    case code(String)
    public var code: String { if case .code(let value) = self { return value }; return "" }
}

/// §10.3: the executable, already resolved, and its arguments.
public struct InstalledLaunch: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var serve: InstalledApp.Serve
    /// False for an ad hoc app: launched, and the interface can say so.
    public var signed: Bool
    public var appVersion: String

    /// For `EngineClient`, which speaks lines. Nil for an engine that serves frames.
    public func configuration(expectedProtocol: String? = nil, environment: [String: String]? = nil) -> EngineConfiguration? {
        guard serve == .lines else { return nil }
        return EngineConfiguration(executable: executable, arguments: arguments,
                                   environment: environment, expectedProtocol: expectedProtocol)
    }
}

/// §10.5: why there is no engine to launch. `notInstalled` is also an app that was removed.
public enum InstalledMissing: Error, Equatable, Sendable {
    case notInstalled
    case rejected(String)
    case invalid(String)

    /// The client error code of §10.5.
    public var code: String {
        switch self {
        case .notInstalled: "not_installed"
        case .rejected, .invalid: "engine_rejected"
        }
    }

    /// `details.reason` of `engine_rejected`.
    public var reason: String? {
        switch self {
        case .notInstalled: nil
        case .rejected(let reason), .invalid(let reason): reason
        }
    }
}
