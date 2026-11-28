import Darwin
import Foundation
import Nu9veEngine

/// nu9ve-profile-v1 in Swift: the profiles of the suite on this machine. The native version of the crate
/// `nu9ve-profiles` (option B of docs/profiles-pages-actions-next.md §7): the same rules, the same codes,
/// the same examples (`data/profile-examples-v1.json`) and the same lock, so the two write the same file
/// at once. Changes are JSON objects (`{"op": "upsert_app_entry", …}`, §5), built with the helpers below.
/// Knows no app: each passes its own key.
public enum Nu9veProfiles {
    public static let contract = "nu9ve-profile/1"
    public static let maxBytes = 64 * 1024
    public static let maxProfiles = 64
    public static let maxApps = 32
    public static let maxAliases = 16
    public static let maxRetired = 1024
    public static let kinds = ["person", "team", "viewer"]
    public static let uis = ["full", "simple"]
    static let maxPath = 1024
    static let lockTimeout: Duration = .seconds(5)

    // MARK: §1

    /// §1: the file for a platform (`macos`, `windows`, `linux`) and environment, or nil (never a guess).
    public static func file(platform: String, environment: [String: String]) -> String? {
        if let override = environment["NU9VE_PROFILES_FILE"] {
            let absolute = platform == "windows" ? drivePath(override) : override.hasPrefix("/")
            return absolute ? override : nil
        }
        func trimmed(_ text: String, _ separator: Character) -> String {
            var text = text
            while text.last == separator { text.removeLast() }
            return text
        }
        switch platform {
        case "macos":
            guard let home = environment["HOME"], home.hasPrefix("/") else { return nil }
            return trimmed(home, "/") + "/Library/Application Support/nu9ve/profiles.json"
        case "windows":
            guard let local = environment["LOCALAPPDATA"], !local.isEmpty else { return nil }
            return trimmed(local, "\\") + "\\nu9ve\\profiles.json"
        case "linux":
            if let data = environment["XDG_DATA_HOME"], data.hasPrefix("/") {
                return trimmed(data, "/") + "/nu9ve/profiles.json"
            }
            guard let home = environment["HOME"], home.hasPrefix("/") else { return nil }
            return trimmed(home, "/") + "/.local/share/nu9ve/profiles.json"
        default:
            return nil
        }
    }

    /// §1 for this process (macOS).
    public static func defaultFile(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        file(platform: "macos", environment: environment).map { URL(fileURLWithPath: $0) }
    }

    // MARK: §2, §3

    static func drivePath(_ text: String) -> Bool {
        let b = Array(text.utf8)
        return b.count > 2 && ((0x41...0x5a).contains(b[0]) || (0x61...0x7a).contains(b[0])) && b[1] == 0x3a && b[2] == 0x5c
    }

    static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7f..<0xa0).contains(scalar.value)
    }

    static func textOK(_ value: String, _ longest: Int) -> Bool {
        (1...longest).contains(value.unicodeScalars.count) && !value.unicodeScalars.contains(where: isControl)
    }

    /// §2: a name a person reads: 1 to 64 characters, no control characters.
    public static func nameOK(_ value: String) -> Bool { textOK(value, 64) }

    /// §2: `^[a-z0-9][a-z0-9-]{0,31}$`.
    public static func profileIDOK(_ id: String) -> Bool {
        let b = Array(id.utf8)
        guard (1...32).contains(b.count), lowerOrDigit(b[0]) else { return false }
        return b.allSatisfy { lowerOrDigit($0) || $0 == 0x2d }
    }

    /// §2: the app key, as in the engine registry: `^[a-z][a-z0-9-]{0,31}$`.
    public static func appOK(_ app: String) -> Bool {
        let b = Array(app.utf8)
        guard (1...32).contains(b.count), (0x61...0x7a).contains(b[0]) else { return false }
        return b.allSatisfy { lowerOrDigit($0) || $0 == 0x2d }
    }

    static func lowerOrDigit(_ c: UInt8) -> Bool { (0x61...0x7a).contains(c) || (0x30...0x39).contains(c) }

    /// §2: an absolute path of this machine (POSIX, drive or UNC), up to 1024 characters.
    public static func libraryOK(_ value: String) -> Bool {
        textOK(value, maxPath) && (value.hasPrefix("/") || drivePath(value) || value.hasPrefix("\\\\"))
    }

    static func uuid4(_ text: String) -> Bool {
        let b = Array(text.utf8)
        guard b.count == 36 else { return false }
        for (i, c) in b.enumerated() {
            switch i {
            case 8, 13, 18, 23: if c != 0x2d { return false }
            case 14: if c != 0x34 { return false }
            case 19: if ![0x38, 0x39, 0x61, 0x62].contains(c) { return false }
            default: if !((0x30...0x39).contains(c) || (0x61...0x66).contains(c)) { return false }
            }
        }
        return true
    }

    /// RFC 3339 in UTC with `Z`, as `^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,9})?Z$` (ASCII digits).
    public static func utcTimeOK(_ text: String) -> Bool {
        let b = Array(text.utf8)
        func digits(_ range: Range<Int>) -> Bool { range.allSatisfy { $0 < b.count && (0x30...0x39).contains(b[$0]) } }
        guard b.count >= 20, digits(0..<4), b[4] == 0x2d, digits(5..<7), b[7] == 0x2d, digits(8..<10), b[10] == 0x54,
              digits(11..<13), b[13] == 0x3a, digits(14..<16), b[16] == 0x3a, digits(17..<19) else { return false }
        let rest = b[19...]
        if rest.count == 1 { return rest.first == 0x5a }
        guard rest.first == 0x2e, rest.last == 0x5a else { return false }
        let fraction = rest.dropFirst().dropLast()
        return (1...9).contains(fraction.count) && fraction.allSatisfy { (0x30...0x39).contains($0) }
    }

    enum Kind { case string, optionalString, list, object, bool }

    static func fits(_ value: EngineValue, _ kind: Kind) -> Bool {
        switch kind {
        case .string: value.stringValue != nil
        case .optionalString: value.isNull || value.stringValue != nil
        case .list: value.arrayValue != nil
        case .object: value.objectValue != nil
        case .bool: value.boolValue != nil
        }
    }

    static func fields(_ map: EngineObject, _ required: [(String, Kind)], _ optional: [(String, Kind)]) -> String? {
        for (name, kind) in required {
            guard let value = map[name] else { return "missing_field" }
            if !fits(value, kind) { return "wrong_type" }
        }
        for (name, kind) in optional {
            if let value = map[name], !fits(value, kind) { return "wrong_type" }
        }
        return nil
    }

    static func aliasesOK(_ value: EngineValue) -> Bool {
        guard let list = value.arrayValue, list.count <= maxAliases else { return false }
        var seen = Set<String>()
        return list.allSatisfy { item in
            guard let alias = item.stringValue, nameOK(alias) else { return false }
            return seen.insert(alias).inserted
        }
    }

    static func entryProblem(_ entry: EngineValue) -> String? {
        guard let map = entry.objectValue else { return "wrong_type" }
        if let problem = fields(map, [("library", .string), ("default", .bool)],
                                [("last_used_at", .optionalString), ("ui", .optionalString)]) {
            return problem
        }
        if !libraryOK(map["library"]?.stringValue ?? "") { return "bad_library" }
        if let time = map["last_used_at"]?.stringValue, !utcTimeOK(time) { return "bad_time" }
        if let ui = map["ui"]?.stringValue, !uis.contains(ui) { return "bad_ui" }
        return nil
    }

    /// The entries of an object in code-point order (the crate's `sorted_entries`).
    static func sortedEntries(_ map: EngineObject) -> [(key: String, value: EngineValue)] {
        map.map { $0 }.sorted { Array($0.key.unicodeScalars.map(\.value)).lexicographicallyPrecedes($1.key.unicodeScalars.map(\.value)) }
    }

    static func profileProblem(_ profile: EngineValue) -> String? {
        guard let map = profile.objectValue else { return "wrong_type" }
        if let problem = fields(
            map,
            [("profile_id", .string), ("display_name", .string), ("kind", .string), ("created_at", .string),
             ("apps", .object)],
            [("aliases", .list), ("default_space", .optionalString), ("account_link", .optionalString)]) {
            return problem
        }
        if !profileIDOK(map["profile_id"]?.stringValue ?? "") { return "bad_profile_id" }
        if !nameOK(map["display_name"]?.stringValue ?? "") { return "bad_name" }
        if !kinds.contains(map["kind"]?.stringValue ?? "") { return "bad_kind" }
        if !utcTimeOK(map["created_at"]?.stringValue ?? "") { return "bad_time" }
        if let aliases = map["aliases"], !aliasesOK(aliases) { return "bad_alias" }
        if let space = map["default_space"]?.stringValue, !textOK(space, 128) { return "bad_space" }
        if let link = map["account_link"]?.stringValue, !textOK(link, 256) { return "bad_account_link" }
        let apps = sortedEntries(map["apps"]?.objectValue ?? [:])
        if apps.count > maxApps { return "too_many_apps" }
        for (app, entry) in apps {
            if !appOK(app) { return "bad_app" }
            if let problem = entryProblem(entry) { return problem }
        }
        return nil
    }

    /// §2 and §3 on a parsed document: the first problem, or nil when it is valid.
    public static func documentProblem(_ value: EngineValue) -> String? {
        guard let map = value.objectValue else { return "not_object" }
        if let problem = fields(
            map, [("contract", .string), ("device_id", .optionalString), ("profiles", .list), ("updated_at", .string)],
            [("retired", .list)]) {
            return problem
        }
        if map["contract"]?.stringValue != contract { return "unknown_contract" }
        if let device = map["device_id"]?.stringValue, !uuid4(device) { return "bad_device_id" }
        if !utcTimeOK(map["updated_at"]?.stringValue ?? "") { return "bad_time" }
        let profiles = map["profiles"]?.arrayValue ?? []
        if profiles.count > maxProfiles { return "too_many_profiles" }
        var seen = Set<String>()
        for profile in profiles {
            if let problem = profileProblem(profile) { return problem }
            if !seen.insert(profile["profile_id"]?.stringValue ?? "").inserted { return "duplicate_profile" }
        }
        var defaults: [String: Int] = [:]
        for profile in profiles {
            for (app, entry) in profile["apps"]?.objectValue ?? [:] where entry["default"] == .bool(true) {
                defaults[app, default: 0] += 1
            }
        }
        if defaults.values.contains(where: { $0 > 1 }) { return "two_defaults" }
        if let retired = map["retired"]?.arrayValue {
            var unique = Set<String>()
            let ok = retired.count <= maxRetired && retired.allSatisfy { item in
                guard let id = item.stringValue, profileIDOK(id), !seen.contains(id) else { return false }
                return unique.insert(id).inserted
            }
            if !ok { return "bad_retired" }
        }
        return nil
    }

    /// §3: the first rule the file's bytes break, or nil.
    public static func fileProblem(_ data: Data) -> String? {
        if data.count > maxBytes { return "too_large" }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return "bom" }
        guard let value = try? EngineValue(parsing: data) else { return "not_json" }
        return documentProblem(value)
    }

    // MARK: §5

    /// §4: what a writer starts from when there is no file.
    public static func newDocument(deviceID: String?, now: String) -> EngineValue {
        ["contract": .string(contract), "device_id": deviceID.map(EngineValue.string) ?? .null,
         "profiles": [], "updated_at": .string(now)]
    }

    static func checkFields(_ op: EngineObject) -> String? {
        if let name = op["display_name"], !(name.stringValue.map(nameOK) ?? false) { return "bad_name" }
        if let kind = op["kind"], !(kind.stringValue.map(kinds.contains) ?? false) { return "bad_kind" }
        if let aliases = op["aliases"], !aliasesOK(aliases) { return "bad_alias" }
        func bad(_ key: String, _ longest: Int) -> Bool {
            guard let value = op[key], !value.isNull else { return false }
            return !(value.stringValue.map { textOK($0, longest) } ?? false)
        }
        if bad("default_space", 128) { return "bad_space" }
        if bad("account_link", 256) { return "bad_account_link" }
        return nil
    }

    static let profileFields = ["display_name", "kind", "aliases", "default_space", "account_link"]

    /// §5: one change on a valid document, at `now`. The new document, or the code that refused it.
    public static func apply(_ document: EngineValue, change: EngineValue, now: String) -> Result<EngineValue, Refusal> {
        let op = change.objectValue ?? [:]
        guard let profileID = op["profile_id"]?.stringValue, profileIDOK(profileID) else {
            return .failure(Refusal("bad_profile_id"))
        }
        guard var doc = document.objectValue, var profiles = doc["profiles"]?.arrayValue else {
            return .failure(Refusal("bad_change"))
        }
        let retired = (doc["retired"]?.arrayValue ?? []).compactMap(\.stringValue)
        switch changeProfiles(&profiles, op, profileID, retired, now) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let deleted):
            doc["profiles"] = .array(profiles)
            if deleted {
                var list = doc["retired"]?.arrayValue ?? []
                list.append(.string(profileID))
                doc["retired"] = .array(list)
            }
        }
        doc["updated_at"] = .string(now)
        let result = EngineValue.object(doc)
        if let problem = fileProblem(result.jsonData) { return .failure(Refusal(problem)) }
        return .success(result)
    }

    static func index(_ profiles: [EngineValue], _ id: String) -> Int? {
        profiles.firstIndex { $0["profile_id"] == .string(id) }
    }

    /// The change on the list of profiles; true when the id is retired (a deleted profile).
    static func changeProfiles(_ profiles: inout [EngineValue], _ op: EngineObject, _ profileID: String,
                               _ retired: [String], _ now: String) -> Result<Bool, Refusal> {
        func refuse(_ code: String) -> Result<Bool, Refusal> { .failure(Refusal(code)) }
        switch op["op"]?.stringValue ?? "" {
        case "create_profile":
            guard op["display_name"] != nil, op["kind"] != nil else { return refuse("bad_change") }
            if let problem = checkFields(op) { return refuse(problem) }
            if index(profiles, profileID) != nil { return refuse("profile_exists") }
            if retired.contains(profileID) { return refuse("profile_retired") }
            if profiles.count >= maxProfiles { return refuse("too_many_profiles") }
            let profile: EngineObject = [
                "profile_id": .string(profileID), "display_name": op["display_name"]!, "kind": op["kind"]!,
                "aliases": op["aliases"] ?? [], "default_space": op["default_space"] ?? .null,
                "account_link": op["account_link"] ?? .null, "created_at": .string(now), "apps": .object([:]),
            ]
            profiles.append(.object(profile))
            return .success(false)
        case "update_profile":
            if let problem = checkFields(op) { return refuse(problem) }
            guard let i = index(profiles, profileID), var profile = profiles[i].objectValue else {
                return refuse("unknown_profile")
            }
            for key in profileFields { if let value = op[key] { profile[key] = value } }
            profiles[i] = .object(profile)
            return .success(false)
        case let kind where kind == "upsert_app_entry" || kind == "remove_app_entry":
            guard let app = op["app"]?.stringValue, appOK(app) else { return refuse("bad_app") }
            guard let i = index(profiles, profileID), var profile = profiles[i].objectValue else {
                return refuse("unknown_profile")
            }
            var apps = profile["apps"]?.objectValue ?? [:]
            if kind == "remove_app_entry" {
                apps[app] = nil
                profile["apps"] = .object(apps)
                profiles[i] = .object(profile)
                return .success(false)
            }
            guard let library = op["library"]?.stringValue, libraryOK(library) else { return refuse("bad_library") }
            let isDefault: Bool
            switch op["default"] {
            case nil: isDefault = false
            case .bool(let value)?: isDefault = value
            default: return refuse("bad_change")
            }
            let ui: EngineValue
            switch op["ui"] {
            case nil, .null?: ui = .null
            case let value?:
                guard let text = value.stringValue, uis.contains(text) else { return refuse("bad_ui") }
                ui = .string(text)
            }
            if apps[app] == nil && apps.count >= maxApps { return refuse("too_many_apps") }
            var entry = apps[app]?.objectValue ?? [:]
            entry["library"] = .string(library)
            entry["last_used_at"] = .string(now)
            entry["default"] = .bool(isDefault)
            entry["ui"] = ui
            apps[app] = .object(entry)
            profile["apps"] = .object(apps)
            profiles[i] = .object(profile)
            if isDefault {
                for j in profiles.indices where j != i {
                    guard var other = profiles[j].objectValue, var otherApps = other["apps"]?.objectValue,
                          var otherEntry = otherApps[app]?.objectValue else { continue }
                    otherEntry["default"] = .bool(false)
                    otherApps[app] = .object(otherEntry)
                    other["apps"] = .object(otherApps)
                    profiles[j] = .object(other)
                }
            }
            return .success(false)
        case "delete_profile":
            guard let i = index(profiles, profileID) else { return refuse("unknown_profile") }
            if let apps = profiles[i]["apps"]?.objectValue, !apps.isEmpty { return refuse("profile_in_use") }
            profiles.remove(at: i)
            return .success(true)
        default:
            return refuse("bad_change")
        }
    }

    /// §5 `create_profile`.
    public static func createProfileChange(_ profileID: String, displayName: String, kind: String) -> EngineValue {
        ["op": "create_profile", "profile_id": .string(profileID), "display_name": .string(displayName),
         "kind": .string(kind)]
    }

    /// §5 `update_profile`, with only the fields given.
    public static func updateProfileChange(_ profileID: String, displayName: String? = nil, kind: String? = nil,
                                           aliases: [String]? = nil) -> EngineValue {
        var op: EngineObject = ["op": "update_profile", "profile_id": .string(profileID)]
        if let displayName { op["display_name"] = .string(displayName) }
        if let kind { op["kind"] = .string(kind) }
        if let aliases { op["aliases"] = .array(aliases.map(EngineValue.string)) }
        return .object(op)
    }

    /// §5 `upsert_app_entry`.
    public static func upsertAppChange(_ profileID: String, app: String, library: String, isDefault: Bool,
                                       ui: String? = nil) -> EngineValue {
        ["op": "upsert_app_entry", "profile_id": .string(profileID), "app": .string(app),
         "library": .string(library), "default": .bool(isDefault), "ui": ui.map(EngineValue.string) ?? .null]
    }

    /// §5 `remove_app_entry`.
    public static func removeAppChange(_ profileID: String, app: String) -> EngineValue {
        ["op": "remove_app_entry", "profile_id": .string(profileID), "app": .string(app)]
    }

    /// §5 `delete_profile`.
    public static func deleteProfileChange(_ profileID: String) -> EngineValue {
        ["op": "delete_profile", "profile_id": .string(profileID)]
    }

    // MARK: §6

    /// §6: the profiles with an entry for `app`: the default one first, then the most recently used, then by id.
    public static func forApp(_ document: EngineValue?, app: String) -> [AppProfile] {
        let rows: [AppProfile] = (document?["profiles"]?.arrayValue ?? []).compactMap { profile in
            guard let entry = profile["apps"]?[app], let id = profile["profile_id"]?.stringValue,
                  let name = profile["display_name"]?.stringValue, let kind = profile["kind"]?.stringValue,
                  let library = entry["library"]?.stringValue else { return nil }
            return AppProfile(profileID: id, displayName: name, kind: kind, library: library,
                              lastUsedAt: entry["last_used_at"]?.stringValue,
                              isDefault: entry["default"]?.boolValue ?? false, ui: entry["ui"]?.stringValue)
        }
        return rows.sorted { a, b in
            if a.isDefault != b.isDefault { return a.isDefault }
            if a.lastUsedAt != b.lastUsedAt {
                // A time sorts after none, and later after earlier (they are all RFC 3339 UTC).
                guard let left = a.lastUsedAt else { return false }
                guard let right = b.lastUsedAt else { return true }
                return Array(left.utf8).lexicographicallyPrecedes(Array(right.utf8)) == false
            }
            return Array(a.profileID.utf8).lexicographicallyPrecedes(Array(b.profileID.utf8))
        }
    }

    /// The profile with this id, if the document has it.
    public static func find(_ document: EngineValue, profileID: String) -> EngineValue? {
        document["profiles"]?.arrayValue?.first { $0["profile_id"] == .string(profileID) }
    }

    // MARK: §4

    /// §4: the document; nil when there is no file. A file that is not regular or that the group or others
    /// can read is `.invalid("unsafe_permissions")`.
    public static func read(at url: URL) throws(ProfilesError) -> EngineValue? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw .io(errno)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0 else { throw .invalid("unsafe_permissions") }
        guard let handle = FileHandle(forReadingAtPath: url.path) else { throw .io(errno) }
        defer { try? handle.close() }
        let data: Data
        do { data = try handle.read(upToCount: maxBytes + 1) ?? Data() } catch { throw .io(EIO) }
        if let problem = fileProblem(data) { throw .invalid(problem) }
        do { return try EngineValue(parsing: data) } catch { throw .invalid("not_json") }
    }

    /// §4 and §5: apply one change to the file under the lock and publish it atomically. A missing file starts
    /// from `newDocument(deviceID:)`; a file without a device takes `deviceID`. Returns the new document.
    @discardableResult
    public static func change(at url: URL, _ change: EngineValue, deviceID: String? = nil,
                              now: String = nowUTC()) throws(ProfilesError) -> EngineValue {
        let parent = url.deletingLastPathComponent().path
        guard !parent.isEmpty, parent != url.path else { throw .io(EINVAL) }
        do {
            try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { throw .io(EIO) }
        guard chmod(parent, 0o700) == 0 else { throw .io(errno) }
        let lock = try Lock(path: url.path + ".lock")
        defer { lock.release() }
        var doc = try read(at: url) ?? newDocument(deviceID: deviceID, now: now)
        if doc["device_id"]?.isNull ?? true, let deviceID, case .object(var map) = doc {
            map["device_id"] = .string(deviceID)
            doc = .object(map)
        }
        let next: EngineValue
        switch apply(doc, change: change, now: now) {
        case .failure(let refusal): throw .refused(refusal.code)
        case .success(let value): next = value
        }
        try write(next.jsonData, to: url.path)
        return next
    }

    /// A sibling temporary, `0600`, synced and renamed over the file (nu9ve-fs-v1, `Plain`).
    static func write(_ data: Data, to path: String) throws(ProfilesError) {
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let temporary = folder + "/." + name + "." + String(UUID().uuidString.prefix(8)).lowercased() + ".tmp"
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw .io(errno) }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        let synced = fsync(fd) == 0
        close(fd)
        guard written == data.count, synced, rename(temporary, path) == 0 else {
            let code = errno
            unlink(temporary)
            throw .io(code == 0 ? EIO : code)
        }
    }

    /// The exclusive `flock` of `profiles.json.lock`, the same the crate and the Python reference take.
    struct Lock {
        let fd: Int32

        init(path: String) throws(ProfilesError) {
            fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw .io(errno) }
            let deadline = ContinuousClock.now + Nu9veProfiles.lockTimeout
            while flock(fd, LOCK_EX | LOCK_NB) != 0 {
                let code = errno
                guard code == EWOULDBLOCK || code == EINTR else {
                    close(fd)
                    throw .io(code)
                }
                if ContinuousClock.now >= deadline {
                    close(fd)
                    throw .busy
                }
                usleep(10_000)
            }
        }

        func release() { close(fd) }
    }

    // MARK: Time

    /// The current time as RFC 3339 UTC with `Z`, to the second.
    public static func nowUTC() -> String { utc(at: Int64(Date().timeIntervalSince1970.rounded(.down))) }

    /// `seconds` since 1970 as RFC 3339 UTC with `Z`.
    public static func utc(at seconds: Int64) -> String {
        var time = time_t(seconds)
        var parts = tm()
        gmtime_r(&time, &parts)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02dZ", Int(parts.tm_year) + 1900, Int(parts.tm_mon) + 1,
                      Int(parts.tm_mday), Int(parts.tm_hour), Int(parts.tm_min), Int(parts.tm_sec))
    }
}

/// One profile as one app sees it (§6).
public struct AppProfile: Equatable, Sendable {
    public var profileID: String
    public var displayName: String
    public var kind: String
    public var library: String
    public var lastUsedAt: String?
    public var isDefault: Bool
    public var ui: String?
}

/// A §5 refusal: its code.
public struct Refusal: Error, Equatable, Sendable {
    public let code: String
    public init(_ code: String) { self.code = code }
}

/// Why reading or changing the file failed.
public enum ProfilesError: Error, Equatable, Sendable {
    /// The file breaks §3 (its code); it is left as it is.
    case invalid(String)
    /// The change was refused (§5 code); nothing was written.
    case refused(String)
    /// Another process held the lock for longer than 5 s.
    case busy
    /// A system error (`errno`).
    case io(Int32)

    /// `invalid`, `busy`, `io` or the refusal's own code, as the crate's `Error::code`.
    public var code: String {
        switch self {
        case .invalid: "invalid"
        case .refused(let code): code
        case .busy: "busy"
        case .io: "io"
        }
    }
}
