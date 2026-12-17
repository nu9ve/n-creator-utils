import Foundation
import Nu9veJSON

/// nu9ve-items-v1 1.1: the replicas of another machine's folders (§1.1), read and joined with the local ones by
/// `(app, id)` (§5.1). Only the reading: the one process that writes replicas is the Rust `ReplicaWriter`.
extension Items {
    /// §1.1: the folder of the replicas under the root.
    public static let remote = "_remote"
    /// §3.2: the contract of `replica.json`.
    public static let replicaContract = "nu9ve-items-replica/1"
    /// The notice the suite agent posts by `DistributedNotificationCenter` after writing a replica (agent §5.3),
    /// without object or data. It may repeat or be lost: reread also when the view opens.
    public static let changedNotice = "app.nu9ve.items.changed"

    /// §1.1: a space id, `^[0-9a-z]{26}$`.
    public static func isSpaceID(_ value: String) -> Bool {
        let b = Array(value.utf8)
        return b.count == 26 && b.allSatisfy { isDigit($0) || isLower($0) }
    }

    /// §1.1: whether a reader reads `_remote/<space_id>/<device_id>/<app>/`.
    public static func isReplica(spaceID: String, deviceID: String, app: String) -> Bool {
        isSpaceID(spaceID) && isUUID4(deviceID) && isApp(app)
    }

    /// §5.1: the version that wins for an `(app, id)` and the folder it came from (`<app>` or
    /// `_remote/<space_id>/<device_id>/<app>`).
    public struct Winner: Sendable, Equatable {
        public let version: JSONValue
        public let from: String
    }

    /// §5.1: joins folders, given as `(path, latest versions)`, by `(app, id)`: the higher `rev` wins; with the same
    /// `rev`, the local folder and then the replica first in byte order of its path. The same `rev` with other
    /// content counts as a conflict.
    public static func join(_ folders: [(path: String, versions: [JSONValue])]) -> (winners: [Key: Winner], conflicts: Int) {
        let order = folders.sorted { a, b in
            let la = !a.path.contains("/"), lb = !b.path.contains("/")
            if la != lb { return la }
            return a.path.utf8.lexicographicallyPrecedes(b.path.utf8)
        }
        var best: [Key: Winner] = [:]
        var conflicts = 0
        for folder in order {
            for doc in folder.versions {
                let key = Key(app: doc["app"]?.stringValue ?? "", id: doc["id"]?.stringValue ?? "")
                let rev = doc["rev"]?.numberValue?.int64 ?? 0
                if let seen = best[key] {
                    let seenRev = seen.version["rev"]?.numberValue?.int64 ?? 0
                    if rev < seenRev { continue }
                    if rev == seenRev {
                        if doc != seen.version { conflicts += 1 }
                        continue
                    }
                }
                best[key] = Winner(version: doc, from: folder.path)
            }
        }
        return (best, conflicts)
    }

    /// One folder under the root: an app's own (`spaceID` is nil) or a replica, with its `replica.json` if valid.
    public struct Source: Sendable, Equatable {
        public let path: String
        public let app: String
        public let directory: URL
        public let folder: Folder
        public let spaceID: String?
        public let deviceID: String?
        public let replica: JSONValue?
        public var isRemote: Bool { spaceID != nil }
    }

    static func subdirectories(_ url: URL) -> [(String, URL)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.compactMap { name in
            let child = url.appendingPathComponent(name, isDirectory: true)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: child.path),
                  attributes[.type] as? FileAttributeType == .typeDirectory else { return nil }
            return (name, child)
        }
    }

    static func replicaState(_ directory: URL, spaceID: String, deviceID: String, app: String) -> JSONValue? {
        guard let data = readCapped(directory.appendingPathComponent("replica.json"), max: 64 * 1024),
              let state = try? JSONValue(parsing: data),
              state["contract"]?.stringValue == replicaContract, state["space_id"]?.stringValue == spaceID,
              state["device_id"]?.stringValue == deviceID, state["app"]?.stringValue == app else { return nil }
        return state
    }

    /// §1.1: every folder under the root, the apps' own first and then the replicas, each in byte order of its path.
    /// Names that are not app names, space ids or UUID 4, and links, are skipped.
    public static func readSources(_ root: URL) -> [Source] {
        var sources: [Source] = []
        for (name, url) in subdirectories(root) where isApp(name) {
            sources.append(Source(path: name, app: name, directory: url, folder: readDirectory(url, app: name),
                                  spaceID: nil, deviceID: nil, replica: nil))
        }
        for (space, spaceURL) in subdirectories(root.appendingPathComponent(remote, isDirectory: true)) where isSpaceID(space) {
            for (device, deviceURL) in subdirectories(spaceURL) where isUUID4(device) {
                for (app, url) in subdirectories(deviceURL) where isApp(app) {
                    sources.append(Source(path: "\(remote)/\(space)/\(device)/\(app)", app: app, directory: url,
                                          folder: readDirectory(url, app: app), spaceID: space, deviceID: device,
                                          replica: replicaState(url, spaceID: space, deviceID: device, app: app)))
                }
            }
        }
        return sources
    }

    /// §4, §5 and §5.1: every app folder under the root, by app, each joined with the replicas of that app (§1.1).
    /// A joined folder keeps the `seq` and month of the local folder (none without one) and adds up the invalid lines
    /// and conflicts of all, those between folders too. ``readSources(_:)`` gives each folder apart.
    public static func readRoot(_ root: URL) -> [String: Folder] {
        var byApp: [String: [Source]] = [:]
        for source in readSources(root) { byApp[source.app, default: []].append(source) }
        var folders: [String: Folder] = [:]
        for (app, group) in byApp {
            var folder = Folder()
            if let local = group.first(where: { !$0.isRemote }) {
                folder.seq = local.folder.seq
                folder.month = local.folder.month
            }
            folder.invalid = group.reduce(0) { $0 + $1.folder.invalid }
            folder.conflicts = group.reduce(0) { $0 + $1.folder.conflicts }
            let joined = join(group.map { (path: $0.path, versions: $0.folder.versions) })
            folder.conflicts += joined.conflicts
            for (key, winner) in joined.winners { folder.items[key.id] = winner.version }
            folders[app] = folder
        }
        return folders
    }
}
