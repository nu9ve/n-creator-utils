import AppKit
import NuMacShell
import SwiftUI
import Nu9veMIDI
import NuunCore

// Inicio around «Poner al día» (2026-12-01, asked by the user): every pending thing nüün can catch up on is one row of
// the same list, and the batch button acts on what is checked. Since 2026-12-08 Inicio shows that list as one row of
// chips by kind (CatchupPanel); each row's own actions live in its chip's menu. Tandas en Descargas and the
// suite's suggestions (conversations, copies between work disks) join cards, Stalker, missions and finals there.
// Music batches and conversations are quick steps: they run from the batch without an ingest plan, and a music batch
// still shows its reviewed plan (what is already on the SSD, what is copied) before anything moves.

enum MusicStep: Equatable {
    /// A folder of audio in Downloads, by name: copy to the music SSD, verify, then the local tracks go to the Trash.
    case transfer(String)
    /// The music SSD's working folder to the active backup disk, one way and incremental (a living collection): what
    /// batches brought and anything else new or changed there. Deleting on the SSD never deletes in the backup.
    case backup
}

struct MusicReviewRequest: Identifiable {
    let item: String
    let title: String
    let step: MusicStep
    var id: String { item }
}

extension Model {
    // MARK: Music destinations (the same keys the destinations form stores with @AppStorage)

    var musicWork: String { UserDefaults.standard.string(forKey: "nuun.dj.work.id") ?? "" }
    var musicWorkFolder: String { UserDefaults.standard.string(forKey: "nuun.dj.work.folder") ?? "mix" }
    var musicArchive: String { UserDefaults.standard.string(forKey: "nuun.dj.archive.id") ?? "" }
    var musicArchiveFolder: String { UserDefaults.standard.string(forKey: "nuun.dj.archive.folder") ?? "003_curado/mix" }

    /// Names with `:` (Finder shows `/`) are backed up with `_`; the SSD keeps them. One whose new name is taken
    /// (`a:b` next to `a_b`) stays on the SSD, listed.
    func musicUnsupportedNote(_ plan: JSONValue) -> String {
        let names = plan["unsupported"].array.prefix(3).map(\.string).joined(separator: ", ")
        return String(localized: "\(Int(plan["unsupported_count"].double)) nombres chocan con otro al cambiar «:» por «_» y se quedan sólo en el SSD: \(names).")
    }

    func musicBackupCount(_ plan: JSONValue) -> Int { plan["new"].array.count + plan["changed"].array.count }

    func volumeOnline(_ id: String) -> Bool {
        !id.isEmpty && volumes.contains { $0["id"].string == id && $0["online"].bool }
    }

    func refreshMusic() async {
        #if DEBUG
        if capturesFrozenForQA { return }  // the QA fixture owns Downloads too
        #endif
        guard let client else { return }
        do {
            downloadBatches = try await client.call("download_batches").array
            downloadBatchHistory = try await client.call("download_batch_history").array
            // A plan whose folder left Downloads (or was applied) is no longer one to show.
            let names = Set((downloadBatches.map(\.["name"].string) + downloadBatchHistory.filter { $0["state"].string != "completed" }.map(\.["batch"].string)).map { "music:" + $0 })
            musicPlans = musicPlans.filter { names.contains($0.key) || $0.key == Self.musicBackupItem }
            await probeMusicBackup()
        } catch { musicStatus = error.localizedDescription }
    }

    static let musicBackupItem = "music-backup"

    /// Tracks of finished batches that are only on the music SSD: what the backup still owes, connected or not.
    var musicOnlyOnWork: (batches: Int, tracks: Int) {
        let owed = downloadBatchHistory.filter { $0["state"].string == "completed" && !$0["archived"].bool }
        return (owed.count, owed.reduce(0) { $0 + Int($1["tracks"].double) })
    }

    /// With both disks here, reads (by size and date, without reading contents) what is new or changed in the working
    /// folder. Nothing new stores no plan; one with changes is the reviewed plan the row applies.
    func probeMusicBackup() async {
        guard let client, volumeOnline(musicWork), volumeOnline(musicArchive) else {
            musicPlans[Self.musicBackupItem] = nil
            return
        }
        do {
            let plan = try await client.call("download_batch_archive_plan", musicBackupParams)
            musicPlans[Self.musicBackupItem] = plan["digest"].string.isEmpty ? nil : plan
            if plan["unsupported_count"].double > 0 { musicStatus = musicUnsupportedNote(plan) }
            if !plan["archived"].array.isEmpty { downloadBatchHistory = try await client.call("download_batch_history").array }
        } catch {
            musicPlans[Self.musicBackupItem] = nil
            catchupOutcomes[Self.musicBackupItem] = error.localizedDescription
        }
    }

    var musicBackupParams: [String: JSONValue] {
        ["work": .string(musicWork), "work_folder": .string(musicWorkFolder),
         "archive": .string(musicArchive), "folder": .string(musicArchiveFolder)]
    }

    /// A batch enters «Poner al día» once its SSD is chosen (connected or not: without it the row says so). The backup
    /// of the working folder enters with something new there, or while finished batches are still only on the SSD;
    /// without the backup disk the row stays, blocked, so what is owed is visible.
    var musicCatchupItems: [SaveAllItem] {
        guard !musicWork.isEmpty || !musicArchive.isEmpty else { return [] }
        var items: [SaveAllItem] = []
        let workName = volume(musicWork)?["name"].string ?? String(localized: "el SSD de música")
        if !musicWork.isEmpty {
            for batch in downloadBatches {
                let name = batch["name"].string
                let blocked: String? = volumeOnline(musicWork) ? nil : String(localized: "Conecta \(workName) para revisarla")
                items.append(SaveAllItem(id: "music:" + name, title: name,
                                         detail: String(localized: "\(Int(batch["tracks"].double)) pistas → \(workName)/\(musicWorkFolder)"),
                                         action: .music(.transfer(name)), blocked: blocked))
            }
        }
        if !musicArchive.isEmpty {
            let archiveName = volume(musicArchive)?["name"].string ?? String(localized: "el respaldo")
            let owed = musicOnlyOnWork
            let plan = musicPlans[Self.musicBackupItem]
            let blocked: String? = !volumeOnline(musicArchive)
                ? String(localized: "Conecta \(archiveName) para respaldar")
                : !volumeOnline(musicWork) ? String(localized: "Conecta \(workName) para respaldar") : nil
            if plan != nil || owed.tracks > 0 {
                let detail = plan.map { String(localized: "\(musicBackupCount($0)) archivos nuevos o cambiados → \(archiveName)/\(musicArchiveFolder)") }
                    ?? String(localized: "\(owed.tracks) pistas sólo en \(workName) → \(archiveName)/\(musicArchiveFolder)")
                items.append(SaveAllItem(id: Self.musicBackupItem,
                                         title: String(localized: "Respaldar \(musicWorkFolder)"),
                                         detail: detail, action: .music(.backup), blocked: blocked))
            }
        }
        return items
    }

    /// The suite's suggestions for the disks that are here: conversations to bring up to date, work to copy between
    /// work disks. «Ahora no» hides them until the next disk arrives, as before. The conversations' suggestions are
    /// one row (2026-12-17, voice notes): the person sees one thing, «Poner al día las conversaciones».
    var suiteCatchupItems: [SaveAllItem] {
        let suggestions = visibleSuiteSuggestions
        let conversations = suggestions.filter { $0["flow"].string.hasPrefix("conversations_") }
        let others = suggestions.filter { !$0["flow"].string.hasPrefix("conversations_") }
        return (conversations.isEmpty ? [] : [conversationsCatchupItem(conversations)]) + others.map { suggestion in
            let flow = suggestion["flow"].string
            let title = flow == "work_copy_changed" ? String(localized: "Trabajo nuevo o cambiado entre discos")
                : String(localized: "Trabajo por copiar entre discos")
            let detail = "\(suggestion["source"]["label"].string) → \(suggestion["destination"]["label"].string)"
            return SaveAllItem(id: "suite:" + suggestion["key"].string, title: title, detail: detail, action: .suite(suggestion))
        }
    }

    static let conversationsCatchupKey = "conversations"

    /// One step for the conversations: the engine's suggestions (copies to update on work disks, a backup that is
    /// due, a working copy behind) under `steps`, copies first. The step also backs up when the backup is set up and
    /// its disk is here, even if no backup was due (`backup`).
    func conversationsCatchupItem(_ suggestions: [JSONValue]) -> SaveAllItem {
        let updates = suggestions.filter { $0["flow"].string == "conversations_update" }
        let rest = suggestions.filter { $0["flow"].string != "conversations_update" }
        let backup = !rest.isEmpty || canRunConversations
        let archive = suggestions.first { $0["flow"].string == "conversations_backup" }?["archive"]["name"].string
            ?? conversationArchiveName
        var parts = updates.map { String(localized: "Copia en \($0["destination"]["label"].string)") }
        if backup, !archive.isEmpty { parts.append(String(localized: "Respaldo en \(archive)")) }
        let suggestion = JSONValue.object([
            "flow": .string("conversations_catchup"), "key": .string(Self.conversationsCatchupKey),
            "steps": .array(updates + rest), "backup": .bool(backup)
        ])
        return SaveAllItem(id: "suite:" + Self.conversationsCatchupKey, title: String(localized: "Poner al día las conversaciones"),
                           detail: parts.joined(separator: " · "), action: .suite(suggestion))
    }

    /// The backup disk's name for the conversations, as Ajustes chose it.
    private var conversationArchiveName: String {
        let id = conversations?["archive"]["id"].string ?? ""
        return volumes.first { $0["id"].string == id }?["name"].string ?? conversations?["settings"]["archive"].string ?? ""
    }

    /// The conversations step in order: each copy on a work disk, then the backup (which also refreshes the decided
    /// working copy). A failure is said on the step, and the rest still goes.
    func runConversationsCatchup(_ suggestion: JSONValue) async -> String? {
        var failures: [String] = []
        for step in suggestion["steps"].array where step["flow"].string == "conversations_update" {
            if let failure = await updateConversationCopy(step) { failures.append(failure) }
        }
        if suggestion["backup"].bool, let failure = await runConversations(when: "now") { failures.append(failure) }
        return failures.isEmpty ? nil : failures.joined(separator: " · ")
    }

    /// Runs from the batch without an ingest plan.
    func catchupQuick(_ item: SaveAllItem) -> Bool {
        switch item.action {
        case .music: return true
        case .closure: return flowRun?.details[item.id]?["schema"].string == "nu9ve-release/1"
        case .suite(let suggestion): return suggestion["flow"].string.hasPrefix("conversations_")
        default: return false
        }
    }

    /// A quick step ready to run now: a music batch once its plan was shown, conversations always.
    func catchupQuickReady(_ item: SaveAllItem) -> Bool {
        guard catchupQuick(item), item.blocked == nil else { return false }
        if case .music = item.action { return musicPlans[item.id] != nil }
        return true
    }

    /// The music plan, read only: nothing moves until it is applied.
    func planMusic(_ item: SaveAllItem) async {
        guard case .music(let step) = item.action, let client else { return }
        catchupOutcomes[item.id] = nil
        do {
            switch step {
            case .transfer(let name):
                musicPlans[item.id] = try await client.call("download_batch_plan", [
                    "batch": .string(name), "work": .string(musicWork), "folder": .string(musicWorkFolder)])
            case .backup:
                let plan = try await client.call("download_batch_archive_plan", musicBackupParams)
                musicPlans[item.id] = plan["digest"].string.isEmpty ? nil : plan
                if plan["digest"].string.isEmpty {
                    catchupOutcomes[item.id] = ""
                    musicStatus = String(localized: "El respaldo de \(musicWorkFolder) ya está al día.")
                    downloadBatchHistory = try await client.call("download_batch_history").array
                }
            }
        } catch { catchupOutcomes[item.id] = error.localizedDescription }
    }

    /// Applies the plan that was shown (its id and digest), as the transfer's own button does.
    func applyMusic(_ item: SaveAllItem) async {
        guard case .music(let step) = item.action, let plan = musicPlans[item.id], let client, !busy else { return }
        activeScope = .space
        message = String(localized: "Copiando \(item.title)")
        statusChanged?()
        // nu9ve-action-v1 (flow-runner fase 2a): the engine writes the copy's record under this id, read in `.action`
        // by the flow run's Aplicar and the controller's glow.
        let progressID = newProgressID()
        watchAction("music", progressID)
        defer {
            runningAction = ""; stopAction(.action)
            activeScope = nil; message = String(localized: "Listo"); statusChanged?()
        }
        do {
            switch step {
            case .transfer:
                let params: [String: JSONValue] = ["plan_id": plan["id"], "digest": plan["digest"]]
                let verified = try await client.call("download_batch_apply", params.merging(["progress_id": .string(progressID)]) { $1 })
                if verified["state"].string == "releasing" {
                    // The engine verified the SSD copy and names the tracks it checked just now. macOS only lets the
                    // system move them to the Trash (the engine cannot write `~/.Trash`), so the app does it here.
                    var failed: [String] = []
                    for track in verified["release"].array {
                        do { try FileManager.default.trashItem(at: URL(fileURLWithPath: track["path"].string), resultingItemURL: nil) }
                        catch { failed.append(URL(fileURLWithPath: track["path"].string).lastPathComponent) }
                    }
                    guard failed.isEmpty else {
                        throw BackendFailure(code: "release_incomplete",
                                             message: String(localized: "Copia verificada en el SSD, pero no se pudieron mover a la Papelera: \(failed.joined(separator: ", ")). Vuelve a aplicar la tanda."))
                    }
                    _ = try await client.call("download_batch_released", params)
                }
                musicStatus = String(localized: "Tanda verificada en el SSD. Las pistas locales están en la Papelera.")
            case .backup:
                let done = try await client.call("download_batch_archive_apply", ["plan_id": plan["id"], "digest": plan["digest"],
                                                                                   "progress_id": .string(progressID)])
                let copied = Int(done["result"]["copied"].double + done["result"]["adopted"].double)
                musicStatus = String(localized: "Respaldo de \(musicWorkFolder) verificado: \(copied) archivos.")
            }
            musicPlans[item.id] = nil
            catchupOutcomes[item.id] = ""
        } catch { catchupOutcomes[item.id] = error.localizedDescription }
        await refreshMusic()
    }

    /// The quick steps of a batch, one after another; a failure stays on its row and the rest go on.
    /// `step` hears each step as it starts (the flow run's «Paso N de M»); `stop` ends the pass between steps.
    func runCatchupQuick(_ items: [SaveAllItem], step: (SaveAllItem) -> Void = { _ in },
                         stop: () -> Bool = { false }) async {
        let transfers = items.contains { if case .music(.transfer) = $0.action { return catchupQuickReady($0) }; return false }
        for item in items where catchupQuickReady(item) {
            if stop() { break }
            step(item)
            switch item.action {
            case .music: await applyMusic(item)
            case .closure:
                guard let plan = flowRun?.details[item.id], let client else { break }
                activeScope = .space
                startAction(.closure, plan["id"].string)
                do {
                    let applied = try await client.call("closure_apply", ["plan_id": plan["id"], "digest": plan["digest"], "confirm_discard": .bool(true)])
                    flowRun?.details[item.id] = applied
                    catchupOutcomes[item.id] = ""
                    finalsCheckedAt = nil
                    captureChanged([])
                } catch { catchupOutcomes[item.id] = error.localizedDescription }
                stopAction(.closure)
                activeScope = nil
            case .suite(let suggestion):
                // Fase 4b: a failure stays on its step instead of reading «Hecho».
                let failure: String?
                switch suggestion["flow"].string {
                case "conversations_catchup": failure = await runConversationsCatchup(suggestion)
                case "conversations_update": failure = await updateConversationCopy(suggestion)
                default: failure = await runConversations(when: "now")
                }
                catchupOutcomes[item.id] = failure ?? ""
            default: break
            }
        }
        // A batch just copied to the SSD is backed up in the same pass when the backup disk is here (its row appears
        // only after the copy, so it was not in the list that started this).
        if transfers, !stop(), !items.contains(where: { $0.id == Self.musicBackupItem }),
           let backup = musicCatchupItems.first(where: { $0.id == Self.musicBackupItem }), catchupQuickReady(backup) {
            step(backup)
            await applyMusic(backup)
        }
        await loadSuiteSuggestions(arrival: false)
    }

    /// One row's own action at Inicio: the same step its old section had.
    func openCatchupItem(_ item: SaveAllItem) {
        if item.blocked != nil { openSaveAllFix(item); return }
        switch item.action {
        case .card(let path): prepareCardBackup(path)
        case .stalker(let root): prepareCaptureBatch(root)
        case .missions: incorporateMissions()
        case .finals(let group): planFinals(group)
        // Fase 4: copies to edit and a saved plan are a one-step run, reviewed and applied there.
        case .work, .plan: startFlowRun([item], title: item.title)
        case .closure(let project): openProjectClosure(project)
        case .localRelease(let capture): prepareLocalRelease(capture)
        case .job: open(.activity)
        case .music: startFlowRun([item], title: item.title)
        case .suite(let suggestion):
            switch suggestion["flow"].string {
            // Fase 4b: a row's conversations are a one-step run, reviewed and applied in the main window.
            case "conversations_catchup", "conversations_backup", "conversations_update": startFlowRun([item], title: item.title)
            default: openWorkCopy(suggestion)
            }
        }
    }

    /// Reads again everything «Poner al día» lists, without a timer of its own.
    func refreshCatchup() {
        captureChanged([])
        checkFinals(force: true)
        Task {
            await refreshMusic()
            await loadSuiteSuggestions(arrival: false)
        }
    }
}

/// A square button for one simple action (refresh, look, eject, dismiss): same size everywhere on Inicio.
struct SquareIconButton: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.isEnabled) private var enabled
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void
    init(_ label: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) {
        self.label = label; self.symbol = systemImage; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(palette.surface.opacity(0.75), in: palette.control)
        .overlay(palette.control.stroke(palette.line, lineWidth: 1))
        .opacity(enabled ? 1 : 0.45)
        .help(Text(label)).accessibilityLabel(Text(label))
    }
}

/// A square button that opens a menu (order, filters), the size of `SquareIconButton`. `active` marks that
/// something in it hides rows, so a short list is never a mystery.
struct SquareIconMenu<Content: View>: View {
    @Environment(\.creatorPalette) private var palette
    let label: LocalizedStringKey
    let symbol: String
    let active: Bool
    let content: Content
    init(_ label: LocalizedStringKey, systemImage: String, active: Bool = false, @ViewBuilder content: () -> Content) {
        self.label = label; self.symbol = systemImage; self.active = active; self.content = content()
    }
    var body: some View {
        Menu { content } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? palette.accentText : palette.ink)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .background(active ? palette.accentSoft : palette.surface.opacity(0.75), in: palette.control)
        .overlay(palette.control.stroke(palette.line, lineWidth: 1))
        .help(Text(label)).accessibilityLabel(Text(label))
    }
}

/// The head of Inicio's right column (2026-12-18, before: one row over the whole page): two rows of fixed height and,
/// beside them, the batch button as tall as both (26 dic: in the first row it looked like one more button). The first
/// row, its state, the summary and «Elegir fuente…»; the second, one chip per kind of row that would be caught up.
/// Always in view; the column's panels scroll below it.
struct CatchupPanel: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    static let height: CGFloat = 84
    var body: some View {
        let items = model.saveAllItems
        let entries = model.catchupEntries(items)
        let chips = CatchupChips.chips(entries)
        let summary = CatchupChips.summary(entries)
        let checked = entries.filter(\.checked).count
        HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: stateSymbol(summary))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(stateColor(summary))
                    .frame(width: 20)
                    .accessibilityHidden(true)
                // The longest wording that fits, never a cut one; the whole of it is the tooltip.
                let texts = summary.isEmpty ? [String(localized: "Todo al día")] : summaryTexts(summary)
                ViewThatFits(in: .horizontal) {
                    ForEach(texts, id: \.self) { Text(verbatim: $0).lineLimit(1) }
                }
                .font(.callout).fontWeight(summary.isEmpty ? .medium : .regular)
                .foregroundStyle(summary.isEmpty ? palette.ink : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(Text(verbatim: texts[0]))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: texts[0]))
                if model.saveAllUpdating || model.finalsChecking { ProgressView().controlSize(.small) }
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") { model.refreshCatchup() }
                    .disabled(model.busy)
                SquareIconButton("Elegir fuente…", systemImage: "folder") { model.chooseSource() }
                    .disabled(model.busy)
            }
            if summary.isEmpty {
                Text("Conecta una SD, termina una sesión de Stalker o deja una tanda en Descargas.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                    .frame(height: 26, alignment: .leading)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(chips) { chip in CatchupChipView(model: model, chip: chip, items: items) }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never).horizontalScrollHints()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        CatchupButton(resumes: !model.saveAllPlans.isEmpty, count: checked) { model.openSaveAll() }
            .disabled(model.busy)
        }
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 8)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(summary.isEmpty ? palette.raised.opacity(0.35) : palette.accentSoft.opacity(0.55), in: palette.panel)
        .overlay(palette.panel.stroke(summary.isEmpty ? Color.clear : palette.accent.opacity(0.6), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Poner al día"))
        // A row that appears while Inicio is open (a card, a batch) gets its default check as in the run: an unclear
        // one starts unchecked.
        .onChange(of: items.map(\.id)) { _, _ in if !model.saveAllUpdating { model.applyDefaultSelection() } }
    }

    private func stateSymbol(_ summary: CatchupChips.Summary) -> String {
        if summary.isEmpty { return "checkmark.circle" }
        if summary.blocked > 0 { return "exclamationmark.octagon" }
        if summary.review > 0 { return "tray.full" }
        return "wand.and.stars"
    }

    private func stateColor(_ summary: CatchupChips.Summary) -> Color {
        if summary.isEmpty { return palette.success }
        if summary.blocked > 0 { return palette.danger }
        if summary.review > 0 { return palette.warning }
        return palette.success
    }

    /// The summary from its full wording to only the most urgent count.
    private func summaryTexts(_ summary: CatchupChips.Summary) -> [String] {
        let review = summary.review > 0 ? String(localized: "\(summary.review) por revisar") : nil
        let blocked = summary.blocked > 0 ? String(localized: "\(summary.blocked) bloqueados") : nil
        func line(_ auto: String) -> String { [summary.auto > 0 ? auto : nil, review, blocked].compactMap { $0 }.joined(separator: " · ") }
        let full = line(String(localized: "\(summary.auto) se preparan solos")), short = line(String(localized: "\(summary.auto) solos"))
        return [full, short, blocked ?? review ?? short].reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}

/// Inicio's main action: as tall as the panel, nearly square, its symbol large and how many rows go in it.
struct CatchupButton: View {
    @Environment(\.creatorPalette) private var palette
    let resumes: Bool
    let count: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: resumes ? "arrow.uturn.forward" : "tray.full.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .frame(height: 28)
                    .overlay(alignment: .topTrailing) {
                        if count > 0 && !resumes {
                            Text(verbatim: "\(count)").font(.caption2.monospacedDigit().weight(.bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(palette.ink, in: palette.pill).foregroundStyle(palette.canvas)
                                .offset(x: 14, y: -3)
                        }
                    }
                Text(resumes ? "Retomar lote…" : "Poner al día").font(.callout).lineLimit(1).fixedSize()
            }
            .frame(minWidth: 76, maxHeight: .infinity)
        }
        .buttonStyle(Nu9veButtonStyle(prominent: true))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(resumes ? Text("Retomar lote…") : count > 0 ? Text("Poner al día · \(count)") : Text("Poner al día…"))
    }
}

/// One kind of row: its symbol, name and count in its state's color, and where each of its rows is on the Launchpad.
/// A click opens the run at this kind; the menu keeps what the old rows did one by one (check, open, eject, dismiss).
struct CatchupChipView: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    let chip: CatchupChips.Chip
    let items: [SaveAllItem]
    private var rows: [SaveAllItem] { chip.ids.compactMap { id in items.first { $0.id == id } } }
    var body: some View {
        let color = statusColor
        let highlighted = model.controllerHighlight.map(chip.ids.contains) ?? false
        Button { model.openCatchupChip(chip) } label: {
            HStack(spacing: 5) {
                Image(systemName: chip.kind.symbol).font(.system(size: 11, weight: .semibold))
                Text(catchupKindName(chip.kind)).lineLimit(1)
                Text(verbatim: chip.checked == chip.count || chip.checked == 0 ? "\(chip.count)" : "\(chip.checked)/\(chip.count)")
                    .monospacedDigit().fontWeight(.semibold)
                ForEach(chip.ids.prefix(3), id: \.self) { id in PadBadge(model: model, id: id) }
            }
            .font(.callout)
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 8).frame(height: 26)
            .background(highlighted ? palette.accentSoft : color.opacity(chip.checked > 0 ? 0.18 : 0.08), in: palette.pill)
            .overlay(palette.pill.stroke(color.opacity(highlighted ? 1 : 0.7), lineWidth: highlighted ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
        .help(Text(verbatim: helpText))
        .accessibilityLabel(Text(verbatim: "\(catchupKindName(chip.kind)), \(chip.count)"))
        .accessibilityHint(Text(verbatim: helpText))
        .contextMenu { menu }
    }

    private var statusColor: Color {
        switch chip.status {
        case .auto: palette.success
        case .review: palette.warning
        case .blocked: palette.danger
        }
    }

    private var helpText: String {
        rows.map { item in
            let note = item.blocked ?? model.catchupOutcomes[item.id].flatMap { $0.isEmpty ? nil : $0 } ?? item.detail
            return note.isEmpty ? item.title : "\(item.title) · \(note)"
        }.joined(separator: "\n")
    }

    @ViewBuilder private var menu: some View {
        ForEach(rows) { item in
            Section(item.title) {
                Toggle("Incluir en «Poner al día»", isOn: Binding(
                    get: { model.saveAllSelectable(item) },
                    set: { included in
                        var excluded = model.excludedSaveAllItems
                        if included { excluded.remove(item.id) } else { excluded.insert(item.id) }
                        model.updateSaveAll(["excluded": .array(excluded.sorted().map(JSONValue.string))])
                    }))
                    .disabled(item.blocked != nil || model.busy || model.saveAllUpdating)
                Button(item.blocked != nil ? catchupFixLabel(item) : catchupRowLabel(item)) { model.openCatchupItem(item) }
                    .disabled(model.busy || (item.blocked != nil && !catchupFixable(item)))
                switch item.action {
                case .card(let path):
                    Button("Ver contenido") { model.previewCard(path) }
                    Button("Expulsar SD de forma segura") { model.eject(path) }.disabled(model.busy)
                case .suite(let suggestion):
                    // The conversations' row holds several suggestions: each one is hidden or silenced.
                    Button("Ahora no") { for key in model.suggestionKeys(suggestion) { model.hideSuggestion(key) } }
                    Button("No volver a preguntar") { for key in model.suggestionKeys(suggestion) { model.silenceSuggestion(key) } }
                case .job(let id):
                    Button("Descartar aviso; la operación sigue en Actividad") { model.dismissJob(id) }
                default:
                    EmptyView()
                }
            }
        }
    }
}

/// The name of a kind on its chip.
func catchupKindName(_ kind: CatchupChips.Kind) -> String {
    switch kind {
    case .card: String(localized: "SD")
    case .stalker: "Stalker"
    case .missions: String(localized: "Misiones")
    case .finals: String(localized: "Finales")
    case .work: String(localized: "Copias")
    case .closure: String(localized: "Cierres")
    case .music: String(localized: "Tandas")
    case .conversations: String(localized: "Conversaciones")
    case .workCopy: String(localized: "Entre discos")
    case .plan: String(localized: "Planes")
    case .job: String(localized: "Actividad")
    }
}

/// A blocked row that can be fixed from here (finals folder in Flujos, music destinations); a missing disk cannot.
func catchupFixable(_ item: SaveAllItem) -> Bool {
    switch item.action {
    case .finals, .music: true
    default: false
    }
}

func catchupFixLabel(_ item: SaveAllItem) -> LocalizedStringKey {
    if case .finals = item.action { return "Abrir Flujos" }
    return "Destinos…"
}

func catchupRowLabel(_ item: SaveAllItem) -> LocalizedStringKey {
    switch item.action {
    case .missions: "Incorporar"
    case .card: "Preparar"
    case .stalker: "Preparar lote"
    case .finals: "Mover al respaldo…"
    default: item.action.label
    }
}

extension Model {
    /// The chip a row goes in.
    func catchupKind(_ item: SaveAllItem) -> CatchupChips.Kind {
        switch item.action {
        case .card: .card
        case .stalker, .localRelease: .stalker
        case .missions: .missions
        case .finals: .finals
        case .work: .work
        case .closure: .closure
        case .music: .music
        case .suite(let suggestion): suggestion["flow"].string.hasPrefix("conversations_") ? .conversations : .workCopy
        case .plan: .plan
        case .job: .job
        }
    }

    /// Before the run: what prepares on its own in it (quick steps, plans already in the batch, finals, closeouts
    /// and Stalker with every session tagged), what needs the person, and what cannot go (blocked, or its last try
    /// failed).
    func catchupStatus(_ item: SaveAllItem) -> CatchupChips.Status {
        if item.blocked != nil { return .blocked }
        if let outcome = catchupOutcomes[item.id], !outcome.isEmpty { return .blocked }
        if catchupQuick(item) || saveAllPlans[item.id] != nil { return .auto }
        switch item.action {
        case .finals, .closure: return .auto
        case .stalker(let root): return stalkerSessionsTagged(root) ? .auto : .review
        case .suite(let suggestion): return suggestion["flow"].string.hasPrefix("conversations_") ? .auto : .review
        case .job(let id): return jobs.first { $0["id"].string == id }?["state"].string == "failed" ? .blocked : .review
        default: return .review
        }
    }

    func catchupEntries(_ items: [SaveAllItem]) -> [CatchupChips.Entry] {
        items.map { CatchupChips.Entry(id: $0.id, kind: catchupKind($0), status: catchupStatus($0), checked: saveAllSelectable($0)) }
    }

    /// A chip opens «Poner al día» at its kind: the run with what is checked, at the page of its first row (checked
    /// first). A row that was not checked joins the run there, where «Saltar este» takes it out again. A chip whose
    /// rows are all blocked opens the fix, and activity opens Actividad, as their rows did.
    func openCatchupChip(_ chip: CatchupChips.Chip) {
        let items = saveAllItems
        let entries = catchupEntries(items)
        guard let target = CatchupChips.target(chip, in: entries), let item = items.first(where: { $0.id == target }) else {
            if let first = items.first(where: { chip.ids.contains($0.id) }) { openCatchupItem(first) }
            return
        }
        if case .job = item.action { open(.activity); return }
        saveAllProject = nil
        startFlowRun(items.filter(saveAllSelectable), title: String(localized: "Poner al día"))
        if flowRun?.ids.contains(target) == false { includeInFlowRun(item, true) }
        openFlowRunStep(target)
    }
}

/// Where a row is on the Launchpad (`3·2`, row·column) in its pad's color, filled when checked; only with a
/// controller there (decided by the user, 2026-12-04).
struct PadBadge: View {
    @Bindable var model: Model
    let id: String
    var body: some View {
        if let badge = model.controllerPadBadge(id) {
            let color = padSwatch(badge.color)
            let checked = badge.checked
            Text(verbatim: badge.label)
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(checked ? Color.black.opacity(0.75) : color)
                .frame(width: 30, height: 18)
                .background(checked ? color : color.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.7), lineWidth: 1))
                .help(Text("Pad \(badge.label) del Launchpad: fila·columna"))
                .accessibilityLabel(Text("Pad \(badge.label) del Launchpad: fila·columna"))
        }
    }
}

func padSwatch(_ color: MIDIColor) -> Color {
    switch color {
    case .red: Color(red: 1, green: 0.25, blue: 0.25)
    case .orange: Color(red: 1, green: 0.55, blue: 0.1)
    case .yellow: Color(red: 0.95, green: 0.85, blue: 0.1)
    case .green: Color(red: 0.2, green: 0.85, blue: 0.3)
    case .cyan: Color(red: 0.1, green: 0.8, blue: 0.9)
    case .blue: Color(red: 0.25, green: 0.45, blue: 1)
    case .purple: Color(red: 0.6, green: 0.35, blue: 1)
    case .pink: Color(red: 1, green: 0.4, blue: 0.75)
    case .white: Color(white: 0.6)
    }
}

/// One music batch, as its plan reads, and the one button that applies it.
struct MusicBatchSheet: View {
    @Environment(\.creatorPalette) private var palette
    @Environment(\.closeSheet) private var dismiss
    @Bindable var model: Model
    let request: MusicReviewRequest
    private var item: SaveAllItem? { SaveAllItem(id: request.item, title: request.title, detail: "", action: .music(request.step)) }
    var body: some View {
        let plan = model.musicPlans[request.item]
        VStack(alignment: .leading, spacing: 10) {
            Label(request.title, systemImage: "music.note.list").font(.headline)
            if let outcome = model.catchupOutcomes[request.item], !outcome.isEmpty {
                Label(outcome, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(palette.warning)
                    .textSelection(.enabled)
            }
            if let plan {
                MusicPlanSummary(plan: plan, step: request.step)
            } else if model.catchupOutcomes[request.item] == nil {
                HStack { ProgressView().controlSize(.small); Text("Leyendo la tanda…").foregroundStyle(.secondary) }
            }
            HStack {
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.busy)
                Spacer()
                if model.busy { ProgressView().controlSize(.small); Text(model.message).font(.caption).lineLimit(1) }
                Button(applyLabel, systemImage: "checkmark.shield") {
                    guard let item else { return }
                    Task {
                        await model.applyMusic(item)
                        if model.catchupOutcomes[request.item] == "" { dismiss() }
                    }
                }
                .buttonStyle(Nu9veButtonStyle(prominent: true))
                .disabled(plan == nil || item == nil || model.busy)
            }
        }
        .padding(20).frame(width: 460)
        .task {
            guard let item, model.musicPlans[request.item] == nil else { return }
            await model.planMusic(item)
        }
    }
    private var applyLabel: LocalizedStringKey {
        if case .backup = request.step { return "Respaldar" }
        return "Copiar al SSD y liberar Descargas"
    }
}

struct MusicPlanSummary: View {
    @Environment(\.creatorPalette) private var palette
    let plan: JSONValue
    let step: MusicStep
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch step {
            case .transfer:
                let count = plan["files"].array.count
                let present = Int(plan["existing"].double)
                Text(plan["destination"].string).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Text("\(present) ya presentes · \(count - present) por copiar")
                Text("Después de verificar el SSD, las pistas revisadas de Descargas irán a la Papelera.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Revisar pistas") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(plan["files"].array, id: \.["source"].string) { file in
                                let original = URL(fileURLWithPath: file["source"].string).lastPathComponent
                                let destination = URL(fileURLWithPath: file["target"].string).lastPathComponent
                                Text(original == destination ? original : "\(original) → \(destination)").font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.frame(maxHeight: 160)
                }
            case .backup:
                Text("\(plan["source"].string) → \(plan["folder"].string)").font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("\(plan["new"].array.count) nuevos · \(plan["changed"].array.count) cambiados · \(ByteCountFormatter.string(fromByteCount: Int64(plan["bytes"].double), countStyle: .file))")
                Text("Va en un solo sentido: se copia y verifica sólo lo nuevo o cambiado. Una versión anterior se guarda en _nuun/versions y nada que borres en el SSD se borra del respaldo.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                let renamed = Int(plan["renamed_count"].double)
                if renamed > 0 {
                    DisclosureGroup("\(renamed) nombres con «:» se guardan con «_» en el respaldo") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(plan["renamed"].array.map(\.string), id: \.self) { Text($0).font(.caption).frame(maxWidth: .infinity, alignment: .leading) }
                            }
                        }.frame(maxHeight: 120)
                    }
                    Text("En el SSD no cambian (en el Finder se ven con «/»). El nombre original queda en el manifiesto del respaldo.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if plan["unsupported_count"].double > 0 {
                    Text("\(Int(plan["unsupported_count"].double)) chocan con otro nombre al cambiar «:» por «_» y se quedan sólo en el SSD: \(plan["unsupported"].array.prefix(3).map(\.string).joined(separator: ", ")).")
                        .font(.caption).foregroundStyle(palette.warning).fixedSize(horizontal: false, vertical: true)
                }
                let gone = Int(plan["gone_count"].double)
                if gone > 0 {
                    Text("\(gone) ya no están en el SSD; se quedan en el respaldo.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Where music batches go: the SSD to work on and the backup disk, with their folders.
struct MusicDestinationsForm: View {
    @Bindable var model: Model
    @AppStorage("nuun.dj.work.id") private var work = ""
    @AppStorage("nuun.dj.work.folder") private var workFolder = "mix"
    @AppStorage("nuun.dj.archive.id") private var archive = ""
    @AppStorage("nuun.dj.archive.folder") private var archiveFolder = "003_curado/mix"
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Destinos de música").font(.headline)
            SkinSelect(title: "Disco de trabajo", selection: $work, options: choices("work"))
            TextField("Carpeta de trabajo", text: $workFolder).textFieldStyle(.roundedBorder)
            SkinSelect(title: "Respaldo activo", selection: $archive, options: choices("archive"))
            TextField("Carpeta en respaldo", text: $archiveFolder).textFieldStyle(.roundedBorder)
            HStack {
                Button("Añadir SSD para editar…") { model.registerVolume(role: "work") }
                Button("Añadir disco de respaldo…") { model.registerVolume(role: "archive") }
            }.controlSize(.small)
        }
        .disabled(model.busy)
        // A plan read for other destinations is not the one to apply.
        .onChange(of: [work, workFolder, archive, archiveFolder]) { model.musicPlans = [:] }
        .padding(16).frame(width: 380)
    }
    private func choices(_ role: String) -> [(id: String, label: String)] {
        [("", String(localized: "Elegir disco"))] + model.volumes.filter { $0["role"].string == role }.map { ($0["id"].string, label($0)) }
    }
    private func label(_ disk: JSONValue) -> String {
        disk["online"].bool ? disk["name"].string : String(localized: "\(disk["name"].string) · desconectado")
    }
}
