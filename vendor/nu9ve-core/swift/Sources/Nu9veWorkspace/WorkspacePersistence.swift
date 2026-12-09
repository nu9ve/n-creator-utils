import Foundation
import Nu9veJSON

// nu9ve-workspace-v1 §5: where layouts live is the app's. An app that keeps them in its engine conforms its client
// to `WorkspacePersistence`; one that keeps them in its preferences uses `DefaultsWorkspaces`. Either way a layout
// is a preference of the app, one per workspace (a scope and a name), never part of the person's document.

/// One saved workspace, as a list names it.
public struct WorkspaceEntry: Equatable, Sendable {
    /// The store's reference to it.
    public let id: String
    /// What the workspace belongs to: `library`, a project, a stage.
    public let scope: String
    public let name: String
    /// Optimistic revision: a save names the one it read.
    public let revision: Int

    public init(id: String, scope: String, name: String, revision: Int) {
        self.id = id
        self.scope = scope
        self.name = name
        self.revision = revision
    }
}

/// What reading or saving gives back.
public struct SavedWorkspace<Layout: Sendable>: Sendable {
    public let id: String
    public let revision: Int
    /// Nil when the store kept something this build cannot read: the app shows its preset instead.
    public let layout: Layout?

    public init(id: String, revision: Int, layout: Layout?) {
        self.id = id
        self.revision = revision
        self.layout = layout
    }
}

/// Reads and writes layouts (§5): the app's engine, its preferences, a fake in the tests.
public protocol WorkspacePersistence<Layout>: Sendable {
    associatedtype Layout: Sendable
    func list(scope: String) async throws -> [WorkspaceEntry]
    func get(id: String) async throws -> SavedWorkspace<Layout>
    /// Saves with the revision it read (`expectedRevision`, 0 for a new one); a different one is a conflict.
    func save(id: String?, scope: String, name: String, layout: Layout, expectedRevision: Int) async throws
        -> SavedWorkspace<Layout>
    /// §5 «Restablecer»: the workspace is forgotten, so it shows the app's preset again.
    func delete(id: String, expectedRevision: Int) async throws
}

/// What a store says when a save or a delete cannot go through.
public enum WorkspacePersistenceError: Error, Sendable, Equatable {
    /// Someone saved a newer revision first.
    case revisionConflict(current: Int)
    case notFound
}

/// A layout that `DefaultsWorkspaces` can keep: canonical bytes in, the layout out.
public protocol WorkspaceStorable: Sendable {
    init(data: Data) throws
    var data: Data { get }
}

extension PanelLayout: WorkspaceStorable {}

/// Layouts in `UserDefaults` (§5): one key per workspace, `<prefix>.<scope>.<name>`, holding canonical JSON
/// `{"layout": …, "revision": n}`. The prefix is the app's (`<app>.workspace.v1`), so two apps never share keys.
public struct DefaultsWorkspaces<Layout: WorkspaceStorable>: WorkspacePersistence {
    public let prefix: String
    /// Nil is `UserDefaults.standard`; a suite name keeps QA apart (macos-app-v1 §10).
    public let suiteName: String?

    public init(prefix: String, suiteName: String? = nil) {
        self.prefix = prefix
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults { suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    /// The key of a workspace. A scope or name with `.` stays readable: the id is the key itself.
    public func key(scope: String, name: String) -> String { "\(prefix).\(scope).\(name)" }

    public func list(scope: String) async throws -> [WorkspaceEntry] {
        let start = "\(prefix).\(scope)."
        return defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(start) }.sorted().compactMap { key in
            guard let record = record(key) else { return nil }
            return WorkspaceEntry(id: key, scope: scope, name: String(key.dropFirst(start.count)), revision: record.revision)
        }
    }

    public func get(id: String) async throws -> SavedWorkspace<Layout> {
        guard let record = record(id) else { throw WorkspacePersistenceError.notFound }
        return SavedWorkspace(id: id, revision: record.revision, layout: record.layout.flatMap { try? Layout(data: $0) })
    }

    public func save(id: String?, scope: String, name: String, layout: Layout, expectedRevision: Int) async throws
        -> SavedWorkspace<Layout>
    {
        let key = id ?? key(scope: scope, name: name)
        let current = record(key)?.revision ?? 0
        guard current == expectedRevision else { throw WorkspacePersistenceError.revisionConflict(current: current) }
        let layoutValue = (try? JSONValue(parsing: layout.data)) ?? .null
        let revision = current + 1
        let record: JSONValue = .object(["layout": layoutValue, "revision": .int(revision)])
        defaults.set(record.canonicalData, forKey: key)
        return SavedWorkspace(id: key, revision: revision, layout: layout)
    }

    public func delete(id: String, expectedRevision: Int) async throws {
        guard let record = record(id) else { return }
        guard record.revision == expectedRevision else {
            throw WorkspacePersistenceError.revisionConflict(current: record.revision)
        }
        defaults.removeObject(forKey: id)
    }

    private func record(_ key: String) -> (revision: Int, layout: Data?)? {
        guard let data = defaults.data(forKey: key), let value = try? JSONValue(parsing: data),
              case .object(let fields) = value
        else { return nil }
        let revision = fields["revision"]?.numberValue?.int ?? 0
        return (revision, fields["layout"].map(\.canonicalData))
    }
}
