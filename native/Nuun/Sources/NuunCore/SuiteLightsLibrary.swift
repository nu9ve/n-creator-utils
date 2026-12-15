import Foundation
import Observation
import Nu9veLights

/// L2-nüün: the suite's looks and groups, edited beside «Controladores» (docs/features/home-lights.md#luces-de-la-suite).
/// What nüün edits is a draft of the suite layer (`suite.json`: looks and groups) and of its own selection (`nuun.json`:
/// what it shows and its favorites). Nothing is written until the person reviews the changes; then everything goes
/// through the agent, the only writer of those files (nu9ve-lights-v1 §5): the looks with `lights_library_write`, the
/// groups one at a time with `lights_group_set`, `lights_group_delete` and `lights_groups_order` (§5.1).
///
/// The pure part: the library read from both files, the draft's edits and the changes between two libraries.
public struct SuiteLightsLibrary: Equatable, Sendable {
    public struct Look: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var color: String?
        public var transition: String?
        /// The rest of the look as its file has it (`states` or `scene`, `origin`, fields nüün does not know), as JSON
        /// with sorted keys: kept as it is unless the person takes the lights again.
        public var body: Data

        public init(id: String, title: String, color: String? = nil, transition: String? = nil, body: Data) {
            self.id = id; self.title = title; self.color = color; self.transition = transition; self.body = body
        }

        init?(_ object: [String: Any]) {
            guard let id = object["id"] as? String else { return nil }
            var rest = object
            for key in ["id", "title", "color", "transition"] { rest.removeValue(forKey: key) }
            self.init(id: id, title: object["title"] as? String ?? id, color: object["color"] as? String,
                      transition: object["transition"] as? String, body: SuiteLightsLibrary.json(rest))
        }

        /// The look as it goes in its file.
        public var object: [String: Any] {
            var out = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            out["id"] = id
            out["title"] = title
            if let color { out["color"] = color }
            if let transition { out["transition"] = transition }
            return out
        }

        /// The targets its `states` name, in order (none for a scene).
        public var targets: [String] { (object["states"] as? [[String: Any]] ?? []).compactMap { $0["target"] as? String } }
        public var scene: String? { object["scene"] as? String }
    }

    public struct Group: Identifiable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var members: [String]
        public init(id: String, title: String, members: [String]) { self.id = id; self.title = title; self.members = members }
    }

    /// The suite's looks, in the file's order («Todos los de la suite», §5).
    public var looks: [Look]
    /// The suite's groups (`suite:group:<name>`), in the file's order.
    public var groups: [Group]
    /// nüün's own looks (`nuun.json`): they can be favorites; they are not edited here.
    public var own: [Look]
    /// The suite looks nüün shows (`selection.show`), in order.
    public var show: [String]
    /// nüün's favorites (`selection.favorites`), in order: suite or own looks.
    public var favorites: [String]
    /// The look the agent puts while something records (`recording.look`, §5.1): it cannot be deleted from here.
    public var recordingLook: String?

    public init(looks: [Look] = [], groups: [Group] = [], own: [Look] = [], show: [String] = [], favorites: [String] = [],
                recordingLook: String? = nil) {
        self.looks = looks; self.groups = groups; self.own = own; self.show = show; self.favorites = favorites
        self.recordingLook = recordingLook
    }

    /// The library from the two files as the agent gave them; `nil` is a file that is not there yet.
    public init(suite: [String: Any]?, app: [String: Any]?) {
        looks = (suite?["looks"] as? [[String: Any]] ?? []).compactMap(Look.init)
        groups = (suite?["groups"] as? [[String: Any]] ?? []).compactMap { g in
            (g["id"] as? String).map { Group(id: $0, title: g["title"] as? String ?? $0, members: g["members"] as? [String] ?? []) }
        }
        recordingLook = (suite?["recording"] as? [String: Any])?["look"] as? String
        own = (app?["looks"] as? [[String: Any]] ?? []).compactMap(Look.init)
        let selection = app?["selection"] as? [String: Any]
        show = selection?["show"] as? [String] ?? []
        favorites = selection?["favorites"] as? [String] ?? []
    }

    static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    public func look(_ id: String) -> Look? { looks.first { $0.id == id } ?? own.first { $0.id == id } }
    public func group(_ id: String) -> Group? { groups.first { $0.id == id } }

    // MARK: edits of the draft

    /// A new suite look at the end, with `states` (§4) taken from the lights. Returns its id.
    @discardableResult
    public mutating func addLook(title: String, states: [[String: Any]], color: String? = nil, transition: String? = nil) -> String {
        let taken = Set(looks.map(\.id) + own.map(\.id))
        let id = HomeLights.lookID(title: title, taken: taken)
        looks.append(Look(id: id, title: Self.clean(title), color: color, transition: transition, body: Self.json(["states": states])))
        return id
    }

    /// The look asks for `states` again (and no longer recalls a scene).
    public mutating func retake(look id: String, states: [[String: Any]]) {
        guard let i = looks.firstIndex(where: { $0.id == id }) else { return }
        var rest = (try? JSONSerialization.jsonObject(with: looks[i].body)) as? [String: Any] ?? [:]
        rest.removeValue(forKey: "scene")
        rest["states"] = states
        looks[i].body = Self.json(rest)
    }

    public mutating func rename(look id: String, to title: String) {
        let title = Self.clean(title)
        guard !title.isEmpty, let i = looks.firstIndex(where: { $0.id == id }) else { return }
        looks[i].title = title
    }

    public mutating func setColor(look id: String, _ color: String?) {
        guard let i = looks.firstIndex(where: { $0.id == id }) else { return }
        looks[i].color = color.flatMap { HomeLights.rgb(hex: $0) != nil ? $0.lowercased() : nil }
    }

    public mutating func setTransition(look id: String, _ transition: String?) {
        guard let i = looks.firstIndex(where: { $0.id == id }) else { return }
        looks[i].transition = transition
    }

    public mutating func moveLooks(from source: IndexSet, to destination: Int) { Self.move(&looks, from: source, to: destination) }

    /// Why a suite look cannot go: it is the recording look. `nil` when it can.
    public func blockedDeletion(look id: String) -> String? { id == recordingLook ? id : nil }

    /// Deletes a suite look and takes it out of nüün's selection. Not the recording look (§5.1).
    @discardableResult
    public mutating func delete(look id: String) -> Bool {
        guard blockedDeletion(look: id) == nil, looks.contains(where: { $0.id == id }) else { return false }
        looks.removeAll { $0.id == id }
        show.removeAll { $0 == id }
        if !own.contains(where: { $0.id == id }) { favorites.removeAll { $0 == id } }
        return true
    }

    /// A new group of the suite at the end (`suite:group:<name>`, §1). Returns its id.
    @discardableResult
    public mutating func addGroup(title: String, members: [String]) -> String {
        let prefix = "suite:group:"
        let taken = Set(groups.map { String($0.id.dropFirst(prefix.count)) })
        let id = prefix + HomeLights.lookID(title: title, taken: taken)
        groups.append(Group(id: id, title: Self.clean(title), members: members))
        return id
    }

    public mutating func rename(group id: String, to title: String) {
        let title = Self.clean(title)
        guard !title.isEmpty, let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].title = title
    }

    public mutating func setMembers(group id: String, _ members: [String]) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].members = Array(members.prefix(128))
    }

    public mutating func moveGroups(from source: IndexSet, to destination: Int) { Self.move(&groups, from: source, to: destination) }

    /// The suite looks of the draft that name the group: while any does, the group stays (the agent would refuse it
    /// with `in_use`, and a look aimed at a missing group would be skipped without anyone seeing it, §5.1).
    public func looks(using group: String) -> [Look] { looks.filter { $0.targets.contains(group) } }

    @discardableResult
    public mutating func delete(group id: String) -> Bool {
        guard looks(using: id).isEmpty, groups.contains(where: { $0.id == id }) else { return false }
        groups.removeAll { $0.id == id }
        return true
    }

    public mutating func setFavorite(_ id: String, _ on: Bool) {
        favorites.removeAll { $0 == id }
        if on { favorites.append(id) }
    }

    public mutating func setShown(_ id: String, _ on: Bool) {
        show.removeAll { $0 == id }
        if on { show.append(id) }
    }

    public mutating func moveFavorites(from source: IndexSet, to destination: Int) { Self.move(&favorites, from: source, to: destination) }

    static func clean(_ title: String) -> String { String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }

    static func move<T>(_ items: inout [T], from source: IndexSet, to destination: Int) {
        let moving = source.sorted().filter { items.indices.contains($0) }.map { items[$0] }
        let before = source.filter { $0 < destination }.count
        for i in source.sorted(by: >) where items.indices.contains(i) { items.remove(at: i) }
        items.insert(contentsOf: moving, at: max(0, min(items.count, destination - before)))
    }

    // MARK: what is wrong before writing

    /// A problem that keeps the draft from being written, in the contract's terms (§4, §5.1), or `nil`.
    public var problem: Problem? {
        if let g = groups.first(where: { $0.members.isEmpty }) { return .emptyGroup(g.title) }
        if let l = looks.first(where: { $0.title.isEmpty }) { return .untitled(l.id) }
        if let g = groups.first(where: { $0.title.isEmpty }) { return .untitled(g.id) }
        return nil
    }

    public enum Problem: Equatable, Sendable {
        case emptyGroup(String)
        case untitled(String)
    }

    // MARK: the review

    /// One line of the review, from the library read to the draft.
    public enum Change: Equatable, Sendable, Hashable {
        case lookCreated(String)
        case lookRenamed(from: String, to: String)
        /// Color, transition or the lights it asks for.
        case lookEdited(String)
        case lookDeleted(String)
        case looksReordered
        case groupCreated(String, members: Int)
        case groupRenamed(from: String, to: String)
        case groupMembers(String, members: Int)
        case groupDeleted(String)
        case groupsReordered
        case favorites([String])
        case shown([String])
    }

    /// What the draft changes from `base`, in the order the review lists it.
    public static func changes(from base: SuiteLightsLibrary, to draft: SuiteLightsLibrary) -> [Change] {
        var out: [Change] = []
        for look in draft.looks {
            guard let old = base.looks.first(where: { $0.id == look.id }) else { out.append(.lookCreated(look.title)); continue }
            if old.title != look.title { out.append(.lookRenamed(from: old.title, to: look.title)) }
            if old.color != look.color || old.transition != look.transition || old.body != look.body { out.append(.lookEdited(look.title)) }
        }
        for old in base.looks where !draft.looks.contains(where: { $0.id == old.id }) { out.append(.lookDeleted(old.title)) }
        if reordered(base.looks.map(\.id), draft.looks.map(\.id)) { out.append(.looksReordered) }
        for group in draft.groups {
            guard let old = base.group(group.id) else { out.append(.groupCreated(group.title, members: group.members.count)); continue }
            if old.title != group.title { out.append(.groupRenamed(from: old.title, to: group.title)) }
            if old.members != group.members { out.append(.groupMembers(group.title, members: group.members.count)) }
        }
        for old in base.groups where draft.group(old.id) == nil { out.append(.groupDeleted(old.title)) }
        if reordered(base.groups.map(\.id), draft.groups.map(\.id)) { out.append(.groupsReordered) }
        let title = { (id: String) in draft.look(id)?.title ?? base.look(id)?.title ?? id }
        if base.favorites != draft.favorites { out.append(.favorites(draft.favorites.map(title))) }
        if base.show != draft.show { out.append(.shown(draft.show.map(title))) }
        return out
    }

    /// Whether the ids both lists have are in another order.
    static func reordered(_ a: [String], _ b: [String]) -> Bool {
        let common = Set(a).intersection(b)
        return a.filter(common.contains) != b.filter(common.contains)
    }

    // MARK: what to send, in order

    /// The calls that take the agent's files from `base` to `draft`. The looks go first: a look that stops naming a
    /// group must be gone before the group is deleted. New groups are created in the draft's order; the order is sent
    /// only if what the agent will have (the old ones in place, the new ones at the end) differs from the draft's.
    public struct Plan: Equatable, Sendable {
        public var writeLooks: Bool
        public var setGroups: [Group]
        public var deleteGroups: [String]
        public var orderGroups: [String]?
        public var writeSelection: Bool
        public var isEmpty: Bool { !writeLooks && setGroups.isEmpty && deleteGroups.isEmpty && orderGroups == nil && !writeSelection }
    }

    public static func plan(from base: SuiteLightsLibrary, to draft: SuiteLightsLibrary) -> Plan {
        let set = draft.groups.filter { g in base.group(g.id) != g }
        let delete = base.groups.map(\.id).filter { draft.group($0) == nil }
        let created = draft.groups.map(\.id).filter { base.group($0) == nil }
        let expected = base.groups.map(\.id).filter { draft.group($0) != nil } + created
        let order = draft.groups.map(\.id)
        return Plan(writeLooks: base.looks != draft.looks, setGroups: set, deleteGroups: delete,
                    orderGroups: expected == order || order.isEmpty ? nil : order,
                    writeSelection: base.show != draft.show || base.favorites != draft.favorites)
    }

    /// The suite file with the draft's looks in place of the ones it had: groups, transitions, `recording` and
    /// fields nüün does not know stay as they are.
    public func suiteDocument(over document: [String: Any]?) -> [String: Any] {
        var doc = document ?? HomeLights.emptySuite
        doc["looks"] = looks.map(\.object)
        return doc
    }

    /// nüün's file with the draft's selection: its own looks and other fields stay.
    public func appDocument(over document: [String: Any]?) -> [String: Any] {
        var doc = document ?? ["contract": "nu9ve-lights/1", "layer": "app", "app": HomeLights.app, "looks": [Any]()]
        var selection = doc["selection"] as? [String: Any] ?? [:]
        selection["show"] = show
        selection["favorites"] = favorites
        doc["selection"] = selection
        return doc
    }
}

/// The editor of «Controladores › Luces de la suite»: the library as read, the draft and the review. Reads only when
/// the view asks (`load`); never follows the agent on its own.
@MainActor @Observable
public final class SuiteLightsEditor {
    /// What the agent's files said when they were last read.
    public private(set) var base: SuiteLightsLibrary?
    public var draft = SuiteLightsLibrary()
    public private(set) var inventory: LightsInventory?
    public private(set) var transitions: [LightsTransitionInfo] = []
    public private(set) var busy = false
    public var error: LightsError?
    /// What was last written, for one line after saving.
    public private(set) var saved: [SuiteLightsLibrary.Change] = []
    @ObservationIgnored let client: LightsClient?

    public init(client: LightsClient? = HomeLightsStore.defaultClient()) { self.client = client }

    /// QA: a fixed library and inventory, no agent.
    public init(fixture library: SuiteLightsLibrary, inventory: LightsInventory, transitions: [LightsTransitionInfo]) {
        client = nil
        base = library; draft = library; self.inventory = inventory; self.transitions = transitions
    }

    /// Lights appear only where the agent serves them (§8).
    public var isAvailable: Bool { client?.isAvailable ?? (base != nil) }
    public var changes: [SuiteLightsLibrary.Change] { base.map { SuiteLightsLibrary.changes(from: $0, to: draft) } ?? [] }
    public var hasChanges: Bool { !changes.isEmpty }
    public var fixtures: [LightsFixture] { inventory?.fixtures ?? [] }

    /// The fixtures a new look takes by default: the lit ones nüün can read.
    public var litFixtures: [String] { fixtures.filter { $0.state.on == true && !HomeLights.isReadOnly($0) }.map(\.id) }

    /// What the chosen fixtures show now, as `states`; empty when none can be read.
    public func capture(_ ids: Set<String>) -> [[String: Any]] {
        guard let inventory else { return [] }
        return HomeLights.capture(inventory, fixtures: inventory.fixtures.map(\.id).filter(ids.contains))
    }

    /// Reads both files again; the draft starts over from them.
    public func load() async {
        guard let client else { return }
        busy = true; defer { busy = false }
        do {
            inventory = try await client.inventory()
            transitions = (try? await client.looks(app: HomeLights.app))?.transitions ?? []
            let (suite, app) = try await documents(client)
            let library = SuiteLightsLibrary(suite: suite, app: app)
            base = library; draft = library
            error = nil
        } catch {
            base = nil
            self.error = error as? LightsError ?? LightsError(code: "invalid_response", message: "\(error)")
        }
    }

    public func discard() { if let base { draft = base } }

    /// Writes the draft through the agent after the review. Before anything, it reads the files again: if another app
    /// changed them since they were read, nothing is written, the library is read again and the person is told.
    @discardableResult
    public func save() async -> Bool {
        guard let client, let base, !busy else { return false }
        if draft.problem != nil { return false }
        let changes = SuiteLightsLibrary.changes(from: base, to: draft)
        let plan = SuiteLightsLibrary.plan(from: base, to: draft)
        guard !plan.isEmpty else { return true }
        busy = true
        var ok = false
        do {
            let (suite, app) = try await documents(client)
            guard SuiteLightsLibrary(suite: suite, app: app) == base else {
                throw LightsError(code: "changed_elsewhere", message: "")
            }
            if plan.writeLooks {
                try await write(draft.suiteDocument(over: suite), .suite, client)
            }
            for group in plan.setGroups { try await client.setGroup(id: group.id, title: group.title, members: group.members) }
            for id in plan.deleteGroups { try await client.deleteGroup(id) }
            if let order = plan.orderGroups { try await client.orderGroups(order) }
            if plan.writeSelection {
                try await write(draft.appDocument(over: app), .app(HomeLights.app), client)
            }
            saved = changes
            ok = true
        } catch {
            saved = []
            self.error = error as? LightsError ?? LightsError(code: "invalid_response", message: "\(error)")
        }
        busy = false
        let kept = error
        await load()
        if !ok { error = kept }
        return ok
    }

    private func write(_ doc: [String: Any], _ layer: LightsLayer, _ client: LightsClient) async throws {
        let data = try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys])
        try await client.writeLibrary(layer, document: data)
    }

    /// Both files as the agent has them; an invalid one is an error, never overwritten.
    private func documents(_ client: LightsClient) async throws -> (suite: [String: Any]?, app: [String: Any]?) {
        func read(_ layer: LightsLayer) async throws -> [String: Any]? {
            let (data, problem) = try await client.library(layer)
            if let problem { throw LightsError(code: "invalid_library", message: problem) }
            guard let data else { return nil }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        return (try await read(.suite), try await read(.app(HomeLights.app)))
    }
}
