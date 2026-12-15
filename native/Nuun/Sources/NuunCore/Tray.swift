import Foundation

/// The Bandeja: the suite's elements (nu9ve-items-v1) as the engine's `items_inbox` joins them, every app's folder
/// with the annotations applied. Values only; the window and the engine do the rest.
public struct TrayItem: Identifiable, Equatable, Sendable {
    /// `(app, id)` is the key (§5): two apps may share an id.
    public var id: String { "\(app)/\(itemID)" }
    public let app: String
    public let itemID: String
    public let kind: String
    /// nüün wrote it: only these can be edited or deleted here; anyone's can be annotated.
    public let own: Bool
    public let title: String
    public let text: String
    public let tags: [String]
    public let done: Bool
    public let pinned: Bool
    public let project: String
    public let profileID: String
    public let createdAt: String
    public let updatedAt: String
    public let trigger: String
    public let command: String
    /// A `link`'s own URL (`body.url`); `urls` adds those of `links` and of the text.
    public let url: String
    public let urls: [String]
    public let favorite: Bool
    /// The Brave profile directory a saved link opens with (`body.browser_profile`).
    public let browserProfile: String
    /// A note said to the microphone (`body.input: voice`), with its audio file and how it was transcribed.
    public let voice: Bool
    public let duration: Double
    public let audioPath: String
    public let transcriptModel: String
    public let transcriptFinal: Bool?
    /// Who annotated it, in the order the annotations were applied.
    public let annotatedBy: [String]

    public init(_ value: JSONValue) {
        app = value["app"].string
        itemID = value["id"].string
        kind = value["kind"].string
        own = value["own"].bool
        title = value["title"].string
        text = value["text"].string
        tags = value["tags"].array.map(\.string).filter { !$0.isEmpty }
        done = value["done"].bool
        pinned = value["pinned"].bool
        project = value["project"].string
        profileID = value["profile_id"].string
        createdAt = value["created_at"].string
        updatedAt = value["updated_at"].string
        trigger = value["source"]["trigger"].string
        command = value["source"]["command"].string
        url = value["url"].string
        urls = value["urls"].array.map(\.string).filter { !$0.isEmpty }
        favorite = value["favorite"].bool
        browserProfile = value["browser_profile"].string
        voice = value["voice"].bool
        duration = value["duration_s"].double
        audioPath = value["audio"]["path"].string
        transcriptModel = value["transcript"]["model"].string
        transcriptFinal = { if case .bool(let b) = value["transcript"]["final"] { return b }; return nil }()
        annotatedBy = value["annotated_by"].array.map { $0["app"].string }
    }

    /// What a row shows: its title, else the first line of its text, else its URL.
    public var label: String {
        if !title.isEmpty { return title }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        if !line.isEmpty { return line.count > 120 ? String(line.prefix(119)) + "…" : line }
        return url.isEmpty ? (urls.first ?? itemID) : url
    }

    public var symbol: String { Tray.symbol(kind: kind, voice: voice, favorite: favorite) }
}

/// A URL inside a note or an idea, with the element it comes from (Enlaces shows them under the saved links).
public struct TrayNoteLink: Identifiable, Equatable, Sendable {
    public var id: String { "\(fromApp)/\(fromID)/\(url)" }
    public let url: String
    /// The id of nüün's own `link` with the same URL, when it is already saved.
    public let saved: String
    public let fromApp: String
    public let fromID: String
    public let fromKind: String
    public let fromTitle: String
    public let excerpt: String
    public let createdAt: String
    public let trigger: String

    public init(_ value: JSONValue) {
        url = value["url"].string
        saved = value["saved"].string
        let from = value["from"]
        fromApp = from["app"].string
        fromID = from["id"].string
        fromKind = from["kind"].string
        fromTitle = from["title"].string
        excerpt = from["excerpt"].string
        createdAt = from["created_at"].string
        trigger = from["source"]["trigger"].string
    }
}

/// One answer of `items_inbox`.
public struct TrayPage: Equatable, Sendable {
    public var items: [TrayItem]
    public var noteLinks: [TrayNoteLink]
    /// Elements per kind before the filters, for the kind picker.
    public var kinds: [String: Int]
    public var profiles: [String]
    public var projects: [String]
    public var apps: [String]
    /// `done`, `pending` (the old links still wait for their migration) or `none`.
    public var migration: String

    public static let empty = TrayPage(items: [], noteLinks: [], kinds: [:], profiles: [], projects: [], apps: [], migration: "")

    public init(items: [TrayItem], noteLinks: [TrayNoteLink], kinds: [String: Int], profiles: [String], projects: [String],
                apps: [String], migration: String) {
        self.items = items; self.noteLinks = noteLinks; self.kinds = kinds; self.profiles = profiles
        self.projects = projects; self.apps = apps; self.migration = migration
    }

    public init(_ value: JSONValue) {
        items = value["items"].array.map(TrayItem.init)
        noteLinks = value["note_links"].array.map(TrayNoteLink.init)
        kinds = value["facets"]["kinds"].object.mapValues { Int($0.double) }
        profiles = value["facets"]["profiles"].array.map(\.string)
        projects = value["facets"]["projects"].array.map(\.string)
        apps = value["facets"]["apps"].array.map(\.string)
        migration = value["migration"]["state"].string
    }
}

/// What the Bandeja asks for. `nil` is «any»; an empty profile or project is «without one».
public struct TrayFilter: Equatable, Sendable {
    public var kind: String?
    public var profile: String?
    public var project: String?
    public var query = ""
    public var showDone = true

    public init(kind: String? = nil, profile: String? = nil, project: String? = nil, query: String = "", showDone: Bool = true) {
        self.kind = kind; self.profile = profile; self.project = project; self.query = query; self.showDone = showDone
    }

    /// The parameters of `items_inbox`.
    public var params: [String: JSONValue] {
        var params: [String: JSONValue] = [:]
        if let kind, !kind.isEmpty { params["kind"] = .string(kind) }
        if let profile { params["profile"] = .string(profile) }
        if let project { params["project"] = .string(project) }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { params["q"] = .string(query) }
        if !showDone { params["done"] = .bool(false) }
        return params
    }
}

public enum Tray {
    /// The kinds the Bandeja filters by, in the picker's order.
    public static let kinds = ["note", "link", "idea", "sound"]

    public static func symbol(kind: String, voice: Bool = false, favorite: Bool = false) -> String {
        switch kind {
        case "note": voice ? "waveform" : "note.text"
        case "link": favorite ? "star.fill" : "link"
        case "idea": "lightbulb"
        case "sound": "speaker.wave.2"
        default: "square.dashed"
        }
    }

    /// How an app is written for a person.
    public static func appName(_ app: String) -> String {
        switch app {
        case "nuun": "nüün"
        case "stalker": "Stalker"
        case "soundbender": "SoundBender"
        case "clipper": "Clipper"
        case "atlas": "Atlas"
        case "kyu": "Kyū"
        case "fractos": "Fractos"
        default: app
        }
    }

    /// The annotation of `set` to send for a tag typed by the person: several separated by commas, trimmed, and
    /// only those the element does not have yet. `nil` when there is nothing to add.
    public static func tagsToAdd(_ typed: String, existing: [String]) -> [String]? {
        var tags: [String] = []
        for part in typed.split(separator: ",") {
            let tag = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tag.isEmpty, !existing.contains(tag), !tags.contains(tag) { tags.append(String(tag.prefix(64))) }
        }
        return tags.isEmpty ? nil : tags
    }

    /// What the quick entry of Notas rápidas saves. Several HTTP or HTTPS URLs and nothing else (a pasted list) are
    /// one link each; any other text is one `items_save`, where the engine keeps a lone URL as a link and the rest as
    /// a note. `nil` when there is nothing to save.
    public enum QuickEntry: Equatable, Sendable {
        case links([String])
        case text(String)
    }

    public static func quickEntry(_ typed: String) -> QuickEntry? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if parts.count > 1, parts.allSatisfy(isWebURL) { return .links(parts) }
        return .text(text)
    }

    /// An `http` or `https` URL with a host.
    public static func isWebURL(_ text: String) -> Bool {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else { return false }
        return true
    }

    /// Inicio's Notas rápidas: what is not done, pinned first, then favorite links, then the most recent (the
    /// engine's order), up to `limit`.
    public static func quickItems(_ items: [TrayItem], limit: Int = 6) -> [TrayItem] {
        let open = items.filter { !$0.done }
        let rank = { (item: TrayItem) -> Int in item.pinned ? 0 : (item.kind == "link" && item.favorite ? 1 : 2) }
        let ordered = open.enumerated().sorted {
            let (a, b) = (rank($0.element), rank($1.element))
            return a != b ? a < b : $0.offset < $1.offset
        }
        return Array(ordered.map(\.element).prefix(limit))
    }

    /// Links first by favorite, then by label: the order of Inicio's quick list.
    public static func quickLinks(_ items: [TrayItem], limit: Int = 5) -> [TrayItem] {
        Array(items.filter { $0.kind == "link" }.sorted {
            if $0.favorite != $1.favorite { return $0.favorite }
            return $0.label.localizedStandardCompare($1.label) == .orderedAscending
        }.prefix(limit))
    }
}
