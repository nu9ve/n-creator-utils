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
    /// A phone wrote it (the `source:mobile` tag, Navi's convention): the app's own receiver on this Mac keeps it.
    public var mobile: Bool { tags.contains(Tray.mobileTag) }
    /// The tags a row shows: `source:mobile` is how a phone marks its notes, and the origin already says it.
    public var shownTags: [String] { tags.filter { $0 != Tray.mobileTag } }
    /// It came from another device through the suite account (items §1.1): the agent keeps its replica under
    /// `_remote/`, and nüün only reads and annotates it, even a nüün note of another Mac. `remoteName` is the
    /// writer's device name as its replica says it (empty if unknown).
    public let remote: Bool
    public let remoteName: String
    public let remotePlatform: String
    /// When the phone captured it (`body.captured_at`); `createdAt` is when it reached this Mac.
    public let capturedAt: String
    /// The time a person reads as the element's: the capture on the phone when there is one.
    public var shownAt: String { capturedAt.isEmpty ? createdAt : capturedAt }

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
        capturedAt = value["body"]["captured_at"].string
        remote = value["remote"]["device_id"].string.isEmpty == false
        remoteName = value["remote"]["name"].string
        remotePlatform = value["remote"]["platform"].string
    }

    /// What a row shows: its title, else the first line of its text, else its URL.
    public var label: String {
        if !title.isEmpty { return title }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        if !line.isEmpty { return line.count > 120 ? String(line.prefix(119)) + "…" : line }
        return url.isEmpty ? (urls.first ?? itemID) : url
    }

    public var symbol: String { Tray.symbol(kind: kind, voice: voice, favorite: favorite) }

    /// A voice note whose words have not arrived (the audio comes first) or never will (silence, recognition off):
    /// it still shows, by its audio, instead of by its id.
    public var untranscribedVoice: Bool {
        voice && title.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && url.isEmpty && urls.isEmpty
    }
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
    /// Only this app's elements. Applied here, not by the engine (`items_inbox` has no such filter).
    public var app: String?

    public init(kind: String? = nil, profile: String? = nil, project: String? = nil, query: String = "", showDone: Bool = true,
                app: String? = nil) {
        self.app = app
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
    /// How a list of elements is ordered. What is pinned always leads.
    public enum Order: String, CaseIterable, Sendable {
        /// When it was written or said (on the phone, for a phone's note), newest first.
        case recent
        /// The last time it changed, newest first.
        case edited
        /// By app, and within each by `recent`.
        case source
        case name
    }

    /// `items` of `app` (`nil`: every app) in `order`. Times are compared as instants, never as text: the apps
    /// write them with and without fractions of a second.
    public static func arranged(_ items: [TrayItem], by order: Order, app: String? = nil) -> [TrayItem] {
        let full = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let plain = Date.ISO8601FormatStyle()
        func date(_ text: String) -> Date { (try? full.parse(text)) ?? (try? plain.parse(text)) ?? .distantPast }
        let rows = items.enumerated().filter { app == nil || $0.element.app == app }.map {
            (index: $0.offset, item: $0.element, at: date(order == .edited ? $0.element.updatedAt : $0.element.shownAt))
        }
        return rows.sorted { a, b in
            if a.item.pinned != b.item.pinned { return a.item.pinned }
            if order == .source, a.item.app != b.item.app {
                return appName(a.item.app).localizedStandardCompare(appName(b.item.app)) == .orderedAscending
            }
            if order == .name {
                let names = a.item.label.localizedStandardCompare(b.item.label)
                if names != .orderedSame { return names == .orderedAscending }
            }
            return a.at != b.at ? a.at > b.at : a.index < b.index
        }.map(\.item)
    }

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
        case "navi": "Navi"
        default: app
        }
    }

    /// The tag a phone's element carries (Navi's convention, kept as one more tag by every reader).
    public static let mobileTag = "source:mobile"

    /// What Navi's receiver posts, with no object and no data, after it writes a note's audio and again after its text
    /// (inner-core, «Notas móviles»). Only a reason to read again: it may repeat or be lost.
    public static let naviChanged = Notification.Name("app.nu9ve.navi.items.changed")

    /// What the agent posts, with no object and no data, after a pass that changed a replica of another device
    /// (nu9ve-agent-v1 §5.3, `Items.changedNotice` of the core). Only a reason to read again.
    public static let itemsChanged = Notification.Name("app.nu9ve.items.changed")
}

/// Reasons to read the Bandeja again (another app's notice, the app coming back to the front), folded so that a burst
/// becomes one read: while a read runs, any number of new notices leave exactly one more to do.
public final class TrayChangeSignal: @unchecked Sendable {
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private let lock = NSLock()

    /// Listens to each `(center, name)` from now until `stop()` (or until the reader goes away).
    public init(_ sources: [(NotificationCenter, Notification.Name)]) {
        (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let continuation = continuation
        tokens = sources.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: nil) { _ in continuation.yield() })
        }
    }

    public func stop() {
        lock.lock()
        let tokens = self.tokens
        self.tokens = []
        lock.unlock()
        for (center, token) in tokens { center.removeObserver(token) }
        continuation.finish()
    }

    deinit { stop() }
}

/// Only the newest read may show: a read that started earlier and answers later never covers a newer one.
public struct LatestRead: Sendable {
    private var started = 0
    public init() {}
    /// Call before a read; keep the ticket.
    public mutating func begin() -> Int { started += 1; return started }
    /// Whether the read with `ticket` is still the newest one.
    public func isCurrent(_ ticket: Int) -> Bool { ticket == started }
}

public extension Tray {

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

    /// Inicio's Notas rápidas: what is not done, pinned first, then favorite links, then the rest in the
    /// order given, up to `limit`.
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
