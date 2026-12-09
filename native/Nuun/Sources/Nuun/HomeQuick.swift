import AppKit
import SwiftUI
import NuunCore

/// Inicio's right column: quick access that is not «Poner al día» itself. Saved links, music batches with their
/// destinations, the suite's lights when there are any, and conversations on demand. What is ready from here also shows up as a row of «Poner al día».
struct HomeQuickColumn: View {
    @Bindable var model: Model
    @Binding var linksExpanded: Bool
    let lights: HomeLightsStore
    @Binding var lightsExpanded: Bool
    var scrolls = true
    var body: some View {
        if scrolls {
            ScrollView { content }.scrollIndicators(.automatic)
        } else {
            content
        }
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            LinksView(model: model, expanded: $linksExpanded)
            HomeLightsSection(store: lights, expanded: $lightsExpanded, padPanel: model.homeLightPanel)
            MusicQuickPanel(model: model)
            ConversationsQuickPanel(model: model)
        }
    }
}

/// Tandas en Descargas: what was found, what is still to back up, and where they go.
struct MusicQuickPanel: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @State private var refreshing = false
    var body: some View {
        // An unfinished transfer that a later one of the same batch completed (planned again) is no longer pending.
        let finished = Set(model.downloadBatchHistory.filter { $0["state"].string == "completed" }.map(\.["batch"].string))
        let unfinished = model.downloadBatchHistory.filter { $0["state"].string != "completed" && !finished.contains($0["batch"].string) }
        let backup = model.musicCatchupItems.first { $0.id == Model.musicBackupItem }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                SectionTitle("Tandas")
                Text("en Descargas").foregroundStyle(.secondary)
                Spacer()
                if refreshing { ProgressView().controlSize(.small) }
                SquareIconButton("Destinos de música", systemImage: "slider.horizontal.3") { model.showMusicDestinations = true }
                    .popover(isPresented: $model.showMusicDestinations, arrowEdge: .bottom) { MusicDestinationsForm(model: model) }
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") {
                    refreshing = true
                    Task { await model.refreshMusic(); refreshing = false }
                }.disabled(refreshing || model.busy)
            }
            if model.musicWork.isEmpty {
                Button("Elige el SSD de música para que las tandas entren en «Poner al día»") { model.showMusicDestinations = true }
                    .buttonStyle(.link).font(.caption).multilineTextAlignment(.leading)
            }
            if model.downloadBatches.isEmpty && backup == nil && unfinished.isEmpty {
                Text("Sin carpetas de audio nuevas").font(.caption).foregroundStyle(.secondary)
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
        .modifier(Panel())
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

/// Conversations on demand («Respaldar ahora» also works when nothing is due) and the last outcome.
struct ConversationsQuickPanel: View {
    @Bindable var model: Model
    var body: some View {
        if model.canRunConversations || model.conversationsRunning || model.conversationsOutcome != nil || !model.conversationUpdateResult.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.text.bubble.right").foregroundStyle(.secondary)
                    SectionTitle("Conversaciones")
                    Spacer()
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
                if let outcome = model.conversationsOutcome { ConversationsOutcomeView(model: model, outcome: outcome) }
                if !model.conversationUpdateResult.isEmpty {
                    Text(model.conversationUpdateResult).font(.caption).foregroundStyle(.secondary)
                }
            }
            .modifier(Panel())
        }
    }
}
