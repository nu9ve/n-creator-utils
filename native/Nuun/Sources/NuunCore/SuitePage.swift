import Foundation

/// The suite page (nu9ve-surface-v1 §12, agent 0.8.0): what a device shows while no connected app has a map for
/// it. It lives under `suitePage` in `controllers/suite.json`, the one file of the folder that is nobody's; nüün is
/// the only app that writes it (its editor in Controladores), and it never touches the rest of the file.
///
/// The editor works on one device (the first of `suitePage.devices`, a Launchpad Pro by default); any other device
/// entry, and argument fields it does not know, are kept as they were.
public struct SuitePage: Equatable, Sendable {
    public enum Action: String, CaseIterable, Sendable {
        case open = "suite.app.open"
        case appAction = "suite.app.action"
        case look = "suite.lights.look"
    }

    public struct Mapping: Equatable, Sendable, Identifiable {
        public var id: String { control }
        public var control: String
        public var action: Action
        public var app: String
        /// `suite.app.open`: a view of the app (its own URL scheme) and a keyboard shortcut once it is in front.
        public var url = ""
        public var keys = ""
        /// `suite.app.action`: the action of the app's catalog and its optional text argument.
        public var appAction = ""
        public var argument = ""
        /// `suite.lights.look`: the look's id as that app sees it.
        public var look = ""
        public var color = ""
        /// Argument fields this editor does not show (`transition`, an object argument), kept on save.
        public var extra: [String: JSONValue] = [:]

        public init(control: String, action: Action, app: String, url: String = "", keys: String = "",
                    appAction: String = "", argument: String = "", look: String = "", color: String = "") {
            self.control = control; self.action = action; self.app = app; self.url = url; self.keys = keys
            self.appAction = appAction; self.argument = argument; self.look = look; self.color = color
        }
    }

    public struct Fill: Equatable, Sendable {
        /// `apps` (installed apps no mapping opens) or `looks` (favorite looks of the apps in `from`).
        public var with: String
        public var from: [String]
        public var controls: [String]
        /// `apps` only (surface §12.2, agent 0.10.1): these apps first, in this order, then the rest alphabetically.
        /// Empty writes no `order`.
        public var order: [String]

        public init(with: String, from: [String] = [], controls: [String], order: [String] = []) {
            self.with = with; self.from = from; self.controls = controls; self.order = order
        }
    }

    public var enabled = true
    public var match = "Launchpad Pro"
    public var profile: String? = "novation-launchpad-pro"
    public var mappings: [Mapping] = []
    public var fills: [Fill] = []
    /// Other `suitePage.devices` entries, untouched.
    public var otherDevices: [JSONValue] = []

    public init(enabled: Bool = true, match: String = "Launchpad Pro", profile: String? = "novation-launchpad-pro",
                mappings: [Mapping] = [], fills: [Fill] = []) {
        self.enabled = enabled; self.match = match; self.profile = profile; self.mappings = mappings; self.fills = fills
    }

    /// The nine apps of the suite page, in the order the person chose on 2026-12-14: alphabetically down the left
    /// column, Fractos in the bottom corner (`bottom-1`).
    public static let suiteOrder = ["curado", "jiu", "kyu", "neuf", "nove", "nuun", "soundbender", "stalker", "fractos"]

    /// The default page (decision of 2026-12-14): the installed apps fill `left-1`…`left-8` and `bottom-1` in
    /// `suiteOrder`, none placed by hand except Stalker on `left-8`, which opens its Controles (the fill skips it);
    /// record and voice note at the top right (in the Launchpad Pro profile `pad-1-x` is the top row); the favorite
    /// looks of nüün and Stalker at the bottom left. The `suite.app.open` carry no `color`: the agent paints each app
    /// with its own (surface §12.4). It only applies by itself to someone without `suitePage` (`writeDefault`); the
    /// editor offers it over an existing page.
    public static let proposal = SuitePage(mappings: [
        Mapping(control: "left-8", action: .open, app: "stalker", url: "stalker://controls"),
        Mapping(control: "pad-1-8", action: .appAction, app: "stalker", appAction: "recording.toggle", color: "red"),
        Mapping(control: "pad-1-7", action: .appAction, app: "stalker", appAction: "notes.capture", argument: "toggle",
                color: "orange"),
    ], fills: [
        Fill(with: "apps", controls: (1...8).map { "left-\($0)" } + ["bottom-1"], order: suiteOrder),
        Fill(with: "looks", from: ["nuun", "stalker"], controls: ["pad-8-1", "pad-8-2", "pad-8-3", "pad-7-1", "pad-7-2", "pad-7-3"]),
    ])

    /// nüün's own color in `installed/nuun.json` (nu9ve-registry-v1 §10.1), one of the nine and unique in the suite
    /// (decision of 2026-12-14).
    public static let ownColor = "yellow"

    public static let colors = ["red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink", "white"]

    public func mapping(_ control: String) -> Mapping? { mappings.first { $0.control == control } }

    /// Sets or removes (nil) the mapping of one control.
    public mutating func set(_ control: String, _ mapping: Mapping?) {
        mappings.removeAll { $0.control == control }
        if var mapping { mapping.control = control; mappings.append(mapping) }
    }

    // MARK: Reading and writing

    public enum Problem: Error, Equatable {
        /// `suite.json` exists and is not a JSON object: never overwritten (surface §6).
        case invalidSuiteFile
    }

    public static func suiteFile(in folder: URL) -> URL { folder.appendingPathComponent("suite.json") }

    /// The page in `controllers/suite.json`: nil without the file or without `suitePage`.
    public static func read(folder: URL) throws -> SuitePage? {
        let file = suiteFile(in: folder)
        guard let data = try? Data(contentsOf: file) else { return nil }
        guard case .object(let suite) = try? JSONValue.parse(data) else { throw Problem.invalidSuiteFile }
        return suite["suitePage"].flatMap(parse)
    }

    public static func parse(_ value: JSONValue) -> SuitePage? {
        guard case .object = value else { return nil }
        var page = SuitePage(enabled: value["enabled"] == .null ? true : value["enabled"].bool, mappings: [], fills: [])
        var devices = value["devices"].array
        guard !devices.isEmpty else { return page }
        let device = devices.removeFirst()
        page.otherDevices = devices
        page.match = device["match"].string
        page.profile = device["profile"].string.isEmpty ? nil : device["profile"].string
        for raw in device["mappings"].array {
            guard let action = Action(rawValue: raw["action"].string), !raw["control"].string.isEmpty else { continue }
            var argument = raw["argument"].object
            var mapping = Mapping(control: raw["control"].string, action: action, app: argument["app"]?.string ?? "",
                                  color: raw["color"].string)
            argument["app"] = nil
            switch action {
            case .open:
                mapping.url = argument.removeValue(forKey: "url")?.string ?? ""
                mapping.keys = argument.removeValue(forKey: "keys")?.string ?? ""
            case .appAction:
                mapping.appAction = argument.removeValue(forKey: "action")?.string ?? ""
                if case .string(let text)? = argument["argument"] {
                    mapping.argument = text
                    argument["argument"] = nil
                }
            case .look:
                mapping.look = argument.removeValue(forKey: "look")?.string ?? ""
            }
            mapping.extra = argument
            page.mappings.append(mapping)
        }
        page.fills = device["fill"].array.map {
            Fill(with: $0["with"].string, from: $0["from"].array.map(\.string), controls: $0["controls"].array.map(\.string),
                 order: $0["order"].array.map(\.string))
        }
        return page
    }

    public var json: JSONValue {
        let mappings: [JSONValue] = self.mappings.map { m in
            var argument = m.extra
            argument["app"] = .string(m.app)
            switch m.action {
            case .open:
                if !m.url.isEmpty { argument["url"] = .string(m.url) }
                if !m.keys.isEmpty { argument["keys"] = .string(m.keys) }
            case .appAction:
                argument["action"] = .string(m.appAction)
                if !m.argument.isEmpty { argument["argument"] = .string(m.argument) }
            case .look:
                argument["look"] = .string(m.look)
            }
            var entry: [String: JSONValue] = ["control": .string(m.control), "action": .string(m.action.rawValue),
                                              "argument": .object(argument)]
            if !m.color.isEmpty { entry["color"] = .string(m.color) }
            return .object(entry)
        }
        var device: [String: JSONValue] = ["match": .string(match), "mappings": .array(mappings)]
        if let profile { device["profile"] = .string(profile) }
        if !fills.isEmpty {
            device["fill"] = .array(fills.map { fill in
                var entry: [String: JSONValue] = ["with": .string(fill.with), "controls": .array(fill.controls.map(JSONValue.string))]
                if fill.with == "looks" { entry["from"] = .array(fill.from.map(JSONValue.string)) }
                if fill.with == "apps", !fill.order.isEmpty { entry["order"] = .array(fill.order.map(JSONValue.string)) }
                return .object(entry)
            })
        }
        return .object(["enabled": .bool(enabled), "devices": .array([.object(device)] + otherDevices)])
    }

    /// Writes the page (nil removes it) into `suite.json`, keeping every other key; a new file gets
    /// `schemaVersion: 1`. An existing file that is not a JSON object is refused, never overwritten.
    public static func write(_ page: SuitePage?, folder: URL) throws {
        let file = suiteFile(in: folder)
        var suite: [String: JSONValue] = ["schemaVersion": .integer(1)]
        if let data = try? Data(contentsOf: file) {
            guard case .object(let existing) = try? JSONValue.parse(data) else { throw Problem.invalidSuiteFile }
            suite = existing
        }
        suite["suitePage"] = page?.json
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(JSONValue.object(suite)).write(to: file, options: .atomic)
    }

    /// Writes `proposal` only when `suite.json` has no `suitePage` (missing file included) and says whether it
    /// did. A page the person already has, even an empty or switched off one, is left byte for byte.
    @discardableResult
    public static func writeDefault(folder: URL) throws -> Bool {
        let file = suiteFile(in: folder)
        if let data = try? Data(contentsOf: file) {
            guard case .object(let suite) = try? JSONValue.parse(data) else { throw Problem.invalidSuiteFile }
            if suite["suitePage"] != nil { return false }
        }
        try write(.proposal, folder: folder)
        return true
    }

    // MARK: What the device shows

    public enum CellKind: Equatable, Sendable { case open, appAction, look, fillApp, fillLook }

    public struct Cell: Equatable, Sendable {
        public var kind: CellKind
        /// The app it opens or acts on; for a look fill, the apps whose favorites go there.
        public var app: String
        public var detail: String
        public var color: String
    }

    /// The agent's §12.2 rule, as far as nüün can tell without the lights library: the mappings, then `fill` in
    /// order on the controls no mapping uses. `apps` takes the installed apps no mapping opens: those of `order` first,
    /// in that order (skipping repeats), then the rest alphabetically; a
    /// `looks` fill marks its controls as «a favorite of these apps» (which favorite is the agent's to resolve).
    /// `colors` are the apps' own colors of `installed/` (`installedColors`): a `suite.app.open` without `color`, and
    /// an app a fill puts, shows that one, as the agent paints it from 0.9.0 (surface §12.4).
    public func preview(installed: [String], colors: [String: String] = [:]) -> [String: Cell] {
        var cells: [String: Cell] = [:]
        for m in mappings {
            switch m.action {
            case .open:
                cells[m.control] = Cell(kind: .open, app: m.app, detail: m.url.isEmpty ? m.keys : m.url,
                                        color: m.color.isEmpty ? colors[m.app] ?? "" : m.color)
            case .appAction:
                cells[m.control] = Cell(kind: .appAction, app: m.app,
                                        detail: m.argument.isEmpty ? m.appAction : "\(m.appAction) · \(m.argument)", color: m.color)
            case .look: cells[m.control] = Cell(kind: .look, app: m.app, detail: m.look, color: m.color)
            }
        }
        var opened = Set(mappings.filter { $0.action == .open }.map(\.app))
        for fill in fills {
            let free = fill.controls.filter { cells[$0] == nil }
            switch fill.with {
            case "apps":
                let available = Set(installed).subtracting(opened)
                var apps: [String] = []
                for app in fill.order where available.contains(app) && !apps.contains(app) { apps.append(app) }
                apps += available.subtracting(apps).sorted()
                for (control, app) in zip(free, apps) {
                    cells[control] = Cell(kind: .fillApp, app: app, detail: "", color: colors[app] ?? "")
                    opened.insert(app)
                }
            case "looks":
                for control in free {
                    cells[control] = Cell(kind: .fillLook, app: fill.from.joined(separator: ", "), detail: "", color: "")
                }
            default: break
            }
        }
        return cells
    }

    /// The apps of `installed/` (nu9ve-registry-v1 §10): one valid `<app>.json` each. In QA `home` is the QA root.
    public static func installedApps(home: URL) -> [String] { installedRecords(home: home).map(\.app).sorted() }

    /// The own color of each installed app that names one of the nine (registry §10.1); any other is ignored.
    public static func installedColors(home: URL) -> [String: String] {
        Dictionary(installedRecords(home: home).compactMap { record in
            colors.contains(record.color) ? (record.app, record.color) : nil
        }, uniquingKeysWith: { first, _ in first })
    }

    private static func installedRecords(home: URL) -> [(app: String, color: String)] {
        let folder = home.appendingPathComponent("Library/Application Support/nu9ve/installed", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> (app: String, color: String)? in
            guard name.hasSuffix(".json"), let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let doc = try? JSONValue.parse(data), !doc["app"].string.isEmpty,
                  doc["app"].string + ".json" == name else { return nil }
            return (doc["app"].string, doc["color"].string)
        }
    }
}
