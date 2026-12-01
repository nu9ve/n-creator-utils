import Foundation

/// Destination policy shared by the native form and its request tests.
public enum IngestPolicy {
    /// A ready DJI card is inspected to surface mission requirements. The scan still classifies each unit.
    public static func inspectDetectedCard(family: String, hintIsCurrent: Bool, hasOnlineDestination: Bool, autoInspect: Bool) -> Bool {
        hintIsCurrent && hasOnlineDestination && (family == "dji" || autoInspect)
    }


    public static func parameters(archiveOnly: Bool, skipWork: Bool, deferWork: Bool, work: String) -> [String: JSONValue] {
        let pending = archiveOnly && !skipWork && deferWork
        var values: [String: JSONValue] = [
            "archive_only": .bool(archiveOnly), "confirm_archive_only": .bool(archiveOnly),
            "work_decision": .string(archiveOnly ? (pending ? "pending" : "skipped") : "ready")
        ]
        if !work.isEmpty && (!archiveOnly || pending) { values["work"] = .string(work) }
        return values
    }
}
