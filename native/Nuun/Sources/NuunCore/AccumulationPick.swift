import Foundation

/// Acumulados (docs/features/storage-map.md#acumulados): the folders marked by hand in the table. A group of
/// `plan.selections` marks its findings; the person unmarks what they still use or marks others. The review asks the
/// engine for the whole group when the marks are exactly that group, else for `everything` narrowed to the marks
/// (`storage_accumulations_release_plan {selection, ids}`: every id must belong to the selection).
public enum AccumulationPick {
    public struct Request: Equatable, Sendable {
        public var selection: String
        /// nil: the whole group, as the engine offers it.
        public var ids: [String]?
    }

    /// Only findings the engine sends to the Trash can be marked; `manual` ones are freed from their own tool.
    public static func markable(_ finding: JSONValue) -> Bool { finding["action"].string == "trash" }

    /// The ids a group marks: those of `plan.selections` with that id.
    public static func groupIDs(_ plan: JSONValue, group: String) -> [String] {
        plan["selections"].array.first { $0["id"].string == group }?["ids"].array.map(\.string) ?? []
    }

    public static func request(marked: Set<String>, group: String, plan: JSONValue) -> Request? {
        guard !marked.isEmpty else { return nil }
        if !group.isEmpty, Set(groupIDs(plan, group: group)) == marked { return Request(selection: group, ids: nil) }
        return Request(selection: "everything", ids: marked.sorted())
    }

    /// The marks that still name a markable finding of this scan (after a new scan or a release).
    public static func kept(_ marked: Set<String>, findings: [JSONValue]) -> Set<String> {
        marked.intersection(findings.filter(markable).map { $0["id"].string })
    }

    /// The engine's «en uso»: the folder, its repo or its project's agents moved in the last `days` days.
    public static func inUse(_ finding: JSONValue, days: Int, now: Date = Date()) -> Bool {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let parse = ISO8601DateFormatter()
        return ["last_used_at", "repo_activity_at", "agent_activity_at"].contains { key in
            parse.date(from: finding[key].string).map { $0 >= cutoff } ?? false
        }
    }
}
