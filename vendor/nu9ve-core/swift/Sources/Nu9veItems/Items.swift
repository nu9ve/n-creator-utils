import Foundation
import Nu9veJSON

/// The suite's captured elements (nu9ve-items-v1): the pure rules of §1 to §5, case by case like the reference,
/// `scripts/items-examples.py`, and the crate `nu9ve-items`. `ItemsWriter` and `Items.readRoot` do the file work.
public enum Items {
    public static let contract = "nu9ve-items/1"
    /// §2: one line, without its newline.
    public static let maxLine = 128 * 1024
    /// §2: the text of an element, in UTF-8 bytes.
    public static let maxText = 64 * 1024
    /// §4: the index is read up to this size.
    public static let maxIndex = 64 * 1024 * 1024
    static let maxSafe: Int64 = (1 << 53) - 1
    static let required = ["contract", "id", "app", "kind", "rev", "seq", "created_at", "updated_at", "deleted",
                           "privacy", "body"]
    static let kinds: Set<String> = ["note", "link", "sound", "idea", "annotation"]
    static let privacy: Set<String> = ["public", "restricted", "personal"]
    static let triggers: Set<String> = ["ui", "hotkey", "midi", "menu", "mcp", "voice", "automation", "import"]
    static let rels: Set<String> = ["derived_from", "during", "about", "same_as", "annotates"]
    static let setKeys = ["title", "done", "pinned", "project", "tags_add", "tags_remove"]

    // MARK: §1 folder and names

    /// §1, for a platform: `NU9VE_ITEMS_DIR` (absolute) or the folder under the user's (or the QA root's)
    /// application data. Nil means there is no folder: a relative override disables it.
    public static func directory(windows: Bool, environment: [String: String], qaRoot: String?) -> String? {
        if let override = environment["NU9VE_ITEMS_DIR"] {
            let absolute = windows ? driveAbsolute(override) : override.hasPrefix("/")
            return absolute ? override : nil
        }
        if windows {
            guard let base = qaRoot.map({ $0 + "\\AppData\\Local" }) ?? environment["LOCALAPPDATA"] else { return nil }
            return base + "\\nu9ve\\items"
        }
        guard let home = qaRoot ?? environment["HOME"] else { return nil }
        return home + "/Library/Application Support/nu9ve/items"
    }

    /// §1 on this Mac: the root under the home folder, or under the QA root when the app runs in QA.
    public static func directory(qaRoot: URL? = nil) -> URL? {
        var env = ProcessInfo.processInfo.environment
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        return directory(windows: false, environment: env, qaRoot: qaRoot?.path).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func driveAbsolute(_ value: String) -> Bool {
        let b = Array(value.utf8)
        return b.count >= 3 && isAlpha(b[0]) && b[1] == UInt8(ascii: ":") && b[2] == UInt8(ascii: "\\")
    }

    /// `\\server\share\…`, a network folder of Windows. Not a device path (`\\?\`, `\\.\`).
    static func unc(_ value: String) -> Bool {
        guard value.hasPrefix("\\\\") else { return false }
        let parts = value.dropFirst(2).split(separator: "\\", omittingEmptySubsequences: false)
        return parts.count >= 3 && parts.prefix(2).allSatisfy { !$0.isEmpty && $0 != "?" && !$0.contains("/") }
    }

    static func isAlpha(_ c: UInt8) -> Bool { (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) }
    static func isDigit(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) }
    static func isLower(_ c: UInt8) -> Bool { (0x61...0x7A).contains(c) }

    static func lowerName(_ name: String, max: Int, extra: Set<UInt8>) -> Bool {
        let b = Array(name.utf8)
        guard (1...max).contains(b.count), isLower(b[0]) else { return false }
        return b.allSatisfy { isLower($0) || isDigit($0) || extra.contains($0) }
    }

    /// §1: an app folder name, `^[a-z][a-z0-9-]{0,31}$`.
    public static func isApp(_ name: String) -> Bool { lowerName(name, max: 32, extra: [UInt8(ascii: "-")]) }

    /// §1: `AAAA-MM`.
    public static func isMonth(_ name: String) -> Bool {
        let b = Array(name.utf8)
        guard b.count == 7, b[0..<4].allSatisfy(isDigit), b[4] == UInt8(ascii: "-") else { return false }
        if b[5] == UInt8(ascii: "0") { return (0x31...0x39).contains(b[6]) }
        if b[5] == UInt8(ascii: "1") { return (0x30...0x32).contains(b[6]) }
        return false
    }

    /// §1: a month file of the log, `AAAA-MM.ndjson`.
    public static func isMonthFile(_ name: String) -> Bool {
        name.hasSuffix(".ndjson") && isMonth(String(name.dropLast(7)))
    }

    // MARK: §2 one version

    /// An instant: seconds since the epoch and nanoseconds.
    public struct Instant: Sendable, Hashable, Comparable {
        public let seconds: Int64
        public let nanos: Int32
        public static func < (a: Instant, b: Instant) -> Bool { (a.seconds, a.nanos) < (b.seconds, b.nanos) }
    }

    /// An RFC 3339 UTC time with `Z` and 0 to 9 decimals, or nil.
    public static func instant(_ value: String) -> Instant? {
        let b = Array(value.utf8)
        guard b.count >= 20, b.last == UInt8(ascii: "Z") else { return nil }
        func digits(_ r: Range<Int>) -> Int64? {
            guard r.upperBound <= b.count, b[r].allSatisfy(isDigit) else { return nil }
            return b[r].reduce(Int64(0)) { $0 * 10 + Int64($1 - 0x30) }
        }
        guard b[4] == UInt8(ascii: "-"), b[7] == UInt8(ascii: "-"), b[10] == UInt8(ascii: "T"),
              b[13] == UInt8(ascii: ":"), b[16] == UInt8(ascii: ":"),
              let y = digits(0..<4), let mo = digits(5..<7), let d = digits(8..<10),
              let h = digits(11..<13), let mi = digits(14..<16), let s = digits(17..<19) else { return nil }
        let frac = b[19..<(b.count - 1)]
        var nanos: Int32 = 0
        if !frac.isEmpty {
            let fd = frac.dropFirst()
            guard frac.first == UInt8(ascii: "."), (1...9).contains(fd.count), fd.allSatisfy(isDigit) else { return nil }
            var n: Int32 = 0
            for c in fd { n = n * 10 + Int32(c - 0x30) }
            for _ in 0..<(9 - fd.count) { n *= 10 }
            nanos = n
        }
        let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
        let daysIn: [Int64] = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...12).contains(mo), d >= 1, d <= daysIn[Int(mo - 1)], h <= 23, mi <= 59, s <= 59 else { return nil }
        return Instant(seconds: daysFromCivil(y, mo, d) * 86400 + h * 3600 + mi * 60 + s, nanos: nanos)
    }

    /// Days since 1970-01-01 of a proleptic Gregorian date (Howard Hinnant's algorithm).
    static func daysFromCivil(_ y0: Int64, _ m: Int64, _ d: Int64) -> Int64 {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    static func control(_ s: Unicode.Scalar, allowLines: Bool = false) -> Bool {
        if allowLines && (s == "\n" || s == "\r" || s == "\t") { return false }
        return s.value < 0x20 || (0x7F...0x9F).contains(s.value)
    }

    /// 1 to `max` code points, no control characters.
    static func shortText(_ value: JSONValue?, _ max: Int) -> Bool {
        guard let s = value?.stringValue else { return false }
        let n = s.unicodeScalars.count
        return (1...max).contains(n) && !s.unicodeScalars.contains { control($0) }
    }

    static func isUUID4(_ value: String) -> Bool {
        let b = Array(value.utf8)
        guard b.count == 36 else { return false }
        for (i, c) in b.enumerated() {
            if [8, 13, 18, 23].contains(i) { if c != UInt8(ascii: "-") { return false } }
            else if !(isDigit(c) || (0x61...0x66).contains(c)) { return false }
        }
        return b[14] == UInt8(ascii: "4") && [UInt8(ascii: "8"), UInt8(ascii: "9"), UInt8(ascii: "a"), UInt8(ascii: "b")].contains(b[19])
    }

    static func safeInt(_ value: JSONValue?, min: Int64) -> Int64? {
        guard let n = value?.numberValue?.int64, n >= min, n <= maxSafe else { return nil }
        return n
    }

    static func number(_ value: JSONValue?) -> Double? { value?.numberValue?.double }

    static func isLanguage(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false).map { Array($0.utf8) }
        guard let first = parts.first, (2...3).contains(first.count), first.allSatisfy(isLower) else { return false }
        return parts.dropFirst().allSatisfy { (2...8).contains($0.count) && $0.allSatisfy { isAlpha($0) || isDigit($0) } }
    }

    static func tagList(_ value: JSONValue?) -> Bool {
        guard let tags = value?.arrayValue, tags.count <= 64, tags.allSatisfy({ shortText($0, 64) }) else { return false }
        let bytes = tags.map { Array($0.stringValue!.utf8) }
        return Set(bytes).count == bytes.count
    }

    /// §2: an `http` or `https` URL of up to 8192 bytes without spaces or control characters.
    public static func isURL(_ value: String) -> Bool {
        guard value.utf8.count <= 8192, !value.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F }),
              let sep = value.range(of: "://") else { return false }
        let scheme = value[..<sep.lowerBound].lowercased()
        return (scheme == "http" || scheme == "https") && sep.upperBound < value.endIndex
            && value[..<sep.lowerBound].allSatisfy(\.isASCII)
    }

    static func absolutePath(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 4096, !value.unicodeScalars.contains(where: { control($0) }),
              value.hasPrefix("/") || driveAbsolute(value) || unc(value) else { return false }
        let parts = value.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "\\" }
        return !parts.contains { $0 == "." || $0 == ".." }
    }

    static func fileOK(_ value: JSONValue) -> Bool {
        guard let f = value.objectValue, let role = f["role"], let path = f["path"], let sha = f["sha256"],
              let bytes = f["bytes"] else { return false }
        guard let r = role.stringValue, lowerName(r, max: 32, extra: [UInt8(ascii: "_")]),
              let p = path.stringValue, absolutePath(p) else { return false }
        if !sha.isNull {
            guard let s = sha.stringValue, s.utf8.count == 64, s.utf8.allSatisfy({ isDigit($0) || (0x61...0x66).contains($0) })
            else { return false }
        }
        return bytes.isNull || safeInt(bytes, min: 0) != nil
    }

    static func appKind(_ kind: String) -> Bool {
        guard kind.hasPrefix("x-"), let dot = kind.firstIndex(of: ".") else { return false }
        let app = String(kind[kind.index(kind.startIndex, offsetBy: 2)..<dot])
        let name = String(kind[kind.index(after: dot)...])
        return isApp(app) && lowerName(name, max: 32, extra: [UInt8(ascii: "_")])
    }

    static func kindOK(_ kind: String) -> Bool { kinds.contains(kind) || appKind(kind) }

    static func targetID(_ id: String) -> Bool {
        let b = Array(id.utf8)
        return (1...128).contains(b.count)
            && b.allSatisfy { isAlpha($0) || isDigit($0) || [UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: ":"), UInt8(ascii: "-")].contains($0) }
    }

    static func refOK(_ value: JSONValue) -> Bool {
        guard let r = value.objectValue, let rel = r["rel"]?.stringValue, rels.contains(rel),
              let t = r["target"]?.objectValue,
              let app = t["app"]?.stringValue, isApp(app),
              let kind = t["kind"]?.stringValue,
              lowerName(kind, max: 32, extra: [UInt8(ascii: "_"), UInt8(ascii: "-")]) || appKind(kind),
              let id = t["id"]?.stringValue, targetID(id) else { return false }
        guard let tus = r["t_us"], !tus.isNull else { return true }
        return rel == "during" && safeInt(tus, min: 0) != nil
    }

    static func commandID(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return id.utf8.count <= 64 && parts.count >= 2
            && parts.allSatisfy { lowerName(String($0), max: 64, extra: [UInt8(ascii: "_")]) }
    }

    /// The list under `key`: empty when absent or null, nil when it is not a list.
    static func optionalList(_ doc: JSONObject, _ key: String) -> [JSONValue]? {
        guard let value = doc[key], !value.isNull else { return [] }
        return value.arrayValue
    }

    static func bodyOK(_ kind: String, _ body: JSONObject, _ files: [JSONValue], _ refs: [JSONValue]) -> Bool {
        switch kind {
        case "note":
            guard let input = body["input"]?.stringValue, input == "voice" || input == "typed" else { return false }
            if body["duration_s"] != nil, !(number(body["duration_s"]).map { $0 >= 0 } ?? false) { return false }
            if let t = body["transcript"] {
                guard let t = t.objectValue, shortText(t["model"], 128), t["final"]?.boolValue != nil else { return false }
                if let rev = t["revision"], !rev.isNull, !shortText(rev, 128) { return false }
            }
            return true
        case "link":
            guard let url = body["url"]?.stringValue, isURL(url) else { return false }
            return body["favorite"].map { $0.boolValue != nil } ?? true
        case "sound":
            guard let duration = number(body["duration_s"]), duration > 0,
                  let channels = body["channels"]?.numberValue?.int64, (1...32).contains(channels),
                  safeInt(body["sample_rate"], min: 1) != nil else { return false }
            if body["gain"] != nil, number(body["gain"]) == nil { return false }
            if let mode = body["mode"], !["once", "loop", "hold"].contains(mode.stringValue ?? "") { return false }
            return files.contains { $0["role"]?.stringValue == "audio" && !($0["sha256"]?.isNull ?? true) }
        case "annotation":
            guard let set = body["set"]?.objectValue, setKeys.contains(where: { set[$0] != nil }) else { return false }
            if let title = set["title"], !title.isNull, !shortText(title, 512) { return false }
            for key in ["done", "pinned"] where set[key] != nil && set[key]?.boolValue == nil { return false }
            if let project = set["project"], !project.isNull, !shortText(project, 128) { return false }
            for key in ["tags_add", "tags_remove"] where set[key] != nil && !tagList(set[key]) { return false }
            return refs.filter { $0["rel"]?.stringValue == "annotates" }.count == 1
        default:
            return true
        }
    }

    static func profileID(_ value: String) -> Bool {
        let b = Array(value.utf8)
        guard (1...32).contains(b.count), isLower(b[0]) || isDigit(b[0]) else { return false }
        return b.allSatisfy { isLower($0) || isDigit($0) || $0 == UInt8(ascii: "-") }
    }

    /// §2.5 on a parsed value: nil when it is a valid version, otherwise the first reason it is not.
    public static func problem(of value: JSONValue) -> String? {
        guard let doc = value.objectValue else { return "not_object" }
        for key in required where doc[key] == nil { return "missing_" + key }
        guard doc["contract"]?.stringValue == contract else { return "unknown_contract" }
        guard let id = doc["id"]?.stringValue, isUUID4(id) else { return "bad_id" }
        guard let app = doc["app"]?.stringValue, isApp(app) else { return "bad_app" }
        guard let kind = doc["kind"]?.stringValue, kindOK(kind) else { return "bad_kind" }
        guard safeInt(doc["rev"], min: 1) != nil else { return "bad_rev" }
        guard safeInt(doc["seq"], min: 1) != nil else { return "bad_seq" }
        guard let created = doc["created_at"]?.stringValue.flatMap(instant),
              let updated = doc["updated_at"]?.stringValue.flatMap(instant) else { return "bad_time" }
        guard updated >= created else { return "bad_time_order" }
        if let device = doc["device_id"], !device.isNull, !(device.stringValue.map(isUUID4) ?? false) { return "bad_device_id" }
        if let profile = doc["profile_id"], !profile.isNull, !(profile.stringValue.map(profileID) ?? false) { return "bad_profile_id" }
        guard let deleted = doc["deleted"]?.boolValue else { return "bad_deleted" }
        guard let p = doc["privacy"]?.stringValue, privacy.contains(p) else { return "bad_privacy" }
        if let title = doc["title"], !title.isNull, !shortText(title, 512) { return "bad_title" }
        let text: JSONValue? = doc["text"]?.isNull == false ? doc["text"] : nil
        if let text {
            guard let s = text.stringValue, s.utf8.count <= maxText,
                  !s.unicodeScalars.contains(where: { control($0, allowLines: true) }) else { return "bad_text" }
        }
        if let language = doc["language"], !language.isNull, !(language.stringValue.map(isLanguage) ?? false) { return "bad_language" }
        guard let tags = optionalList(doc, "tags"), tagList(.array(tags)) else { return "bad_tags" }
        guard let links = optionalList(doc, "links"), links.count <= 64,
              links.allSatisfy({ $0.stringValue.map(isURL) ?? false }) else { return "bad_links" }
        guard let files = optionalList(doc, "files"), files.count <= 32, files.allSatisfy(fileOK) else { return "bad_files" }
        guard let refs = optionalList(doc, "refs"), refs.count <= 64, refs.allSatisfy(refOK) else { return "bad_refs" }
        if let source = doc["source"], !source.isNull {
            guard let s = source.objectValue, let trigger = s["trigger"]?.stringValue, triggers.contains(trigger) else { return "bad_source" }
            if let command = s["command"], !command.isNull, !(command.stringValue.map(commandID) ?? false) { return "bad_source" }
        }
        guard let body = doc["body"]?.objectValue else { return "bad_body" }
        if deleted {
            let empty = (doc["title"]?.isNull ?? true) && text == nil && tags.isEmpty && links.isEmpty && files.isEmpty
                && refs.isEmpty && body.isEmpty
            return empty ? nil : "deleted_with_content"
        }
        return bodyOK(kind, body, files, refs) ? nil : "bad_body"
    }

    /// §2.5 on a line's bytes, without its newline.
    public static func problem(of line: some Collection<UInt8>) -> String? {
        if line.count > maxLine { return "too_large" }
        if line.starts(with: [0xEF, 0xBB, 0xBF]) { return "bom" }
        guard let value = try? JSONValue(parsing: Data(line)) else { return "not_json" }
        return problem(of: value)
    }

    /// A valid version, read from a line; nil when §2 says it is not one.
    public static func parse(_ line: some Collection<UInt8>) -> JSONValue? {
        guard problem(of: line) == nil else { return nil }
        return try? JSONValue(parsing: Data(line))
    }

    // MARK: §3 the writer's next version

    /// §3: nil when the writer may append `new` (a valid version) after `last` (the latest version of the same id,
    /// if any) in a folder whose last line has `lastSeq`; otherwise the code it refuses with.
    public static func nextProblem(last: JSONValue?, lastSeq: Int64, new: JSONValue) -> String? {
        if last?["deleted"]?.boolValue == true { return "deleted_item" }
        let want = (last?["rev"]?.numberValue?.int64).map { $0 + 1 } ?? 1
        guard new["rev"]?.numberValue?.int64 == want else { return "bad_rev" }
        if let last {
            if new["kind"] != last["kind"] { return "kind_changed" }
            if new["created_at"] != last["created_at"] { return "created_at_changed" }
        }
        guard new["seq"]?.numberValue?.int64 == lastSeq + 1 else { return "bad_seq" }
        return nil
    }

    // MARK: §4 reading a folder

    /// What reading one folder gives: the latest version of each id (deleted ones too), the last `seq` seen, the
    /// last month written, and how many lines were skipped or were same-rev conflicts.
    public struct Folder: Sendable, Equatable {
        public var items: [String: JSONValue] = [:]
        public var seq: Int64 = 0
        public var month: String?
        public var invalid = 0
        public var conflicts = 0

        public init() {}

        /// The versions in id order.
        public var versions: [JSONValue] { items.keys.sorted().map { items[$0]! } }
    }

    /// §4.1: the parsed index of `app`, or nil when it is discarded.
    static func parseIndex(app: String, _ data: Data) -> (seq: Int64, month: String?, items: [JSONValue])? {
        guard data.count <= maxIndex, let index = try? JSONValue(parsing: data),
              index["contract"]?.stringValue == contract, index["app"]?.stringValue == app,
              let seq = index["seq"]?.numberValue?.int64, seq >= 0, seq <= maxSafe,
              let items = index["items"]?.arrayValue else { return nil }
        let month: String?
        if seq == 0 {
            guard index["log_month"]?.isNull ?? true, items.isEmpty else { return nil }
            month = nil
        } else {
            guard let m = index["log_month"]?.stringValue, isMonth(m) else { return nil }
            month = m
        }
        for item in items {
            guard problem(of: item) == nil, item["app"]?.stringValue == app,
                  let s = item["seq"]?.numberValue?.int64, s <= seq else { return nil }
        }
        return (seq, month, items)
    }

    /// §4: one folder of `app` from its index (if any) and its month files (name → bytes).
    public static func readFolder(app: String, index: Data?, logs: [String: Data]) -> Folder {
        var folder = Folder()
        var fromSeq: Int64 = 0
        if let index, let (seq, month, items) = parseIndex(app: app, index) {
            for item in items { folder.items[item["id"]!.stringValue!] = item }
            fromSeq = seq
            folder.seq = seq
            folder.month = month
        }
        let fromMonth = folder.month
        for name in logs.keys.sorted() where isMonthFile(name) {
            if let fromMonth, String(name.prefix(7)) < fromMonth { continue }
            var any = false
            for line in logs[name]!.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
                guard let doc = parse(line) else { folder.invalid += 1; continue }
                guard doc["app"]?.stringValue == app else { folder.invalid += 1; continue }
                any = true
                let seq = doc["seq"]!.numberValue!.int64!
                folder.seq = max(folder.seq, seq)
                if seq <= fromSeq { continue }
                let id = doc["id"]!.stringValue!
                let rev = doc["rev"]!.numberValue!.int64!
                if let seen = folder.items[id] {
                    let seenRev = seen["rev"]!.numberValue!.int64!
                    if rev < seenRev { continue }
                    if rev == seenRev {
                        if doc != seen { folder.conflicts += 1 }
                        if seq > seen["seq"]!.numberValue!.int64! { folder.items[id] = doc }
                        continue
                    }
                }
                folder.items[id] = doc
            }
            if any { folder.month = String(name.prefix(7)) }
        }
        return folder
    }

    // MARK: §5 joining folders and annotations

    /// The `(app, id)` of an element.
    public struct Key: Sendable, Hashable, Comparable {
        public let app: String
        public let id: String
        public init(app: String, id: String) { self.app = app; self.id = id }
        public static func < (a: Key, b: Key) -> Bool {
            if a.app != b.app { return a.app.utf8.lexicographicallyPrecedes(b.app.utf8) }
            return a.id.utf8.lexicographicallyPrecedes(b.id.utf8)
        }
    }

    /// §5: what a reader shows of an element after its annotations.
    public struct View: Sendable, Equatable {
        public let app: String
        public let id: String
        public let kind: String
        public var title: String?
        public var tags: [String]
        public var done = false
        public var pinned = false
        public var project: String?
        public var annotatedBy: [Key] = []
        /// The element's latest version.
        public let version: JSONValue
    }

    /// §5: the views of every visible element that is not an annotation, by `(app, id)`, from the latest versions
    /// of several folders.
    public static func resolve(_ versions: some Sequence<JSONValue>) -> [View] {
        var items: [Key: JSONValue] = [:]
        for doc in versions {
            items[Key(app: doc["app"]?.stringValue ?? "", id: doc["id"]?.stringValue ?? "")] = doc
        }
        var notes: [Key: [JSONValue]] = [:]
        for doc in items.values where doc["kind"]?.stringValue == "annotation" && doc["deleted"]?.boolValue != true {
            guard let target = doc["refs"]?.arrayValue?.first(where: { $0["rel"]?.stringValue == "annotates" })?["target"]
            else { continue }
            notes[Key(app: target["app"]?.stringValue ?? "", id: target["id"]?.stringValue ?? ""), default: []].append(doc)
        }
        var views: [View] = []
        for key in items.keys.sorted() {
            let doc = items[key]!
            if doc["deleted"]?.boolValue == true || doc["kind"]?.stringValue == "annotation" { continue }
            var view = View(app: key.app, id: key.id, kind: doc["kind"]?.stringValue ?? "",
                            title: doc["title"]?.stringValue,
                            tags: (doc["tags"]?.arrayValue ?? []).compactMap(\.stringValue), version: doc)
            let applied = (notes[key] ?? []).sorted { a, b in
                let ta = a["updated_at"]?.stringValue.flatMap(instant), tb = b["updated_at"]?.stringValue.flatMap(instant)
                if ta != tb, let ta, let tb { return ta < tb }
                let ka = Key(app: a["app"]?.stringValue ?? "", id: a["id"]?.stringValue ?? "")
                let kb = Key(app: b["app"]?.stringValue ?? "", id: b["id"]?.stringValue ?? "")
                return ka < kb
            }
            for note in applied {
                guard let set = note["body"]?["set"]?.objectValue else { continue }
                if let title = set["title"] { view.title = title.stringValue }
                if let done = set["done"]?.boolValue { view.done = done }
                if let pinned = set["pinned"]?.boolValue { view.pinned = pinned }
                if let project = set["project"] { view.project = project.stringValue }
                let removed = Set((set["tags_remove"]?.arrayValue ?? []).compactMap(\.stringValue))
                view.tags.removeAll { removed.contains($0) }
                for tag in (set["tags_add"]?.arrayValue ?? []).compactMap(\.stringValue) where !view.tags.contains(tag) {
                    view.tags.append(tag)
                }
                view.annotatedBy.append(Key(app: note["app"]?.stringValue ?? "", id: note["id"]?.stringValue ?? ""))
            }
            views.append(view)
        }
        return views
    }
}
