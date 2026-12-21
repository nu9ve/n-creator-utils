import Foundation
import Nu9veAction
import Nu9veActionProgress
import Nu9veSoundUI
import NuunCore
import NuMacShell
import SwiftUI
import AppKit

// nu9ve-action-v1 (F4c, 2026-11-27): every long action the app launches gives the engine a `progress_id`
// and reads its record with `action_progress` through the core's `ActionMonitor`. The view is the core's
// `ActionProgressScreen`; this file only says which action fills which place of the app.

/// Where an action is shown. Each place has at most one action at a time, so a backup of conversations and a
/// release never overwrite each other's bar.
enum ActionSlot: Hashable, CaseIterable {
    /// A release, a delivery from the archive or a copy between work disks.
    case action
    /// The conversations backup (Ajustes → Conversaciones and the Home card).
    case conversations
    /// The review and the apply of a project closeout.
    case closure
    /// The ingest of a card or a folder.
    case ingest
}

/// A reader that is not there: the monitor keeps «Preparando» and tries again on its next read.
struct ActionReaderUnavailable: Error {}

/// A new id for an action (§1): lower case, as the pattern asks.
func newProgressID() -> String { UUID().uuidString.lowercased() }

extension Model {
    /// Starts reading the action `id` in `slot`, replacing what the slot showed.
    @discardableResult
    func startAction(_ slot: ActionSlot, _ id: String) -> ActionMonitor {
        actionMonitors[slot]?.stop()
        let reader = self.reader
        let monitor = ActionMonitor(progressID: id) { id in
            guard let reader else { throw ActionReaderUnavailable() }
            let value = try await reader.call("action_progress", ["progress_id": .string(id)])
            return try JSONEncoder().encode(value)
        }
        actionMonitors[slot] = monitor
        actionStarted[slot] = Date()
        actionNames[slot] = slot == .action ? runningAction : ""
        monitor.start()
        return monitor
    }

    /// Every action read in the app, newest first, with the place it belongs to: the bar's indicator and the
    /// compact panel show them, finished ones with their closing until the person clears them.
    var actionsInView: [(slot: ActionSlot, snapshot: ActionSnapshot)] {
        actionMonitors.keys
            .sorted { (actionStarted[$0] ?? .distantPast) > (actionStarted[$1] ?? .distantPast) }
            .compactMap { slot in
                // A call that failed before the engine wrote anything leaves nothing to show.
                guard let monitor = actionMonitors[slot], monitor.snapshot.record != nil || monitor.isReading else { return nil }
                return (slot, monitor.snapshot)
            }
    }

    /// «Limpiar»: the finished actions leave the panel; those that run stay.
    func clearFinishedActions() {
        for (slot, monitor) in actionMonitors where monitor.snapshot.display.isFinished || !monitor.isReading {
            forgetAction(slot)
        }
        ActionDockBadge.show(actionsInView.map(\.snapshot))
    }

    func forgetAction(_ slot: ActionSlot) {
        actionMonitors.removeValue(forKey: slot)?.stop()
        actionStarted.removeValue(forKey: slot)
        actionNames.removeValue(forKey: slot)
    }

    /// A row of the compact panel was clicked: the action's own screen, in the full window (size 1). Leaving
    /// that screen, the action is back in the panel; it never stops for it.
    func expandAction(_ progressID: String) {
        guard let slot = actionMonitors.first(where: { $0.value.progressID == progressID })?.key else { return }
        showActionPanel = false
        if presentation != .full { changeMode?(.full) }
        switch slot {
        case .ingest: route = .ingest; ingestStep = .run
        case .conversations: openSettings?("conversations")
        case .closure: showClosure = true
        case .action:
            switch actionNames[slot] ?? "" {
            case "release": showRelease = true
            case "deliver": open(.files)
            default: break  // A copy between disks keeps its sheet open while it runs.
            }
        }
    }

    /// The call that launched the action returned or failed: stop reading. The monitor also stops on its own once
    /// it reads the closing; this covers a call that failed before the engine wrote any record.
    func stopAction(_ slot: ActionSlot) {
        actionMonitors[slot]?.stop()
    }

    /// What `slot` shows: the monitor's last snapshot, or «Preparando» before the first read.
    /// Conversations also advance by files (2026-12-17): their records measure bytes, and a few large histories
    /// kept the percent at 0 while thousands of small files went by (or the working copy had no byte total at all).
    func actionSnapshot(_ slot: ActionSlot) -> ActionSnapshot {
        let snapshot = actionMonitors[slot]?.snapshot ?? .preparing
        return slot == .conversations ? snapshot.advancingByFiles : snapshot
    }

    /// What a step is doing when it has no percentage yet (a closeout copies and checks before it knows its total):
    /// nüün's own stage names, then the common ones, never an empty line.
    func actionStageText(_ record: ActionRecord?) -> String {
        guard let record else { return String(localized: "Preparando") }
        switch record.commonStage {
        case .preparing: return String(localized: "Preparando")
        case .listing: return String(localized: "Contando qué hay que hacer")
        case .scanning: return String(localized: "Escaneando")
        case .reviewing: return String(localized: "Revisando lo que ya está en el destino")
        case .copying: return String(localized: "Copiando")
        case .verifying: return String(localized: "Verificando")
        case .rendering: return String(localized: "Renderizando")
        case .analyzing: return String(localized: "Analizando")
        case .releasing: return String(localized: "Liberando archivos originales")
        case .writing: return String(localized: "Escribiendo el resultado")
        case .finishing: return String(localized: "Cerrando")
        case nil:
            let stage = record.stage.hasPrefix("nuun.") ? String(record.stage.dropFirst(5)) : record.stage
            let unknown = stageLabel("")
            let label = stageLabel(stage)
            return label == unknown ? String(localized: "Trabajando") : label
        }
    }

    /// The record's stage while it runs, for the one-line captions beside the dialogs' buttons.
    func actionStage(_ slot: ActionSlot) -> String {
        actionMonitors[slot]?.snapshot.record?.stage ?? ""
    }
}

/// The colors of the core's action views, from the app's palette.
extension ActionProgressStyle {
    init(_ palette: CreatorPalette) {
        self.init(skin: palette.skin, roles: palette.roles)
    }
}

/// A long action in one line, for a card: the core's bar and the engine's numbers.
extension ActionStop {
    /// The apply button's title for a plan that is not completed.
    static func applyTitle(_ stop: ActionStop?, state: String, otherwise: LocalizedStringKey) -> LocalizedStringKey {
        switch next(stop, state: state) {
        case .resume: "Reanudar"
        case .retry: "Reintentar"
        case nil: otherwise
        }
    }
}

/// U3: why the stop happened and what the next button does, under the reviewed plan.
struct ActionStopNote: View {
    @Environment(\.creatorPalette) private var palette
    let stop: ActionStop?
    let state: String
    var body: some View {
        switch stop {
        case .paused:
            Label("En pausa. Lo hecho queda en el registro; «Reanudar» sigue con el mismo plan.", systemImage: "pause.circle")
                .font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Label("Se detuvo: \(message). «Reintentar» vuelve a verificar y sigue con el mismo plan.", systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(palette.warning).textSelection(.enabled)
        case nil:
            if state == "applying" {
                Label("Quedó a medias. «Reanudar» sigue con el mismo plan; lo hecho no se repite.", systemImage: "arrow.clockwise.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// U3: «Ver el recibo» for a file on a disk nüün knows; nothing when the disk is not here or the file is missing.
struct ReceiptLink: View {
    let model: Model
    /// The volume's id or name.
    let volume: String
    /// Relative to the volume's root.
    let path: String
    var title: LocalizedStringKey = "Ver el recibo"
    var body: some View {
        if let url = model.receiptURL(volume: volume, path: path) {
            Button(title) { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.link).font(.caption)
                .help(url.path)
        }
    }
}

extension Model {
    func receiptURL(volume: String, path: String) -> URL? {
        guard !path.isEmpty, let root = self.volume(volume)?["root"].string, !root.isEmpty else { return nil }
        let url = URL(fileURLWithPath: root).appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

extension ActionSnapshot {
    /// The files' fraction when it is ahead of the bytes' one (or the record has no byte total): never lower than
    /// what the record says, so it never goes back for this reason. A finished action keeps its own closing.
    var advancingByFiles: ActionSnapshot {
        guard !display.isFinished, let record, let total = record.filesTotal, total > 0 else { return self }
        let files = min(Double(min(record.filesDone ?? 0, total)) / Double(total), 0.999)
        guard files > (fraction ?? 0) else { return self }
        var copy = self
        copy.fraction = files
        copy.percent = max(percent ?? 0, Int(files * 100))
        return copy
    }
}

struct ActionLine: View {
    @Environment(\.creatorPalette) private var palette
    let snapshot: ActionSnapshot
    /// What to say while there is no amount yet.
    let idle: String

    var body: some View {
        HStack(spacing: 8) {
            ActionProgressBar(fraction: snapshot.fraction).frame(width: 140)
            Text(verbatim: text).font(.caption.monospacedDigit()).foregroundStyle(palette.muted).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private var text: String {
        guard let percent = snapshot.percent, let record = snapshot.record else { return idle }
        // Advancing by files (ActionSnapshot.advancingByFiles): the count goes with the percent, not the bytes.
        if let files = record.filesTotal, files > 0, snapshot.fraction != record.fraction {
            return "\(percent) % · " + String(localized: "\(record.filesDone ?? 0) de \(files) archivos")
        }
        guard let total = record.overallTotal, total > 0 else { return idle }
        guard record.unit == .bytes else { return "\(percent) %" }
        return "\(percent) % · " + String(localized: "\(bytesLabel(Double(record.overallDone))) de \(bytesLabel(Double(total)))")
    }
}

#if DEBUG
extension Model {
    /// QA captures: shows a running record in `slot` as if the engine had written it, through the same monitor.
    /// `fields` adds or replaces the record's measure (`overall_done`, `current`, `log`…).
    func showQAAction(_ slot: ActionSlot, action: String, stage: String, _ fields: [String: JSONValue]) async {
        let id = "qa-\(slot)"
        let now = Date(), instant = { (date: Date) in JSONValue.string(ISO8601DateFormatter().string(from: date)) }
        var record: [String: JSONValue] = [
            "contract": .string(actionContract), "progress_id": .string(id), "state": .string("running"),
            "action": .string(action), "stage": .string(stage), "unit": .string("bytes"), "cancellable": .bool(true),
            "overall_done": .integer(0), "overall_total": .null,
            "started_at": instant(now - 60), "progressed_at": instant(now - 1), "updated_at": instant(now),
        ]
        record.merge(fields) { $1 }
        let data = (try? JSONEncoder().encode(JSONValue.object(record))) ?? Data()
        let monitor = ActionMonitor(progressID: id) { _ in data }
        actionMonitors[slot] = monitor
        await monitor.readOnce()
    }

    /// A log line of a QA record, with its instant.
    static func qaLogLine(_ kind: String, _ name: String, _ target: String) -> JSONValue {
        .object(["at": .string(ISO8601DateFormatter().string(from: Date())), "kind": .string(kind), "name": .string(name), "target": .string(target)])
    }
}
#endif

/// Size 3 in the window's bar: the core's chip with the lead action's percent (or how many run), the Dock badge,
/// and a notice when an action ends while nüün is not in front. A click opens size 2, the compact panel: one row
/// per action, newest on top; a row expands to its screen.
struct ActionBarIndicator: View {
    @Bindable var model: Model
    @Environment(\.creatorPalette) private var palette

    var body: some View {
        let actions = model.actionsInView.map(\.snapshot)
        ActionProgressIndicator(actions) { model.showActionPanel.toggle() }
            .popover(isPresented: $model.showActionPanel, arrowEdge: .bottom) {
                VStack(alignment: .trailing, spacing: 8) {
                    ActionProgressCompact(model.actionsInView.map(\.snapshot)) { model.expandAction($0) }
                    if model.actionsInView.contains(where: { $0.snapshot.display.isFinished }) {
                        Button("Limpiar terminadas") { model.clearFinishedActions() }.controlSize(.small)
                    }
                }
                .padding(8)
                .environment(\.actionProgressStyle, ActionProgressStyle(palette))
                // U1.8: the popover is its own window; it takes the skin's paper, ink and buttons, not the system's.
                .environment(\.creatorPalette, palette)
                .buttonStyle(Nu9veButtonStyle())
                .foregroundStyle(palette.ink)
                .tint(palette.accentText)
                .presentationBackground(palette.canvas)
            }
            .onAppear { ActionDockBadge.show(actions) }
            .onChange(of: actions) { before, after in
                ActionDockBadge.show(after)
                let ended = after.filter { snapshot in
                    snapshot.display.isFinished && before.contains { $0.record?.progressID == snapshot.record?.progressID && !$0.display.isFinished }
                }
                if !NSApp.isActive { ended.forEach(model.notifyActionEnded) }
                // nu9ve-sound-v1 §2: the end of a long action, once for all that ended now; a failure wins.
                if !ended.isEmpty { AppSounds.nuun.jobsEnded(failed: ended.contains { $0.display == .failed }) }
            }
    }
}

extension Model {
    /// nu9ve-notifications-v1: an action ended while nüün was not in front. Its closing in one sentence.
    func notifyActionEnded(_ snapshot: ActionSnapshot) {
        guard let record = snapshot.record else { return }
        let title: String = switch snapshot.display {
        case .complete: String(localized: "Listo")
        case .completeWithWarnings: String(localized: "Hecho, con avisos")
        case .failed: String(localized: "No se pudo terminar")
        case .cancelled: String(localized: "Cancelado")
        default: String(localized: "Terminó")
        }
        let body = record.error?.message ?? record.outcome?.summary ?? ""
        NuunNotices.offer(kind: "action", id: NuunNotices.actionPrefix + record.progressID, title: title, body: body)
    }
}
