import AppKit
import SwiftUI
import Nu9veAgentOffer
import NuunCore
import Nu9veAccount
import Nu9veAction
import Nu9veActionProgress
import Nu9veSoundUI
import os

/// Card arrival timing, to measure the popup: `log stream --predicate 'subsystem == "app.nu9ve.media"'`.
let cardLog = Logger(subsystem: "app.nu9ve.media", category: "cards")
func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int64 {
    let d = start.duration(to: .now).components
    return d.seconds * 1000 + d.attoseconds / 1_000_000_000_000_000
}

struct DraftUnit: Identifiable, Equatable {
    var id: String
    var paths: [String]
    var project = ""
    var profile = ""
    var camera = "auto"
    var copyForEditing = false
    var category = "support"
    var detectedCamera = ""
    var detectedFamily = ""
    var bytes: Double = 0
    var createdAt = ""
    var duration: Double = 0
    var tracks = 0
    var sessionID = ""
    var manifestPreviewPath = ""
    var country = ""
    var suggestedProject = ""
    var suggestedCountry = ""
    /// Said next to the suggestion when it comes from a Stalker session of that day, not from the file itself.
    var suggestedNote = ""
    /// Device decided from the file's own EXIF (recipe or confirmed registry); empty when it still needs a choice.
    var deviceCategory = ""
    var deviceLabel = ""
    var deviceNeedsConfirmation = false
    /// Mission or not from the archive's registry while inspecting (matched / none / pending_export); the plan decides again.
    var missionState = ""
    var missionPlan = ""
    var missionLikely = false
    var missionFlowProject = ""
    /// Left out of the backup by the person; the reviewed cleanup deletes it from the card without a copy.
    var discard = false
    var includeOther = false
    /// U1.6: also send this unit's RAW (a drone DNG) to the editing copy; by default it stays in the archive only.
    var workRaw = false
    /// A photo kept as JPG and RAW together (drone stills): the editing copy takes the JPG unless `workRaw`.
    var hasRawPair: Bool {
        let kinds = Set(paths.map { URL(fileURLWithPath: $0).pathExtension.lowercased() })
        return !kinds.isDisjoint(with: ["jpg", "jpeg"]) && !kinds.isDisjoint(with: ["dng", "cr2", "cr3", "arw"])
    }
    var isOther: Bool { category == "other" }
    var convertsHandycamMovie = false
    /// A Handycam MPG counts too: the engine converts it once and copies the same MP4 to both disks.
    var canCopyForEditing: Bool { !isSupport && !isOther && !discard }
    var previewPath: String? {
        if !manifestPreviewPath.isEmpty { return manifestPreviewPath }
        let candidates = paths.filter { !$0.lowercased().contains("/thmbnl/") }
        // A playable proxy or a companion JPEG can represent the whole unit.
        let preferred = isInsta360 ? ["lrv", "jpg", "jpeg", "insp"] : ["jpg", "jpeg", "insp"]
        for extensions in [preferred, ["png", "heic", "mov", "mp4", "mpg", "mts", "wav", "insv", "dng", "cr2", "cr3", "arw"]] {
            if let path = candidates.first(where: { extensions.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }) {
                return path
            }
        }
        return nil
    }
    /// Drone/360 only when explicitly classified; never inferred from the DJI brand.
    var displayCategory: String {
        let effective = camera == "auto" ? (deviceCategory.isEmpty ? detectedFamily : deviceCategory) : camera
        return effective == "dji-drone" ? "drone" : ["dji-360", "insta360"].contains(effective) ? "360" : category
    }
    var isInsta360: Bool { detectedFamily == "insta360" }
    var needsCameraReview: Bool {
        !isSupport && !isOther && !discard && camera == "auto" && deviceCategory.isEmpty
            && (deviceNeedsConfirmation || detectedFamily == "dji" || detectedCamera.lowercased().hasPrefix("dji"))
    }
    var isSupport: Bool { category == "support" }
}

enum Route: String, CaseIterable, Identifiable {
    case home, ingest, flows, library
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .home: "Inicio"
        case .ingest: "Ingreso"
        case .flows: "Flujos"
        case .library: "Biblioteca"
        }
    }
    var symbol: String {
        switch self {
        case .home: "tray.full"
        case .ingest: "sdcard"
        case .flows: "point.3.connected.trianglepath.dotted"
        case .library: "square.stack"
        }
    }
}

enum LibrarySection: String, CaseIterable, Identifiable {
    case projects, files, items, disks, controllers, activity
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .projects: "Proyectos"
        case .files: "Archivos"
        case .items: "Bandeja"
        case .disks: "Discos"
        case .controllers: "Controladores"
        case .activity: "Actividad"
        }
    }
    var symbol: String {
        switch self {
        case .projects: "folder"
        case .files: "square.stack"
        case .items: "tray.2"
        case .disks: "externaldrive"
        case .controllers: "slider.horizontal.3"
        case .activity: "clock.arrow.circlepath"
        }
    }
}

enum IngestStep: Int, CaseIterable, Identifiable, Comparable {
    case source, content, destinations, review, run
    var id: Int { rawValue }
    static func < (lhs: IngestStep, rhs: IngestStep) -> Bool { lhs.rawValue < rhs.rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .source, .content: "Entrada"
        case .destinations, .review: "Flujo"
        case .run: "Resultado"
        }
    }
    var symbol: String {
        switch self {
        case .source: "sdcard"
        case .content: "photo.stack"
        case .destinations: "externaldrive"
        case .review: "checklist"
        case .run: "arrow.right.circle"
        }
    }
}

/// What a running mutation locks. Navigation and reading never wait on it.
enum OperationScope { case ingest, library, space, settings, source }

/// Folder pickers attach to the window that asked, instead of blocking the whole app.
@MainActor func pickURL(message: String = "", directories: Bool = true, directory: URL? = nil, hidden: Bool = false, _ completion: @escaping (URL) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = !directories; panel.canChooseDirectories = directories
    panel.message = message; panel.showsHiddenFiles = hidden
    if let directory { panel.directoryURL = directory }
    if let window = NSApp.keyWindow {
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { completion(url) }
        }
    } else if panel.runModal() == .OK, let url = panel.url { completion(url) }
}

@MainActor @Observable final class Model {
    var route: Route = .home {
        // nu9ve-sound-v1 §2: a move between destinations sounds `tab`, towards where it goes.
        didSet { AppSounds.nuun.play(.tab(from: Route.allCases.firstIndex(of: oldValue), to: Route.allCases.firstIndex(of: route))) }
    }
    /// What is worth suggesting for the connected disks (`suite_suggestions`), and the ones «Ahora no» hid until the
    /// next disk arrives (docs/features/suite-disks-flows.md §3).
    var suiteSuggestions: [JSONValue] = []
    var hiddenSuggestions: Set<String> = []
    var lastConversationSuggestionCheck: ContinuousClock.Instant?
    /// The copy between work disks being prepared, when its sheet is open.
    var workCopyRequest: WorkCopyRequest?
    var conversations: JSONValue?
    var conversationUpdateResult = ""
    /// U3: the last «Respaldar ahora»: its receipts, or why it stopped.
    var conversationsOutcome: ConversationsOutcome?
    /// Acumulados en disco (`storage_accumulations`) y perfiles de la suite en esta Mac (`suite_profiles`).
    var accumulations: JSONValue?
    var accumulationsRunning = false
    /// Acumulados, fase 2: the reviewed group (`storage_accumulations_release_plan`) and the last receipt.
    var accumulationRelease: JSONValue?
    var accumulationReceipt: JSONValue?
    var accumulationTrashProgress: AccumulationTrashProgress?
    /// The checked plan and Finder's results, kept until the engine saves the receipt.
    var accumulationPendingReceipt: [String: JSONValue]?
    /// The reviewed plan names folders marked by hand (AccumulationPick), not a whole group.
    var accumulationReleasePicked = false
    var showAccumulations = false
    var suiteProfiles: JSONValue?
    var conversationsRunning = false
    /// Tandas en Descargas (HomeCatchup.swift): audio folders found, past transfers, and the plans already shown.
    var downloadBatches: [JSONValue] = []
    var downloadBatchHistory: [JSONValue] = []
    var musicPlans: [String: JSONValue] = [:]
    var musicReview: MusicReviewRequest?
    var homeDiscardReview: DiscardReview?
    var homeLinksExpanded = false
    var homeLightsExpanded = false
    /// Inicio's two columns as a saved layout (HomeWorkspaceView.swift).
    @ObservationIgnored let homeWorkspace = Model.makeHomeWorkspace()
    let homeLights = HomeLightsStore()
    var homeLightPanel = HomeLightPads.Panel()
    var showMusicDestinations = false
    var musicStatus = ""
    /// What each quick step of «Poner al día» ended with, by item id: empty when it went well.
    var catchupOutcomes: [String: String] = [:]
    /// Revisar → Aplicar → Resultado in Ingreso for «Poner al día» or one flow (FlowRun.swift).
    var flowRun: FlowRun?
    var librarySection: LibrarySection = .projects
    var presentation: WindowMode = .full
    var profiles: [JSONValue] = []
    /// Receipts only, until the first capture overview arrives.
    var snapshotProjects: [JSONValue] = []
    /// Every named project, drafts included, newest first.
    var projectIndex: [JSONValue] = [] {
        didSet { if projectIndex != oldValue { projectPicksRevision &+= 1 } }
    }
    /// C1: `code_projects`, the person's git repos read without network; `.null` until the first read.
    var codeInventory: JSONValue = .null {
        // P1b: with «Publicar mis proyectos» on, the agent gets the snapshot when the repos change (at most once a
        // minute); with it off, nothing, not even the snapshot.
        didSet { if codeInventory != oldValue && codeInventory != .null { offerProjects() } }
    }
    var codeLoading = false
    /// C2: repos with a fetch, pull or push running, and what git said the last time one did not go through.
    var codeBusy: Set<String> = []
    var codeNotes: [String: JSONValue] = [:]
    /// «Actualizar todo»: how many repos are fetched of how many; nil when none is running.
    var codeFetchProgress: (done: Int, total: Int)?
    /// C3: «Nuevo grupo» open, with the repos picked so far.
    var codeNewGroup: NewCodeGroup?
    /// C4: the repo whose commit sheet is open.
    var codeCommit: CodeCommitTarget?
    /// The last Acumulados scan by repo (`code_projects_accumulations`, 18 dic); `.null` until read.
    var codeAccumulations: JSONValue = .null
    /// Project fields ask `project_picks` again when it changes: a pin, a rename, a new tag or overview.
    var projectPicksRevision = 0
    var projectClosures: [JSONValue] = []
    var closureProject: JSONValue?
    var closureSettings: JSONValue = .object([:])
    var closureCandidates: [JSONValue] = []
    /// A release or a delivery from the archive in progress: which one. Its measure is `actionMonitors[.action]`.
    var runningAction = ""
    /// The long action read in each place of the app (nu9ve-action-v1, Actions.swift).
    var actionMonitors: [ActionSlot: ActionMonitor] = [:]
    /// When each place's action started, for the compact panel (newest on top), and which one ran there.
    var actionStarted: [ActionSlot: Date] = [:]
    var actionNames: [ActionSlot: String] = [:]
    /// «Poner al día» on the suite's controller (ControllerCatchup.swift); nil in QA.
    /// One review of the run at a time (2026-12-06): entering and every changed plan start one, and two of them
    /// prepared closeouts side by side until the engine refused the second. A call during a review asks for one more pass.
    @ObservationIgnored var flowRunReviewing = false
    @ObservationIgnored var flowRunReviewAgain = false
    @ObservationIgnored var catchupSurface: CatchupSurface?
    /// Where nüün was when the controller opened a screen.
    @ObservationIgnored var controllerReturn: ControllerReturn?
    /// Pending items green already opened in this visit to «Poner al día»: each once, never in a loop.
    @ObservationIgnored var controllerVisited: Set<String> = []
    /// The compact panel of the bar's indicator (nu9ve-interaction-v1 §7, size 2).
    var showActionPanel = false
    /// Where each saved delivery stands now (`closure.delivery_states`): the same reading as the Projects row.
    var closureDeliveries: [JSONValue] = []
    /// Linked projects (closure.related) with their saved deliveries, from `closure_candidates.group`.
    var closureGroup: [JSONValue] = []
    /// The project being linked or unlinked right now, so its row shows that it is working.
    var linkingProject = ""
    var closureTruncated = false
    var closurePlan: JSONValue?
    var closureReviewing = false
    var closureApplying = false
    /// U3: how the last «Completar y liberar» stopped, so its button says «Reanudar» or «Reintentar».
    var closureStop: ActionStop?
    var showClosure = false
    var excludedSaveAllItems: Set<String> = []
    var saveAllHomeTarget: String?
    var saveAllPlans: [String: ReviewedPlan] = [:]
    var saveAllUpdating = false
    var saveAllError = ""
    var saveAllCollections: [JSONValue] = []
    var saveAllProject: String?
    var titlebarCenter: CGFloat = 0
    var ingestDrafts: [String: IngestDraft] = [:]
    /// Quick picks everywhere: the same order as Biblioteca, without finished projects.
    var recentProjects: [JSONValue] {
        var seen = Set<String>()
        return (projectIndex.isEmpty ? snapshotProjects : projectIndex).filter { $0["stage"].string != "finished" && Array($0["kinds"].object.keys) != ["delivery"] && seen.insert($0["project"].string).inserted }
    }
    var sessionProjects: [String] = []
    var libraryQuery = ""
    /// Proyectos' search field; in the model so `nuun://show?view=projects&query=…` can fill it.
    var projectsQuery = ""
    /// The project just assigned from Inicio, offered to the sessions still without one.
    var lastTagged = ""
    @ObservationIgnored var tagTask: Task<Void, Never>?
    var finals: JSONValue?
    var flowSelection = "camera"
    /// The effective recipe (`recipe` RPC): what the engine recognizes, so Flujos never describes rules by hand.
    var recipeSummary: JSONValue?
    /// The flow the person chose in Ingreso for this source; nil follows the one in use for its kind (`IngestFlowChoice`).
    var ingestFlowOverride: String?
    /// Which flow the controls of Ingreso were prepared with, and how they were before a variant changed them.
    @ObservationIgnored var ingestFlowApplied = ""
    @ObservationIgnored var ingestBeforeFlow: IngestBeforeFlow?
    /// Flows being edited in Flujos, by the flow they were opened from: leaving the view loses nothing.
    var flowEdits: [String: FlowEditing] = [:]
    var flowSaving = false
    var flowError = ""
    @ObservationIgnored var flowPlacesTask: Task<Void, Never>?
    /// Reviewing again must rebuild the finals route: a plain delivery plan would nest whole folders elsewhere.
    @ObservationIgnored var finalsGroup: JSONValue?
    /// Moving is the default: publishing and backing up is how the editing disk gets its space back.
    var finalsKeepSource = UserDefaults.standard.bool(forKey: "finalsKeepSource") { didSet { UserDefaults.standard.set(finalsKeepSource, forKey: "finalsKeepSource") } }
    var finalsChecking = false
    @ObservationIgnored var finalsClient: BackendClient?
    @ObservationIgnored var finalsCheckedAt: Date?
    var discoveryLoading = false
    var discoveryError = ""
    var loadedSourceKey = ""
    @ObservationIgnored var pendingReadID: UUID?
    @ObservationIgnored var sourceReadTask: Task<Void, Never>?
    @ObservationIgnored var changeMode: ((WindowMode) -> Void)?
    /// «Detalles» of the `processing` window: it grows down with the steps and the log, or back (FlowRun.swift).
    @ObservationIgnored var resizeProcessing: ((Bool) -> Void)?
    var source = "" { didSet { if source != oldValue { sourceReadTask?.cancel(); pendingReadID = nil; discoveryLoading = false; archiveExceptionConfirmed = false; units = []; plan = nil; loadedSourceKey = ""; gridSelection = []; dayFilter = ""; sessionFilter = "" } } }
    var captureRoot = ""
    var pendingCaptures: [JSONValue] = []
    /// «Capturas en la M4» (E2 of stalker-other-mac): what the paired Macs offer through the suite agent.
    var remoteCaptureDevices: [RemoteCaptureDevice] = []
    /// `internal_space`: this Mac's own disk against the person's threshold.
    var internalSpace: JSONValue = .null
    var remoteCaptureError = ""
    @ObservationIgnored var remoteCaptureTask: Task<Void, Never>?
    /// Three frames of each recording of another Mac, by `<device>/<session>`, and those already here (RemotePreview.swift).
    var remoteStrips: [String: LinkFile] = [:]
    var remoteStripImages: [LinkFile: CGImage] = [:]
    var remotePreview: RemotePreview?
    /// The project chosen for each recording of another Mac, by `<device>/<session>`; and those being brought together
    /// in a run, by their plan's key (RemoteMove.swift).
    var remoteProjects: [String: String] = [:]
    @ObservationIgnored var remoteMoves: [String: RemoteMove] = [:]
    @ObservationIgnored var capturePreviewTask: Task<Void, Never>?
    /// The pending sessions were read at least once: before that, none pending says nothing.
    @ObservationIgnored var capturesRead = false
    /// Macs that offered something once: with one, a missing agent is an error to say; without any, nothing to say.
    @ObservationIgnored var remoteCaptureSeen = Set(UserDefaults.standard.stringArray(forKey: "remoteCaptureDevices") ?? [])
    var shownRemoteCaptures: [RemoteCaptureDevice] { RemoteCaptures.shown(remoteCaptureDevices) }
    /// The Macs whose recordings Stalker's panel lists: opened with «Traer N de M4», there or in Equipos.
    var openRemoteCaptures: Set<String> = []
    /// Which Macs of the account are connected with this one (`link_account`); nil with an agent that does not say.
    var suiteLinks: SuiteLinks?
    @ObservationIgnored var suiteLinksTask: Task<Void, Never>?
    @ObservationIgnored var captureWatchers: [CaptureWatcher] = []
    /// Flight-app exports waiting in the inbox, compared with the archive's mission registry (read only).
    var missionInbox: JSONValue?
    @ObservationIgnored var missionWatcher: CaptureWatcher?
    @ObservationIgnored var missionWatcherRoot = ""
    @ObservationIgnored var missionTask: Task<Void, Never>?
    var captureSessions: [JSONValue] = []
    var captureRoots: [String] = []
    var captureError = ""
    var clipperExecutable = ""
    var clipperAvailable = false
    var retainStalkerSource = false
    var releasePlan: JSONValue?
    /// U3: how the last «Liberar copias verificadas» stopped.
    var releaseStop: ActionStop?
    var releaseHistory: [JSONValue] = []
    var showRelease = false
    var auditPath = ""
    var releaseProject = ""
    var storageTargets: [JSONValue] = []
    var storageTargetID = UserDefaults.standard.string(forKey: "storageTarget") ?? "" { didSet { UserDefaults.standard.set(storageTargetID, forKey: "storageTarget") } }
    var storagePath = ""
    var storageTree: JSONValue?
    var storageSelection: String?
    var storageRun: JSONValue?
    var storageError = ""
    @ObservationIgnored var storageClient: BackendClient?
    @ObservationIgnored var storageMonitor: Task<Void, Never>?
    @ObservationIgnored var storageFixture = false
    @ObservationIgnored var watchedCaptureRoots: [String] = []
    @ObservationIgnored var captureTask: Task<Void, Never>?
    var project = "" { didSet { if project != oldValue { invalidatePlan() } } }
    var lastProject = ""
    var cardSuggestions: [String] = []
    var sourceCards: [JSONValue] = []
    @ObservationIgnored var notifiedCards: Set<String> = []
    /// When each card was inserted in this run: the newest go first in the source list.
    var cardArrivals: [String: Date] = [:]
    var profile = "" { didSet { if profile != oldValue { invalidatePlan() } } }
    var country = "" { didSet { if country != oldValue { invalidatePlan() } } }
    var city = "" { didSet { if city != oldValue { invalidatePlan() } } }
    var archive = "" { didSet { if archive != oldValue { invalidatePlan() } } }
    var work = "" { didSet { if work != oldValue { archiveExceptionConfirmed = false; invalidatePlan() } } }
    var sourceKind = "card" { didSet { if sourceKind != oldValue { invalidatePlan(); loadedSourceKey = ""; units = [] } } }
    var cleanup = true { didSet { if cleanup != oldValue { invalidatePlan() } } }
    var volumes: [JSONValue] = []
    var assets: [JSONValue] = []
    var jobs: [JSONValue] = []
    var units: [DraftUnit] = [] { didSet { if units != oldValue { invalidatePlan() } } }
    /// Library selection (asset IDs).
    var selected: Set<String> = []
    /// Ingest grid selection (unit IDs) for bulk assignment; never part of the plan itself.
    var gridSelection: Set<String> = []
    @ObservationIgnored var selectionAnchor: String?
    var typeFilter = ""
    /// Narrow the grid to one capture day (`YYYY-MM-DD`) and/or one mission session; combined with `typeFilter`.
    var dayFilter = ""
    var sessionFilter = ""
    var quickLookURL: URL?
    @ObservationIgnored var reviewedPlan: ReviewedPlan?
    var plan: JSONValue? { didSet { if plan == nil { reviewedPlan = nil } } }
    var activeScope: OperationScope?
    var busy: Bool { activeScope != nil }
    var ingestLocked: Bool { activeScope == .ingest }
    var message = String(localized: "Listo")
    /// The `note` of the last `nuun://show` (MCP §2.1): why an agent moved the app, shown as text above the view.
    var showNote: String?
    var settingsOwnsNotices = false
    var suiteDeviceName = ""
    /// The suite agent (nu9ve-agent-v1 §5), as `nu9ve agent state` sees it.
    var suiteAgent = SuiteAgentStatus.unavailable
    /// Inicio › Equipos reads the account through the agent (18 dic); Ajustes keeps its own store.
    let suiteAccount = SuiteAccountStore.nuun()
    /// Reads it for Inicio › Equipos, again by itself while the agent or the network does not answer.
    @ObservationIgnored private(set) lazy var suiteDevicesReader = SuiteDevicesReader(store: suiteAccount) { [weak self] in
        SuiteAccountStore.nuunClient() == nil || self?.suiteAgent.state == "absent"
    }
    /// «Publicar mis proyectos» (P1b): off until the person turns it on in Ajustes › Cuenta, on this Mac.
    let projectsPublisher = ProjectsPublisher(delivery: SuiteAccountStore.nuunClient().map(AgentProjectsDelivery.init))
    /// The core's offer of the agent (nu9ve-agent-v1 §3.2): `--auto` at launch, the sheet once and «Activar». Its
    /// `updatedVersion` is the one §3.1 updated to at launch; Settings says it once.
    @ObservationIgnored private(set) lazy var agentOffer: AgentOffer = {
        #if DEBUG
        if QAScreens.isRunning { return QAScreens.agentOffer }
        #endif
        return SuiteAgent.offer(
            binary: agentBinary,
            enables: String(localized: "Ajustes › Cuenta, las notas de tus otros dispositivos en la Bandeja, y las luces y el controlador en Inicio."))
    }()
    /// The nüün projects some machine works on, by project key (exchange §7.1), as the agent last said.
    var projectLeases: [String: JSONValue] = [:]
    /// `project_keys`, by local project id: `{key, chosen, suggested}`.
    var projectKeys: [String: JSONValue] = [:]
    var error = ""
    /// A source checkout's `nu9ve.py`, only to find its `engine/target` in a build from source.
    var script = ""
    /// The test environment folder when scripts/sandbox.py opened this app (NU9VE_SANDBOX and a catalog inside it).
    /// Its catalog is the environment's; the capture folder saved for the real catalog is never used here.
    let sandbox: String? = {
        let env = ProcessInfo.processInfo.environment
        guard let root = env["NU9VE_SANDBOX"], let home = env["NU9VE_MEDIA_HOME"], home.hasPrefix(root + "/") else { return nil }
        return root
    }()
    /// The Rust engine, which answers everything since F5 (e): `NUUN_ENGINE`, the one inside the app or, from source,
    /// the one chosen in Ajustes → Diagnóstico or built in `engine/target` next to `nu9ve.py`.
    var enginePath = ""
    var archiveExceptionConfirmed = false { didSet { if archiveExceptionConfirmed != oldValue { invalidatePlan() } } }
    var deferWork = true { didSet { if deferWork != oldValue { invalidatePlan() } } }
    var copyChoiceOverride: String?
    var copyChoice: String {
        get { copyChoiceOverride ?? (units.contains(where: \.isInsta360) ? "none" : "all") }
        set {
            let previous = copyChoice
            copyChoiceOverride = newValue
            if previous != newValue { archiveExceptionConfirmed = false; invalidatePlan() }
        }
    }
    var noWork: Bool {
        copyChoice == "none" || (copyChoice == "some" && !units.contains(where: \.copyForEditing))
            || (isHandycamArchiveOnly && copyChoice != "some")
    }
    /// The source is proposed as backup only (Insta360, the Handycam): nothing goes to editing unless a unit is marked.
    /// docs/features/ingest-work-choice.md
    var proposesBackupOnly: Bool { isHandycamArchiveOnly || units.contains(where: \.isInsta360) }
    /// A unit can be marked for the editing copy from its thumbnail unless the whole batch already goes there, or the
    /// folder already lives on the editing disk.
    var marksEditingPerUnit: Bool { copyChoice != "all" && sourceWorkVolume == nil && sourceKind != "delivery" }
    /// One mark on a thumbnail: this unit also goes to the editing copy. A batch with nothing chosen switches to
    /// «Elegir archivos» on the first mark, and a source proposed as backup only goes back to it with the last one.
    func toggleEditingCopy(_ id: String) {
        guard marksEditingPerUnit, let index = units.firstIndex(where: { $0.id == id }), units[index].canCopyForEditing else { return }
        units[index].copyForEditing.toggle()
        if units[index].copyForEditing {
            if copyChoice == "none" { copyChoice = "some" }
        } else if copyChoice == "some" && proposesBackupOnly && !units.contains(where: \.copyForEditing) {
            copyChoice = "none"
        }
        invalidatePlan()
    }
    var ingestStep: IngestStep = .source
    var ingestInputRequest = 0
    var controllerPageFirstSource = ""
    /// The pads' order of the review's rows: the list's order when it opened, then rows that joined, so a press does
    /// not move the other pads (ControllerCatchup.swift).
    @ObservationIgnored var controllerPadOrder: [String] = []
    /// The row whose pad was just pressed, marked a moment in the list.
    var controllerHighlight: String?
    /// The page of pending pads the controller shows, and whether a controller is there (the rows' pad badges).
    var controllerPadPage = 0
    var controllerHasDevice = false
    var sourceScrollEdges: Set<Int> = []
    var sourceScrollRequest = 0
    var previewScrollEdges: Set<Int> = []
    var previewScrollRequest = 0
    @ObservationIgnored var previewScrollDirection = 0
    @ObservationIgnored var sourceScrollDirection = 0
    @ObservationIgnored private var focusProjectAfterInspection = ""
    var activeJobID = ""
    var jobProgress: JSONValue?
    var lastResult: JSONValue?
    var packagedBackend = false
    @ObservationIgnored var client: BackendClient?
    @ObservationIgnored var reader: PersistentReader?
    @ObservationIgnored var openWindow: (() -> Void)?
    @ObservationIgnored var openImporter: (() -> Void)?
    /// The compact window on the current route (U1.7).
    @ObservationIgnored var openCompact: (() -> Void)?
    @ObservationIgnored var dismissCompact: (() -> Void)?
    @ObservationIgnored var openSettings: ((String) -> Void)?
    @ObservationIgnored var statusChanged: (() -> Void)?
    @ObservationIgnored var eventTask: Task<Void, Never>?
    @ObservationIgnored var monitorTask: Task<Void, Never>?

    init() {
        let prefs = UserDefaults.standard
        prefs.register(defaults: ["showQuickImporter": true, "autoInspect": true, "ingestFlow": "quick"])
        // F5 (g): the bundle carries only the engine and the agent (`backend/nuun-engine`, `backend/nu9ve`), no Python.
        if let resources = Bundle.main.resourceURL,
           FileManager.default.isExecutableFile(atPath: resources.appendingPathComponent("backend/nuun-engine").path) {
            packagedBackend = true
        } else {
            script = prefs.string(forKey: "script") ?? script
            enginePath = prefs.string(forKey: "enginePath") ?? ""
        }
        if !FileManager.default.isExecutableFile(atPath: enginePath) { enginePath = Self.engine(resources: Bundle.main.resourceURL, script: script) }
        captureRoot = sandbox == nil ? prefs.string(forKey: "captureRoot") ?? "" : ""
        #if DEBUG
        // A catalog capture has no engine and no agent: invented answers only, before anything could ask.
        if QAScreens.isRunning { QAScreens.install(self); return }
        #endif
        configure()
        // nu9ve-agent-v1 §3.1 then §5: once at launch the bundled binary may update an older installed agent by itself
        // (only a signed suite app in ~/Applications or /Applications) or, with none, offer it once (§3.2); then the
        // state, a query.
        Task {
            await self.agentOffer.start()
            await self.loadSuiteAgent()
            // The agent may have just been replaced: what was asked of the old one is asked of the new one.
            await self.readSuiteDevices()
            self.refreshRemoteCaptures()
        }
    }

    // MARK: Backend

    /// `NUUN_ENGINE`, the bundled `nuun-engine`, else the one built next to the source checkout; "" when there is none.
    static func engine(resources: URL?, script: String) -> String {
        let checkout = URL(fileURLWithPath: script).deletingLastPathComponent().appendingPathComponent("engine/target")
        let candidates: [String?] = [ProcessInfo.processInfo.environment["NUUN_ENGINE"],
                          resources?.appendingPathComponent("backend/nuun-engine").path,
                          checkout.appendingPathComponent("release/nuun-engine").path,
                          checkout.appendingPathComponent("debug/nuun-engine").path]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) } ?? ""
    }

    func configure() {
        guard !busy else { return }
        UserDefaults.standard.set(script, forKey: "script")
        if enginePath.isEmpty { enginePath = Self.engine(resources: Bundle.main.resourceURL, script: script) }
        if !packagedBackend { UserDefaults.standard.set(enginePath, forKey: "enginePath") }
        let configuration = BackendConfiguration(script: script, engine: enginePath.isEmpty ? nil : enginePath)
        reader?.stop()
        client = BackendClient(configuration: configuration)
        reader = PersistentReader(configuration: configuration)
        Task { await refresh(loadDefaults: true) }
    }
    /// One read for everything the shell shows at rest (was nine processes).
    func refresh(loadDefaults: Bool = false) async {
        guard let reader, reader.configuration.usable else { return }
        do {
            let data = try await reader.call("snapshot")
            volumes = data["volumes"].array
            assets = data["library"].array
            jobs = data["jobs"].array
            profiles = data["profiles"].array
            snapshotProjects = data["projects"].array
            releaseHistory = data["release_plans"].array
            projectClosures = data["project_closures"].array
            clipperAvailable = data["capabilities"]["clipper"]["available"].bool
            let integrations = data["integration_settings"]
            clipperExecutable = integrations["clipper_executable"].string
            retainStalkerSource = integrations["retain_stalker_source"].bool
            sourceCards = data["source_cards"].array
            if !data["errors"]["source_cards"].string.isEmpty {
                error = String(localized: "No se pudieron actualizar las SDs: ") + data["errors"]["source_cards"].string
            }
            if loadDefaults {
                loadSaveAll()
                if !integrations["capture_override"].string.isEmpty { captureRoot = integrations["capture_override"].string }
                else if !captureRoot.isEmpty { _ = try await client?.call("integration_settings", ["capture_override": .string(captureRoot)]) }
                let values = data["defaults"]
                // Offered via a suggestion; a new card never inherits it silently.
                lastProject = values["project"].string
                profile = values["profile"].string
                country = values["country"].string
                city = values["city"].string
                let savedArchive = values["archive"].string, savedWork = values["work"].string
                archive = volume(savedArchive)?["id"].string ?? savedArchive
                work = volume(savedWork)?["id"].string ?? savedWork
            }
            if archive.isEmpty { archive = volumes.first(where: { $0["role"].string == "archive" })?["id"].string ?? "" }
            if work.isEmpty { work = volumes.first(where: { $0["role"].string == "work" })?["id"].string ?? "" }
            captureChanged([])
            followSuiteLinks()
            missionsChanged()
            // Inicio asks for finals when it appears, often before the first snapshot knows which disks are online;
            // asking again here keeps «finales por respaldar» from waiting for a tab change (15-minute throttle kept).
            checkFinals()
            statusChanged?()
        } catch { self.error = error.localizedDescription }
    }
    func operation(_ title: String, scope: OperationScope = .ingest, _ body: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        if scope != .settings { yieldStorageToTransfer(); finalsClient?.cancel() }
        activeScope = scope; error = ""; message = title; statusChanged?()
        Task {
            do { try await body() }
            catch {
                if let failure = error as? BackendFailure, failure.code == "cancelled" {
                    message = self.stateLabel("paused")
                } else {
                    message = String(localized: "Operación detenida; revisa el estado")
                }
                if let failure = error as? BackendFailure, failure.code == "plan_changed" {
                    self.plan = nil
                    self.error = String(localized: "El documento del plan no coincide con su digest. Prepara y revisa un plan nuevo antes de copiar. ") + failure.message
                } else if let failure = error as? BackendFailure, failure.code == "mission_registry_changed" {
                    self.invalidatePlan()
                    self.loadedSourceKey = ""
                    self.goToStep(.content)
                    self.error = failure.message
                } else if let failure = error as? BackendFailure, failure.code == "camera_review_required" {
                    self.error = String(localized: "Hay archivos DJI sin clasificar. Elige dron, 360 o action para cada uno y revisa de nuevo.")
                    self.typeFilter = "dji"; self.goToStep(.content)
                } else if (error as? BackendFailure)?.code != "cancelled" { self.error = error.localizedDescription }
            }
            activeScope = nil; monitorTask?.cancel(); monitorTask = nil
            await refresh(); statusChanged?()
            await reconcileMountedSonyCards()
        }
    }

    // MARK: Stalker libraries

    func watchCaptures() {
        guard !busy else { return }
        if sandbox == nil { UserDefaults.standard.set(captureRoot, forKey: "captureRoot") }
        operation(String(localized: "Actualizando bibliotecas de Stalker"), scope: .settings) {
            _ = try await self.client!.call("integration_settings", ["capture_override": .string(self.captureRoot),
                "clipper_executable": .string(self.clipperExecutable), "retain_stalker_source": .bool(self.retainStalkerSource)])
        }
    }
    #if DEBUG
    /// QA fixtures own the capture list: a watcher firing later must not swap in the real Stalker library.
    @ObservationIgnored var capturesFrozenForQA = false
    #endif
    func captureChanged(_ paths: [String]) {
        #if DEBUG
        if capturesFrozenForQA { return }
        #endif
        captureTask?.cancel()
        captureTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !busy, let reader, reader.configuration.usable else { return }
            do {
                let data = try await reader.call("capture_overview", ["override": .string(captureRoot)])
                guard !Task.isCancelled else { return }
                pendingCaptures = data["pending"].array; captureSessions = data["sessions"].array
                capturesRead = true
                projectIndex = data["projects"].array
                captureRoots = data["roots"].array.map(\.string)
                captureError = data["errors"].array.map(\.string).joined(separator: "\n")
                let registry = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Stalker").path
                let roots = Array(Set(captureRoots + [registry])).filter { FileManager.default.fileExists(atPath: $0) }.sorted()
                if roots != watchedCaptureRoots {
                    watchedCaptureRoots = roots
                    captureWatchers = roots.map { root in CaptureWatcher(root: root) { [weak self] paths in
                        Task { @MainActor in self?.captureChanged(paths) }
                    } }
                }
                statusChanged?()
                refreshRemoteCaptures()
            } catch { if !Task.isCancelled { captureError = error.localizedDescription } }
        }
    }

    // MARK: Captures on another Mac (docs/features/stalker-other-mac.md, E2)

    /// Offers this Mac's finished Stalker sessions to the paired Macs (the M4 side), then reads what the others
    /// offer (the M1 side). Without the suite agent there is nothing to show and nothing is said.
    func refreshRemoteCaptures() {
        #if DEBUG
        if capturesFrozenForQA { return }
        #endif
        remoteCaptureTask?.cancel()
        remoteCaptureTask = Task {
            try? await Task.sleep(for: .milliseconds(800))
            // A notice of another Mac that comes during an operation waits for its end instead of being lost.
            while busy && !Task.isCancelled { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled, let client, client.configuration.usable, let reader else { return }
            do {
                _ = try await client.call("capture_offers_publish", ["override": .string(captureRoot)])
                guard !Task.isCancelled else { return }
                publishCapturePreviews()
                let devices = RemoteCaptures.devices(try await reader.call("remote_captures"))
                guard !Task.isCancelled else { return }
                remoteCaptureDevices = devices
                remoteCaptureError = ""
                let offering = Set(devices.filter { !$0.sessions.isEmpty }.map(\.deviceID))
                if !offering.isSubset(of: remoteCaptureSeen) {
                    remoteCaptureSeen.formUnion(offering)
                    UserDefaults.standard.set(remoteCaptureSeen.sorted(), forKey: "remoteCaptureDevices")
                }
                statusChanged?()
                await readRemoteStrips(devices)
            } catch {
                guard !Task.isCancelled else { return }
                let code = (error as? BackendFailure)?.code ?? ""
                if code == "no_agent" && remoteCaptureSeen.isEmpty { remoteCaptureDevices = []; remoteCaptureError = ""; return }
                remoteCaptureError = RemoteCaptures.problem(code) ?? error.localizedDescription
            }
        }
    }

    /// Reads the other Macs again when the agent says they changed: nothing asks them every so often.
    func followSuiteLinks() {
        guard suiteLinksTask == nil, SuiteLinks.nuunLink() != nil else { return }
        suiteLinksTask = Task { [weak self] in
            let signal = TrayChangeSignal([(DistributedNotificationCenter.default(), SuiteLinks.changed)])
            defer { signal.stop() }
            for await _ in signal.changes {
                guard !Task.isCancelled, let self else { return }
                await self.loadSuiteLinks()
                self.refreshRemoteCaptures()
                // A Mac just approved is a peer before it is a row; and the network may have come back.
                let known = Set(self.suiteAccount.devices.map(\.keyThumbprint))
                if !self.suiteDevicesReader.settled || self.suiteLinks?.peers.contains(where: { !known.contains($0.keyThumbprint) }) == true {
                    self.suiteDevicesReader.start()
                }
            }
        }
    }

    /// Inicio › Equipos: the devices of the account, then the agent and the connections, which need it running.
    func readSuiteDevices() async {
        suiteDevicesReader.start()
        await loadSuiteAgent()
        await suiteDevicesReader.finished()
        await loadSuiteAgent()
        await loadSuiteLinks()
    }

    func loadSuiteLinks() async { suiteLinks = await SuiteLinks.read(SuiteLinks.nuunLink()) }

    /// «Desconectar» and «Conectar» of another Mac. Disconnected, neither sees what the other offers.
    func connectSuiteDevice(_ device: String, _ connected: Bool) async {
        do {
            suiteLinks = try await SuiteLinks.set(SuiteLinks.nuunLink(), device: device, connected: connected)
            if !connected { openRemoteCaptures.remove(device) }
            refreshRemoteCaptures()
        } catch { self.error = String(localized: "No se pudo cambiar la conexión con esa Mac: \(error.localizedDescription)") }
    }

    /// The recordings of another Mac, listed in Stalker's panel: from its button there or from Equipos.
    func showRemoteCaptures(_ device: String) {
        openRemoteCaptures.insert(device)
        homeWorkspace.change { $0 = HomeWorkspace.settingCollapsed($0, HomeWorkspace.Kind.stalker.rawValue, false) }
        homeWorkspace.setHidden(HomeWorkspace.Kind.stalker.rawValue, false)
    }

    /// A reviewed plan that brings one offered session from another Mac to this Mac's archive (and work disk by
    /// profile). Mover is the default; the original is only freed on that Mac later (E3), never here.
    func planRemoteCapture(_ device: RemoteCaptureDevice, _ session: RemoteCaptureSession, move: Bool, project: String) {
        guard !busy else { return }
        guard !archive.isEmpty else { error = String(localized: "Elige el disco de archivo antes de traer sesiones de otra Mac"); return }
        if source != "nu9ve-link://\(device.deviceID)/\(session.offerID)" || sourceKind != "stalker" { parkIngestDraft(); ingestFromSaveAll = false }
        sourceReadTask?.cancel(); pendingReadID = nil; discoveryLoading = false
        sourceKind = "stalker"; source = "nu9ve-link://\(device.deviceID)/\(session.offerID)"; units = []; plan = nil
        self.project = project
        resetIngestOutcome()
        cleanup = false
        loadedSourceKey = sourceKey
        route = .ingest
        operation(String(localized: "Preparando plan desde \(device.name.isEmpty ? String(localized: "otra Mac") : device.name)")) {
            let params = self.remotePlanParameters(device, session, move: move, project: project)
            do {
                let document = try await self.client!.call("remote_capture_plan_document", params).string
                let reviewed = try ReviewedPlan(document: document)
                self.plan = reviewed.display
                self.reviewedPlan = reviewed
                self.ingestStep = .review
                self.message = String(localized: "Plan listo para revisar; no se ha copiado nada de la otra Mac")
            } catch let failure as BackendFailure {
                if let said = RemoteCaptures.problem(failure.code) { throw BackendFailure(code: failure.code, message: said) }
                throw failure
            }
        }
    }

    // MARK: Labels

    func kindLabel(_ raw: String) -> String {
        ["file": String(localized: "Archivo"), "camera_bundle": String(localized: "Captura"), "stalker_session": "Stalker", "delivery": String(localized: "Entrega")][raw] ?? raw
    }
    func workLabel(_ raw: String) -> String {
        ["pending": String(localized: "Copia para editar pendiente"), "ready": String(localized: "Copias para editar listas"), "skipped": String(localized: "Sólo respaldo · sin copias para editar")][raw] ?? raw
    }
    /// `workLabel` where the place already says it is about the editing copy (a column's title).
    func workState(_ raw: String) -> String {
        ["pending": String(localized: "Pendiente"), "ready": String(localized: "Listas"), "skipped": String(localized: "Sólo respaldo")][raw] ?? raw
    }
    func familyLabel(_ raw: String) -> String {
        ["sony": "Sony", "h6": "Zoom H6", "gopro": "GoPro", "dji": "DJI", "insta360": "Insta360", "canon": "Canon", "stalker": "Stalker"][raw] ?? String(localized: "Tarjeta")
    }
    /// The device read from one photo (recipe or confirmed registry) names the card better than its folders.
    func cardKindLabel(_ hint: JSONValue) -> String {
        if let model = handycamModel(hint) { return "Sony Handycam " + model }
        let device = hint["device"]["label"].string.isEmpty ? hint["device"]["source"].string : hint["device"]["label"].string
        return device.isEmpty ? familyLabel(hint["family"].string) : device
    }
    func handycamModel(_ hint: JSONValue) -> String? {
        let model = hint["device"]["model"].string
        return model.uppercased().hasPrefix("DCR-SR") ? model : nil
    }
    func cardRecommendation(_ hint: JSONValue) -> String {
        if handycamModel(hint) != nil { return String(localized: "Convierte a MP4 · sólo respaldo") }
        return recommendationLabel(hint["recommendation"].string)
    }
    func recommendationLabel(_ raw: String) -> String {
        switch raw {
        case "drone_missions": return String(localized: "Fotos de dron: separa las de misión y copia sólo sus JPG para editar")
        case "sony_format_in_camera": return String(localized: "Respaldo y copia para editar; al terminar, formatea en la cámara")
        case "audio_needs_work_disk": return String(localized: "Audio: conecta el SSD de trabajo o confirma sólo respaldo")
        case "dji_choose_category": return String(localized: "Elige dron, 360 o action en Contenido antes de revisar")
        case "stalker_batch": return String(localized: "Sesiones Stalker: proyecto por sesión en un lote")
        default: return String(localized: "Respaldo y copia para editar")
        }
    }
    /// `kind` is the job's own; only the ingest in progress may fall back to the current source.
    func stateLabel(_ state: String, kind: String? = nil) -> String {
        let stalker = (kind ?? sourceKind) == "stalker"
        switch state {
        case "copying": return String(localized: "Copiando y verificando destinos")
        case "backup_verified": return String(localized: "Archivo verificado")
        case "cleaning_source": return (kind ?? sourceKind) == "delivery" ? String(localized: "Liberando el disco de edición") : String(localized: "Limpiando SD")
        case "completed" where (kind ?? sourceKind) == "delivery": return String(localized: "Respaldo verificado · liberado del disco de edición")
        case "source_has_new_material" where (kind ?? sourceKind) == "delivery": return String(localized: "Respaldo verificado · llegaron archivos nuevos a la carpeta; no están respaldados")
        case "completed": return stalker ? String(localized: "Respaldo verificado · original Stalker liberado") : String(localized: "Respaldo verificado · retiro completado")
        case "camera_action_required": return String(localized: "Respaldo verificado · libera la tarjeta desde la cámara")
        case "source_retained": return stalker ? String(localized: "Respaldo verificado · original Stalker conservado") : String(localized: "Respaldo verificado · origen conservado")
        case "source_has_new_material": return String(localized: "Respaldo verificado · aparecieron archivos nuevos en la SD; no están respaldados")
        case "paused": return String(localized: "Pausado; se puede reanudar")
        case "interrupted": return String(localized: "Interrumpido; se puede reanudar")
        case "failed": return String(localized: "Fallo; revisa el job antes de reanudar")
        case "stale": return String(localized: "Sin aplicar: la carpeta cambió desde su plan")
        default: return state
        }
    }
    func stageLabel(_ stage: String) -> String {
        switch stage {
        case "review_inventory": return String(localized: "Revisando inventario y destinos")
        case "review_raw_archive": return String(localized: "Verificando fuentes en el respaldo")
        case "review_intermediates": return String(localized: "Leyendo intermedios")
        case "review_final": return String(localized: "Verificando entregas elegidas")
        case "review_final_archive": return String(localized: "Comparando con el final en el respaldo")
        case "review_finishing": return String(localized: "Preparando el plan para mostrarlo")
        case "copying_finals": return String(localized: "Copiando y verificando finales")
        case "verifying_finals": return String(localized: "Comprobando las entregas en el respaldo")
        case "preparing": return String(localized: "Preparando liberación")
        case "hashing_source": return String(localized: "Verificando archivos del original")
        case "matching_archive": return String(localized: "Comparando con el respaldo")
        case "validating_bundle": return String(localized: "Validando bundle Stalker")
        case "inspecting_clipper": return String(localized: "Revisando dependencias de Clipper")
        case "review_clipper_regenerable": return String(localized: "Pidiendo a Clipper su lista de regenerables")
        case "clipper_cleanup": return String(localized: "Clipper borra sus regenerables revisados")
        case "review_transcripts": return String(localized: "Pidiendo a Clipper sus transcripciones")
        case "copying_transcripts": return String(localized: "Respaldando transcripciones en MEDIA")
        case "verifying_work_copy": return String(localized: "Verificando copia de trabajo")
        case "revalidating_source": return String(localized: "Revalidando origen")
        case "revalidating_clipper": return String(localized: "Revalidando dependencias de Clipper")
        case "verifying_archive": return String(localized: "Revalidando respaldo")
        case "metadata_backup_before", "metadata_backup_after": return String(localized: "Guardando snapshot del catálogo")
        case "relinking": return String(localized: "Actualizando referencias de Clipper")
        case "releasing_originals": return String(localized: "Liberando archivos originales")
        case "relink_complete": return String(localized: "Referencias actualizadas")
        case "release_complete", "session_finished": return String(localized: "Sesión liberada")
        case "delivering_work": return String(localized: "Copiando desde el respaldo y verificando")
        default: return String(localized: "Liberando sesión Stalker")
        }
    }
    func progressLabel(_ job: JSONValue) -> String {
        // Real bytes from Transfer.report; never an invented percentage.
        let p = job["progress"], gb = { (bytes: Double) in String(format: "%.1f", bytes / 1e9) }
        if p["phase"].string == "releasing_stalker" {
            var parts = [stageLabel(p["stage"].string), String(localized: "Sesión \(Int(p["session_index"].double))/\(Int(p["sessions_total"].double))")]
            if !p["session_name"].string.isEmpty { parts.append(p["session_name"].string) }
            if p["files_total"].double > 0 { parts.append(String(localized: "\(Int(p["files_done"].double))/\(Int(p["files_total"].double)) archivos")) }
            if p["bytes_total"].double > 0 { parts.append("\(gb(p["bytes_done"].double)) / \(gb(p["bytes_total"].double)) GB") }
            if !p["path"].string.isEmpty { parts.append((p["path"].string as NSString).lastPathComponent) }
            return parts.joined(separator: " · ")
        }
        guard p["bytes_total"].double > 0 else { return stateLabel(job["state"].string) }
        let rate = p["bytes_per_second"].double > 0 ? String(format: " · %.0f MB/s", p["bytes_per_second"].double / 1e6) : ""
        let files = " · " + String(localized: "\(Int(p["files_done"].double))/\(Int(p["files_total"].double)) archivos")
        switch p["phase"].string {
        case "converting": return String(localized: "Convirtiendo a MP4 y comprobando el video")
        case "copying": return String(localized: "Copiando \(gb(p["copied_bytes"].double)) de \(gb(p["bytes_total"].double)) GB") + rate + files
        case "verifying": return String(localized: "Verificando destinos \(gb(p["verified_bytes"].double)) de \(gb(p["verify_total"].double)) GB") + files
        case "cleaning": return String(localized: "Limpiando SD tras verificar")
        case "checking_card": return String(localized: "Comprobando el estado de la SD")
        default: return stateLabel(job["state"].string)
        }
    }
    /// 0…1 from measured bytes, or nil when the phase has no byte total.
    func progressFraction(_ job: JSONValue) -> Double? {
        let p = job["progress"]
        if p["global_fraction"] != .null { return p["global_fraction"].double }
        switch p["phase"].string {
        case "copying" where p["bytes_total"].double > 0: return min(1, p["copied_bytes"].double / p["bytes_total"].double)
        case "verifying" where p["verify_total"].double > 0: return min(1, p["verified_bytes"].double / p["verify_total"].double)
        case "releasing_stalker" where p["bytes_total"].double > 0: return min(1, p["bytes_done"].double / p["bytes_total"].double)
        default: return nil
        }
    }
    /// The list carries these fields at the top; a single job only inside its plan.
    func cleanupProfile(_ job: JSONValue) -> String { job["cleanup_profile"].string.isEmpty ? job["plan"]["cleanup_profile"].string : job["cleanup_profile"].string }
    func jobLabel(_ job: JSONValue) -> String {
        let listed = job["source_kind"].string
        let kind = listed.isEmpty ? job["plan"]["source_kind"].string : listed
        if job["state"].string == "completed", !job["plan"]["retained"].object.isEmpty {
            return String(localized: "Respaldo verificado · otros archivos siguen en la SD")
        }
        // Observed stages (transfer.sony_stage): nothing here asks the person to confirm.
        switch job["sony_stage"].string {
        case "formatted": return String(localized: "Formato observado · SD lista para grabar")
        case "originals_reappeared":
            return String(localized: "Reaparecieron \(max(1, job["sony_reappeared"].array.count)) archivos respaldados en la SD · vuelve a revisarla")
        case "removal_durable": return String(localized: "Retiro comprobado al reconectar · falta formatear en la cámara")
        case "removal_observed": return String(localized: "Retiro observado · formatea en la cámara y vuelve a conectar la SD")
        case "removal_recorded": return String(localized: "Retiro de clips registrado · falta comprobar la SD")
        default: break
        }
        // Cards holding Stalker bundles end camera_action_required without any camera step.
        if job["state"].string == "camera_action_required", cleanupProfile(job) == "files" {
            return String(localized: "Respaldo verificado · las sesiones Stalker se conservan en el origen")
        }
        if job["state"].string == "camera_action_required", cleanupProfile(job) == "sony_clips_then_format" {
            return String(localized: "Respaldo verificado · clips borrados de la SD · formatéala en la cámara")
        }
        return stateLabel(job["state"].string, kind: kind.isEmpty ? nil : kind)
    }
    func jobDetail(_ job: JSONValue) -> String {
        let reasons = job["stalker_release"]["retained"].array.map { $0["reason"].string }.filter { !$0.isEmpty }
        if !reasons.isEmpty { return reasons.joined(separator: " · ") }
        return job["error"].string
    }
    /// A failed job whose plan no longer matches its origin: resuming repeats that plan and fails again (JobResume).
    func repeatsOnResume(_ job: JSONValue) -> Bool {
        JobResume.repeats(state: job["state"].string, error: job["error"].string)
    }
    func resumable(_ job: JSONValue) -> Bool {
        guard !job["sony_removal_recorded"].bool, !repeatsOnResume(job) else { return false }
        return JobResume.resumableStates.contains(job["state"].string)
            || job["state"].string == "source_retained" && job["release_stalker_source"].bool
    }
    func needsAttention(_ job: JSONValue) -> Bool {
        if job["sony_stage"].string == "originals_reappeared" { return true }
        if sonyCardFollowup(job) { return false }
        return JobResume.attentionStates.contains(job["state"].string)
            || job["state"].string == "source_retained" && job["release_stalker_source"].bool
    }
    func sonyCardFollowup(_ job: JSONValue) -> Bool {
        job["sony_removal_recorded"].bool ||
            job["state"].string == "camera_action_required" && cleanupProfile(job) == "sony_clips_then_format"
    }
    var attentionJobs: [JSONValue] { jobs.filter { needsAttention($0) && !$0["dismissed"].bool } }
    /// Only stops the reminder: the job keeps its state and its actions in Actividad.
    func dismissJob(_ id: String, dismissed: Bool = true) {
        func mark(_ value: Bool) {
            jobs = jobs.map { job in
                guard job["id"].string == id else { return job }
                var updated = job.object; updated["dismissed"] = .bool(value)
                return .object(updated)
            }
            statusChanged?()
        }
        mark(dismissed)
        Task {
            do { _ = try await oneShot("dismiss_job", ["job_id": .string(id), "dismissed": .bool(dismissed)]) }
            catch { mark(!dismissed); self.error = error.localizedDescription }
        }
    }
    /// Small catalog writes that must not wait for, or be dropped by, a running operation.
    func oneShot(_ method: String, _ params: [String: JSONValue]) async throws -> JSONValue {
        guard let client else { throw BackendFailure(code: "backend_unavailable", message: String(localized: "El motor no está disponible")) }
        return try await BackendClient(configuration: client.configuration).call(method, params)
    }

    // MARK: Sources

    func open(_ section: LibrarySection) { route = .library; librarySection = section }
    func openFiles(project: String) { libraryQuery = project; open(.files) }
    func chooseSource() {
        pickURL(message: String(localized: "Elige la carpeta o tarjeta de origen")) { url in
            if self.card(url.path) != nil { self.useCard(url.path) }
            else { self.prepareSource(url.path, kind: Self.holdsStalkerSessions(url) ? "stalker" : "card") }
        }
    }
    private var handycamHistorySources: Set<String> = []
    var ingestFromSaveAll = false
    var isHandycamHistory: Bool { handycamHistorySources.contains(source) }
    var isHandycamHDD: Bool {
        sourceKind == "card" && !isHandycamHistory
            && (selectedCard.map { handycamModel($0["hint"]) != nil } == true || units.contains(where: \.convertsHandycamMovie))
    }
    var isHandycamArchiveOnly: Bool { isHandycamHDD || isHandycamHistory }
    func chooseHandycamHistory(fromSaveAll: Bool = false) {
        pickURL(message: String(localized: "Elige la carpeta con los MP4 de la Handycam")) { url in
            self.changeMode?(.full)
            self.handycamHistorySources.insert(url.path)
            self.prepareSource(url.path, kind: "card")
            self.ingestFromSaveAll = fromSaveAll
            self.copyChoice = "none"
            self.cleanup = false
            self.goToStep(.content)
        }
    }
    /// A source says what it is: nobody should have to tell nüün that a folder of bundles is Stalker.
    nonisolated static func holdsStalkerSessions(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "stalker" { return true }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.contains { $0.lowercased().hasSuffix(".stalker") }
    }
    func pendingSessions(in root: String) -> Int { pendingCaptures.filter { $0["root"].string == root }.count }
    /// Folders with something to back up; each one is still its own reviewed plan.
    var pendingCaptureRoots: [String] { captureRoots.filter { pendingSessions(in: $0) > 0 } }
    func useStalker() {
        guard let root = pendingCaptureRoots.first ?? captureRoots.first else { return }
        prepareSource(root, kind: "stalker")
    }
    var selectedCard: JSONValue? { sourceCards.first { $0["path"].string == source && sourceKind == "card" } }
    func card(_ path: String) -> JSONValue? { sourceCards.first { $0["path"].string == path } }
    func ejectSource() { if !source.isEmpty { eject(source) } }
    func eject(_ path: String) {
        guard !(discoveryLoading && path == source), let card = card(path) else { return }
        operation(String(localized: "Expulsando SD"), scope: .source) {
            _ = try await self.client!.call("eject_card", ["source": .string(path), "identity": card["identity"]])
            if self.source == path { self.source = "" }
            self.sourceCards.removeAll { $0["path"].string == path }
            self.cardSuggestions.removeAll { $0 == path }
            self.message = String(localized: "SD expulsada · puedes retirarla")
        }
    }
    func registerVolume(role: String) {
        pickURL(message: role == "archive" ? String(localized: "Elige la raíz del disco de archivo (MEDIA)") : String(localized: "Elige la raíz del SSD para editar")) { url in
            self.operation(String(localized: "Registrando disco"), scope: .settings) {
                _ = try await self.client!.call("register_volume", ["root": .string(url.path), "name": .string(url.lastPathComponent), "role": .string(role)])
                self.message = String(localized: "Disco registrado")
            }
        }
    }
    /// The bundled `nu9ve` binary, else the one built next to the checkout; "" when there is none.
    var agentBinary: String { SuiteAgent.binary(resources: Bundle.main.resourceURL, script: script) }

    /// `nu9ve agent state`, at launch and every time Settings opens (agent §5).
    func loadSuiteAgent() async {
        #if DEBUG
        if QAScreens.isRunning { return }  // QAScreens says what the agent is
        #endif
        suiteAgent = await SuiteAgent.state(binary: agentBinary)
    }

    /// «Activar» just installed it (`AgentOffer`): the state and the device's name again.
    func agentActivated() async {
        await loadSuiteAgent()
        await loadSuiteDevice()
    }

    /// «Actualizar»: only because the person chose it here (agent §3).
    func installSuiteAgent() {
        let binary = agentBinary
        operation(String(localized: "Instalando el agente de la suite"), scope: .settings) {
            let result = try await SuiteAgent.install(binary: binary)
            await self.loadSuiteAgent()
            await self.loadSuiteDevice()
            self.message = result["action"].string == "keep"
                ? String(localized: "El agente instalado ya está al día")
                : String(localized: "Agente \(result["version"].string) instalado")
        }
    }

    /// «Arrancar» (agent §5): `nu9ve agent start` with the bundled binary, which starts the installed agent with its
    /// own startup (the LaunchAgent), never a copy from this bundle. In QA (`NU9VE_AGENT_DIR`) there is no startup.
    var agentIsQA: Bool { EngineEnvironment.values["NU9VE_AGENT_DIR"] != nil }

    func startSuiteAgent() {
        guard !agentIsQA else { return }
        operation(String(localized: "Arrancando el agente de la suite"), scope: .settings) {
            let result = try await SuiteAgent.start(binary: self.agentBinary)
            guard result["started"].bool || result["reason"].string == "running" else {
                throw BackendFailure(code: "agent_start_failed",
                                     message: String(localized: "No se pudo arrancar el agente: \(result["reason"].string)"))
            }
            try await Task.sleep(for: .seconds(1))
            await self.loadSuiteAgent()
        }
    }

    /// The suite key of a nüün project (nu9ve-data-v1 §2): the one the person chose, or its local id lowercased
    /// until then. The same one `data_catalog` lists and the agent's leases use.
    func projectKey(_ item: JSONValue) -> String {
        let id = item["project_id"].string
        let chosen = projectKeys[id]?["key"].string ?? ""
        return chosen.isEmpty ? id.lowercased() : chosen
    }

    /// Each project's suite key, whether the person chose it and what nüün offers (`project_keys`).
    func loadProjectKeys() async {
        guard let found = try? await oneShot("project_keys", [:]) else { return }
        projectKeys = found["projects"].object
    }

    /// The suite key the person chose for a project. A key is never reused for another project of nüün.
    func setProjectKey(_ item: JSONValue, to key: String) {
        let id = item["project_id"].string
        guard !id.isEmpty else { return }
        operation(String(localized: "Guardando la clave del proyecto"), scope: .settings) {
            _ = try await self.oneShot("project_key_set", ["project_id": .string(id), "key": .string(key)])
            await self.loadProjectKeys()
            await self.loadProjectLeases()
            self.message = String(localized: "Clave de la suite: \(key)")
        }
    }

    /// Who works on each nüün project now, through the agent. Without the agent there is nothing to show.
    func loadProjectLeases() async {
        guard suiteAgent.isRunning,
              let result = try? await oneShot("suite_lease", ["action": .string("state")]),
              result["agent"].string == "running" else { projectLeases = [:]; return }
        var leases: [String: JSONValue] = [:]
        for holder in result["holders"].array where holder["here"].bool || leases[holder["project_key"].string] == nil {
            leases[holder["project_key"].string] = holder
        }
        projectLeases = leases
    }

    /// «Trabajar aquí» (`take`) or «Dejar de trabajar aquí» (`release`): the agent's lease_take or lease_release.
    func setProjectLease(_ item: JSONValue, take: Bool) {
        let key = projectKey(item)
        guard !key.isEmpty else { return }
        operation(take ? String(localized: "Tomando el proyecto en esta máquina") : String(localized: "Soltando el proyecto"), scope: .settings) {
            let result = try await self.oneShot("suite_lease", ["action": .string(take ? "take" : "release"), "project_key": .string(key)])
            guard result["agent"].string == "running" else {
                throw BackendFailure(code: "agent_absent", message: String(localized: "El agente de la suite no corre en esta máquina"))
            }
            await self.loadProjectLeases()
            self.message = take ? String(localized: "Trabajas en este proyecto aquí") : String(localized: "Dejaste de trabajar aquí en este proyecto")
        }
    }

    /// This machine's name in the suite (`device.json`). Empty until the first registration creates it.
    func loadSuiteDevice() async {
        guard let client else { return }
        let result = try? await client.call("suite_device", ["peek": .bool(true)])
        suiteDeviceName = result?["state"].string == "ok" ? result?["device"]["name"].string ?? "" : ""
    }

    func renameSuiteDevice(_ name: String) {
        let chosen = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chosen.isEmpty else { return }
        operation(String(localized: "Guardando el nombre de este dispositivo"), scope: .settings) {
            guard let client = self.client else { return }
            let device = try await client.call("suite_device", ["name": .string(chosen)])
            guard device["state"].string == "ok" else {
                throw BackendFailure(code: "device_unavailable", message: device["message"].string)
            }
            self.suiteDeviceName = device["device"]["name"].string
            self.message = String(localized: "Este dispositivo se llama \(self.suiteDeviceName)")
        }
    }

    func registerSuiteVolume(_ volume: JSONValue) {
        let root = volume["root"]
        operation(String(localized: "Registrando disco en la suite"), scope: .settings) {
            guard let client = self.client else { return }
            let result: JSONValue
            do {
                result = try await client.call("suite_register_volume", [
                    "root": root, "role": volume["role"], "label": volume["name"],
                ])
            } catch let failure as BackendFailure where ["suspect", "duplicate"].contains(failure.code) {
                let observed = try await client.call("suite_observe_volume", ["root": root])
                guard let decision = self.reviewSuiteVolume(observed) else {
                    self.message = String(localized: "Identidad del disco pendiente de revisar")
                    return
                }
                result = try await client.call("suite_resolve_volume", [
                    "root": root, "volume_id": observed["marker"]["volume_id"],
                    "serial": observed["current_fs"]["serial"], "decision": .string(decision),
                ])
            }
            let suggested = result["suggested_device_name"].string
            if !suggested.isEmpty, let chosen = self.confirmSuiteDeviceName(suggested) {
                let device = try await client.call("suite_device", ["name": .string(chosen)])
                guard device["state"].string == "ok" else {
                    throw BackendFailure(code: "device_unavailable", message: device["message"].string)
                }
            }
            self.message = result["state"].string == "unverified"
                ? String(localized: "Identidad del disco sin segundo factor")
                : String(localized: "Identidad de disco verificada")
            await self.loadSuiteDevice()
        }
    }

    private func reviewSuiteVolume(_ observed: JSONValue) -> String? {
        let suspect = observed["state"].string == "suspect"
        guard suspect || observed["state"].string == "duplicate" else { return nil }
        let alert = NSAlert()
        alert.messageText = suspect ? String(localized: "Cambió el serial del disco") : String(localized: "Dos discos tienen la misma identidad")
        let currentSerial = observed["current_fs"]["serial"].string
        alert.informativeText = String(localized: "Serial actual · \(currentSerial)")
        alert.addButton(withTitle: String(localized: "Cancelar"))
        alert.addButton(withTitle: String(localized: "Registrar como copia"))
        if suspect { alert.addButton(withTitle: String(localized: "Es el mismo disco")) }
        switch alert.runModal() {
        case .alertSecondButtonReturn: return "copy"
        case .alertThirdButtonReturn: return "same"
        default: return nil
        }
    }

    private func confirmSuiteDeviceName(_ suggestion: String) -> String? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Nombre de este dispositivo")
        alert.informativeText = String(localized: "Se encontró una identidad copiada de otra máquina. Confirma o cambia el nombre de ésta.")
        let name = NSTextField(string: suggestion)
        name.frame.size.width = 260
        alert.accessoryView = name
        alert.addButton(withTitle: String(localized: "Guardar nombre"))
        alert.addButton(withTitle: String(localized: "Más tarde"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func publishSuiteIndex(_ volume: JSONValue) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Publicar el índice en el disco")
        alert.informativeText = String(localized: "El índice incluirá nombres y rutas relativas de las copias catalogadas en este disco, junto con los proyectos asociados.")
        alert.addButton(withTitle: String(localized: "Publicar"))
        alert.addButton(withTitle: String(localized: "Cancelar"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        operation(String(localized: "Publicando índice portátil"), scope: .settings) {
            let result = try await self.client!.call("suite_publish_index", [
                "root": volume["root"], "include_personal": .bool(true),
            ])
            self.message = String(localized: "Índice publicado · \(Int(result["file_count"].double)) archivos en \(Int(result["dataset_count"].double)) grupos")
        }
    }

    func adoptSuiteVolume() {
        pickURL(message: String(localized: "Elige la raíz del disco que quieres consultar")) { url in
            guard !self.busy, let client = self.client else { return }
            self.activeScope = .settings
            self.error = ""
            self.message = String(localized: "Leyendo índice portátil")
            self.statusChanged?()
            Task {
                defer { self.activeScope = nil; self.statusChanged?() }
                do {
                    let result = try await client.call("suite_adopt_volume", ["root": .string(url.path)])
                    self.showSuiteAdoption(result)
                } catch {
                    self.error = error.localizedDescription
                    self.message = String(localized: "No se pudo adoptar el disco")
                }
            }
        }
    }

    private func showSuiteAdoption(_ result: JSONValue) {
        let alert = NSAlert()
        let label = result["marker"]["label"].string
        let files = Int(result["file_count"].double)
        let groups = Int(result["dataset_count"].double)
        let projects = Int(result["project_count"].double)
        let date = Timestamps.label(result["generated_at"].string)
        alert.messageText = String(localized: "Disco adoptado en sólo lectura")
        let snapshot = result["snapshot"]["state"].string == "verified"
            ? String(localized: "Snapshot del catálogo verificado")
            : String(localized: "Sin snapshot del catálogo")
        let warning = result["state"].string == "unverified"
            ? "\n" + String(localized: "Segundo factor sin verificar")
            : ""
        alert.informativeText = String(localized: "\(label) · \(files) archivos en \(groups) grupos · \(projects) proyectos\nÍndice del \(date)\n\(snapshot)") + warning
        alert.runModal()
        message = String(localized: "Adopción en sólo lectura · \(label)")
    }

    func volume(_ key: String) -> JSONValue? { volumes.first { $0["id"].string == key || $0["name"].string == key } }
    var sourceKey: String { source + "|" + sourceKind + "|" + archive }
    var contentLoaded: Bool { !source.isEmpty && loadedSourceKey == sourceKey }
    func discover() {
        sourceReadTask?.cancel(); loadedSourceKey = ""
        sourceReadTask = Task { await loadSource() }
    }
    func loadSource() async {
        let key = sourceKey, path = source
        guard !path.isEmpty, !ingestLocked, loadedSourceKey != key,
              let client, client.configuration.usable else { return }
        let readID = UUID()
        pendingReadID = readID
        discoveryLoading = true; discoveryError = ""
        let reader = BackendClient(configuration: client.configuration)
        defer { if pendingReadID == readID { pendingReadID = nil; discoveryLoading = false } }
        do {
            try await Task.sleep(for: .milliseconds(150))
            let data = try await withTaskCancellationHandler {
                try await reader.call("discover", ["source": .string(path), "source_kind": .string(sourceKind), "archive": .string(archive),
                                                        "nearby_sessions": RemoteCaptures.nearby(remoteCaptureDevices)])
            } onCancel: { reader.cancel() }
            guard !Task.isCancelled, sourceKey == key, pendingReadID == readID else { return }
            let existing = Dictionary(uniqueKeysWithValues: units.map { ($0.id, $0) })
            if data["handycam_hdd"].bool, !contentLoaded {
                cleanup = false
                copyChoice = "none"
            }
            units = data["units"].array.map { value in
                let paths = value["paths"].array.map(\.string)
                var unit = existing[value["id"].string] ?? DraftUnit(id: value["id"].string, paths: paths)
                unit.paths = paths
                unit.sessionID = value["session_id"].string
                unit.suggestedProject = value["project_hint"]["name"].string
                unit.suggestedCountry = value["project_hint"]["country"].string
                // A card's clip has no project of its own: the one of the Stalker session of that hour, to accept.
                let nearby = value["project_suggestion"]
                if unit.suggestedProject.isEmpty, !nearby["name"].string.isEmpty {
                    unit.suggestedProject = nearby["name"].string; unit.suggestedCountry = nearby["country"].string
                    unit.suggestedNote = nearby["during"].bool ? String(localized: "Se grabó durante una sesión de Stalker de ese proyecto")
                        : String(localized: "A \(Self.nearbyText(Int(nearby["minutes"].double))) de una sesión de Stalker de ese proyecto")
                }
                if existing[value["id"].string] == nil {
                    unit.project = value["tag"]["name"].string
                    unit.country = value["tag"]["country"].string
                }
                unit.category = value["category"].string; unit.detectedFamily = value["camera"].string
                unit.convertsHandycamMovie = data["handycam_hdd"].bool && unit.category == "video" && unit.paths.contains {
                    $0.lowercased().hasPrefix("mp_root/") && $0.lowercased().hasSuffix(".mpg")
                }
                unit.detectedCamera = unit.detectedFamily
                let device = value["device"]
                unit.deviceNeedsConfirmation = device["requires_confirmation"].bool
                unit.deviceCategory = unit.deviceNeedsConfirmation ? "" : device["category"].string
                unit.deviceLabel = device["label"].string.isEmpty ? device["source"].string : device["label"].string
                if !unit.deviceLabel.isEmpty { unit.detectedCamera = unit.deviceLabel }
                if unit.convertsHandycamMovie {
                    unit.detectedCamera = selectedCard.map { cardKindLabel($0["hint"]) } ?? "Sony Handycam"
                }
                let mission = value["mission"]
                let previousMission = unit.missionState
                unit.missionState = mission["state"].string; unit.missionPlan = mission["plan_name"].string
                unit.missionLikely = mission["likely_mission"].bool; unit.missionFlowProject = mission["flow_project"].string
                // Suggest the flow's project when a mission is first found, keeping any project the person selected.
                if previousMission != "matched" && unit.missionState == "matched" && unit.project.isEmpty {
                    unit.project = mission["project"].string
                }
                unit.bytes = value["bytes"].double; unit.createdAt = value["created_at"].string
                unit.duration = value["duration_seconds"].double; unit.tracks = Int(value["track_count"].double)
                unit.manifestPreviewPath = value["preview_path"].string
                return unit
            }
            gridSelection = gridSelection.intersection(units.map(\.id))
            loadedSourceKey = key; plan = nil
            syncIngestFlow()
            defer { if !contentLoaded { discover() } }
            if focusProjectAfterInspection == path {
                focusProjectAfterInspection = ""
                if !projectIsReady { ingestInputRequest += 1 }
            }
            message = String(localized: "\(units.count) unidades · \(data["skipped"].array.count) capturas activas omitidas")
        } catch {
            if !Task.isCancelled, sourceKey == key, pendingReadID == readID { discoveryError = error.localizedDescription }
        }
    }
    func discoverAndWait() async {
        if contentLoaded { return }
        if !discoveryLoading { discover() }
        let first = sourceReadTask
        await first?.value
        // What was found chose a flow with another backup disk: it is read once more against that one.
        if !contentLoaded, let again = sourceReadTask, again != first { await again.value }
    }
    func prepareSource(_ path: String, kind: String) {
        if source != path || sourceKind != kind { parkIngestDraft(); leaveIngestFlow(); copyChoiceOverride = nil; ingestFromSaveAll = false }
        else { leaveIngestFlow(keepingChoice: true) }
        sourceKind = kind; cleanup = kind == "card" && card(path) != nil; source = path; route = .ingest; ingestStep = .source; plan = nil; lastResult = nil
        if kind == "stalker" { project = "" }
        // Already on the work disk: it is its own editing copy, so only the backup applies.
        if sourceWorkVolume != nil { copyChoice = "none" }
        syncIngestFlow()
    }
    /// The registered work disk that already holds the chosen source folder, if any.
    var sourceWorkVolume: JSONValue? {
        guard !source.isEmpty else { return nil }
        return volumes.first { volume in
            let root = volume["root"].string
            return volume["role"].string == "work" && !root.isEmpty && (source + "/").hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
    }
    func prepareCaptureBatch(_ root: String) {
        prepareSource(root, kind: "stalker")
        goToStep(.content)
    }
    /// A Sony card whose backed-up clips reappeared: open a new reviewed plan for that same card (nothing is removed
    /// without the person applying it). Nil when the card is not connected.
    func reappearedCard(_ job: JSONValue) -> String? {
        let uuid = job["source_volume_uuid"].string
        return sourceCards.first { !uuid.isEmpty && $0["identity"]["volume_uuid"].string == uuid }?["path"].string
    }
    func reviewReappeared(_ job: JSONValue) {
        guard let path = reappearedCard(job) else { return }
        useCard(path)
        changeMode?(.full)
    }
    func useCard(_ path: String, inspectAutomatically: Bool = true) {
        if source != path || sourceKind != "card" { parkIngestDraft(); ingestFromSaveAll = false }
        leaveIngestFlow()
        ingestDrafts.removeValue(forKey: path)
        sourceReadTask?.cancel(); pendingReadID = nil; discoveryLoading = false; loadedSourceKey = ""
        sourceKind = "card"; source = path; units = []; plan = nil; project = ""
        resetIngestOutcome()
        cleanup = !isHandycamArchiveOnly
        copyChoiceOverride = isHandycamArchiveOnly ? "none" : nil
        syncIngestFlow()
        route = .ingest; ingestStep = .source
        if inspectAutomatically && UserDefaults.standard.bool(forKey: "autoInspect") { discover() }
    }
    /// The same order for the source row and the MIDI pads. Previously mounted camera cards precede generic media.
    var ingestCards: [JSONValue] {
        sourceCards.enumerated().sorted { lhs, rhs in
            let left = cardArrivals[lhs.element["path"].string], right = cardArrivals[rhs.element["path"].string]
            if left != right { return (left ?? .distantPast) > (right ?? .distantPast) }
            let leftCamera = lhs.element["hint"]["family"].string
            let rightCamera = rhs.element["hint"]["family"].string
            let leftKnown = !leftCamera.isEmpty && leftCamera != "generic"
            let rightKnown = !rightCamera.isEmpty && rightCamera != "generic"
            if leftKnown != rightKnown { return leftKnown }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
    /// One Stalker tile for the pending sessions, using the same folder choice as the picker.
    var showsStalkerSource: Bool {
        !captureRoots.isEmpty && (!pendingCaptures.isEmpty || sourceKind == "stalker" && captureRoots.contains(source))
    }
    var controllerIngestSources: [String] {
        ingestCards.filter { !$0["reading"].bool }.map { $0["path"].string } + (showsStalkerSource ? ["stalker"] : [])
    }
    func selectIngestStalker() {
        guard !busy, showsStalkerSource else { return }
        if sourceKind != "stalker" || !captureRoots.contains(source) {
            useStalker()
            units = []
            gridSelection = []
        }
        goToStep(.content)
        if contentLoaded {
            if !projectIsReady { ingestInputRequest += 1 }
        } else { focusProjectAfterInspection = source }
    }
    func selectIngestCard(_ path: String) {
        guard !busy, let card = card(path), !card["reading"].bool else { return }
        previewCard(path)
        if contentLoaded {
            focusProjectAfterInspection = ""
            if !projectIsReady { ingestInputRequest += 1 }
        } else {
            focusProjectAfterInspection = path
        }
    }
    func toggleWindowMode() {
        if presentation == .full { route = .ingest; changeMode?(.compact) }
        else { changeMode?(.full) }
    }

    /// Show a card's content (read only). Keeps the current window mode; the grid fills as files are read.
    func previewCard(_ path: String) {
        if source != path || sourceKind != "card" || (!contentLoaded && !discoveryLoading) {
            useCard(path); discover()
        }
        route = .ingest
        goToStep(.content)
    }
    /// Start the backup from its source. Inspection may find a project on every unit.
    func prepareCardBackup(_ path: String) {
        previewCard(path)
    }
    func newIngest() {
        leaveIngestRun()
        ingestFromSaveAll = false
        leaveIngestFlow()
        copyChoiceOverride = nil
        source = ""; project = ""
        resetIngestOutcome()
        ingestStep = .source
    }

    private func resetIngestOutcome() {
        lastResult = nil; activeJobID = ""; jobProgress = nil; error = ""; discoveryError = ""
        typeFilter = ""; dayFilter = ""; sessionFilter = ""; gridSelection = []; selectionAnchor = nil
        if actionMonitors[.ingest] != nil {
            forgetAction(.ingest)
            ActionDockBadge.show(actionsInView.map(\.snapshot))
        }
        message = String(localized: "Listo")
    }

    // MARK: Ingest flow

    func invalidatePlan() {
        if plan != nil {
            plan = nil
            if !busy { message = String(localized: "Cambios pendientes · revisa el plan de nuevo") }
        }
    }

    static func nearbyText(_ minutes: Int) -> String {
        minutes < 60 ? String(localized: "\(max(1, minutes)) min") : String(localized: "\(minutes / 60) h")
    }
    /// The projects the card's clips seem to belong to by the Stalker sessions of their day, the one with more clips
    /// first. Only what nobody named yet.
    var daySuggestions: [(project: String, country: String, count: Int)] {
        let open = units.filter { !$0.suggestedNote.isEmpty && $0.project.isEmpty && !$0.isSupport && !$0.isOther && !$0.discard }
        return Dictionary(grouping: open, by: \.suggestedProject).map { ($0.key, $0.value[0].suggestedCountry, $0.value.count) }
            .sorted { ($1.count, $0.project) < ($0.count, $1.project) }
    }
    /// One project for everything fills the common field, as typing it would; several go each to its clips.
    func acceptDaySuggestions() {
        let found = daySuggestions
        let media = units.filter { !$0.isSupport && !$0.isOther && !$0.discard }
        if let only = found.first, found.count == 1, only.count == media.count, project.isEmpty {
            project = only.project
            // The field beside it shows the change; the same country written «mx» or «MX» stays as it was.
            if !only.country.isEmpty, only.country.lowercased() != country.lowercased() { country = only.country }
            return
        }
        units = units.map { unit in
            guard !unit.suggestedNote.isEmpty, unit.project.isEmpty, !unit.isSupport, !unit.isOther, !unit.discard else { return unit }
            var named = unit
            named.project = unit.suggestedProject
            if named.country.isEmpty { named.country = unit.suggestedCountry }
            return named
        }
    }

    var projectIsReady: Bool {
        let hasBatchProject = !project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hasBatchProject { return true }
        let media = units.filter { !$0.isSupport && !$0.isOther && !$0.discard }
        return !units.isEmpty && media.allSatisfy { !$0.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    var flowReviewKey: String {
        [sourceKey, loadedSourceKey, ingestFlowID, project, profile, country, city, work, copyChoice,
         String(cleanup), String(deferWork), String(archiveExceptionConfirmed),
         units.map { [$0.id, $0.project, $0.profile, $0.country, $0.camera, String($0.copyForEditing), String($0.includeOther), String($0.workRaw)].joined(separator: "|") }.joined(separator: ";")].joined(separator: "\n")
    }
    var canEnterIngestFlow: Bool {
        !source.isEmpty && contentLoaded && projectIsReady && !units.contains(where: \.needsCameraReview)
    }
    var waitsForMissionExport: Bool {
        cleanup && contentLoaded && units.contains { !$0.discard && $0.missionState == "pending_export" }
    }
    var canPrepareFlow: Bool {
        if sourceKind == "delivery" { return !source.isEmpty && !archive.isEmpty }
        let offlineWork = !noWork && !volumes.contains { $0["id"].string == work && $0["online"].bool }
        return canEnterIngestFlow && planBlockers.isEmpty && (!offlineWork || archiveExceptionConfirmed)
    }
    var ingestPrimaryImportsMissions: Bool {
        ingestStep != .run && plan == nil && contentLoaded
            && missionInbox?["archive"].string == archive && missionArchiveOnline
            && !pendingMissionExports.isEmpty
            && units.contains { !$0.discard && $0.missionState == "pending_export" }
    }
    /// The same availability drives the window, its keyboard shortcut and the controller light.
    var canAdvanceIngest: Bool {
        guard !busy, !discoveryLoading else { return false }
        if ingestPrimaryImportsMissions { return true }
        switch ingestStep {
        case .source, .content: return canEnterIngestFlow
        case .destinations, .review:
            if plan == nil { return canPrepareFlow && (!ingestFromSaveAll || error.isEmpty) }
            return error.isEmpty && (!ingestFromSaveAll || !saveAllUpdating)
        case .run: return false
        }
    }
    var planBlockers: [String] {
        var reasons: [String] = []
        if source.isEmpty { return [String(localized: "Elige una fuente")] }
        if !contentLoaded && sourceKind != "delivery" {
            return [String(localized: "Inspeccionar")]
        }
        if !projectIsReady { reasons.append(sourceKind == "stalker" ? String(localized: "Nombra el proyecto del lote o de cada sesión") : String(localized: "Nombra el proyecto")) }
        if archive.isEmpty { reasons.append(String(localized: "Elige un disco de respaldo")) }
        if copyChoice == "some" && !units.contains(where: \.copyForEditing) && contentLoaded { reasons.append(String(localized: "Marca qué copiar al SSD o elige «Ninguno»")) }
        if units.contains(where: \.needsCameraReview) { reasons.append(String(localized: "Clasifica los archivos DJI")) }
        if waitsForMissionExport { reasons.append(String(localized: "Hay fotos que esperan el export de misión")) }
        if let reason = ingestFlowBlocker { reasons.append(reason) }
        return reasons
    }
    func goToStep(_ step: IngestStep) {
        guard !ingestLocked || step == .run else { return }
        if step != .run { leaveIngestRun() }
        ingestStep = step
        if step == .content {
            if !source.isEmpty && !contentLoaded { discover() }
        }
    }
    func nextStep() {
        guard !busy, !discoveryLoading else { return }
        if ingestStep == .run { newIngest(); return }
        if ingestPrimaryImportsMissions {
            incorporateMissions()
            return
        }
        guard canAdvanceIngest else {
            if ingestFromSaveAll && !error.isEmpty && reviewedPlan == nil {
                if flowRun != nil { flowRun?.preparing = false; route = .ingest } else { openSaveAll() }
                return
            }
            if !source.isEmpty && !contentLoaded && sourceKind != "delivery" { discover(); return }
            if source.isEmpty || !projectIsReady || units.contains(where: \.needsCameraReview) {
                if [.destinations, .review].contains(ingestStep) && sourceKind != "delivery" { goToStep(.content) }
                ingestInputRequest += 1
            } else if waitsForMissionExport {
                ingestInputRequest += 1
            }
            return
        }
        switch ingestStep {
        case .source, .content: goToStep(.destinations)
        case .destinations, .review:
            if plan == nil { reviewPlan() }
            else if ingestFromSaveAll { addToSaveAll() }
            // Fase 3: in the full window a card or Stalker ingest applies as a one-step run (same `apply`).
            else if presentation == .full && flowRun == nil && ["card", "stalker"].contains(sourceKind) { applyIngestAsRun() }
            else { apply() }
        case .run: break
        }
    }
    func previousStep() {
        guard !ingestLocked else { return }
        goToStep(.content)
    }
    /// Stalker needs per-session projects: inspect on demand instead of asking the user to.
    func reviewPlan() {
        guard !busy else { return }
        if sourceKind == "delivery" {
            if let finalsGroup { planFinals(finalsGroup) } else { error = String(localized: "Prepara los finales desde Inicio o Flujos.") }
            return
        }
        let expectedSource = sourceKey
        Task {
            if !contentLoaded { await discoverAndWait() }
            guard sourceKey == expectedSource else { return }
            if !planBlockers.isEmpty {
                if !projectIsReady || units.contains(where: \.needsCameraReview) {
                    goToStep(.content)
                    ingestInputRequest += 1
                }
                return
            }
            requestPlan()
        }
    }
    func requestPlan() {
        guard sourceKind != "stalker" || (contentLoaded && !units.isEmpty) else {
            error = String(localized: "No hay sesiones Stalker terminadas pendientes en esta fuente"); return
        }
        if noWork { makePlan(archiveOnly: true); return }
        let onlineWork = volumes.contains { $0["id"].string == work && $0["online"].bool }
        if !onlineWork && archiveExceptionConfirmed { makePlan(archiveOnly: true) }
        else if !onlineWork { error = String(localized: "Confirma aquí continuar sin el SSD para esta operación") }
        else { makePlan(archiveOnly: false) }
    }
    func makePlan(archiveOnly: Bool) {
        operation(String(localized: "Preparando plan")) {
            var assignments: [String: JSONValue] = [:]
            var tags: [String: (project: String, country: String, sessions: [JSONValue])] = [:]
            for unit in self.units where !unit.sessionID.isEmpty {
                let title = unit.project.isEmpty ? self.project : unit.project
                let country = unit.country.isEmpty ? self.country : unit.country
                guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                tags[title + "|" + country, default: (title, country, [])].sessions.append(.string(unit.sessionID))
            }
            for tag in tags.values {
                _ = try await self.client!.call("save_capture_tags", ["session_ids": .array(tag.sessions), "project": .string(tag.project), "country": .string(tag.country)])
            }
            for unit in self.units {
                if unit.isOther {
                    if unit.includeOther {
                        for path in unit.paths { assignments[path] = .object(["include_other": .bool(true)]) }
                    }
                    continue
                }
                var values: [String: JSONValue] = [:]
                if !unit.project.isEmpty { values["project"] = .string(unit.project) }
                if !unit.profile.isEmpty { values["profile"] = .string(unit.profile) }
                if !unit.country.isEmpty { values["country"] = .string(unit.country) }
                if unit.camera != "auto" { values["camera"] = .string(unit.camera) }
                if unit.discard { values["discard"] = .bool(true) }
                if unit.workRaw && unit.hasRawPair { values["work_raw"] = .bool(true) }
                if self.copyChoice == "some" { values["work"] = .bool(unit.copyForEditing) }
                if self.copyChoice == "all" && unit.isInsta360 && self.ingestFilter?.passes(unit.paths) != false { values["work"] = .bool(true) }
                if !values.isEmpty { for path in unit.paths { assignments[path] = .object(values) } }
            }
            var params: [String: JSONValue] = ["source": .string(self.source), "archive": .string(self.archive),
                "project": .string(self.project), "profile": .string(self.profile), "country": .string(self.country), "city": .string(self.city),
                "assignments": .object(assignments)]
            if self.handycamHistorySources.contains(self.source) { params["handycam_history"] = .bool(true) }
            // The flow says what kind of source it is and what it may do; the engine refuses what the flow does not have.
            let clean = self.sourceKind == "card" ? self.cleanup && !self.isHandycamArchiveOnly && self.ingestRules?.cleansCard != false : nil
            params.merge(FlowRules.request(flow: self.ingestFlowID, archiveOnly: archiveOnly, skipWork: self.noWork,
                                           deferWork: self.deferWork, work: self.work, clean: clean)) { _, new in new }
            let document = try await self.client!.call("plan_document", params).string
            let reviewed = try ReviewedPlan(document: document)
            self.plan = reviewed.display
            self.reviewedPlan = reviewed
            self.sessionProjects = Array(Set(self.sessionProjects + reviewed.display["units"].array.filter { !$0["support"].bool }.map { $0["project"].string })).sorted()
            self.ingestStep = .review
            self.message = String(localized: "Plan listo para revisar; no se ha copiado ni borrado media")
        }
    }
    func apply() {
        guard let reviewed = reviewedPlan else { return }
        let jobID = reviewed.display["id"].string
        activeJobID = jobID; jobProgress = nil; lastResult = nil; ingestStep = .run
        operation(String(localized: "Copiando y verificando")) {
            self.monitorTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { break }
                    if let job = try? await self.reader?.call("job", ["job_id": .string(jobID)]) {
                        self.jobProgress = job
                        self.message = self.progressLabel(job)
                    }
                }
            }
            // The record of nu9ve-action-v1 for the view; `job` keeps the recovery state and the destinations.
            let progressID = newProgressID()
            self.startAction(.ingest, progressID)
            defer { self.stopAction(.ingest) }
            let result = try await self.client!.call("apply", reviewed.applyParameters.merging(["progress_id": .string(progressID)]) { $1 })
            self.saveAllPlans = self.saveAllPlans.filter { $0.value.display["id"].string != jobID }
            self.lastResult = result
            if reviewed.display["origin"]["kind"].string == "remote_capture" { self.refreshRemoteCaptures() }
            self.message = self.jobLabel(result)
            let release = result["stalker_release"]
            if release["status"].string == "retained" || release["status"].string == "partial" {
                let reasons = release["retained"].array.map { $0["reason"].string }.filter { !$0.isEmpty }
                self.error = String(localized: "Respaldo verificado; se conservó el original Stalker. ") + reasons.joined(separator: " · ")
            }
            if !result["metadata_backup_error"].string.isEmpty { self.error = String(localized: "Respaldo de media terminado; falta respaldar catálogo: ") + result["metadata_backup_error"].string }
            _ = try await self.client!.call("defaults", ["project": .string(self.project), "profile": .string(self.profile),
                "country": .string(self.country), "city": .string(self.city)].merging(self.usualDisks) { $1 })
            self.lastProject = self.project; self.plan = nil; self.loadedSourceKey = ""
        }
    }
    func cancel() { client?.cancel(); message = String(localized: "Cancelando en un punto recuperable…") }

    // MARK: Bulk assignment on the grid

    var visibleUnits: [DraftUnit] {
        let typed = typedUnits
        guard !dayFilter.isEmpty || !sessionFilter.isEmpty else { return typed }
        return typed.filter { (dayFilter.isEmpty || $0.createdAt.hasPrefix(dayFilter)) && (sessionFilter.isEmpty || $0.missionPlan == sessionFilter) }
    }
    /// Capture days and mission sessions present in the source, with counts, for the grid menus.
    var unitDays: [(String, Int)] {
        Dictionary(grouping: units.filter { !$0.isSupport && $0.createdAt.count >= 10 }, by: { String($0.createdAt.prefix(10)) })
            .map { ($0.key, $0.value.count) }.sorted { $0.0 > $1.0 }
    }
    var unitSessions: [(String, Int)] {
        Dictionary(grouping: units.filter { !$0.missionPlan.isEmpty }, by: \.missionPlan).map { ($0.key, $0.value.count) }.sorted { $0.0 > $1.0 }
    }
    private var typedUnits: [DraftUnit] {
        switch typeFilter {
        case "": return units.filter { !$0.isSupport }
        case "all": return units
        case "dji": return units.filter { $0.detectedCamera.lowercased().hasPrefix("dji") }
        case "mission": return units.filter { $0.missionState == "matched" }
        case "no_mission": return units.filter { $0.missionState == "none" }
        case "pending_export": return units.filter { $0.missionState == "pending_export" }
        case "likely_unregistered": return units.filter { $0.missionState == "none" && $0.missionLikely }
        case "discarded": return units.filter(\.discard)
        default: return units.filter { $0.displayCategory == typeFilter }
        }
    }
    /// The selection, or every visible unit when nothing is selected.
    var targetIDs: Set<String> { gridSelection.isEmpty ? Set(visibleUnits.map(\.id)) : gridSelection }
    func updateTargets(_ change: (inout DraftUnit) -> Void) {
        let ids = targetIDs
        var next = units
        for index in next.indices where ids.contains(next[index].id) { change(&next[index]) }
        units = next
    }
    func select(_ id: String, extend: Bool, range: Bool) {
        defer { if !range { selectionAnchor = id } }
        if range, let anchor = selectionAnchor, let from = visibleUnits.firstIndex(where: { $0.id == anchor }), let to = visibleUnits.firstIndex(where: { $0.id == id }) {
            gridSelection.formUnion(visibleUnits[min(from, to)...max(from, to)].map(\.id))
        } else if extend {
            if gridSelection.contains(id) { gridSelection.remove(id) } else { gridSelection.insert(id) }
        } else {
            gridSelection = gridSelection == [id] ? [] : [id]
        }
    }
    func previewURL(_ unit: DraftUnit) -> URL {
        URL(fileURLWithPath: source).appendingPathComponent(unit.previewPath ?? unit.paths.first ?? "")
    }

    // MARK: Library and jobs

    func deliver() {
        let ids = selected.sorted()
        operation(String(localized: "Preparando copias para editar"), scope: .library) {
            let progressID = newProgressID()
            self.watchAction("deliver", progressID)
            defer { self.runningAction = ""; self.stopAction(.action) }
            _ = try await self.client!.call("deliver_work", ["asset_ids": .array(ids.map(JSONValue.string)), "work": .string(self.work), "progress_id": .string(progressID)])
            self.message = String(localized: "Copias para editar verificadas"); self.selected = []
        }
    }
    /// Reads the engine's record of a release, a delivery or a copy between disks in the `.action` place.
    func watchAction(_ name: String, _ id: String) {
        runningAction = name
        startAction(.action, id)
    }
    func skip() {
        let ids = selected.sorted()
        operation(String(localized: "Actualizando pendientes"), scope: .library) {
            _ = try await self.client!.call("set_work_state", ["asset_ids": .array(ids.map(JSONValue.string)), "state": .string("skipped")])
            self.message = String(localized: "Copias para editar omitidas"); self.selected = []
        }
    }
    func restoreSelected() {
        guard selected.count == 1, let id = selected.first else { return }
        pickURL(message: String(localized: "Elige dónde restaurar")) { url in
            self.operation(String(localized: "Restaurando selección"), scope: .library) {
                let result = try await self.client!.call("restore", ["asset_id": .string(id), "destination": .string(url.path)])
                self.message = String(localized: "Restauración verificada")
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: result["path"].string)])
            }
        }
    }
    func exportHandoff() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "media-handoff.json"
        let ids = selected.sorted()
        let finish: (URL) -> Void = { url in
            self.operation(String(localized: "Preparando selección de biblioteca"), scope: .library) {
                let data = try await self.client!.call("handoff", ["asset_ids": .array(ids.map(JSONValue.string))])
                try JSONEncoder().encode(data).write(to: url, options: .atomic)
                self.message = String(localized: "Selección exportada; requiere soporte de biblioteca en Clipper")
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { response in if response == .OK, let url = panel.url { finish(url) } }
        } else if panel.runModal() == .OK, let url = panel.url { finish(url) }
    }
    func resume(_ id: String) {
        activeJobID = id
        operation(String(localized: "Reanudando job"), scope: .library) {
            self.monitorTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { break }
                    if let job = try? await self.reader?.call("job", ["job_id": .string(id)]) { self.jobProgress = job; self.message = self.progressLabel(job) }
                }
            }
            let progressID = newProgressID()
            self.startAction(.ingest, progressID)
            defer { self.stopAction(.ingest) }
            let result = try await self.client!.call("resume", ["job_id": .string(id), "progress_id": .string(progressID)])
            self.message = self.stateLabel(result["state"].string)
            if !result["metadata_backup_error"].string.isEmpty { self.error = String(localized: "Respaldo de media terminado; falta respaldar catálogo: ") + result["metadata_backup_error"].string }
        }
    }

    // MARK: Mounts

    @ObservationIgnored private var sonyCheckPending = false

    private func reconcileMountedSonyCards() async {
        guard sonyCheckPending, !busy, !Task.isCancelled else { return }
        sonyCheckPending = false
        let pending = Set(jobs.filter {
            ($0["state"].string == "camera_action_required" || $0["sony_removal_recorded"].bool) && cleanupProfile($0) == "sony_clips_then_format"
        }.map { $0["source_volume_uuid"].string }.filter { !$0.isEmpty })
        let candidates = sourceCards.filter { pending.contains($0["identity"]["volume_uuid"].string) }
        var changed = false
        for card in candidates {
            if Task.isCancelled { break }
            do {
                let result = try await oneShot("reconcile_sony_cleanup", ["source": card["path"], "identity": card["identity"]])
                changed = changed || !result["updated"].array.isEmpty
                if let last = lastResult, let observation = result["checked"].object[last["id"].string] {
                    var updated = last.object
                    updated["sony_card_check"] = observation
                    if observation.string == "ready" { updated["state"] = .string("completed") }
                    lastResult = .object(updated)
                }
            } catch let failure as BackendFailure where failure.code == "job_busy" {
                sonyCheckPending = true
            } catch {
                // Unplugging or a transient mount failure leaves the pending state intact.
            }
        }
        if changed && !Task.isCancelled { await refresh() }
    }

    /// A volume the system marks removable (an SD in a reader) that is not one of the registered disks.
    func removableUnregistered(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        let removable = (try? url.resourceValues(forKeys: [.volumeIsRemovableKey]))?.volumeIsRemovable ?? false
        return removable && !volumes.contains { $0["root"].string == path }
    }

    func notifyCard(_ path: String) {
        let card = card(path)
        NuunNotices.offer(kind: "card", id: NuunNotices.cardPrefix + path,
                          title: card.map { cardKindLabel($0["hint"]) + " · " + $0["name"].string } ?? String(localized: "Tarjeta detectada"),
                          body: card.map { cardRecommendation($0["hint"]) } ?? String(localized: "Abre nüün para revisar el plan"))
    }
    @ObservationIgnored private var pendingCardArrival: String?

    private var canSwitchQuickImporter: Bool {
        !busy && (source.isEmpty || lastResult != nil
            || (plan == nil && units.isEmpty && !discoveryLoading && project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    }
    func mountChanged(arrival: String? = nil) {
        if let arrival {
            notifiedCards.remove(arrival); cardArrivals[arrival] = Date()
            if pendingCardArrival == nil || removableUnregistered(arrival) { pendingCardArrival = arrival }
        }
        let started = ContinuousClock.now
        if arrival != nil { cardLog.notice("mount notification") }
        // Reading every disk can take seconds on a card that was just mounted: show the popup now, with the card
        // as «reading», and let the snapshot fill it in. Only a removable volume that is not a registered disk.
        var openedEarly = false
        if let arrival, pendingCardArrival == arrival, removableUnregistered(arrival), canSwitchQuickImporter,
           !sourceCards.contains(where: { $0["path"].string == arrival }),
           volumes.contains(where: { $0["online"].bool }), UserDefaults.standard.bool(forKey: "showQuickImporter") {
            sourceCards.insert(.object(["path": .string(arrival), "name": .string(URL(fileURLWithPath: arrival).lastPathComponent),
                                        "hint": .null, "reading": .bool(true)]), at: 0)
            if lastResult != nil || source.isEmpty { newIngest() }
            openImporter?()
            openedEarly = true
            cardLog.notice("importer opened early after \(elapsedMilliseconds(since: started), privacy: .public) ms")
        }
        eventTask?.cancel()
        eventTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let reader, reader.configuration.usable else { return }
            await refresh()
            guard !Task.isCancelled else { return }
            let inserted = pendingCardArrival
            pendingCardArrival = nil
            if inserted != nil { cardLog.notice("snapshot ready after \(elapsedMilliseconds(since: started), privacy: .public) ms") }
            if route == .library && librarySection == .disks { await loadStorage() }
            // No registered destination online: mounts stay silent (no popup, no content hints).
            guard volumes.contains(where: { $0["online"].bool }) else {
                cardSuggestions = []; notifiedCards = []; statusChanged?()
                await loadSuiteSuggestions(arrival: arrival != nil)
                return
            }
            let shown = sourceCards.map { $0["path"].string }
            cardSuggestions = shown
            notifiedCards.formIntersection(shown)
            var opened = openedEarly
            if let inserted, let card = card(inserted), !card["reading"].bool, notifiedCards.insert(inserted).inserted {
                notifyCard(inserted)
                if canSwitchQuickImporter && UserDefaults.standard.bool(forKey: "showQuickImporter") {
                    useCard(inserted, inspectAutomatically: false)
                    if IngestPolicy.inspectDetectedCard(family: card["hint"]["family"].string,
                                                       hintIsCurrent: !card["reading"].bool,
                                                       hasOnlineDestination: true,
                                                       autoInspect: UserDefaults.standard.bool(forKey: "autoInspect")) {
                        goToStep(.content)
                    }
                    if !opened { openImporter?() }
                    opened = true
                    cardLog.notice("importer opened after \(elapsedMilliseconds(since: started), privacy: .public) ms")
                }
            }
            statusChanged?()
            sonyCheckPending = true
            await reconcileMountedSonyCards()
            // A card that opened the importer comes first; otherwise a work disk may open the compact (U1.7).
            await loadSuiteSuggestions(arrival: inserted != nil || arrival != nil, arrived: opened ? nil : (inserted ?? arrival))
        }
    }
}
