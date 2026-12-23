import AppKit
import NuMacShell
import SwiftUI
import NuunCore

/// One row of an Inicio flow panel: what it is, a short detail (in the warning color when it is blocked) and its action.
struct HomeFlowRow: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let detail: String
    var warning = false
    var label: LocalizedStringKey = "Revisar…"
    var disabled = false
    let action: () -> Void
}

/// The rows of a flow panel: the ones that fit (`limit`), and «Ver las N» for the rest.
struct HomeFlowRows: View {
    @Environment(\.creatorPalette) private var palette
    let rows: [HomeFlowRow]
    var limit: Int? = nil
    var showAll: Binding<Bool>? = nil
    var body: some View {
        let all = showAll?.wrappedValue ?? false
        let shown = all || limit == nil ? rows : Array(rows.prefix(max(1, limit ?? 0)))
        ForEach(shown) { row in
            HStack(spacing: 6) {
                Image(systemName: row.symbol).foregroundStyle(row.warning ? palette.warning : .secondary).frame(width: 16)
                Text(row.title).lineLimit(1).truncationMode(.middle)
                Text(row.detail).font(.caption).foregroundStyle(row.warning ? palette.warning : .secondary).lineLimit(1)
                Spacer(minLength: 4)
                Button(row.label, action: row.action).controlSize(.small).disabled(row.disabled)
            }
            .frame(minHeight: 22)
        }
        if let showAll, let limit, rows.count > limit {
            Button(showAll.wrappedValue ? "Ver menos" : "Ver las \(rows.count)") { showAll.wrappedValue.toggle() }
                .buttonStyle(.link).font(.callout)
        }
    }
}

/// Tandas en Descargas: what was found, what is still to back up, and where they go.
struct MusicQuickPanel: View {
    @Bindable var model: Model
    var limit: Int? = nil
    var showAll: Binding<Bool>? = nil
    /// Folded to its header (Inicio's flows column); nil, it does not fold.
    var collapsed: Binding<Bool>? = nil
    @State private var refreshing = false
    var body: some View {
        let unfinished = model.musicUnfinished
        let backup = model.musicCatchupItems.first { $0.id == Model.musicBackupItem }
        let ready = model.musicCatchupItems.filter { $0.blocked == nil }
        let isCollapsed = collapsed?.wrappedValue ?? false
        let empty = model.downloadBatches.isEmpty && backup == nil && unfinished.isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HomeSectionHeader(symbol: "music.note.list", title: "Tandas", detail: summary(backup: backup, unfinished: unfinished.count),
                              collapsed: collapsed, loading: refreshing, empty: empty ? "Sin carpetas de audio nuevas" : nil) {
                if isCollapsed && !ready.isEmpty {
                    Button("Revisar · \(ready.count)") { model.startFlowRun(ready, title: String(localized: "Tandas")) }
                        .controlSize(.small).disabled(model.busy)
                }
                SquareIconButton("Destinos de música", systemImage: "slider.horizontal.3") { model.showMusicDestinations = true }
                    .popover(isPresented: $model.showMusicDestinations, arrowEdge: .bottom) { MusicDestinationsForm(model: model) }
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") {
                    refreshing = true
                    Task { await model.refreshMusic(); refreshing = false }
                }.disabled(refreshing || model.busy)
            }
            if !isCollapsed {
                if model.musicWork.isEmpty {
                    Button("Elige el SSD de música para que las tandas entren en «Poner al día»") { model.showMusicDestinations = true }
                        .buttonStyle(.link).font(.caption).multilineTextAlignment(.leading)
                }
                HomeFlowRows(rows: model.musicRows, limit: limit, showAll: showAll)
                if !model.musicStatus.isEmpty {
                    Text(model.musicStatus).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                }
            }
        }
        .modifier(Panel())
    }

    private func summary(backup: SaveAllItem?, unfinished: Int) -> Text {
        let batches = model.downloadBatches.count
        var parts: [String] = []
        if batches > 0 { parts.append(String(localized: "\(batches) en Descargas")) }
        if unfinished > 0 { parts.append(String(localized: "\(unfinished) sin terminar")) }
        if backup != nil { parts.append(String(localized: "respaldo pendiente")) }
        return Text(verbatim: parts.joined(separator: " · "))
    }
}

/// Conversations on demand («Respaldar ahora» also works when nothing is due), what is due and the last outcome.
struct ConversationsQuickPanel: View {
    @Bindable var model: Model
    var limit: Int? = nil
    var showAll: Binding<Bool>? = nil
    /// Folded to its header (Inicio's flows column); nil, it does not fold.
    var collapsed: Binding<Bool>? = nil
    var body: some View {
        let isCollapsed = collapsed?.wrappedValue ?? false
        VStack(alignment: .leading, spacing: 6) {
            HomeSectionHeader(symbol: "bubble.left.and.text.bubble.right", title: "Conversaciones", detail: summary,
                              collapsed: collapsed) {
                if model.conversationsRunning {
                    ActionLine(snapshot: model.actionSnapshot(.conversations), idle: conversationPhase(model.actionStage(.conversations)))
                        .frame(maxWidth: 150)
                } else if model.canRunConversations {
                    Button(model.conversations?["working"]["root"].string.isEmpty == false ? "Respaldar y actualizar" : "Respaldar ahora") {
                        model.startConversationsBackupRun()
                    }
                    .controlSize(.small).disabled(model.busy)
                }
            }
            if !isCollapsed {
                HomeFlowRows(rows: model.conversationRows, limit: limit, showAll: showAll)
                if let outcome = model.conversationsOutcome { ConversationsOutcomeView(model: model, outcome: outcome) }
                if !model.conversationUpdateResult.isEmpty {
                    Text(model.conversationUpdateResult).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .modifier(Panel())
    }

    /// What is due, from the suite's suggestions (the same ones «Poner al día» shows as a chip).
    private var summary: Text? {
        let due = model.homeConversationItems.count
        if due > 0 { return Text("\(due) por respaldar o copiar") }
        if !model.canRunConversations && model.conversationsOutcome == nil { return Text("Sin configurar") }
        return nil
    }
}

/// Finals to back up (U8, 2026-12-17: they were in Inicio before and the user missed them): the same rows «Poner al
/// día» lists. A folder without its published folder says so, and its button opens where it is chosen.
struct FinalsQuickPanel: View {
    @Bindable var model: Model
    var limit: Int? = nil
    var showAll: Binding<Bool>? = nil
    /// Folded to its header (Inicio's flows column); nil, it does not fold.
    var collapsed: Binding<Bool>? = nil
    var body: some View {
        let items = model.homeFinalsItems
        let ready = items.filter { $0.blocked == nil }
        let isCollapsed = collapsed?.wrappedValue ?? false
        VStack(alignment: .leading, spacing: 6) {
            HomeSectionHeader(symbol: "film", title: "Finales", collapsed: collapsed, count: items.isEmpty ? nil : items.count,
                              empty: items.isEmpty ? "Sin finales por respaldar" : nil) {
                if !ready.isEmpty {
                    Button("Revisar · \(ready.count)") { model.startFlowRun(ready, title: String(localized: "Finales")) }
                        .controlSize(.small).disabled(model.busy)
                }
            }
            if !isCollapsed { HomeFlowRows(rows: model.finalsRows, limit: limit, showAll: showAll) }
        }
        .modifier(Panel())
    }
}

extension Model {
    /// A transfer left unfinished that no later one of the same batch completed.
    var musicUnfinished: [JSONValue] {
        let finished = Set(downloadBatchHistory.filter { $0["state"].string == "completed" }.map(\.["batch"].string))
        return downloadBatchHistory.filter { $0["state"].string != "completed" && !finished.contains($0["batch"].string) }
    }

    /// Tandas' rows: each batch in Downloads, each one left unfinished (its stored review applies again and resumes;
    /// one whose folder is still listed resumes from there), and the backup of the working folder.
    var musicRows: [HomeFlowRow] {
        let online = volumeOnline(musicWork)
        var rows = downloadBatches.map { batch in
            let name = batch["name"].string
            return HomeFlowRow(id: "music:" + name, symbol: "music.note.list", title: name,
                               detail: String(localized: "\(Int(batch["tracks"].double)) pistas"), disabled: !online || busy) { [self] in
                if let item = musicCatchupItems.first(where: { $0.id == "music:" + name }) { startFlowRun([item], title: name) }
                else { musicReview = MusicReviewRequest(item: "music:" + name, title: name, step: .transfer(name)) }
            }
        }
        for batch in musicUnfinished where !downloadBatches.contains(where: { $0["name"].string == batch["batch"].string }) {
            let name = batch["batch"].string
            rows.append(HomeFlowRow(id: "unfinished:" + batch["id"].string, symbol: "exclamationmark.triangle", title: name,
                                    detail: String(localized: "Sin terminar"), warning: true, disabled: !online || busy) { [self] in
                musicPlans["music:" + name] = batch
                musicReview = MusicReviewRequest(item: "music:" + name, title: name, step: .transfer(name))
            })
        }
        if let backup = musicCatchupItems.first(where: { $0.id == Model.musicBackupItem }) {
            rows.append(HomeFlowRow(id: backup.id, symbol: "externaldrive", title: backup.title, detail: backup.blocked ?? backup.detail,
                                    warning: backup.blocked != nil, disabled: backup.blocked != nil || busy) { [self] in
                startFlowRun([backup], title: backup.title)
            })
        }
        return rows
    }

    /// The suite's conversation suggestions (back up, copy, update).
    var homeConversationItems: [SaveAllItem] {
        suiteCatchupItems.filter { item in
            if case .suite(let suggestion) = item.action { return suggestion["flow"].string.hasPrefix("conversations_") }
            return false
        }
    }

    var conversationRows: [HomeFlowRow] {
        homeConversationItems.map { item in
            HomeFlowRow(id: item.id, symbol: "bubble.left.and.text.bubble.right", title: item.title, detail: item.detail,
                        disabled: busy) { [self] in startFlowRun([item], title: item.title) }
        }
    }

    /// The finals rows of «Poner al día».
    var homeFinalsItems: [SaveAllItem] { saveAllItems.filter { $0.id.hasPrefix("finals:") } }

    var finalsRows: [HomeFlowRow] {
        homeFinalsItems.map { item in
            HomeFlowRow(id: item.id, symbol: "film", title: item.title, detail: item.blocked ?? item.detail,
                        warning: item.blocked != nil, label: item.blocked == nil ? "Revisar…" : "Elegir carpeta…",
                        disabled: busy) { [self] in
                if item.blocked == nil { startFlowRun([item], title: item.title) } else { openSaveAllFix(item) }
            }
        }
    }

    /// What a flow panel has to show in Inicio (U8): its urgency, the rows it lists and its height around them. The
    /// heights follow the panels' layout (padding 12, a 24 pt header, row spacing) so the column fills without a blank.
    func homeFlowDemand(_ kind: HomeWorkspace.Kind, folded: Bool) -> HomeWorkspace.FlowDemand {
        let header: Double = 24 + 24
        func demand(_ status: CatchupChips.Status?, rows: Int, extra: Double, rowHeight: Double, spacing: Double) -> HomeWorkspace.FlowDemand {
            HomeWorkspace.FlowDemand(kind: kind, status: status, rows: folded ? 0 : rows,
                                     fixed: folded ? header : header + spacing + extra, rowHeight: rowHeight)
        }
        switch kind {
        case .stalker:
            let unassigned = pendingCaptures.contains { $0["tag"]["name"].string.isEmpty }
            // «Traer N de M4» is a button of the header; opened, a line per Mac and a row per offered session.
            let offered = shownRemoteCaptures
            let remote = offered.filter { openRemoteCaptures.contains($0.deviceID) }
            let remoteRows = remote.reduce(0) { $0 + $1.pending.count }
            let status: CatchupChips.Status? = !captureError.isEmpty ? .blocked
                : pendingCaptures.isEmpty ? (offered.isEmpty ? nil : .review) : unassigned ? .review : .auto
            let extra = (captureError.isEmpty ? 0 : 52) + (!lastTagged.isEmpty && unassigned ? 26 : 0)
                + (remote.isEmpty ? 0 : (remote.count + (pendingCaptures.isEmpty ? 0 : 1)) * 32) + (remoteCaptureError.isEmpty ? 0 : 52)
            return demand(status, rows: pendingCaptures.count + remoteRows, extra: Double(extra), rowHeight: 76, spacing: 8)
        case .finals:
            let items = homeFinalsItems
            let status: CatchupChips.Status? = items.isEmpty ? nil : items.contains { $0.blocked != nil } ? .blocked : .auto
            return demand(status, rows: items.count, extra: 0, rowHeight: 28, spacing: 6)
        case .music:
            let rows = musicRows
            let blocked = musicCatchupItems.contains { $0.blocked != nil }
            let status: CatchupChips.Status? = rows.isEmpty ? nil : blocked ? .blocked
                : (rows.contains(where: \.warning) || musicWork.isEmpty) ? .review : .auto
            let extra = (musicWork.isEmpty ? 22 : 0) + (musicStatus.isEmpty ? 0 : 40)
            return demand(status, rows: rows.count, extra: Double(extra), rowHeight: 28, spacing: 6)
        case .conversations:
            let rows = conversationRows
            let status: CatchupChips.Status? = conversationsRunning ? .auto : rows.isEmpty ? nil : .review
            let extra = (conversationsOutcome == nil ? 0 : 44) + (conversationUpdateResult.isEmpty ? 0 : 20)
            return demand(status, rows: rows.count, extra: Double(extra), rowHeight: 28, spacing: 6)
        case .code:
            let rows = codeRows
            return demand(rows.isEmpty ? nil : .review, rows: rows.count, extra: codeDormantPending > 0 ? 34 : 0, rowHeight: 28, spacing: 6)
        case .lights, .links, .devices:
            return HomeWorkspace.FlowDemand(kind: kind, status: nil, rows: 0, fixed: 0, rowHeight: 0)
        }
    }
}
