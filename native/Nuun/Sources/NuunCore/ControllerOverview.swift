import Foundation
import Nu9veMIDI
import Nu9veSurface

/// What the «Controladores» view shows (nu9ve-surface-v1, core suite-adoption «nüün: los controladores»): every app's
/// controller map on this Mac, by person's profile and device, and what clashes between them. Read only: nüün never
/// edits another app's map (surface §1).
public struct ControllerOverview: Equatable, Sendable {
    public struct Assignment: Equatable, Sendable {
        public var app: String
        public var action: String
        public var argument: String?
        /// From the map's `modes.recording`: active only while someone records.
        public var whileRecording: Bool
        /// The app's map has `enabled: false`: the agent does not use it.
        public var disabled: Bool
    }

    public struct Control: Equatable, Sendable, Identifiable {
        /// The control id of the device's profile, or the label of a raw address.
        public var id: String
        public var label: String
        /// (column, row) on the device's face, from the profile.
        public var grid: [Int]?
        public var assignments: [Assignment]
        /// Apps that claim the control as a zone (§5).
        public var zones: [String]
        /// The control the suite reserves to change page.
        public var isPage: Bool
    }

    public struct Device: Equatable, Sendable, Identifiable {
        public var id: String { "\(person)\u{0}\(match)" }
        public var person: String
        /// The port-name match of the first map that names it.
        public var match: String
        /// The model, when a map names a bundled profile.
        public var model: String?
        /// Columns and rows of the face, when the profile has them.
        public var layout: [Int]?
        public var pageControl: String?
        public var apps: [String]
        public var controls: [Control]
        /// Can be drawn as a face: a layout and at least one control on it.
        public var hasFace: Bool { layout?.count == 2 && controls.contains { $0.grid?.count == 2 } }
    }

    public struct Person: Equatable, Sendable, Identifiable {
        /// `_` without a person's profile, else the `profile_id`.
        public var id: String
        public var devices: [Device]
    }

    public struct Conflict: Equatable, Sendable, Identifiable {
        public enum Winner: Equatable, Sendable {
            /// zone: this app records now.
            case recording(String)
            /// zone, and none of them records: the first to connect.
            case firstConnected
            /// reserved: the page change; the app's action is ignored.
            case pageChange
            /// repeated: the first entry of the map.
            case firstInMap
            /// unreadable: the agent skips the map.
            case skipped
        }
        public var id: String { [kind.rawValue, person, device ?? "", control ?? "", apps.joined(separator: ",")].joined(separator: "\u{0}") }
        public var kind: SurfaceMaps.Conflict.Kind
        public var person: String
        public var device: String?
        public var control: String?
        /// The control's name on the device's profile, else its id.
        public var controlLabel: String?
        public var apps: [String]
        public var winner: Winner
    }

    public var people: [Person]
    public var conflicts: [Conflict]
    /// Maps read (readable or not).
    public var mapCount: Int

    public static let empty = ControllerOverview(people: [], conflicts: [], mapCount: 0)

    /// `recording` are the apps recording now (nu9ve-recording-v1), for who wins a zone.
    public static func build(_ maps: SurfaceMaps, profiles: [MIDIProfile] = MIDIProfile.bundled(), recording: [String] = []) -> ControllerOverview {
        var people: [Person] = []
        for person in Array(Set(maps.entries.map(\.profile))).sorted() {
            var devices: [Device] = []
            var parts: [Int: [(app: String, map: MIDIDeviceMap, enabled: Bool)]] = [:]
            for entry in maps.entries where entry.profile == person {
                guard let file = entry.file else { continue }
                for device in file.devices {
                    let index: Int
                    if let found = devices.firstIndex(where: { overlap($0.match, device.match) }) {
                        index = found
                    } else {
                        index = devices.count
                        devices.append(Device(person: person, match: device.match, model: nil, layout: nil, pageControl: nil, apps: [], controls: []))
                    }
                    parts[index, default: []].append((entry.app, device, file.enabled))
                    if !devices[index].apps.contains(entry.app) { devices[index].apps.append(entry.app) }
                }
            }
            for index in devices.indices {
                let pieces = parts[index] ?? []
                let profile = pieces.lazy.compactMap { piece in piece.map.profile.flatMap { id in profiles.first { $0.id == id } } }.first
                devices[index].model = profile?.name
                devices[index].layout = profile?.layout
                let page = pieces.lazy.compactMap { maps.pageControl(for: $0.map, profiles: profiles) }.first
                devices[index].pageControl = page
                var controls: [String: Control] = [:]
                func touch(_ id: String) {
                    if controls[id] != nil { return }
                    let known = profile?.control(id)
                    controls[id] = Control(id: id, label: known?.label ?? id, grid: known?.grid, assignments: [], zones: [], isPage: id == page)
                }
                func id(of mapping: MIDIMapping) -> String? {
                    if let control = mapping.control { return control }
                    guard let key = mapping.key?.key else { return nil }
                    return profile?.control(key: key).map { profile?.primary($0).id ?? $0.id } ?? key.label
                }
                for piece in pieces {
                    let base = piece.map.mappings.map { ($0, false) }
                    let recordingOnly = (piece.map.modes?.recording?.mappings ?? []).map { ($0, true) }
                    for (mapping, whileRecording) in base + recordingOnly {
                        guard let control = id(of: mapping) else { continue }
                        touch(control)
                        controls[control]!.assignments.append(Assignment(app: piece.app, action: mapping.action, argument: mapping.argument,
                                                                         whileRecording: whileRecording, disabled: !piece.enabled))
                    }
                    for control in Set((piece.map.zones ?? []).flatMap(\.controls)).sorted() {
                        touch(control)
                        if !controls[control]!.zones.contains(piece.app) { controls[control]!.zones.append(piece.app) }
                    }
                }
                if let page { touch(page) }
                // The whole face, so a free control is seen as free.
                for control in profile?.controls ?? [] where control.grid?.count == 2 && control.mirrorOf == nil { touch(control.id) }
                // The profile's order (the face's reading order), then what the profile does not name.
                let order = Dictionary((profile?.controls ?? []).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
                devices[index].controls = controls.values.sorted {
                    (order[$0.id] ?? Int.max, $0.id) < (order[$1.id] ?? Int.max, $1.id)
                }
            }
            people.append(Person(id: person, devices: devices))
        }
        let conflicts = maps.conflicts(profiles: profiles).map { conflict -> Conflict in
            let winner: Conflict.Winner = switch conflict.kind {
            case .zone: recording.first(where: conflict.apps.contains).map(Conflict.Winner.recording) ?? .firstConnected
            case .reserved: .pageChange
            case .repeated: .firstInMap
            case .unreadable: .skipped
            }
            let device = people.first { $0.id == conflict.profile }?.devices.first { device in conflict.device.map { overlap($0, device.match) } ?? false }
            let label = conflict.control.flatMap { id in device?.controls.first { $0.id == id }?.label }
            return Conflict(kind: conflict.kind, person: conflict.profile, device: conflict.device, control: conflict.control,
                            controlLabel: label ?? conflict.control, apps: conflict.apps, winner: winner)
        }
        return ControllerOverview(people: people, conflicts: conflicts, mapCount: maps.entries.count)
    }

    /// The same rule as `SurfaceMaps`: two matches name the same port when one contains the other, ignoring case.
    static func overlap(_ a: String, _ b: String) -> Bool {
        let a = a.lowercased(), b = b.lowercased()
        return a.contains(b) || b.contains(a)
    }
}

/// Reads `controllers/` again when it changes: one `DispatchSource` per folder and file under it, re-armed on each
/// event, never a timer (core suite-adoption «nüün: los controladores», step 3). A folder that does not exist yet
/// is watched from its nearest existing parent, so it is noticed when it appears.
public final class ControllerFolderWatcher: @unchecked Sendable {
    private let root: URL
    private let queue = DispatchQueue(label: "app.nu9ve.media.controllers")
    private let onChange: @Sendable () -> Void
    private var sources: [DispatchSourceFileSystemObject] = []
    private var pending = false
    private var stopped = false

    public init(root: URL, onChange: @escaping @Sendable () -> Void) {
        self.root = root.standardizedFileURL
        self.onChange = onChange
    }

    public func start() { queue.async { self.arm() } }
    public func stop() { queue.sync { stopped = true; disarm() } }
    deinit { for source in sources { source.cancel() } }

    /// The paths watched now (tests).
    public var watched: [String] { queue.sync { watchedPaths } }
    private var watchedPaths: [String] = []

    static func paths(for root: URL) -> [String] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            var parent = root.deletingLastPathComponent()
            while parent.path != "/" && !fm.fileExists(atPath: parent.path) { parent = parent.deletingLastPathComponent() }
            return [parent.path]
        }
        var out = [root.path]
        for name in ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted() where !name.hasPrefix(".") {
            let path = root.appendingPathComponent(name).path
            out.append(path)
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                for file in ((try? fm.contentsOfDirectory(atPath: path)) ?? []).sorted() where file.hasSuffix(".json") {
                    out.append((path as NSString).appendingPathComponent(file))
                }
            }
        }
        return out
    }

    private func disarm() {
        for source in sources { source.cancel() }
        sources = []; watchedPaths = []
    }

    private func arm() {
        guard !stopped else { return }
        disarm()
        for path in Self.paths(for: root) {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                                   eventMask: [.write, .delete, .rename, .extend, .attrib, .link, .revoke],
                                                                   queue: queue)
            source.setEventHandler { [weak self] in self?.changed() }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
            watchedPaths.append(path)
        }
    }

    /// Several events of one save (temporary, rename, attributes) become one reading.
    private func changed() {
        guard !pending, !stopped else { return }
        pending = true
        queue.asyncAfter(deadline: .now() + .milliseconds(150)) {
            self.pending = false
            guard !self.stopped else { return }
            self.arm()
            self.onChange()
        }
    }
}
