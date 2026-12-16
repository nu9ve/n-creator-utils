import AppKit
import NuMacShell
import SwiftUI
import NuunCore

/// Tandas en Descargas: what was found, what is still to back up, and where they go.
struct MusicQuickPanel: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    /// Folded to its header (Inicio's flows column); nil, it does not fold.
    var collapsed: Binding<Bool>? = nil
    @State private var refreshing = false
    var body: some View {
        // An unfinished transfer that a later one of the same batch completed (planned again) is no longer pending.
        let finished = Set(model.downloadBatchHistory.filter { $0["state"].string == "completed" }.map(\.["batch"].string))
        let unfinished = model.downloadBatchHistory.filter { $0["state"].string != "completed" && !finished.contains($0["batch"].string) }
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
            if !isCollapsed { content(backup: backup, unfinished: unfinished) }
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

    @ViewBuilder private func content(backup: SaveAllItem?, unfinished: [JSONValue]) -> some View {
        if model.musicWork.isEmpty {
            Button("Elige el SSD de música para que las tandas entren en «Poner al día»") { model.showMusicDestinations = true }
                .buttonStyle(.link).font(.caption).multilineTextAlignment(.leading)
        }
        ForEach(model.downloadBatches, id: \.["name"].string) { batch in
            let name = batch["name"].string
            row(symbol: "music.note.list", title: name, detail: String(localized: "\(Int(batch["tracks"].double)) pistas")) {
                if let item = model.musicCatchupItems.first(where: { $0.id == "music:" + name }) { model.startFlowRun([item], title: name) }
                else { model.musicReview = MusicReviewRequest(item: "music:" + name, title: name, step: .transfer(name)) }
            }
            .disabled(!model.volumeOnline(model.musicWork) || model.busy)
        }
        // A partial release (the copy verified, a track still in Downloads): its stored review applies again and
        // resumes. One whose folder is still listed above is resumed from there.
        ForEach(unfinished.filter { batch in !model.downloadBatches.contains { $0["name"].string == batch["batch"].string } }, id: \.["id"].string) { batch in
            let name = batch["batch"].string
            row(symbol: "exclamationmark.triangle", title: name, detail: String(localized: "Sin terminar")) {
                model.musicPlans["music:" + name] = batch
                model.musicReview = MusicReviewRequest(item: "music:" + name, title: name, step: .transfer(name))
            }
            .disabled(!model.volumeOnline(model.musicWork) || model.busy)
        }
        if let backup {
            row(symbol: "externaldrive", title: backup.title, detail: backup.blocked ?? backup.detail) {
                model.startFlowRun([backup], title: backup.title)
            }
            .disabled(backup.blocked != nil || model.busy)
        }
        if !model.musicStatus.isEmpty {
            Text(model.musicStatus).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
        }
    }

    private func row(symbol: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16)
            Text(title).lineLimit(1).truncationMode(.middle)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Button("Revisar…", action: action).controlSize(.small)
        }
    }
}

/// Conversations on demand («Respaldar ahora» also works when nothing is due) and the last outcome. In Inicio's flows
/// column it is always there; with nothing to do, only its header.
struct ConversationsQuickPanel: View {
    @Bindable var model: Model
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
        let due = model.visibleSuiteSuggestions.filter { $0["flow"].string.hasPrefix("conversations_") }.count
        if due > 0 { return Text("\(due) por respaldar o copiar") }
        if !model.canRunConversations && model.conversationsOutcome == nil { return Text("Sin configurar") }
        return nil
    }
}
