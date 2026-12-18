import Foundation
import Nu9veJSON

/// nu9ve-projects-v1: the snapshot of a machine's projects, `nu9ve-projects-snapshot/1`. The key of a remote (§3),
/// the first problem of a snapshot (§4.5) and the snapshot read into types. Nothing here reads git, travels or
/// encrypts. The reference is `scripts/projects-examples.py`; the crate `nu9ve-projects` passes the same examples,
/// `data/projects-examples-v1.json`. macOS and iOS.
public enum Nu9veProjects {
    public static let contract = "nu9ve-projects-snapshot/1"
    /// §4.1: the largest snapshot, in bytes.
    public static let maxBytes = 1024 * 1024
    /// §4.1: the most repos, and the most media projects.
    public static let maxEntries = 2000
    /// §4.2: the largest count.
    public static let maxCount: UInt64 = (1 << 53) - 1
    /// §3: the longest key, in bytes.
    public static let maxKey = 256
    /// §4.3, in the order a state is decided.
    public static let states = ["error", "conflict", "no_remote", "changes", "no_upstream", "diverged", "behind",
                                "ahead", "clean"]
    /// §3.
    public static let services = ["github", "gitlab", "other", "local", "none"]
    /// §2: fields a repo never carries.
    public static let forbidden = ["path", "remote", "url", "files", "diff", "worktrees"]

    static let schemes: Set<String> = ["https", "http", "ssh", "git", "git+ssh", "ssh+git"]
    static let aliases = ["ssh.github.com": "github.com", "altssh.gitlab.com": "gitlab.com"]

    /// §3: the key of a remote and its service (`github`, `gitlab` or `other`).
    public struct RemoteKey: Sendable, Equatable {
        public let key: String
        public let service: String
    }

    /// §3: the service of a host that has a key.
    public static func service(host: String) -> String {
        if host == "github.com" || host.hasSuffix(".github.com") { return "github" }
        if host == "gitlab.com" || host.hasPrefix("gitlab.") { return "gitlab" }
        return "other"
    }

    // The rules count code points, so the text is handled as scalars: a combining mark after `:` or `/` must not
    // hide it, as it would in a Character.
    typealias Scalars = [Unicode.Scalar]

    static func string(_ scalars: some Sequence<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    static func split(_ s: Scalars, at separator: Unicode.Scalar) -> (Scalars, Scalars)? {
        guard let i = s.firstIndex(of: separator) else { return nil }
        return (Array(s[..<i]), Array(s[(i + 1)...]))
    }

    static func trim(_ s: Scalars, _ set: Set<Unicode.Scalar>) -> Scalars {
        var low = s.startIndex, high = s.endIndex
        while low < high, set.contains(s[low]) { low += 1 }
        while high > low, set.contains(s[high - 1]) { high -= 1 }
        return Array(s[low..<high])
    }

    static func ascii(_ s: Substring, _ ok: (UInt8) -> Bool) -> Bool { s.utf8.allSatisfy(ok) }

    static func lower(_ c: UInt8) -> Bool { (0x61...0x7a).contains(c) }
    static func digit(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) }

    static func hostOK(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { label in
            !label.isEmpty && ascii(label) { lower($0) || digit($0) || $0 == 0x2d }
                && label.utf8.first != 0x2d && label.utf8.last != 0x2d
        }
    }

    static func segmentOK(_ segment: Substring) -> Bool {
        segment != "." && segment != ".." && !segment.isEmpty
            && ascii(segment) { lower($0) || digit($0) || [0x2e, 0x5f, 0x7e, 0x2d].contains($0) }
    }

    /// §3: the key of a remote URL, or nil when it has no global key (a path, `file://`, a host without a dot…).
    public static func remoteKey(_ url: String) -> RemoteKey? {
        let url = trim(Array(url.unicodeScalars), [" ", "\t", "\r", "\n"])
        var rest: Scalars
        if let i = url.indices.first(where: { url[$0...].starts(with: [":", "/", "/"] as Scalars) }) {
            guard schemes.contains(string(url[..<i]).lowercased()) else { return nil }
            rest = Array(url[(i + 3)...])
        } else if let (before, after) = split(url, at: ":") {
            // scp-like `user@host:path`; one letter before the colon is a Windows drive, a slash makes it a path.
            guard before.count >= 2, !before.contains("/"), !before.contains("\\") else { return nil }
            rest = before + ["/"] + after
        } else {
            return nil
        }
        if let cut = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) { rest = Array(rest[..<cut]) }
        guard let (authority, pathScalars) = split(rest, at: "/") else { return nil }
        var hostScalars = authority
        if let at = authority.lastIndex(of: "@") { hostScalars = Array(authority[(at + 1)...]) }
        if hostScalars.first == "[" { return nil }
        if let colon = hostScalars.firstIndex(of: ":") { hostScalars = Array(hostScalars[..<colon]) }
        var host = string(hostScalars).lowercased()
        host = aliases[host] ?? host
        guard hostOK(host) else { return nil }
        var path = trim(pathScalars, ["/"])
        if path.count >= 4, string(path.suffix(4)) == ".git" {
            path = Array(path.dropLast(4))
            while path.last == "/" { path.removeLast() }
        }
        let lowered = string(path).lowercased()
        guard !lowered.isEmpty,
              lowered.split(separator: "/", omittingEmptySubsequences: false).allSatisfy(segmentOK) else { return nil }
        let key = host + "/" + lowered
        guard key.utf8.count <= maxKey else { return nil }
        return RemoteKey(key: key, service: service(host: host))
    }

    /// The first problem of a snapshot (§4.5): its code and where, `code/<i>` or `media/<i>`.
    public struct Problem: Error, Sendable, Equatable {
        public let code: String
        public let at: String?
    }

    static func textOK(_ value: String, _ low: Int, _ high: Int, slashes: Bool = true) -> Bool {
        let scalars = value.unicodeScalars
        return (low...high).contains(scalars.count)
            && !scalars.contains { $0.value < 0x20 || (0x7f...0x9f).contains($0.value) }
            && (slashes || !scalars.contains { $0 == "/" || $0 == "\\" })
    }

    static func uuid4(_ text: String) -> Bool {
        let b = Array(text.utf8)
        guard b.count == 36 else { return false }
        return b.enumerated().allSatisfy { i, c in
            switch i {
            case 8, 13, 18, 23: c == 0x2d
            case 14: c == 0x34
            case 19: [0x38, 0x39, 0x61, 0x62].contains(c)
            default: digit(c) || (0x61...0x66).contains(c)
            }
        }
    }

    /// RFC 3339 in UTC with `Z`, up to nine decimals.
    public static func utcTime(_ text: String) -> Bool {
        let b = Array(text.utf8)
        func digits(_ r: Range<Int>) -> Bool { r.allSatisfy { $0 < b.count && digit(b[$0]) } }
        guard b.count >= 20, digits(0..<4), b[4] == 0x2d, digits(5..<7), b[7] == 0x2d, digits(8..<10),
              b[10] == 0x54, digits(11..<13), b[13] == 0x3a, digits(14..<16), b[16] == 0x3a, digits(17..<19)
        else { return false }
        let tail = b[19...]
        if tail.count == 1 { return tail.first == 0x5a }
        guard tail.first == 0x2e, tail.last == 0x5a else { return false }
        let fraction = tail.dropFirst().dropLast()
        return (1...9).contains(fraction.count) && fraction.allSatisfy(digit)
    }

    static func pattern(_ text: String, _ low: Int, _ high: Int, _ ok: (UInt8) -> Bool) -> Bool {
        (low...high).contains(text.utf8.count) && text.utf8.allSatisfy(ok)
    }

    static func idOK(_ text: String) -> Bool {
        pattern(text, 1, 64) { lower($0) || digit($0) || (0x41...0x5a).contains($0) || $0 == 0x5f || $0 == 0x2d }
    }

    static func mediaKeyOK(_ text: String) -> Bool { pattern(text, 1, 64) { lower($0) || digit($0) || $0 == 0x2d } }

    static func stageOK(_ text: String) -> Bool {
        text.utf8.first.map(lower) == true && pattern(text, 1, 32) { lower($0) || digit($0) || $0 == 0x5f }
    }

    enum Kind { case text, int }

    static func kindOK(_ value: JSONValue, _ kind: Kind) -> Bool {
        switch kind {
        case .text: value.stringValue != nil
        case .int: value.numberValue?.isInteger == true
        }
    }

    /// A count as §4.2 reads it: an integer from 0 to 2^53−1; nil otherwise.
    static func count(_ value: JSONValue?) -> UInt64? {
        guard let n = value?.numberValue?.uint64, n <= maxCount else { return nil }
        return n
    }

    static func present(_ entry: JSONObject, _ field: String) -> JSONValue? {
        guard let value = entry[field], !value.isNull else { return nil }
        return value
    }

    static func text(_ entry: JSONObject, _ field: String) -> String { entry[field]?.stringValue ?? "" }

    /// §4.3: the state a repo has from its numbers, for every state but `error` and `no_upstream`.
    public static func derivedState(service: String, ahead: UInt64, behind: UInt64, changes: UInt64,
                                    conflicts: UInt64) -> String {
        if conflicts > 0 { return "conflict" }
        if service == "none" { return changes > 0 ? "changes" : "no_remote" }
        if ahead > 0 && behind > 0 { return "diverged" }
        if behind > 0 { return "behind" }
        if ahead > 0 { return "ahead" }
        return changes > 0 ? "changes" : "clean"
    }

    static func required(_ entry: JSONObject, _ fields: [(String, Kind)]) -> String? {
        for (field, kind) in fields {
            guard let value = entry[field] else { return "missing_field" }
            if !kindOK(value, kind) { return "wrong_type" }
        }
        return nil
    }

    static func codeProblem(_ value: JSONValue, ids: Set<String>) -> String? {
        guard let entry = value.objectValue else { return "bad_entry" }
        if forbidden.contains(where: { entry[$0] != nil }) { return "forbidden_field" }
        if let problem = required(entry, [("id", .text), ("name", .text), ("service", .text), ("state", .text),
                                          ("ahead", .int), ("behind", .int), ("changes", .int),
                                          ("conflicts", .int)]) {
            return problem
        }
        for field in ["key", "group", "branch", "last_fetch"] where present(entry, field).map(\.stringValue) == .some(nil) {
            return "wrong_type"
        }
        if let commit = present(entry, "last_commit"), commit.objectValue == nil { return "wrong_type" }
        let id = text(entry, "id")
        if !idOK(id) { return "bad_id" }
        if ids.contains(id) { return "duplicate_id" }
        if !textOK(text(entry, "name"), 1, 128, slashes: false) { return "bad_name" }
        let service = text(entry, "service")
        if !services.contains(service) { return "bad_service" }
        if let key = present(entry, "key")?.stringValue {
            guard let normal = remoteKey("https://" + key), normal.key == key else { return "bad_key" }
            if normal.service != service { return "bad_service" }
        } else if service != "local" && service != "none" {
            return "bad_key"
        }
        if let group = present(entry, "group")?.stringValue, !textOK(group, 1, 64) { return "bad_group" }
        if let branch = present(entry, "branch")?.stringValue, !textOK(branch, 1, 255) { return "bad_branch" }
        let state = text(entry, "state")
        if !states.contains(state) { return "bad_state" }
        guard let ahead = count(entry["ahead"]), let behind = count(entry["behind"]),
              let changes = count(entry["changes"]), let conflicts = count(entry["conflicts"]) else { return "bad_count" }
        let mismatch = switch state {
        case "error": false
        case "no_upstream": service == "none" || conflicts > 0 || ahead > 0 || behind > 0
        default: state != derivedState(service: service, ahead: ahead, behind: behind, changes: changes,
                                       conflicts: conflicts)
        }
        if mismatch { return "state_mismatch" }
        if let commit = present(entry, "last_commit")?.objectValue {
            let atOK = commit["at"]?.stringValue.map(utcTime) == true
            let subjectOK = commit["subject"]?.stringValue.map { textOK($0, 0, 200) } == true
            if !atOK || !subjectOK { return "bad_last_commit" }
        }
        if let fetch = present(entry, "last_fetch")?.stringValue, !utcTime(fetch) { return "bad_last_fetch" }
        return nil
    }

    static func mediaProblem(_ value: JSONValue, keys: Set<String>) -> String? {
        guard let entry = value.objectValue else { return "bad_entry" }
        if let problem = required(entry, [("key", .text), ("name", .text), ("stage", .text), ("pending", .int)]) {
            return problem
        }
        let key = text(entry, "key")
        if !mediaKeyOK(key) { return "bad_key" }
        if keys.contains(key) { return "duplicate_key" }
        if !textOK(text(entry, "name"), 1, 128) { return "bad_name" }
        if !stageOK(text(entry, "stage")) { return "bad_stage" }
        if count(entry["pending"]) == nil { return "bad_count" }
        return nil
    }

    /// §4.5: the snapshot as JSON, or its first problem.
    public static func validate(_ data: Data) throws(Problem) -> JSONObject {
        func found(_ code: String, _ at: String? = nil) -> Problem { Problem(code: code, at: at) }
        if data.count > maxBytes { throw found("too_large") }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { throw found("bom") }
        guard let value = try? JSONValue(parsing: data) else { throw found("not_json") }
        guard let object = value.objectValue else { throw found("not_object") }
        for field in ["contract", "device_id", "device_name", "taken_at", "code"] {
            guard let v = object[field] else { throw found("missing_field") }
            if (field == "code" ? v.arrayValue == nil : v.stringValue == nil) { throw found("wrong_type") }
        }
        if let media = present(object, "media"), media.arrayValue == nil { throw found("wrong_type") }
        if text(object, "contract") != contract { throw found("unknown_contract") }
        if !uuid4(text(object, "device_id")) { throw found("bad_device_id") }
        if !textOK(text(object, "device_name"), 1, 64) { throw found("bad_device_name") }
        if !utcTime(text(object, "taken_at")) { throw found("bad_taken_at") }
        let code = object["code"]?.arrayValue ?? []
        let media = present(object, "media")?.arrayValue ?? []
        if code.count > maxEntries || media.count > maxEntries { throw found("too_many") }
        var ids = Set<String>()
        for (i, entry) in code.enumerated() {
            if let problem = codeProblem(entry, ids: ids) { throw found(problem, "code/\(i)") }
            ids.insert(entry["id"]?.stringValue ?? "")
        }
        var keys = Set<String>()
        for (i, entry) in media.enumerated() {
            if let problem = mediaProblem(entry, keys: keys) { throw found(problem, "media/\(i)") }
            keys.insert(entry["key"]?.stringValue ?? "")
        }
        return object
    }

    /// §4.5: nil when the snapshot is valid, otherwise its first problem.
    public static func problem(_ data: Data) -> Problem? {
        do { _ = try validate(data); return nil } catch { return error }
    }

    /// §4.2: the last commit of a repo.
    public struct LastCommit: Sendable, Equatable {
        public let at: String
        public let subject: String
    }

    /// §4.2: one repo.
    public struct CodeRepo: Sendable, Equatable, Identifiable {
        public let id: String
        public let key: String?
        public let name: String
        public let group: String?
        public let service: String
        public let branch: String?
        public let state: String
        public let ahead: UInt64
        public let behind: UInt64
        public let changes: UInt64
        public let conflicts: UInt64
        public let lastCommit: LastCommit?
        public let lastFetch: String?
    }

    /// §4.4: one media project.
    public struct MediaProject: Sendable, Equatable {
        public let key: String
        public let name: String
        public let stage: String
        public let pending: UInt64
    }

    /// §4.1: a valid snapshot.
    public struct Snapshot: Sendable, Equatable {
        public let deviceID: String
        public let deviceName: String
        public let takenAt: String
        public let code: [CodeRepo]
        public let media: [MediaProject]
    }

    /// §4.5: a snapshot read into types, after it passes; the fields this version does not know are left out.
    public static func parse(_ data: Data) throws(Problem) -> Snapshot {
        let object = try validate(data)
        func optional(_ e: JSONValue, _ f: String) -> String? { e[f]?.stringValue }
        func number(_ e: JSONValue, _ f: String) -> UInt64 { e[f]?.numberValue?.uint64 ?? 0 }
        return Snapshot(
            deviceID: text(object, "device_id"),
            deviceName: text(object, "device_name"),
            takenAt: text(object, "taken_at"),
            code: (object["code"]?.arrayValue ?? []).map { e in
                CodeRepo(id: optional(e, "id") ?? "", key: optional(e, "key"), name: optional(e, "name") ?? "",
                         group: optional(e, "group"), service: optional(e, "service") ?? "",
                         branch: optional(e, "branch"), state: optional(e, "state") ?? "",
                         ahead: number(e, "ahead"), behind: number(e, "behind"), changes: number(e, "changes"),
                         conflicts: number(e, "conflicts"),
                         lastCommit: e["last_commit"]?.objectValue.map {
                             LastCommit(at: $0["at"]?.stringValue ?? "", subject: $0["subject"]?.stringValue ?? "")
                         },
                         lastFetch: optional(e, "last_fetch"))
            },
            media: (present(object, "media")?.arrayValue ?? []).map { e in
                MediaProject(key: optional(e, "key") ?? "", name: optional(e, "name") ?? "",
                             stage: optional(e, "stage") ?? "", pending: number(e, "pending"))
            })
    }
}
