import NuMacShell
import SwiftUI
import NuunCore

// Ingreso plans through a flow of the recipe (docs/features/flow-editor.md, F1): the preset of what is connected, or the
// person's variant in use. A preset leaves the controls as they always were; a variant prepares only what it changes.

/// The controls of Ingreso before a variant touched them, to put them back with the next source or the preset.
struct IngestBeforeFlow {
    let archive: String, work: String, copy: String?, cleanup: Bool, deferWork: Bool
    /// What the variant wrote, by field, and what was there: a text the person changed afterwards stays.
    var texts: [String: (before: String, set: String)] = [:]
}

extension Model {
    var recipeFlows: [JSONValue] { recipeSummary?["flows"].array ?? [] }
    /// The preset for what Ingreso has open.
    var ingestPreset: String {
        let media = units.filter { !$0.isSupport && !$0.isOther && !$0.discard }
        return FlowRules.preset(sourceKind: sourceKind, family: selectedCard?["hint"]["family"].string ?? "",
                                cameras: media.map { $0.camera != "auto" ? $0.camera : $0.deviceCategory },
                                photosOnly: !media.isEmpty && media.allSatisfy { $0.category == "photo" })
    }
    /// The flows that can start from this source.
    var ingestFlowChoices: [FlowRules] {
        recipeFlows.filter { $0["plannable"].bool }.map(FlowRules.init).filter { $0.source == sourceKind }
    }
    private func ingestRules(among choices: [FlowRules]) -> FlowRules? {
        if let chosen = ingestFlowOverride, let found = choices.first(where: { $0.id == chosen }) { return found }
        let preset = ingestPreset
        let active = recipeFlows.first { $0["active"].bool && ($0["base"].string == preset || $0["id"].string == preset) }?["id"].string
        return choices.first { $0.id == active } ?? choices.first { $0.id == preset }
    }
    /// The flow this source goes through; nil while the recipe has not been read.
    var ingestRules: FlowRules? { ingestRules(among: ingestFlowChoices) }
    var ingestFlowID: String { ingestRules?.id ?? ingestPreset }

    /// The filter by type of the flow in use, while the whole batch goes to the copy for editing: a mark by hand wins.
    var ingestFilter: FlowFilter? { copyChoice == "all" && !noWork && sourceWorkVolume == nil ? ingestRules?.filter : nil }
    /// How many units the filter lets through, of the ones that could be copied for editing.
    var filteredUnits: (passing: Int, all: Int) {
        let all = units.filter(\.canCopyForEditing)
        return (ingestFilter.map { filter in all.filter { filter.passes($0.paths) }.count } ?? all.count, all.count)
    }
    /// «Video · Fotos RAW»: what the filter lets through.
    static func filterLabel(_ filter: FlowFilter) -> String {
        var words: [String] = []
        if filter.kinds.contains("video") { words.append(String(localized: "Video")) }
        if filter.kinds.contains("photo") {
            words.append(filter.photos == "jpg" ? String(localized: "Fotos JPG") : filter.photos == "raw" ? String(localized: "Fotos RAW") : String(localized: "Fotos"))
        }
        if filter.kinds.contains("audio") { words.append(String(localized: "Audio")) }
        return words.joined(separator: " · ")
    }

    /// Why the flow does not start, in words: the person's own rules, waiting for the editing disk or a filter nothing here passes.
    var ingestFlowBlocker: String? {
        guard let rules = ingestRules else { return nil }
        if ingestFilter != nil, contentLoaded, filteredUnits.passing == 0 {
            return String(localized: "El filtro de «\(rules.title)» no deja pasar nada de esta fuente: cambia de flujo o elige archivos a mano")
        }
        guard rules.waitsForWork else { return nil }
        if noWork { return String(localized: "«\(rules.title)» siempre copia para editar: elige qué copiar o cambia de flujo") }
        let disk = volumes.first { $0["id"].string == work }
        if disk?["online"].bool == true { return nil }
        return String(localized: "«\(rules.title)» espera el disco de edición: conecta \(disk?["name"].string ?? String(localized: "el disco"))")
    }

    func chooseIngestFlow(_ id: String) {
        guard !ingestLocked, id != ingestFlowID else { return }
        ingestFlowOverride = id
        invalidatePlan()
        syncIngestFlow()
    }

    /// Prepares the controls for the flow in use, once per source, flow and revision, so nothing the person changes
    /// afterwards is written over.
    func syncIngestFlow() {
        loadRecipe()
        guard !source.isEmpty, !ingestLocked, let rules = ingestRules else { return }
        let key = [source, rules.id, String(rules.revision)].joined(separator: "|")
        guard key != ingestFlowApplied else { return }
        undoIngestFlow()
        ingestFlowApplied = key
        guard rules.isVariant else { return }
        var before = IngestBeforeFlow(archive: archive, work: work, copy: copyChoiceOverride, cleanup: cleanup, deferWork: deferWork)
        // A disk this Mac does not have registered leaves the usual one.
        if let disk = rules.archive, volume(disk) != nil { archive = disk }
        if let disk = rules.work, volume(disk) != nil { work = disk }
        if !rules.copiesForEditing { copyChoice = "none" }
        // A folder already on the editing disk and the Handycam keep their own way.
        else if let start = rules.editingStart, sourceWorkVolume == nil, !isHandycamArchiveOnly { copyChoice = start }
        // It only takes the cleanup away: a flow never turns one on.
        if !rules.cleansCard || rules.cleanStart == false { cleanup = false }
        for (key, value) in rules.defaults {
            guard let field = Self.flowText[key], key != "project" || self[keyPath: field].isEmpty else { continue }
            before.texts[key] = (self[keyPath: field], value)
            self[keyPath: field] = value
        }
        ingestBeforeFlow = before
    }
    private static let flowText: [String: ReferenceWritableKeyPath<Model, String>] =
        ["project": \.project, "profile": \.profile, "country": \.country, "city": \.city]

    private func undoIngestFlow() {
        guard let before = ingestBeforeFlow else { return }
        ingestBeforeFlow = nil
        archive = before.archive; work = before.work; copyChoiceOverride = before.copy
        cleanup = before.cleanup; deferWork = before.deferWork
        for (key, text) in before.texts {
            guard let field = Self.flowText[key], self[keyPath: field] == text.set else { continue }
            self[keyPath: field] = text.before
        }
    }
    /// Another source: the variant's disks and texts do not go with it.
    func leaveIngestFlow(keepingChoice: Bool = false) {
        undoIngestFlow()
        if !keepingChoice { ingestFlowOverride = nil }
        ingestFlowApplied = ""
    }

    /// A parked source comes back with its own choices, already prepared.
    func resumeIngestFlow(_ flow: String?, before: IngestBeforeFlow?) {
        ingestFlowOverride = flow; ingestBeforeFlow = before
        guard let rules = ingestRules else { return }
        ingestFlowApplied = [source, rules.id, String(rules.revision)].joined(separator: "|")
    }
    /// The disks to remember for next time: never the ones only this variant uses.
    var usualDisks: [String: JSONValue] {
        ["archive": .string(ingestBeforeFlow?.archive ?? archive), "work": .string(ingestBeforeFlow?.work ?? work)]
    }
}

/// Which flow this backup goes through, and where to see it.
struct IngestFlowRow: View {
    @Bindable var model: Model
    var body: some View {
        let choices = model.ingestFlowChoices
        if !choices.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Nu9veSectionHeader("Flujo")
                HStack(spacing: 10) {
                    SkinSelect(title: "", selection: Binding { model.ingestFlowID } set: { model.chooseIngestFlow($0) },
                               options: choices.map { (id: $0.id, label: $0.isVariant ? $0.title : Model.recipeText($0.title)) })
                        .accessibilityLabel(Text("Flujo"))
                    Button("Ver el flujo") { model.flowSelection = model.ingestFlowID; model.route = .flows }.buttonStyle(.link)
                }
            }
        }
    }
}
