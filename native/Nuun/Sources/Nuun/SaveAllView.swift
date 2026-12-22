import SwiftUI
import NuunCore

struct SaveAllItem: Identifiable {
    enum Action {
        case card(String), stalker(String), missions, finals(JSONValue)
        case work(Set<String>), closure(JSONValue), localRelease(JSONValue), job(String)
        /// Quick steps (HomeCatchup.swift): they run from the batch itself, without an ingest plan.
        case music(MusicStep), suite(JSONValue)
        /// A plan in the batch draft that no pending row stands for (a folder backup, a plan saved before): a step of
        /// its own in the run (flow runner fase 4, 2026-12-01).
        case plan(String)

        var symbol: String {
            switch self {
            case .card: "sdcard"
            case .stalker: "record.circle"
            case .missions: "map"
            case .finals: "film"
            case .work: "externaldrive.badge.plus"
            case .closure: "checkmark.seal"
            case .localRelease: "externaldrive"
            case .job: "clock.arrow.circlepath"
            case .music(.transfer): "music.note.list"
            case .music(.backup): "externaldrive.badge.checkmark"
            case .suite(let suggestion): suggestion["flow"].string.hasPrefix("work_copy") ? "arrow.triangle.2.circlepath" : "bubble.left.and.text.bubble.right"
            case .plan: "tray.full"
            }
        }

        var label: LocalizedStringKey {
            switch self {
            case .card, .stalker: "Asignar y planear"
            case .missions: "Incorporar exports"
            case .finals: "Preparar plan"
            case .work: "Preparar copias"
            case .closure: "Revisar cierre"
            case .localRelease: "Revisar liberación"
            case .job: "Ver actividad"
            case .music(.transfer): "Revisar tanda"
            case .music(.backup): "Revisar respaldo"
            case .suite(let suggestion):
                switch suggestion["flow"].string {
                case "conversations_catchup": "Poner al día"
                case "conversations_backup": "Respaldar ahora"
                case "conversations_update": "Actualizar copia"
                default: "Revisar copia"
                }
            case .plan: "Revisar plan"
            }
        }
    }

    let id: String
    let title: String
    let detail: String
    let action: Action
    /// Why it cannot be planned from here yet (finals without a published folder): shown, never checked or visited.
    var blocked: String? = nil
}

extension Model {
    var saveAllItems: [SaveAllItem] {
        var items: [SaveAllItem] = []
        if !pendingMissionExports.isEmpty {
            items.append(SaveAllItem(id: "missions", title: String(localized: "Exports de misiones"),
                                     detail: missionArchiveOnline ? String(localized: "Revisar antes de planear DJI") : String(localized: "Conecta el disco de respaldo"),
                                     action: .missions))
        }
        // Only a card nüün knows what to do with (U8): an unknown USB stick stays in Ingreso → Entrada.
        items += sourceCards.filter { CatchupChips.cardActionable($0["hint"]) }.map { card in
            SaveAllItem(id: "card:" + card["path"].string, title: card["name"].string,
                        detail: cardKindLabel(card["hint"]), action: .card(card["path"].string))
        }
        for (root, captures) in Dictionary(grouping: pendingCaptures, by: { $0["root"].string }).sorted(by: { $0.key < $1.key }) where !root.isEmpty {
            items.append(SaveAllItem(id: "stalker:" + root, title: "Stalker",
                                     detail: String(localized: "\(captures.count) sesiones · \(captures.filter { !$0["tag"]["name"].string.isEmpty }.count) con proyecto · \(URL(fileURLWithPath: root).lastPathComponent)"),
                                     action: .stalker(root)))
        }
        for group in finals?["groups"].array ?? [] where group["pending"].double > 0 {
            // Without a published folder the engine refuses the plan (`no_published_folder`): the item says what to
            // do instead of failing on green (2026-11-30, nu9vexyz with one loose master and no subfolder).
            let blocked: String? = !group["published_folder"].string.isEmpty ? nil
                : group["subfolders"].array.isEmpty
                    ? String(localized: "Sin carpeta de publicados: crea una (p. ej. 03_subidos) y elígela en Flujos")
                    : String(localized: "Sin carpeta de publicados: elígela en Flujos")
            items.append(SaveAllItem(id: "finals:" + group["folder"].string,
                                     title: String(localized: "Finales publicados · \(profileName(group["profile"].string))"),
                                     detail: bytesLabel(group["pending_bytes"].double), action: .finals(group), blocked: blocked))
        }
        let pending = assets.filter { $0["work_delivery_status"].string == "pending" }
        for (project, assets) in Dictionary(grouping: pending, by: { $0["project_id"].string }).sorted(by: { $0.key < $1.key }) {
            let title = assets.first?["project"].string ?? ""
            items.append(SaveAllItem(id: "work:" + project,
                                     title: title.isEmpty ? String(localized: "Copias para editar") : title,
                                     detail: String(localized: "\(assets.count) copias para editar pendientes"),
                                     action: .work(Set(assets.map(\.["id"].string)))))
        }
        for project in projectClosures.filter({ $0["needs_release"].bool }) + suggestedProjectClosures {
            let waiting = Int(project["unpublished_verticals"].double)
            let detail = waiting > 0 ? String(localized: "\(waiting) verticales por publicar · Revisar respaldo y cierre")
                : String(localized: "Revisar entregas y dependencias")
            items.append(SaveAllItem(id: "closure:" + project["id"].string, title: project["title"].string,
                                     detail: detail, action: .closure(project)))
        }
        for capture in captureSessions where capture["archived"].bool && capture["status"].string == "completed" {
            let path = capture["path"].string
            items.append(SaveAllItem(id: "local:" + path, title: URL(fileURLWithPath: path).lastPathComponent,
                                     detail: String(localized: "Stalker · original local archivado"), action: .localRelease(capture)))
        }
        items += musicCatchupItems + suiteCatchupItems
        items += draftPlanItems(besides: items)
        let attentionIDs = Set(attentionJobs.map(\.["id"].string))
        for job in jobs where attentionIDs.contains(job["id"].string) || (resumable(job) && !job["dismissed"].bool) {
            let id = job["id"].string
            // A job whose origin no longer matches its plan cannot resume (2026-12-07, 03_subidos): the row says so.
            let detail = !repeatsOnResume(job) ? nil : job["source_kind"].string == "delivery"
                ? String(localized: "La carpeta cambió desde que se preparó; descártalo y Poner al día prepara los finales de nuevo")
                : String(localized: "El origen cambió desde su plan; descártalo y prepara un plan nuevo")
            // The title already is the state of most jobs: the line under it says which one.
            let title = jobLabel(job), state = stateLabel(job["state"].string)
            let kind = job["source_kind"].string == "stalker" ? "Stalker"
                : job["source_kind"].string == "delivery" ? String(localized: "Entrega") : String(localized: "Tarjeta")
            let which = [kind, Timestamps.label(job["updated_at"].string)].filter { !$0.isEmpty }.joined(separator: " · ")
            items.append(SaveAllItem(id: "job:" + id, title: title, detail: detail ?? (title == state ? which : state), action: .job(id)))
        }
        return items
    }

    /// Checked in the batch and plannable now: what «Revisar selección», green and the controller's count act on.
    func saveAllSelectable(_ item: SaveAllItem) -> Bool {
        item.blocked == nil && !excludedSaveAllItems.contains(item.id)
    }

    /// A blocked item opens where it is fixed: the finals folders in Flujos.
    func openSaveAllFix(_ item: SaveAllItem) {
        changeMode?(.full)
        if case .music = item.action {
            route = .home
            showMusicDestinations = true
            return
        }
        flowSelection = "finals"
        route = .flows
    }

    func reviewSaveAllItem(_ item: SaveAllItem) {
        guard !busy, !saveAllUpdating else { return }
        if item.blocked != nil { openSaveAllFix(item); return }
        if saveAllPlans[item.id] != nil {
            updateSaveAll(["key": .string(item.id)]) { self.openSaveAllItem(item) }
        } else {
            openSaveAllItem(item)
        }
    }

    func openSaveAllItem(_ item: SaveAllItem) {
        changeMode?(.full)
        switch item.action {
        case .card(let path):
            if source == path && sourceKind == "card" && lastResult == nil { route = .ingest }
            else if ingestDrafts[path] != nil { restoreIngestDraft(path) }
            else { prepareCardBackup(path) }
            ingestFromSaveAll = true
        case .stalker(let root):
            if source == root && sourceKind == "stalker" && lastResult == nil { route = .ingest }
            else if ingestDrafts[root] != nil { restoreIngestDraft(root) }
            else { prepareCaptureBatch(root) }
            ingestFromSaveAll = true
        case .missions:
            route = .home
            saveAllHomeTarget = "missions"
        case .finals(let group):
            parkIngestDraft()
            ingestFromSaveAll = true
            planFinals(group)
        case .work(let ids):
            libraryQuery = ""
            selected = ids
            open(.files)
        case .closure(let project):
            openProjectClosure(project)
        case .localRelease(let capture):
            prepareLocalRelease(capture)
        case .job:
            open(.activity)
        case .music, .suite, .plan:
            openCatchupItem(item)
        }
    }

    func addToSaveAll() {
        guard let reviewed = reviewedPlan, !busy, !saveAllUpdating else { return }
        let key = saveAllPlanKey(reviewed.display)
        saveAllProject = nil
        // Prepared from a run: back to its Revisar, with this plan as its step.
        if flowRun != nil { flowRun?.preparing = false; route = .ingest }
        else {
            // Prepared on its own: «Agregar al lote» opens the run with what is checked and this plan.
            let ids = saveAllItems.filter(saveAllSelectable).map(\.id).filter { $0 != key } + [key]
            flowRun = FlowRun(ids: ids, title: String(localized: "Poner al día"))
            route = .ingest
        }
        // One plan, one key: the same plan (or another one of the same source) saved under another key leaves the
        // batch first, or the review refuses two plans with the same source.
        let stale = saveAllPlans.filter { other, plan in
            other != key && (plan.display["id"] == reviewed.display["id"] || plan.display["source"] == reviewed.display["source"])
        }.keys.sorted()
        func add() {
            updateSaveAll(["key": .string(key), "document": .string(reviewed.document), "include": .bool(true)])
        }
        func remove(_ keys: ArraySlice<String>) {
            guard let first = keys.first else { add(); return }
            // `then` runs while the update still counts as running: the next one goes on the next turn.
            updateSaveAll(["key": .string(first)]) { Task { @MainActor in remove(keys.dropFirst()) } }
        }
        remove(stale[...])
    }

    /// «Poner al día» from anywhere (the bar, a project, the controller): the run at Revisar with what is checked,
    /// filtered to a project when one is given (2026-12-01, flow runner phase 1). Its extra options are steps too (fase 4).
    func openSaveAll(project: String? = nil) {
        saveAllProject = project
        let items = saveAllItems(project: project).filter(saveAllSelectable)
        startFlowRun(items, title: project.map { String(localized: "Pendientes de \($0)") } ?? String(localized: "Poner al día"))
    }

    /// The rows of «Poner al día», or those of one project: its title, its planned units or its Stalker sessions.
    func saveAllItems(project: String?) -> [SaveAllItem] {
        let items = saveAllItems
        guard let project else { return items }
        let key = project.lowercased()
        return items.filter { item in
            if item.title.lowercased() == key { return true }
            if saveAllPlans[item.id]?.display["units"].array.contains(where: {
                !$0["support"].bool && $0["project"].string.lowercased() == key
            }) == true { return true }
            if case .stalker(let root) = item.action {
                return pendingCaptures.contains { capture in
                    let tag = capture["tag"]["name"].string
                    let title = tag.isEmpty ? capture["project_hint"]["name"].string : tag
                    return capture["root"].string == root && title.lowercased() == key
                }
            }
            return false
        }
    }

    func loadSaveAll() {
        updateSaveAll(nil)
    }

    func updateSaveAll(_ params: [String: JSONValue]?, then: @escaping @MainActor () -> Void = {}) {
        guard !saveAllUpdating else { return }
        saveAllUpdating = true
        saveAllError = ""
        Task {
            defer { saveAllUpdating = false }
            do {
                let data = try await oneShot(params == nil ? "save_all_draft" : "save_all_save_draft", params ?? [:])
                saveAllPlans = try data["plans"].object.mapValues { try ReviewedPlan(document: $0.string) }
                excludedSaveAllItems = Set(data["excluded"].array.map(\.string))
                if params == nil {
                    saveAllCollections = data["collections"].array
                    // After this update ends: unclear new items start unchecked (ControllerCatchup.swift).
                    Task { @MainActor in self.applyDefaultSelection() }
                }
                then()
            } catch { saveAllError = error.localizedDescription }
        }
    }

    func saveAllPlanKey(_ plan: JSONValue) -> String {
        let source = plan["source"].string
        switch plan["source_kind"].string {
        case "delivery":
            if let finalsGroup { return "finals:" + finalsGroup["folder"].string }
            return "delivery:" + source
        case "stalker": return "stalker:" + source
        default: return "card:" + source
        }
    }
}
