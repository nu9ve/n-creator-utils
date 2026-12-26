import CoreGraphics
import Foundation

/// A flow being edited: only what differs from its preset, as `flow_save` keeps it.
public struct FlowDraft: Equatable, Sendable {
    /// Nil until it is saved for the first time.
    public var id: String?
    public let base: String
    public var title: String
    public var revision: Int
    public var defaults: [String: String]
    public var blocks: [String: [String: JSONValue]]
    /// Its own connections; nil goes on connected as the preset.
    public var graph: FlowGraph?

    /// The draft a saved variant opens with, or the one that editing a preset starts.
    public init(_ flow: JSONValue, newTitle: String) {
        let rules = FlowRules(flow)
        id = rules.isVariant ? rules.id : nil
        base = rules.base
        title = rules.isVariant ? rules.title : newTitle
        revision = rules.revision
        defaults = rules.defaults
        blocks = flow["blocks"].object.mapValues(\.object)
        graph = FlowGraph(flow["own_graph"])
    }
    public var request: [String: JSONValue] {
        var flow: [String: JSONValue] = [
            "base": .string(base), "title": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "defaults": .object(defaults.compactMapValues { value in
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? nil : .string(clean)
            }),
            "blocks": .object(blocks.mapValues { .object($0) }),
        ]
        if let graph { flow["graph"] = graph.json }
        guard let id else { return ["flow": .object(flow)] }
        flow["id"] = .string(id)
        return ["flow": .object(flow), "revision": .integer(Int64(revision))]
    }
    /// The value a block shows: the person's, or the preset's.
    public func value(_ option: String, of block: JSONValue) -> JSONValue {
        blocks[block["id"].string]?[option] ?? block["options"][option]
    }
    public func isOff(_ block: JSONValue) -> Bool { value("off", of: block).bool }
}

/// What the canvas and its panel change, with undo. The nodes' places are here too: they undo like the rest, but they
/// are only a drawing and never make the flow «sin guardar».
public struct FlowEditing: Equatable, Sendable {
    public struct State: Equatable, Sendable {
        public var draft: FlowDraft
        public var places: [String: CGPoint]
    }
    public private(set) var state: State
    public private(set) var saved: FlowDraft
    private var past: [State] = []
    private var future: [State] = []
    /// The field being typed in: its letters undo together.
    private var typing: String?
    private static let limit = 100

    public init(_ draft: FlowDraft, places: [String: CGPoint]) {
        state = State(draft: draft, places: places); saved = draft
    }
    public var draft: FlowDraft { state.draft }
    public var isDirty: Bool { draft != saved }
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    private mutating func change(typing field: String? = nil, _ edit: (inout State) -> Void) {
        var next = state
        edit(&next)
        guard next != state else { return }
        if field == nil || field != typing { past.append(state); past = past.suffix(Self.limit) }
        typing = field; future = []; state = next
    }
    public mutating func undo() {
        guard let last = past.popLast() else { return }
        future.append(state); state = last; typing = nil
    }
    public mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(state); state = next; typing = nil
    }
    /// `preset` is the block without the person's changes: going back to its value keeps nothing.
    public mutating func set(_ option: String, _ value: JSONValue, preset: JSONValue) {
        let block = preset["id"].string
        change { state in
            var own = state.draft.blocks[block] ?? [:]
            own[option] = value == preset["options"][option] ? nil : value
            state.draft.blocks[block] = own.isEmpty ? nil : own
        }
    }
    /// The flow connected another way, with its nodes' places. `preset` keeps nothing when it ends as it was; a node that
    /// goes takes its options with it.
    public mutating func connect(_ graph: FlowGraph, preset: FlowGraph, places: [String: CGPoint]) {
        change { state in
            state.draft.graph = graph == preset ? nil : graph
            state.draft.blocks = state.draft.blocks.filter { graph.nodes.contains($0.key) }
            state.places = places.filter { graph.nodes.contains($0.key) }
        }
    }
    public mutating func restore(block: String) { change { $0.draft.blocks[block] = nil } }
    public mutating func rename(_ title: String) { change(typing: "title") { $0.draft.title = title } }
    public mutating func setDefault(_ key: String, _ value: String) {
        change(typing: "default." + key) { $0.draft.defaults[key] = value.isEmpty ? nil : value }
    }
    public mutating func place(_ places: [String: CGPoint]) { change { $0.places = places } }
}
