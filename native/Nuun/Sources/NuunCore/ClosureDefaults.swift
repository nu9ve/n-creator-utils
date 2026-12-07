import Foundation

/// A project's closeout as a step of «Poner al día», prepared without its sheet (decided by the user, 2026-12-06).
///
/// The finals start as the sheet starts them: the saved selection, or the engine's suggestions that are published or
/// a vertical not yet archived. What the step does depends on the project's state:
/// - every chosen delivery published and the list declared complete: complete and release, retire the Clipper edit and
///   send the editorial folder to the Trash;
/// - declared complete with verticals still awaiting publication: complete and release, and retire the Clipper edit;
///   the working copy of an unpublished final stays where it is (closeout contract, 2026-12-02);
/// - not declared complete, or a required kind missing: only back up, which moves nothing.
/// Every chosen delivery published and covering every required kind counts as declared complete (2026-12-06).
/// A step that releases, retires or trashes stops in the run until the person goes on from it.
public enum ClosureDefaults {
    public struct Choice: Equatable, Sendable {
        public var finals: [JSONValue]
        public var required: [String]
        public var noMore: Bool
        /// Complete and release; off is «Sólo respaldar».
        public var release: Bool
        public var retireClipper: Bool
        public var trashEditor: Bool
        public var waitForPublication: Bool
        /// Roles that count from linked projects (a re-recording's final covers this one's requirement).
        public var groupRoles: [String]

        public init(finals: [JSONValue], required: [String], noMore: Bool, release: Bool, retireClipper: Bool,
                    trashEditor: Bool, waitForPublication: Bool, groupRoles: [String] = []) {
            self.finals = finals; self.required = required; self.noMore = noMore; self.release = release
            self.retireClipper = retireClipper; self.trashEditor = trashEditor
            self.waitForPublication = waitForPublication; self.groupRoles = groupRoles
        }

        public var allPublished: Bool { !finals.isEmpty && finals.allSatisfy { $0["published"].bool } }
        var selectedTypes: Set<String> {
            Set(finals.map { $0["role"].string } + groupRoles).subtracting(["auxiliary", ""])
        }
        /// The sheet's «Preparar revisión…»: the list is declared complete and covers every required kind.
        public var canComplete: Bool {
            noMore && !required.isEmpty && Set(required).isSubset(of: selectedTypes)
        }
        /// What goes to `closure_plan`: retiring waits for publication when asked, and the Trash needs a retirement.
        public var mayRetire: Bool { release && retireClipper && (!waitForPublication || allPublished) }
        public var mayTrash: Bool { mayRetire && trashEditor }
        /// It moves something besides copying: the run stops on it until the person goes on.
        public var releases: Bool { release }
    }

    /// The options of the step, in the order of their buttons and pads.
    public enum Option: String, CaseIterable, Sendable {
        case noMore, release, retireClipper, trashEditor, waitForPublication
    }

    static func key(_ value: JSONValue) -> String { value["volume_id"].string + "|" + value["path"].string }

    /// The finals the sheet would start with (`ProjectClosureSheet.load`).
    public static func finals(settings: JSONValue, candidates: [JSONValue], deliveries: [JSONValue]) -> [JSONValue] {
        var picked: [String: JSONValue] = [:]
        for item in settings["finals"].array {
            var value = item.object
            if value["published"] == nil { value["published"] = .bool(settings["published"].bool) }
            if let candidate = candidates.first(where: { key($0) == key(item) }), candidate["publication_changed"].bool {
                value["published"] = candidate["published"]
            }
            picked[key(item)] = .object(value)
        }
        // The same file moved into the published folder: follow it.
        for moved in deliveries where moved["state"].string == "moved" {
            guard let old = picked.removeValue(forKey: key(moved)) else { continue }
            var value = old.object
            value["path"] = moved["current_path"]; value["published"] = .bool(true)
            picked[moved["volume_id"].string + "|" + moved["current_path"].string] = .object(value)
        }
        if settings["updated_at"].string.isEmpty {
            for candidate in candidates where candidate["suggested"].bool
                && (candidate["published"].bool || candidate["role"].string == "vertical" && !candidate["archived"].bool) {
                if picked[key(candidate)] == nil { picked[key(candidate)] = candidate }
            }
        }
        return picked.keys.sorted().compactMap { picked[$0] }
    }

    /// A closeout of this project left halfway (2026-12-07): its reviewed plan stopped in `applying` and it releases
    /// files or retires a Clipper edit, so part of it may be done. The run resumes that same plan instead of planning
    /// again, which would look for the finals it already removed and could never record what the first pass did.
    /// One that only backs up moved nothing: a new plan is the safe way, and the engine refuses to resume it once the
    /// project's choices are saved again.
    public static func interrupted(_ plans: [JSONValue], project: String) -> JSONValue? {
        guard !project.isEmpty else { return nil }
        return plans.filter {
            $0["closure_project_id"].string == project && $0["state"].string == "applying"
                && (!$0["entries"].array.isEmpty || !$0["clipper_retirements"].array.isEmpty)
        }
        .max { $0["created_at"].string < $1["created_at"].string }
    }

    /// The step's starting choice, or nil when there is nothing to choose from (the sheet is needed to find finals).
    public static func choice(settings: JSONValue, candidates: [JSONValue], deliveries: [JSONValue],
                              group: [JSONValue]) -> Choice? {
        let finals = finals(settings: settings, candidates: candidates, deliveries: deliveries)
        guard !finals.isEmpty else { return nil }
        var choice = Choice(finals: finals, required: settings["required"].array.map(\.string).sorted(),
                            noMore: settings["no_more"].bool, release: false, retireClipper: false,
                            trashEditor: false, waitForPublication: false,
                            groupRoles: group.flatMap { $0["finals"].array.map { $0["role"].string } })
        // Everything chosen is published and covers every required kind: the project is finished even if nobody
        // pressed «Ya son todas» (asked by the user, 2026-12-06: what is uploaded, vertical and horizontal, releases).
        var finished = choice
        finished.noMore = true
        if choice.allPublished && finished.canComplete { choice.noMore = true }
        applyState(&choice)
        return choice
    }

    /// The defaults that follow the project's state.
    static func applyState(_ choice: inout Choice) {
        choice.release = choice.canComplete
        choice.retireClipper = choice.release
        choice.trashEditor = choice.release && choice.allPublished
        choice.waitForPublication = false
    }

    /// Whether the option can change now, and why not when it cannot.
    public static func enabled(_ option: Option, _ choice: Choice) -> Bool {
        switch option {
        case .noMore: true
        case .release: choice.canComplete
        case .retireClipper: choice.release
        case .trashEditor: choice.release && choice.retireClipper
        case .waitForPublication: choice.release && choice.retireClipper && !choice.allPublished
        }
    }

    public static func isOn(_ option: Option, _ choice: Choice) -> Bool {
        switch option {
        case .noMore: choice.noMore
        case .release: choice.release
        case .retireClipper: choice.retireClipper
        case .trashEditor: choice.trashEditor
        case .waitForPublication: choice.waitForPublication
        }
    }

    /// One press on an option. «Ya son todas» declares the project finished: the requirements become the chosen kinds
    /// when they do not cover them (the sheet's «Usar los tipos elegidos»), and the finished defaults follow.
    public static func toggle(_ option: Option, _ choice: Choice) -> Choice {
        guard enabled(option, choice) else { return choice }
        var next = choice
        switch option {
        case .noMore:
            next.noMore.toggle()
            if next.noMore && !next.canComplete { next.required = next.selectedTypes.sorted() }
            applyState(&next)
        case .release:
            next.release.toggle()
            if !next.release { next.retireClipper = false; next.trashEditor = false; next.waitForPublication = false }
        case .retireClipper:
            next.retireClipper.toggle()
            if !next.retireClipper { next.trashEditor = false; next.waitForPublication = false }
        case .trashEditor:
            next.trashEditor.toggle()
        case .waitForPublication:
            next.waitForPublication.toggle()
        }
        return next
    }

    /// `closure_save` for this choice (the person's decisions as the sheet saves them).
    public static func saveParams(_ choice: Choice, projectID: JSONValue) -> [String: JSONValue] {
        ["project_id": projectID, "required": .array(choice.required.map(JSONValue.string)),
         "no_more": .bool(choice.noMore), "published": .bool(false), "finals": .array(choice.finals),
         "profile_default": .bool(false)]
    }

    /// `closure_plan` for this choice, without the destinations and the review id.
    public static func planParams(_ choice: Choice, projectID: JSONValue) -> [String: JSONValue] {
        ["project_id": projectID, "release_work": .bool(choice.release), "backup_only": .bool(!choice.release),
         "retire_clipper": .bool(choice.mayRetire), "trash_editor": .bool(choice.mayTrash)]
    }
}
