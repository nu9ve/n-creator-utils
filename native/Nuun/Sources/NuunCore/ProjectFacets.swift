import Foundation

// Biblioteca → Proyectos by kind (U10, 2026-12-17, asked by the user): the filters come from the data. A profile, a
// kind of material or a camera is offered only when some project has it, so a person without a drone never sees a
// «drone» filter and nothing is written for one person's case. Pure, so the facets are tested without a window.

public enum ProjectFacets {
    public enum Group: String, CaseIterable, Sendable {
        case profile, kind, camera
    }

    public struct Facet: Equatable, Hashable, Identifiable, Sendable {
        public let group: Group
        public let value: String
        public let count: Int
        /// `profile:canal-a`, `kind:stalker_session`, `camera:sony`.
        public var id: String { group.rawValue + ":" + value }
    }

    /// The facets present in `items`, by group, most used first and then by name.
    public static func facets(_ items: [JSONValue]) -> [Facet] {
        Group.allCases.flatMap { group -> [Facet] in
            var counts: [String: Int] = [:]
            for item in items { for value in values(item, group) { counts[value, default: 0] += 1 } }
            return counts.map { Facet(group: group, value: $0.key, count: $0.value) }
                .sorted { ($0.count, $1.value) > ($1.count, $0.value) }
        }
    }

    /// Whether `item` has the facet `id`; an empty id matches everything.
    public static func matches(_ item: JSONValue, _ id: String) -> Bool {
        guard !id.isEmpty else { return true }
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let group = Group(rawValue: parts[0]) else { return true }
        return values(item, group).contains(parts[1])
    }

    static func values(_ item: JSONValue, _ group: Group) -> Set<String> {
        switch group {
        case .profile:
            let profile = item["profile"].string
            return profile.isEmpty ? [] : [profile]
        case .kind:
            var kinds = Set(item["kinds"].object.compactMap { key, value in value.double > 0 ? key : nil })
            // A draft has only its sessions, before anything is backed up.
            if item["pending_sessions"].double > 0 { kinds.insert("stalker_session") }
            return kinds
        case .camera:
            return Set(item["cameras"].array.map(\.string).filter { !$0.isEmpty })
        }
    }
}
