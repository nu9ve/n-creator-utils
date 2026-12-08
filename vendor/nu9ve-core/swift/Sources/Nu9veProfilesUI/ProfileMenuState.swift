import Foundation
import Nu9veEngine
import Nu9veProfiles

/// One profile as the picker shows it: its id, the name a person reads and its kind (nu9ve-profile-v1 §2).
/// Built from an `AppProfile` (§6) or from the app's own reading of the file.
public struct ProfileChoice: Identifiable, Equatable, Sendable {
    public var id: String
    public var displayName: String
    /// `person`, `team` or `viewer`; another value is shown as a person.
    public var kind: String

    public init(id: String, displayName: String, kind: String) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
    }

    public init(_ profile: AppProfile) {
        self.init(id: profile.profileID, displayName: profile.displayName, kind: profile.kind)
    }

    /// The SF Symbol of its kind.
    public var symbol: String { Self.symbol(kind: kind) }

    public static func symbol(kind: String) -> String {
        switch kind {
        case "team": "person.2.circle"
        case "viewer": "eye.circle"
        default: "person.crop.circle"
        }
    }

    /// The first character of the name, upper-cased, for a round chip; `?` for an empty name.
    public var initial: String { displayName.first.map { String($0).uppercased() } ?? "?" }
}

/// What the profile menu shows, without views: the app's profiles in their order, which one is open, the
/// other profiles of this machine and why switching is not possible now. The app builds it from the file it
/// already read; the core never reads, writes or switches anything.
public struct ProfileMenuState: Equatable, Sendable {
    /// The app's profiles, in the order given (`Nu9veProfiles.forApp`, §6: the default one first).
    public var profiles: [ProfileChoice]
    /// The open profile's id, or nil when the app works without one.
    public var currentID: String?
    /// Profiles of this machine without an entry for the app, in the file's order. Those already in
    /// `profiles` are left out.
    public var others: [ProfileChoice]
    /// Why there are no profiles here (an invalid file, QA without its own file…), already in the person's
    /// language. Shown first, disabled.
    public var problem: String?
    /// Why switching is not possible right now (a recording, a background job…), already in the person's
    /// language. Shown last, disabled; switching and creating are off while it is set.
    public var blocker: String?

    public init(profiles: [ProfileChoice], currentID: String?, others: [ProfileChoice] = [],
                problem: String? = nil, blocker: String? = nil) {
        self.profiles = profiles
        self.currentID = currentID
        let mine = Set(profiles.map(\.id))
        self.others = others.filter { !mine.contains($0.id) }
        self.problem = problem
        self.blocker = blocker
    }

    /// From a parsed document (§2): the app's profiles by §6 and the others in the file's order. A nil
    /// document (no file) gives no profiles.
    public init(document: EngineValue?, app: String, currentID: String?, problem: String? = nil,
                blocker: String? = nil) {
        let mine = Nu9veProfiles.forApp(document, app: app).map(ProfileChoice.init)
        let all: [ProfileChoice] = (document?["profiles"]?.arrayValue ?? []).compactMap { profile in
            guard let id = profile["profile_id"]?.stringValue, let name = profile["display_name"]?.stringValue,
                  let kind = profile["kind"]?.stringValue else { return nil }
            return ProfileChoice(id: id, displayName: name, kind: kind)
        }
        self.init(profiles: mine, currentID: currentID, others: all, problem: problem, blocker: blocker)
    }

    /// The open profile, if it is one of the app's.
    public var current: ProfileChoice? { profiles.first { $0.id == currentID } }

    /// One row per profile of the app, in order, with its marker.
    public var rows: [Row] { profiles.map { Row(choice: $0, isCurrent: $0.id == currentID) } }

    /// Switching, adopting and creating are possible: there is no problem and nothing blocks.
    public var canSwitch: Bool { problem == nil && blocker == nil }

    /// Whether the list of the app's profiles is worth showing: with `hidingSingle`, only when there is a
    /// choice (more than one, or none open).
    public func listsProfiles(hidingSingle: Bool) -> Bool {
        !profiles.isEmpty && (!hidingSingle || profiles.count > 1 || current == nil)
    }

    /// The symbol of the menu's label: the open profile's kind, or a question mark without one.
    public var labelSymbol: String { current?.symbol ?? "person.crop.circle.badge.questionmark" }

    public struct Row: Identifiable, Equatable, Sendable {
        public var choice: ProfileChoice
        public var isCurrent: Bool
        public var id: String { choice.id }
    }
}
