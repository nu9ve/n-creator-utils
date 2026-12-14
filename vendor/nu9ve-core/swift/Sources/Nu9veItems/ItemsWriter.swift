import Foundation
import Nu9veJSON
#if canImport(Darwin)
import Darwin
#endif

/// Why a write did not happen.
public enum ItemsWriterError: Error, Sendable, Equatable {
    /// The version is not valid (§2.5), with its code.
    case invalid(String)
    /// The writer refused it (§3): `bad_rev`, `kind_changed`, `created_at_changed`, `bad_seq`, `deleted_item`.
    case refused(String)
    /// No element with that id in this folder.
    case unknown(String)
    case io(String)
}

/// The writer of `items/<app>/` (nu9ve-items-v1 §3). Every write takes the folder's lock and rereads the folder
/// first, so two processes of the same app never interleave. The same rules as `Writer` of the crate.
public struct ItemsWriter: Sendable {
    public let directory: URL
    public let app: String

    /// The writer of `app` under the root of §1, creating the folders (`0700`).
    public init(root: URL, app: String) throws {
        guard Items.isApp(app) else { throw ItemsWriterError.invalid("bad_app") }
        directory = root.appendingPathComponent(app, isDirectory: true)
        self.app = app
        for dir in [root, directory, directory.appendingPathComponent("log", isDirectory: true)] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
    }

    /// The folder as it is now (§4).
    public func read() -> Items.Folder { Items.readDirectory(directory, app: app) }

    /// A new element of `kind`. `fields` carries the rest of §2 (`privacy`, `text`, `body`…); the writer sets
    /// `contract`, `id`, `app`, `kind`, `rev`, `seq`, `created_at`, `updated_at` and `deleted`.
    @discardableResult
    public func create(kind: String, fields: JSONObject) throws -> JSONValue {
        var doc = fields
        doc["id"] = .string(uid())
        doc["kind"] = .string(kind)
        doc["created_at"] = .string(Items.now())
        return try write(doc, id: nil)
    }

    /// A new version of `id`: its latest version with `changes` set on top (a `null` clears an optional field).
    @discardableResult
    public func update(id: String, changes: JSONObject) throws -> JSONValue {
        try write(changes, id: id)
    }

    /// Deletes `id` (§3.1): a version without content, then the purge of its earlier versions.
    @discardableResult
    public func delete(id: String) throws -> JSONValue {
        let changes: JSONObject = ["deleted": true, "title": nil, "text": nil, "tags": [], "links": [], "files": [],
                                   "refs": [], "source": nil, "body": .object(JSONObject())]
        return try write(changes, id: id)
    }

    private func write(_ fields: JSONObject, id: String?) throws -> JSONValue {
        let lock = try FileLock(directory.appendingPathComponent("writer.lock"))
        defer { lock.release() }
        var folder = read()
        var last: JSONValue?
        if let id {
            guard let found = folder.items[id] else { throw ItemsWriterError.unknown(id) }
            // §3: a deleted id does not come back, whatever the new version says.
            if found["deleted"]?.boolValue == true { throw ItemsWriterError.refused("deleted_item") }
            last = found
        }
        var doc = last?.objectValue ?? JSONObject()
        for (key, value) in fields { doc[key] = value }
        let rev = (last?["rev"]?.numberValue?.int64).map { $0 + 1 } ?? 1
        let now = Items.now()
        doc["contract"] = .string(Items.contract)
        doc["app"] = .string(app)
        doc["rev"] = .int64(rev)
        doc["seq"] = .int64(folder.seq + 1)
        doc["updated_at"] = id == nil ? (doc["created_at"] ?? .string(now)) : .string(now)
        if doc["deleted"] == nil { doc["deleted"] = false }
        let value = JSONValue.object(doc)
        if let code = Items.problem(of: value) { throw ItemsWriterError.invalid(code) }
        if let code = Items.nextProblem(last: last, lastSeq: folder.seq, new: value) { throw ItemsWriterError.refused(code) }
        let line = Array(value.canonicalText.utf8)
        guard line.count <= Items.maxLine else { throw ItemsWriterError.invalid("too_large") }
        // §3: the month of the write, never going back.
        let nowMonth = String(now.prefix(7))
        let month = folder.month.map { $0 > nowMonth ? $0 : nowMonth } ?? nowMonth
        try appendLine(directory.appendingPathComponent("log/\(month).ndjson"), line)
        let newID = value["id"]!.stringValue!
        folder.items[newID] = value
        folder.seq += 1
        folder.month = month
        if value["deleted"]?.boolValue == true { try purge(id: newID, before: folder.seq) }
        // The line already counts: a failed index only makes the next reader read more of the log.
        try? writeIndex(folder)
        return value
    }

    /// §3.1: rewrites each month with earlier versions of `id`, without them.
    private func purge(id: String, before tombstone: Int64) throws {
        let log = directory.appendingPathComponent("log", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: log.path)) ?? []
        for name in names where Items.isMonthFile(name) {
            let url = log.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { continue }
            var kept = Data()
            var changed = false
            var start = data.startIndex
            while start < data.endIndex {
                let end = data[start...].firstIndex(of: UInt8(ascii: "\n")).map { data.index(after: $0) } ?? data.endIndex
                let line = data[start..<end]
                let content = line.last == UInt8(ascii: "\n") ? line.dropLast() : line
                let doc = try? JSONValue(parsing: Data(content))
                if doc?["id"]?.stringValue == id, let seq = doc?["seq"]?.numberValue?.int64, seq < tombstone {
                    changed = true
                } else {
                    kept.append(line)
                }
                start = end
            }
            if changed { try writePrivate(url, kept) }
        }
    }

    private func writeIndex(_ folder: Items.Folder) throws {
        let index: JSONObject = ["contract": .string(Items.contract), "app": .string(app), "seq": .int64(folder.seq),
                                 "log_month": folder.month.map(JSONValue.string) ?? .null,
                                 "items": .array(folder.versions)]
        try writePrivate(directory.appendingPathComponent("index.json"), Data(JSONValue.object(index).canonicalText.utf8))
    }

    private func writePrivate(_ url: URL, _ data: Data) throws {
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw ItemsWriterError.io("\(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private func appendLine(_ url: URL, _ line: [UInt8]) throws {
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ItemsWriterError.io("open \(url.lastPathComponent): errno \(errno)") }
        defer { close(fd) }
        let bytes = line + [UInt8(ascii: "\n")]
        let written = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard written == bytes.count else { throw ItemsWriterError.io("write \(url.lastPathComponent): errno \(errno)") }
        guard fsync(fd) == 0 else { throw ItemsWriterError.io("fsync \(url.lastPathComponent): errno \(errno)") }
    }
}

/// An exclusive `flock` on the writer's lock file, waiting up to five seconds.
private final class FileLock {
    private let fd: Int32

    init(_ url: URL) throws {
        fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw ItemsWriterError.io("open writer.lock: errno \(errno)") }
        let deadline = Date().addingTimeInterval(5)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, Date() < deadline else {
                close(fd)
                throw ItemsWriterError.io("writer.lock is held by another process")
            }
            usleep(10_000)
        }
    }

    func release() {
        flock(fd, LOCK_UN)
        close(fd)
    }
}

extension Items {
    /// A month file is read up to this size; a bigger one is skipped (§9: compaction comes before that).
    static let maxMonth = 512 * 1024 * 1024

    /// Now as RFC 3339 in UTC with milliseconds, as §2 writes it.
    static func now() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date())
    }

    /// A regular file (never through a link) up to `max` bytes; nil when it is not one or is bigger.
    static func readCapped(_ url: URL, max: Int) -> Data? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size <= max else { return nil }
        guard let data = try? Data(contentsOf: url), data.count <= max else { return nil }
        return data
    }

    static func readDirectory(_ directory: URL, app: String) -> Folder {
        let index = readCapped(directory.appendingPathComponent("index.json"), max: maxIndex)
        let log = directory.appendingPathComponent("log", isDirectory: true)
        var logs: [String: Data] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: log.path)) ?? [] where isMonthFile(name) {
            if let data = readCapped(log.appendingPathComponent(name), max: maxMonth) { logs[name] = data }
        }
        return readFolder(app: app, index: index, logs: logs)
    }

    /// §4: the folder of `app` under the root of §1.
    public static func readApp(root: URL, app: String) -> Folder {
        readDirectory(root.appendingPathComponent(app, isDirectory: true), app: app)
    }

    /// §4 and §5: every app folder under the root, by app. Folders that are not app names, and links, are skipped.
    public static func readRoot(_ root: URL) -> [String: Folder] {
        var folders: [String: Folder] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where isApp(name) {
            let url = root.appendingPathComponent(name, isDirectory: true)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeDirectory else { continue }
            folders[name] = readDirectory(url, app: name)
        }
        return folders
    }
}
