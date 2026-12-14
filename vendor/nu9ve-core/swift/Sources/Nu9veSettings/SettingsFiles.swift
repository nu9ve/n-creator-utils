import Foundation
import Nu9veJSON
#if canImport(Darwin)
import Darwin
#endif

/// Why a write did not happen.
public enum SettingsWriteError: Error, Sendable, Equatable {
    /// An entry with a problem of §2.2, with its key.
    case entry(key: String, problem: String)
    /// The file there has a problem of §2.1 and is left as it is.
    case file(String)
    case io(String)
}

extension Settings {
    /// §1: the layer files of `app` (and `profileID`) under the folder, most specific first, as read. An absent
    /// file reads as an empty layer without a problem.
    public static func readLayers(root: URL, app: String, profileID: String?)
        -> [(layer: Layer, url: URL, read: LayerRead)] {
        layerFiles(app: app, profileID: profileID).map { layer, path in
            let url = root.appendingPathComponent(path)
            return (layer, url, readFile(url))
        }
    }

    /// The entries of each layer, for `resolve` and `keys(under:in:)`.
    public static func entries(_ read: [(layer: Layer, url: URL, read: LayerRead)])
        -> [(layer: Layer, entries: [String: JSONValue])] {
        read.map { ($0.layer, $0.read.entries) }
    }

    static func readFile(_ url: URL) -> LayerRead {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return LayerRead() }
        if let size = attributes[.size] as? Int, size > maxFile {
            var read = LayerRead()
            read.problem = "too_large"
            return read
        }
        guard let data = try? Data(contentsOf: url) else { return LayerRead() }
        return readLayer(data)
    }

    /// §5: sets `changes` in the layer file `path` (from `layerFile`) under the folder: a null removes the entry.
    /// Takes `settings.lock` (the same `flock` as the crate), rereads the file, keeps what it does not change and
    /// writes it atomically.
    public static func write(root: URL, path: String, changes: JSONObject) throws(SettingsWriteError) {
        for (key, value) in changes {
            if let problem = entryProblem(key: key, value: value) { throw .entry(key: key, problem: problem) }
        }
        let url = root.appendingPathComponent(path)
        do {
            for dir in [root, url.deletingLastPathComponent()] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
        } catch {
            throw .io(error.localizedDescription)
        }
        let lock = try SettingsLock(root.appendingPathComponent("settings.lock"))
        defer { lock.release() }
        var doc: JSONObject
        if FileManager.default.fileExists(atPath: url.path) {
            let read = readFile(url)
            if let problem = read.problem { throw .file(problem) }
            guard let data = try? Data(contentsOf: url), let value = try? JSONValue(parsing: data),
                  let object = value.objectValue else { throw .file("not_json") }
            doc = object
        } else {
            doc = ["contract": .string(contract), "values": .object(JSONObject())]
        }
        var values = doc["values"]?.objectValue ?? JSONObject()
        for (key, value) in changes {
            // A null removes the entry: the key leaves the file, it is not written as null.
            if value.isNull { values[key] = Optional<JSONValue>.none } else { values[key] = value }
        }
        guard values.count <= maxValues else { throw .file("too_many_values") }
        doc["values"] = .object(values)
        let bytes = Data(JSONValue.object(doc).canonicalText.utf8)
        guard bytes.count <= maxFile else { throw .file("too_large") }
        do {
            try bytes.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw .io(error.localizedDescription)
        }
    }
}

/// An exclusive `flock` on `settings.lock`, waiting up to five seconds.
private final class SettingsLock {
    private let fd: Int32

    init(_ url: URL) throws(SettingsWriteError) {
        fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw .io("open settings.lock: errno \(errno)") }
        let deadline = Date().addingTimeInterval(5)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, Date() < deadline else {
                close(fd)
                throw .io("settings.lock is held by another process")
            }
            usleep(10_000)
        }
    }

    func release() {
        flock(fd, LOCK_UN)
        close(fd)
    }
}
