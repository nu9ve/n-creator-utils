import CoreGraphics
import Foundation

/// A flow as nodes and connections (docs/features/flow-editor.md, F3). The order of either says nothing: two graphs with
/// the same connections are the same.
public struct FlowGraph: Equatable, Sendable {
    public var nodes: [String]
    public var links: [NodeLink]
    public init(nodes: [String], links: [NodeLink]) { self.nodes = nodes; self.links = links }
    /// `{"nodes": [id], "edges": [[from, to]]}`; nil for anything else.
    public init?(_ value: JSONValue?) {
        guard let value, !value["nodes"].array.isEmpty else { return nil }
        nodes = value["nodes"].array.map(\.string)
        links = value["edges"].array.filter { $0.array.count == 2 }.map { NodeLink($0.array[0].string, $0.array[1].string) }
    }
    /// What a flow declares by stages: each one goes to everything in the next.
    public init(stages: [[String]]) {
        nodes = stages.flatMap { $0 }
        links = zip(stages, stages.dropFirst()).flatMap { from, to in from.flatMap { a in to.map { NodeLink(a, $0) } } }
    }
    public static func == (a: FlowGraph, b: FlowGraph) -> Bool { Set(a.nodes) == Set(b.nodes) && Set(a.links) == Set(b.links) }
    public var json: JSONValue {
        .object(["nodes": .array(nodes.map(JSONValue.string)),
                 "edges": .array(links.map { .array([.string($0.from), .string($0.to)]) })])
    }
    public func without(_ link: NodeLink) -> FlowGraph { FlowGraph(nodes: nodes, links: links.filter { $0 != link }) }
    public func with(_ link: NodeLink) -> FlowGraph { links.contains(link) ? self : FlowGraph(nodes: nodes, links: links + [link]) }
    public var columns: [[String]] { NodeLayout.stages(nodes, links) }
}

/// What the engine says of a draft (`flow_check`): its problems, and what its canvas can offer. It is only good for the
/// graph it was asked for.
public struct FlowCheck: Equatable, Sendable {
    public struct Problem: Equatable, Sendable {
        public let block: String
        public let code: String
        /// The other step of the problem, when there is one.
        public let other: String
        /// The graph without the problem.
        public let fix: FlowGraph?
    }
    public struct Addition: Equatable, Sendable {
        public let node: String
        /// Both, in the middle of a connection; only `from`, after it; none, where it goes by itself.
        public let from: String?
        public let to: String?
        public let graph: FlowGraph
    }
    public let graph: FlowGraph
    public let problems: [Problem]
    public let targets: [String: Set<String>]
    public let additions: [Addition]
    public let removals: [String: FlowGraph]

    public init(_ answer: JSONValue, of graph: FlowGraph) {
        self.graph = graph
        problems = answer["problems"].array.map {
            Problem(block: $0["block"].string, code: $0["code"].string, other: $0["other"].string, fix: FlowGraph($0["fix"]))
        }
        targets = answer["targets"].object.mapValues { Set($0.array.map(\.string)) }
        additions = answer["additions"].array.compactMap { item in
            guard let graph = FlowGraph(item["graph"]) else { return nil }
            func end(_ key: String) -> String? { item[key].string.isEmpty ? nil : item[key].string }
            return Addition(node: item["node"].string, from: end("from"), to: end("to"), graph: graph)
        }
        removals = answer["removals"].object.compactMapValues { FlowGraph($0) }
    }
    public func addition(_ node: String, from: String?, to: String?) -> Addition? {
        additions.first { $0.node == node && $0.from == from && $0.to == to }
    }
}

/// What a flow lets through to the copy for editing. The backup never has one.
public struct FlowFilter: Equatable, Sendable {
    public let kinds: Set<String>
    /// `both`, `jpg` or `raw`.
    public let photos: String
    public init(kinds: Set<String>, photos: String) { self.kinds = kinds; self.photos = photos }
    init(options: JSONValue) {
        kinds = Set(["video", "photo", "audio"].filter { options[$0].bool })
        photos = options["photos"].string
    }
    public var passesAll: Bool { kinds.count == 3 && photos == "both" }

    private static let suffixes: [String: Set<String>] = [
        "video": ["mov", "mp4", "mpg", "mts", "insv"], "image": ["png", "jpg", "jpeg", "gif", "heic", "insp"],
        "raw": ["cr2", "cr3", "nef", "arw", "dng"], "audio": ["wav", "mp3", "caf", "flac", "aif", "aiff"],
    ]
    /// Whether something of this unit reaches the copy for editing. The plan decides again, file by file.
    public func passes(_ paths: [String]) -> Bool {
        paths.contains { path in
            let suffix = (path as NSString).pathExtension.lowercased()
            return switch Self.suffixes.first(where: { $0.value.contains(suffix) })?.key {
            case "video": kinds.contains("video")
            case "audio": kinds.contains("audio")
            case "image": kinds.contains("photo") && photos != "raw"
            case "raw": kinds.contains("photo") && photos != "jpg"
            default: false
            }
        }
    }
}

/// What «Probar» found (`flow_try`): the way of each group of files through the flow.
public struct FlowTrial: Equatable, Sendable {
    public struct Group: Equatable, Sendable, Identifiable {
        public let kind: String
        public let work: Bool
        public let files: Int
        public let bytes: Double
        public let example: JSONValue
        public let nodes: Set<String>
        public let links: Set<NodeLink>
        /// The filter kept it out of the copy for editing.
        public let stopped: Bool
        public var id: String { kind + (work ? "+" : "") }
    }
    public let source: String
    public let groups: [Group]
    public let files: Int
    public let bytes: Double
    public let retained: Int
    public let pending: Bool

    public init(_ answer: JSONValue, source: String) {
        self.source = source
        groups = answer["groups"].array.map { group in
            Group(kind: group["kind"].string, work: group["work"].bool, files: Int(group["files"].double), bytes: group["bytes"].double,
                  example: group["example"], nodes: Set(group["nodes"].array.map(\.string)),
                  links: Set(group["edges"].array.filter { $0.array.count == 2 }.map { NodeLink($0.array[0].string, $0.array[1].string) }),
                  stopped: !group["stopped"].string.isEmpty)
        }
        files = Int(answer["files"].double); bytes = answer["bytes"].double
        retained = Int(answer["retained"].double); pending = answer["pending"].bool
    }
}
