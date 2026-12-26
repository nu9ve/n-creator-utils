import Foundation

/// What a flow of the recipe (a preset or a person's variant, as the `recipe` read gives it) means for Ingreso.
/// The engine validates the variant and builds the plan; this only prepares the controls so both say the same.
public struct FlowRules: Equatable, Sendable {
    public let id: String
    /// The preset it comes from; its own id for a preset.
    public let base: String
    public let title: String
    public let isVariant: Bool
    public let revision: Int
    /// `card` or `stalker`: the source it starts from.
    public let source: String
    public let archive: String?
    public let work: String?
    /// It has a copy for editing.
    public let copiesForEditing: Bool
    /// `all`, `some` or `none`, only when the variant says so.
    public let editingStart: String?
    /// It does not start without its editing copy.
    public let waitsForWork: Bool
    /// It offers to clean the card after verifying.
    public let cleansCard: Bool
    /// Whether the cleanup arrives checked, only when the variant says so.
    public let cleanStart: Bool?
    public let defaults: [String: String]
    /// What reaches the copy for editing, when the flow filters it.
    public let filter: FlowFilter?

    public init(_ flow: JSONValue) {
        id = flow["id"].string
        let parent = flow["base"].string
        isVariant = !parent.isEmpty
        base = parent.isEmpty ? id : parent
        title = flow["title"].string
        revision = Int(flow["revision"].double)
        let blocks = Self.blocks(flow)
        source = blocks.first?["id"].string ?? ""
        let live = blocks.filter { !$0["off"].bool }
        let copies = live.filter { $0["kind"].string == "copy" }
        let backup = copies.first { $0["disk"].string == "archive" }
        let editing = copies.first { $0["disk"].string != "archive" }
        let clean = live.first { $0["id"].string == "clean_card" }
        let chosen = flow["blocks"].object
        archive = Self.text(backup?["options"]["volume"])
        work = Self.text(editing?["options"]["volume"])
        copiesForEditing = editing != nil
        editingStart = editing.flatMap { Self.text(chosen[$0["id"].string]?["start"]) }
        waitsForWork = editing?["options"]["absent"].string == "wait"
        cleansCard = clean != nil
        let type = live.first { $0["id"].string == "type" }.map { FlowFilter(options: $0["options"]) }
        filter = editing == nil || type?.passesAll == true ? nil : type
        cleanStart = clean.flatMap { chosen[$0["id"].string]?.object["start"]?.bool }
        defaults = flow["defaults"].object.mapValues(\.string).filter { !$0.value.isEmpty }
    }
    private static func text(_ value: JSONValue?) -> String? {
        guard let value = value?.string, !value.isEmpty else { return nil }
        return value
    }
    public static func blocks(_ flow: JSONValue) -> [JSONValue] { flow["stages"].array.flatMap(\.array) }

    /// The preset a source starts with, by what was found in it. Photos and drone only when everything is that.
    public static func preset(sourceKind: String, family: String, cameras: [String], photosOnly: Bool) -> String {
        if sourceKind == "stalker" { return "stalker" }
        if family == "h6" { return "audio" }
        if !cameras.isEmpty, cameras.allSatisfy({ $0 == "dji-drone" }) { return "drone" }
        return photosOnly ? "photos" : "camera"
    }

    /// The choices of Ingreso as a request for `plan` through this flow (`flow_plan` in the engine).
    public static func request(flow: String, archiveOnly: Bool, skipWork: Bool, deferWork: Bool, work: String, clean: Bool?) -> [String: JSONValue] {
        var values: [String: JSONValue] = ["flow": .string(flow)]
        // Pending without a disk chosen is the engine's to refuse, never a copy dropped in silence.
        let pending = archiveOnly && !skipWork && deferWork
        if archiveOnly { values["confirm_archive_only"] = .bool(true) }
        if pending { values["work_decision"] = .string("pending") }
        // Explicit: without it a variant would fill in its own disk.
        values["work"] = !work.isEmpty && (!archiveOnly || pending) ? .string(work) : .null
        if let clean { values["clean"] = .bool(clean) }
        return values
    }
}
