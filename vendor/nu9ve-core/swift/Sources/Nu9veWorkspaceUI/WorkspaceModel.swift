#if os(macOS)
import Combine
import Foundation
import Nu9veWorkspace

// nu9ve-workspace-v1 §4–§6: one open workspace and its saving. Edits save a moment after the last one, with the
// revision that was read; a conflict reads the newer revision and saves this edit once more. Reset forgets the
// saved layout of this workspace alone and shows the app's preset. Views read this object, never the store.

/// The open workspace of a window: its layout, the panel shown alone and where it is saved.
@MainActor public final class WorkspaceModel: ObservableObject {
    public enum SaveState: Equatable, Sendable {
        case saved
        case pending
        /// No store: changes last this session.
        case local
        case failed(String)
    }

    @Published public private(set) var layout: PanelLayout
    /// The panel shown alone: a state of the window, not saved.
    @Published public var maximized: String?
    /// The panels folded now because the window has no room for them (§3 «Plegar»): the view sets it, nothing saves
    /// it.
    @Published public var folded: Set<String> = []
    @Published public private(set) var saveState: SaveState
    /// The workspace that is open (`scope` and `name`).
    @Published public private(set) var scope: String = ""
    @Published public private(set) var name: String = ""
    /// True while it shows the preset and nothing was saved.
    @Published public private(set) var isPreset = true

    private var persistence: (any WorkspacePersistence<PanelLayout>)?
    private var preset: PanelLayout
    private var id: String?
    private var revision = 0
    private var task: Task<Void, Never>?
    private var generation = 0
    public var saveDelay: Duration = .milliseconds(600)

    public init(preset: PanelLayout = PanelLayout(), persistence: (any WorkspacePersistence<PanelLayout>)?) {
        self.preset = preset.normalized()
        layout = self.preset
        self.persistence = persistence
        saveState = persistence == nil ? .local : .saved
    }

    // MARK: Opening

    /// Opens a workspace: the saved layout, or `preset` until something is saved (§4). Pending edits of the one being
    /// left are saved first.
    public func open(scope: String, name: String, preset: PanelLayout) async {
        await flush()
        generation += 1
        let current = generation
        self.scope = scope
        self.name = name
        self.preset = preset.normalized()
        layout = self.preset
        maximized = nil
        id = nil
        revision = 0
        isPreset = true
        guard let persistence else { return }
        do {
            guard let entry = try await persistence.list(scope: scope).first(where: { $0.name == name }) else { return }
            let saved = try await persistence.get(id: entry.id)
            guard current == generation else { return }
            id = saved.id
            revision = saved.revision
            if let read = saved.layout {
                layout = read.normalized()
                isPreset = false
            }
            saveState = .saved
        } catch {
            guard current == generation else { return }
            saveState = .failed(String(describing: error))
        }
    }

    // MARK: Changing

    /// Any change to the layout; saved after `saveDelay`.
    public func change(_ edit: (inout PanelLayout) -> Void) {
        var next = layout
        edit(&next)
        next = next.normalized()
        guard next != layout else { return }
        layout = next
        isPreset = false
        if let maximized, layout.panel(maximized) == nil || layout.hidden.contains(maximized) { self.maximized = nil }
        schedule()
    }

    /// Runs a command of §6. `.reset` restores the preset.
    @discardableResult
    public func apply(_ command: WorkspaceCommand, newPanel: ((WorkspacePanel, String) -> WorkspacePanel)? = nil) -> Bool {
        if command == .reset {
            reset()
            return true
        }
        var next = layout
        var shown = maximized
        guard next.apply(command, maximized: &shown, folded: folded, newPanel: newPanel) else { return false }
        maximized = shown
        change { $0 = next }
        return true
    }

    public func focus(_ id: String) {
        guard layout.focused != id, layout.panel(id) != nil else { return }
        change { $0.focused = id }
    }

    /// Hides or shows a panel; it keeps its place (§3 «Ocultos»). False when nothing changed: the last panel shown
    /// is never hidden.
    @discardableResult
    public func setHidden(_ id: String, _ hide: Bool) -> Bool {
        var next = layout
        guard next.setHidden(id, hide) else { return false }
        change { $0 = next }
        return true
    }

    /// Shows a hidden panel, or hides a shown one (an inspector's button, a menu item).
    @discardableResult
    public func toggleHidden(_ id: String) -> Bool { setHidden(id, !layout.hidden.contains(id)) }

    /// Whether a panel is drawn: in the layout, not hidden and not folded.
    public func isShown(_ id: String) -> Bool { layout.isShown(id) && !folded.contains(id) }

    public func update(_ panel: WorkspacePanel) {
        guard let index = layout.panels.firstIndex(where: { $0.id == panel.id }) else { return }
        change { $0.panels[index] = panel }
    }

    /// §4 «Restablecer»: back to the preset; this workspace's saved layout is forgotten, the others stay.
    public func reset() {
        task?.cancel()
        task = nil
        layout = preset
        maximized = nil
        isPreset = true
        guard let persistence, let id else { return }
        let revision = self.revision
        self.id = nil
        self.revision = 0
        Task {
            do {
                try await persistence.delete(id: id, expectedRevision: revision)
            } catch {
                saveState = .failed(String(describing: error))
            }
        }
    }

    // MARK: Saving

    /// Saves now what waits (closing the window or the app must not lose the last edit).
    public func flush() async {
        guard let pending = task else { return }
        pending.cancel()
        task = nil
        await save()
    }

    private func schedule() {
        task?.cancel()
        guard persistence != nil, !name.isEmpty else {
            saveState = .local
            return
        }
        saveState = .pending
        let delay = saveDelay
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.task = nil
            await self?.save()
        }
    }

    private func save() async {
        guard let persistence, !name.isEmpty else { return }
        let sent = layout
        let scope = scope
        let name = name
        do {
            let saved: SavedWorkspace<PanelLayout>
            do {
                saved = try await persistence.save(
                    id: id, scope: scope, name: name, layout: sent, expectedRevision: revision)
            } catch WorkspacePersistenceError.revisionConflict(let current) {
                // Someone saved first: this edit is the newer one, saved once more on their revision.
                saved = try await persistence.save(
                    id: id, scope: scope, name: name, layout: sent, expectedRevision: current)
            }
            guard scope == self.scope, name == self.name else { return }
            id = saved.id
            revision = saved.revision
            if task == nil { saveState = .saved }
        } catch {
            saveState = .failed(String(describing: error))
        }
    }
}
#endif
