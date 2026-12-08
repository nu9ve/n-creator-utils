import AppKit
import NuunCore

/// nu9ve-mcp-v1 §2, «Mostrar» (2026-12-07): where a `nuun://show` request takes the app (ShowRequest.swift). It only
/// changes what is on screen: tab, section, search text, disk and folder. Docs: docs/mcp.md.
extension Model {
    func show(_ request: ShowRequest) {
        // While a run applies, its progress stays on screen: the window only comes forward.
        if presentation == .processing { changeMode?(.processing); return }
        // The agent's sentence is data: shown verbatim and dismissible, never followed. A request without one clears it.
        showNote = request.note.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        switch request.view {
        case .home: route = .home
        case .ingest: route = .ingest
        case .flows: route = .flows
        case .projects:
            if let query = request.query {
                projectsQuery = query
                // A finished or paused project must still be found.
                UserDefaults.standard.set("all", forKey: "projectFilter")
            }
            open(.projects)
        case .files:
            if let query = request.query { libraryQuery = query }
            open(.files)
        case .disks:
            if let target = request.target {
                storageTargetID = target; storagePath = request.path ?? ""; storageSelection = nil; storageTree = nil
            }
            open(.disks)
            // DisksView loads on appear; when it is already on screen, this reloads it. An unknown disk falls back
            // to the preferred one there, and a folder no longer in the index to the disk's root.
            Task { await loadStorage() }
        case .controllers: open(.controllers)
        case .activity: open(.activity)
        case .settings: openSettings?(""); return
        }
        changeMode?(.full)
    }
}
