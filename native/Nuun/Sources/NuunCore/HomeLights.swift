import Foundation
import Observation
import Nu9veLights

/// Casa / luces on Inicio (docs/features/home-lights.md): cards by room or fixture and a gallery of presets, all through
/// the suite agent (nu9ve-lights-v1). nüün never talks to a bridge: without the agent, `lights_v1`, the network or a
/// bridge there is nothing to show and Inicio stays as it was (§0 and §8 of the contract).
///
/// The pure part: what the cards and the gallery show, events applied to the inventory, a look taken from what the
/// lights show now, and the suite layer's document edited without losing what nüün does not know.
public enum HomeLights {
    /// The app id nüün asks its view of looks with (`lights_looks`, §5).
    public static let app = "nuun"

    // MARK: cards

    /// A room, zone or suite group, or a fixture that is in none.
    public struct Card: Identifiable, Equatable, Sendable {
        public enum Kind: Sendable, Equatable { case group, fixture }
        public var id: String
        public var kind: Kind
        public var title: String
        public var members: [String]
        /// Some member is on.
        public var on: Bool
        /// The mean brightness of the members that are on, 0–100.
        public var brightness: Double?
        /// `#rrggbb` of the first member that is on; `nil` when all are off.
        public var preview: String?
        /// Some member answers.
        public var reachable: Bool
        /// Something can be sent: a member that answers and is not read-only (KLAP, §10).
        public var writable: Bool
        public var dimmable: Bool
        /// Every member is read-only (`writable: false`, §2): dimmed, without controls.
        public var readOnly: Bool = false
    }

    /// Groups first (in the agent's order, only with members it knows), then the fixtures that are in no group.
    public static func cards(_ inventory: LightsInventory) -> [Card] {
        var grouped = Set<String>()
        var out: [Card] = []
        for group in inventory.groups {
            let members = group.members.compactMap(inventory.fixture)
            guard !members.isEmpty else { continue }
            grouped.formUnion(members.map(\.id))
            out.append(card(id: group.id, kind: .group, title: group.name, members: members))
        }
        for fixture in inventory.fixtures where !grouped.contains(fixture.id) {
            out.append(card(id: fixture.id, kind: .fixture, title: fixture.name, members: [fixture]))
        }
        return out
    }

    /// Cards paint what each fixture shows with what is on its way (`shown`, §8): `state` alone is only what the
    /// device confirmed.
    static func card(id: String, kind: Card.Kind, title: String, members: [LightsFixture]) -> Card {
        let lit = members.filter { $0.shown.on == true }
        let levels = lit.compactMap(\.shown.brightness)
        return Card(id: id, kind: kind, title: title, members: members.map(\.id), on: !lit.isEmpty,
                    brightness: levels.isEmpty ? nil : levels.reduce(0, +) / Double(levels.count),
                    preview: lit.lazy.compactMap(shownPreview).first,
                    reachable: members.contains(where: \.reachable),
                    writable: members.contains(where: isWritable),
                    dimmable: members.contains { $0.capabilities.contains("brightness") },
                    readOnly: members.allSatisfy(isReadOnly))
    }

    /// Something can be sent to it now: it answers and the agent can write it (`writable`, §2; KLAP before 0.5.3).
    public static func isWritable(_ fixture: LightsFixture) -> Bool { fixture.reachable && !isReadOnly(fixture) }

    /// The agent cannot write it now: shown dimmed and without controls, with `readOnlyText`.
    public static func isReadOnly(_ fixture: LightsFixture) -> Bool { fixture.writable == false || fixture.needsKlap == true }

    /// Why it is read-only, in the agent's words (`read_only.message`); nil when it says nothing.
    public static func readOnlyText(_ fixture: LightsFixture) -> String? {
        guard isReadOnly(fixture), let message = fixture.readOnly?.message, !message.isEmpty else { return nil }
        return message
    }

    /// The color of `shown`: the agent's preview while nothing is on its way, else computed from what is expected.
    public static func shownPreview(_ fixture: LightsFixture) -> String? {
        fixture.expected == nil ? fixture.preview : preview(fixture.shown, capabilities: fixture.capabilities)
    }

    // MARK: presets

    /// One tap in the gallery: a look of nüün's view or a scene of a bridge (`hue:scene:…`).
    public struct Preset: Identifiable, Equatable, Sendable {
        public enum Source: Sendable, Equatable { case look(String), scene(String) }
        public var source: Source
        public var title: String
        /// The room of a scene; nil for a look.
        public var detail: String?
        public var color: String?
        public var active: Bool
        /// A look of the suite layer: nüün edits that one (decision of 2026-11-29, lights-next §2.6).
        public var editable: Bool
        public var id: String {
            switch source {
            case .look(let id): "look:" + id
            case .scene(let id): id
            }
        }
    }

    /// The looks in the order the view gives (favorites first), then the bridge scenes by room and name.
    /// `applied` is the last look nüün put, which the agent does not report as active.
    public static func presets(_ inventory: LightsInventory, view: LightsView?, applied: String? = nil) -> [Preset] {
        let names = Dictionary(inventory.groups.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let looks = (view?.ordered ?? []).map { look in
            let scene = look.scene.flatMap { id in inventory.scenes.first { $0.id == id } }
            return Preset(source: .look(look.id), title: look.title, detail: scene?.group.flatMap { names[$0] },
                          color: look.color ?? scene.flatMap { previewOf(scene: $0, inventory) },
                          active: applied == "look:" + look.id || scene?.active == true, editable: look.layer == "suite")
        }
        let scenes = inventory.scenes.sorted {
            let a = names[$0.group ?? ""] ?? "", b = names[$1.group ?? ""] ?? ""
            if a != b { return a.localizedStandardCompare(b) == .orderedAscending }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }.map { scene in
            Preset(source: .scene(scene.id), title: scene.name, detail: scene.group.flatMap { names[$0] },
                   color: previewOf(scene: scene, inventory), active: scene.active || applied == scene.id, editable: false)
        }
        return looks + scenes
    }

    /// A scene does not say its colors: the room's current preview while it is the active one, else none.
    static func previewOf(scene: LightsScene, _ inventory: LightsInventory) -> String? {
        guard scene.active, let group = scene.group, let g = inventory.groups.first(where: { $0.id == group }) else { return nil }
        return g.members.compactMap(inventory.fixture).lazy.compactMap(\.preview).first
    }

    // MARK: events

    /// `state` events change the fixture (only the fields that came; color and temperature are one mode, §3) and its
    /// preview, computed here until the agent's next inventory; `look` with a scene marks it active.
    /// Since agent 0.5.3 (§8): a `state` with `expected: true` is what was sent and goes to `expected`, never to
    /// `state`; a read (`state` without it) wins and drops what was expected; `failed` drops it too.
    public static func apply(_ events: [LightsEvent], to inventory: LightsInventory) -> LightsInventory {
        var out = inventory
        for event in events {
            out.revision = max(out.revision, event.seq)
            switch event.type {
            case "state":
                guard let id = event.fixture, let i = out.fixtures.firstIndex(where: { $0.id == id }) else { continue }
                if event.expected == true {
                    if let s = event.state { out.fixtures[i].expected = merge(s, into: out.fixtures[i].expected ?? LightState()) }
                } else {
                    if let s = event.state {
                        let state = merge(s, into: out.fixtures[i].state)
                        out.fixtures[i].state = state
                        out.fixtures[i].preview = preview(state, capabilities: out.fixtures[i].capabilities)
                    }
                    out.fixtures[i].expected = nil
                }
                if let r = event.reachable { out.fixtures[i].reachable = r }
            case "failed":
                guard let target = event.target ?? event.fixture else { continue }
                let ids = Set(out.groups.first { $0.id == target }?.members ?? [target])
                for i in out.fixtures.indices where ids.contains(out.fixtures[i].id) { out.fixtures[i].expected = nil }
            case "look":
                guard let scene = event.scene else { continue }
                let group = out.scenes.first { $0.id == scene }?.group
                for j in out.scenes.indices where out.scenes[j].group == group { out.scenes[j].active = out.scenes[j].id == scene }
            case "bridge":
                guard let id = event.bridge, let state = event.bridgeState, let i = out.bridges.firstIndex(where: { $0.id == id }) else { continue }
                out.bridges[i].state = state
            default: continue
            }
        }
        return out
    }

    /// Only the fields that came; color and temperature are one mode (§3).
    static func merge(_ s: LightState, into base: LightState) -> LightState {
        var state = base
        if let on = s.on { state.on = on }
        if let b = s.brightness { state.brightness = b }
        if let xy = s.xy { state.xy = xy; state.mirek = nil }
        if let m = s.mirek { state.mirek = m; state.xy = nil }
        return state
    }

    /// A command the agent could not send (`failed`, §8) in the person's words: whose, and why.
    public static func failure(_ event: LightsEvent, in inventory: LightsInventory?) -> LightsError? {
        guard event.type == "failed" else { return nil }
        let target = event.target ?? event.fixture ?? ""
        let name = inventory?.fixture(target)?.name ?? inventory?.groups.first { $0.id == target }?.name ?? target
        return LightsError(code: event.code ?? "failed", message: name)
    }

    // MARK: colors

    /// The approximate color of a state, as `#rrggbb`; nil when off. A switch or a white light without temperature is warm white.
    public static func preview(_ state: LightState, capabilities: [String]) -> String? {
        guard state.on == true else { return nil }
        if let xy = state.xy, xy.count == 2 { return hex(rgb(x: xy[0], y: xy[1])) }
        if let m = state.mirek { return hex(rgb(mirek: m)) }
        return capabilities.contains("switch") && !capabilities.contains("brightness") ? "#ffd68a" : "#ffe2b5"
    }

    public static func hex(_ c: (Double, Double, Double)) -> String {
        func b(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", b(c.0), b(c.1), b(c.2))
    }

    public static func rgb(hex: String?) -> (Double, Double, Double)? {
        guard let hex, hex.count == 7, hex.first == "#", let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return (Double(v >> 16 & 0xff) / 255, Double(v >> 8 & 0xff) / 255, Double(v & 0xff) / 255)
    }

    /// sRGB (0–1) to CIE xy with the wide gamut matrix Hue documents; black gives the white point.
    public static func xy(red: Double, green: Double, blue: Double) -> [Double] {
        func linear(_ c: Double) -> Double { c > 0.04045 ? pow((c + 0.055) / 1.055, 2.4) : c / 12.92 }
        let r = linear(red), g = linear(green), b = linear(blue)
        let x = r * 0.664511 + g * 0.154324 + b * 0.162028
        let y = r * 0.283881 + g * 0.668433 + b * 0.047685
        let z = r * 0.000088 + g * 0.072310 + b * 0.986039
        let sum = x + y + z
        guard sum > 0 else { return [0.3127, 0.3290] }
        return [((x / sum) * 10_000).rounded() / 10_000, ((y / sum) * 10_000).rounded() / 10_000]
    }

    /// Match nu9ve-lights' preview when a state event arrives instead of the full inventory.
    public static func rgb(x: Double, y: Double) -> (Double, Double, Double) {
        guard y > 0 else { return (1, 1, 1) }
        let X = x / y, Z = (1 - x - y) / y
        let red = max(0, 3.2406 * X - 1.5372 - 0.4986 * Z)
        let green = max(0, -0.9689 * X + 1.8758 + 0.0415 * Z)
        let blue = max(0, 0.0557 * X - 0.2040 + 1.0570 * Z)
        let top = max(red, green, blue, Double.ulpOfOne)
        func gamma(_ channel: Double) -> Double {
            let value = channel / top
            return value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
        }
        return (gamma(red), gamma(green), gamma(blue))
    }

    /// A white temperature (mirek, 153–500) to sRGB, by the usual black body fit.
    public static func rgb(mirek: Int) -> (Double, Double, Double) {
        let t = 1_000_000 / Double(min(500, max(153, mirek))) / 100
        let r = t <= 66 ? 1 : min(1, max(0, 329.698727446 * pow(t - 60, -0.1332047592) / 255))
        let g = t <= 66 ? min(1, max(0, (99.4708025861 * log(t) - 161.1195681661) / 255))
            : min(1, max(0, 288.1221695283 * pow(t - 60, -0.0755148492) / 255))
        let b = t >= 66 ? 1 : (t <= 19 ? 0 : min(1, max(0, (138.5177312231 * log(t - 10) - 305.0447927307) / 255)))
        return (r, g, b)
    }

    // MARK: looks and the suite layer

    /// What each fixture shows now, as the `states` of a look (§4): only what it can, off is only off, and never color
    /// and temperature together. Fixtures without a known state (KLAP, never read) are left out.
    public static func capture(_ inventory: LightsInventory, fixtures ids: [String]) -> [[String: Any]] {
        ids.compactMap(inventory.fixture).compactMap { f in
            guard !isReadOnly(f), let on = f.state.on else { return nil }
            var state: [String: Any] = ["on": on]
            if on {
                if let b = f.state.brightness, f.capabilities.contains("brightness") { state["brightness"] = (b * 10).rounded() / 10 }
                if let xy = f.state.xy, f.capabilities.contains("color") { state["xy"] = xy }
                else if let m = f.state.mirek, f.capabilities.contains("temperature") { state["mirek"] = m }
            }
            return ["target": f.id, "state": state]
        }
    }

    /// A look id from a title (`^[a-z0-9][a-z0-9-]{0,47}$`, §1), different from the ones taken.
    public static func lookID(title: String, taken: Set<String>) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var slug = ""
        for scalar in folded.unicodeScalars {
            if ("a"..."z").contains(Character(scalar)) || ("0"..."9").contains(Character(scalar)) { slug.unicodeScalars.append(scalar) }
            else if !slug.isEmpty, slug.last != "-" { slug.append("-") }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        slug = String(slug.prefix(40))
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = "look" }
        var candidate = slug, n = 2
        while taken.contains(candidate) { candidate = "\(slug)-\(n)"; n += 1 }
        return candidate
    }

    public static var emptySuite: [String: Any] { ["contract": "nu9ve-lights/1", "layer": "suite", "looks": [Any]()] }

    /// The suite file as the agent gave it (or a new one), with `look` in place of the one with its id, or at the end.
    /// Transitions, groups and any field nüün does not know stay as they were.
    public static func upsert(look: [String: Any], in document: [String: Any]?) -> [String: Any] {
        var doc = document ?? emptySuite
        var looks = doc["looks"] as? [[String: Any]] ?? []
        if let i = looks.firstIndex(where: { $0["id"] as? String == look["id"] as? String }) { looks[i] = look } else { looks.append(look) }
        doc["looks"] = looks
        return doc
    }

    public static func remove(look id: String, from document: [String: Any]) -> [String: Any] {
        var doc = document
        doc["looks"] = (doc["looks"] as? [[String: Any]] ?? []).filter { $0["id"] as? String != id }
        return doc
    }

    public static func look(_ id: String, in document: [String: Any]?) -> [String: Any]? {
        (document?["looks"] as? [[String: Any]])?.first { $0["id"] as? String == id }
    }
}

/// What nüün shows of the lights and what it asks the agent, for Inicio's section. Follows the agent with
/// `LightsClient.watch()` only while Inicio is on screen (the view's `.task`), so nothing runs when it is not.
@MainActor @Observable
public final class HomeLightsStore {
    public private(set) var inventory: LightsInventory?
    public private(set) var view: LightsView?
    private var controllerSuiteLooks: [HomeLightPads.Look] = []
    private var controllerAppLooks: [HomeLightPads.Look] = []
    /// The last preset nüün applied (`Preset.id`).
    public private(set) var applied: String?
    /// The last error the agent gave, for one line under the section.
    public var error: LightsError?
    /// What the last command did not touch, each with the agent's reason and message (§8): shown as it is, never as
    /// changed. Cleared by the next command.
    public private(set) var skipped: [LightsSkip] = []
    /// The bridge whose pairing waits for its button to be pressed (`link_button`): nüün retries meanwhile.
    public private(set) var pairing: String?
    public private(set) var busy = false
    @ObservationIgnored let client: LightsClient?

    public init(client: LightsClient? = HomeLightsStore.defaultClient()) { self.client = client }

    /// The agent of the engine environment (in the sandbox, its QA agent). A QA run of the app (`--qa-…`) without its
    /// own `NU9VE_ENGINES_DIR` shows no lights: its captures never show this Mac's lights.
    nonisolated public static func defaultClient(arguments: [String] = ProcessInfo.processInfo.arguments,
                                     environment: [String: String] = EngineEnvironment.values) -> LightsClient? {
        if arguments.contains("--qa-screens") { return nil }
        if arguments.contains(where: { $0.hasPrefix("--qa-") }) && environment["NU9VE_ENGINES_DIR"] == nil { return nil }
        return LightsClient.enginesFolder(environment: environment).map { LightsClient(engines: $0) }
    }

    #if DEBUG
    /// Catalog capture: a fixed inventory and looks. Without a client nothing replaces them and no light is touched.
    public func show(_ inventory: LightsInventory?, view: LightsView?) { self.inventory = inventory; self.view = view }
    #endif

    /// The section appears only with an agent that serves lights and at least one fixture (contract §0).
    public var isVisible: Bool { inventory.map { !$0.fixtures.isEmpty } ?? false }
    public var cards: [HomeLights.Card] { inventory.map(HomeLights.cards) ?? [] }
    public var presets: [HomeLights.Preset] { inventory.map { HomeLights.presets($0, view: view, applied: applied) } ?? [] }
    public var transitions: [LightsTransitionInfo] { view?.transitions ?? [] }
    public var controllerTargets: [HomeLightPads.Target] {
        guard let inventory else { return [] }
        return HomeLightPads.targets(inventory, view: view, suite: controllerSuiteLooks, app: controllerAppLooks)
    }

    private var roomFixtures: [LightsFixture] {
        (inventory?.fixtures ?? []).filter { HomeLights.isWritable($0) && !$0.capabilities.contains("switch") }
    }

    public var controllerRoomLevelsAvailable: Bool { !roomFixtures.isEmpty }

    public var favoritePresets: [HomeLights.Preset] {
        let available = presets
        return (view?.favorites ?? []).compactMap { id in available.first { $0.source == .look(id) } }
    }

    public var controllerRoomPresets: [HomeLights.Preset] { favoritePresets }

    /// Scene look wrappers are represented by their native scene in the catalog.
    public var sceneCatalog: [HomeLights.Preset] {
        let available = presets
        return available.filter { preset in
            guard case .look(let id) = preset.source, let look = view?.look(id),
                  look.layer == "app", let scene = look.scene else { return true }
            return !available.contains { $0.id == scene }
        }
    }

    public func isFavorite(_ preset: HomeLights.Preset) -> Bool {
        switch preset.source {
        case .look(let id): return view?.favorites.contains(id) == true
        case .scene(let scene): return (view?.favorites ?? []).contains { view?.look($0)?.scene == scene }
        }
    }

    public func toggleFavorite(_ preset: HomeLights.Preset) async {
        guard !busy, let client else { return }
        busy = true; defer { busy = false }
        let layer = LightsLayer.app(HomeLights.app)
        do {
            let response = try await client.library(layer)
            if let problem = response.problem {
                error = LightsError(code: "invalid_library", message: problem)
                return
            }
            var doc: [String: Any] = ["contract": "nu9ve-lights/1", "layer": "app", "app": HomeLights.app, "looks": [Any]()]
            if let bytes = response.document {
                guard let decoded = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { return }
                doc = decoded
            }
            var selection = doc["selection"] as? [String: Any] ?? [:]
            var favorites = selection["favorites"] as? [String] ?? []
            let id: String
            switch preset.source {
            case .look(let look): id = look
            case .scene(let scene):
                let looks = doc["looks"] as? [[String: Any]] ?? []
                if let existing = favorites.first(where: { view?.look($0)?.scene == scene })
                    ?? looks.first(where: { $0["scene"] as? String == scene })?["id"] as? String {
                    id = existing
                } else {
                    let taken = Set((view?.ordered ?? []).map(\.id) + looks.compactMap { $0["id"] as? String })
                    id = HomeLights.lookID(title: "Escena " + preset.title, taken: taken)
                    doc = HomeLights.upsert(look: ["id": id, "title": String(preset.title.prefix(80)), "scene": scene], in: doc)
                }
            }
            if favorites.contains(id) { favorites.removeAll { $0 == id } }
            else { favorites.append(id) }
            selection["favorites"] = favorites
            doc["selection"] = selection
            _ = await write(doc, client, layer: layer)
        } catch {
            self.error = error as? LightsError ?? LightsError(code: "invalid_library", message: "\(error)")
        }
    }

    /// A skip in the person's words: the target's name and the agent's message, else its reason.
    public func skipText(_ skip: LightsSkip) -> (name: String, message: String?) {
        let name = inventory?.fixture(skip.target)?.name ?? inventory?.groups.first { $0.id == skip.target }?.name ?? skip.target
        return (name, skip.message.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Follows the agent until the calling task is cancelled. Without the agent it looks again every `retry`, reading
    /// only its registry record; never a bridge.
    public func follow(retry: Duration = .seconds(20)) async {
        guard let client else { return }
        for await update in client.watch(retry: retry) {
            switch update {
            case .inventory(let inventory):
                self.inventory = inventory
                await loadLooks()
            case .events(let events):
                // A command that could not be sent (`failed`, `rejected` when the device said no) is warned about;
                // its expected state goes away with it.
                if let failure = events.lazy.compactMap({ HomeLights.failure($0, in: self.inventory) }).last { error = failure }
                if let inventory { self.inventory = HomeLights.apply(events, to: inventory) }
            case .unavailable:
                inventory = nil; view = nil
            }
        }
    }

    /// Reads the inventory and the looks once (tests and «Actualizar»).
    public func reload() async {
        guard let client else { return }
        do { inventory = try await client.inventory(); await loadLooks() }
        catch { inventory = nil; view = nil }
    }

    func loadLooks() async {
        guard let client else { return }
        async let suite = controllerLooks(client, layer: .suite)
        async let app = controllerLooks(client, layer: .app(HomeLights.app))
        view = try? await client.looks(app: HomeLights.app)
        controllerSuiteLooks = await suite
        controllerAppLooks = await app
    }

    private func controllerLooks(_ client: LightsClient, layer: LightsLayer) async -> [HomeLightPads.Look] {
        struct Document: Decodable { let looks: [HomeLightPads.Look] }
        guard let response = try? await client.library(layer), response.problem == nil, let data = response.document,
              let document = try? JSONDecoder().decode(Document.self, from: data) else { return [] }
        return document.looks
    }

    /// The controller sends only a command still offered for this exact fixture or group.
    public func applyController(_ command: HomeLightPads.Command, target: String?) async {
        guard !busy else { return }
        switch command {
        case .all(let level):
            guard HomeLightPads.levels.contains(level) else { return }
            await applyRoom(level: Double(level), mirek: nil)
        case .room(let scene):
            await applyRoom(level: scene.level, mirek: scene.mirek)
        case .look(let id):
            guard let preset = controllerRoomPresets.first(where: { $0.source == .look(id) }) else { return }
            await apply(preset)
        case .state, .scene:
            guard let target, controllerTargets.first(where: { $0.id == target })?.choices.contains(where: { $0.command == command }) == true
            else { return }
            await act { client in
                switch command {
                case .state(let state, let transition):
                    try await client.set(target, state, app: HomeLights.app, transition: transition.map(LightsTransition.id))
                case .scene(let scene): try await client.recall(scene: scene, app: HomeLights.app)
                case .all, .room, .look: preconditionFailure("Expected a fixture or group command")
                }
            }
            applied = nil
        }
    }

    /// One Home action, fanned out through the agent so different bridges can work in parallel.
    private func applyRoom(level: Double, mirek: Int?) async {
        guard let client else { return }
        let commands = roomFixtures.compactMap { fixture -> (String, LightState)? in
            let capabilities = Set(fixture.capabilities)
            let canSwitch = capabilities.contains("on")
            if level == 0 { return canSwitch ? (fixture.id, LightState(on: false)) : nil }
            var state = LightState(on: canSwitch ? true : nil)
            if capabilities.contains("brightness") { state.brightness = level }
            if let mirek {
                if capabilities.contains("temperature") { state.mirek = mirek }
                else if capabilities.contains("color") {
                    let (r, g, b) = HomeLights.rgb(mirek: mirek)
                    state.xy = HomeLights.xy(red: r, green: g, blue: b)
                }
            }
            return state == LightState() ? nil : (fixture.id, state)
        }
        guard !commands.isEmpty else { return }
        applied = nil
        error = nil
        skipped = []
        busy = true
        defer { busy = false }
        await withTaskGroup(of: Result<LightsResult, LightsError>.self) { group in
            var pending = commands.makeIterator()
            func submit() {
                guard let (id, state) = pending.next() else { return }
                group.addTask {
                    do { return .success(try await client.set(id, state, app: HomeLights.app)) }
                    catch let failure as LightsError { return .failure(failure) }
                    catch { return .failure(LightsError(code: "invalid_response", message: "\(error)")) }
                }
            }
            for _ in 0..<min(8, commands.count) { submit() }
            for await reply in group {
                switch reply {
                case .success(let result): skipped += result.skipped
                case .failure(let failure): if error == nil { error = failure }
                }
                submit()
            }
        }
    }

    // MARK: acting (§8)

    public func apply(_ preset: HomeLights.Preset) async {
        await act {
            switch preset.source {
            case .look(let id): try await $0.setLook(id, app: HomeLights.app)
            case .scene(let id): try await $0.recall(scene: id, app: HomeLights.app)
            }
        }
        if error == nil && skipped.isEmpty { applied = preset.id }
    }

    /// A card or a fixture on or off: only `on`, so apagar es sólo apagar (§3).
    public func toggle(_ target: String, on: Bool) async {
        await set(target, LightState(on: on))
    }

    /// Brightness turns a light on, as the person expects from a slider (§3: brightness alone does not).
    public func brightness(_ target: String, _ value: Double) async {
        await set(target, LightState(on: true, brightness: (min(100, max(0, value)) * 10).rounded() / 10))
    }

    public func color(_ target: String, red: Double, green: Double, blue: Double) async {
        await set(target, LightState(xy: HomeLights.xy(red: red, green: green, blue: blue)))
    }

    public func temperature(_ target: String, mirek: Int) async {
        await set(target, LightState(mirek: min(500, max(153, mirek))))
    }

    func set(_ target: String, _ state: LightState) async {
        await act { try await $0.set(target, state, app: HomeLights.app) }
        applied = nil
    }

    /// Pairs a bridge the agent found. While it answers `link_button`, nüün says to press the bridge's button and asks
    /// again every `every`, up to `attempts` times (the bridge opens for 30 s after the press, §9).
    public func pair(_ bridge: String, attempts: Int = 20, every: Duration = .seconds(2)) async {
        guard let client, pairing == nil else { return }
        // Not `busy`: the other lights stay usable while it waits for the button.
        pairing = bridge
        defer { pairing = nil }
        error = nil
        for attempt in 1...max(1, attempts) {
            do {
                try await client.pair(bridge: bridge)
                error = nil
                await reload()
                return
            } catch let failure as LightsError where failure.code == "link_button" {
                if attempt == attempts { error = failure; return }
                try? await Task.sleep(for: every)
                if Task.isCancelled { return }
            } catch {
                self.error = error as? LightsError ?? LightsError(code: "invalid_response", message: "\(error)")
                return
            }
        }
    }

    private func act(_ body: (LightsClient) async throws -> LightsResult) async {
        guard let client else { return }
        busy = true; defer { busy = false }
        do {
            let result = try await body(client)
            skipped = result.skipped
            error = nil
        } catch {
            skipped = []
            self.error = error as? LightsError ?? LightsError(code: "invalid_response", message: "\(error)")
        }
    }

    // MARK: presets of the suite layer (§5): nüün writes the whole file through the agent

    /// The suite file, or an error when it is there but invalid: then nüün does not overwrite it.
    public func suiteDocument() async -> [String: Any]? {
        guard let client else { return nil }
        do {
            let (data, problem) = try await client.library(.suite)
            if let problem { error = LightsError(code: "invalid_library", message: problem); return nil }
            guard let data else { return HomeLights.emptySuite }
            return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        } catch { self.error = error as? LightsError; return nil }
    }

    /// The draft of a preset for the editor: a new one, or the look `id` of the suite layer as it is in its file.
    public func draft(editing id: String?) async -> PresetDraft? {
        guard let doc = await suiteDocument() else { return nil }
        let lit = inventory?.fixtures.filter { $0.state.on == true && !HomeLights.isReadOnly($0) }.map(\.id) ?? []
        guard let id else { return PresetDraft(id: nil, title: "", color: nil, transition: nil, fixtures: Set(lit), capture: true) }
        guard let look = HomeLights.look(id, in: doc) else { return nil }
        let targets = (look["states"] as? [[String: Any]] ?? []).compactMap { $0["target"] as? String }
        return PresetDraft(id: id, title: look["title"] as? String ?? id, color: look["color"] as? String,
                           transition: look["transition"] as? String, fixtures: Set(targets.filter { inventory?.fixture($0) != nil }),
                           capture: false, scene: look["scene"] as? String)
    }

    /// Saves a preset in the suite layer: with `capture`, its states are what the chosen fixtures show now.
    @discardableResult
    public func save(_ draft: PresetDraft) async -> Bool {
        guard let client, let inventory, var doc = await suiteDocument() else { return false }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let taken = Set((doc["looks"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
        let id = draft.id ?? HomeLights.lookID(title: title, taken: taken)
        var look = draft.id.flatMap { HomeLights.look($0, in: doc) } ?? [:]
        look["id"] = id
        look["title"] = String(title.prefix(80))
        if let c = draft.color, HomeLights.rgb(hex: c) != nil { look["color"] = c } else { look.removeValue(forKey: "color") }
        if let t = draft.transition { look["transition"] = t } else { look.removeValue(forKey: "transition") }
        if draft.capture || look["states"] == nil && look["scene"] == nil {
            let order = inventory.fixtures.map(\.id).filter(draft.fixtures.contains)
            let states = HomeLights.capture(inventory, fixtures: order)
            guard !states.isEmpty else { error = LightsError(code: "empty_state", message: ""); return false }
            look["states"] = states
            look.removeValue(forKey: "scene")
        }
        doc = HomeLights.upsert(look: look, in: doc)
        return await write(doc, client)
    }

    @discardableResult
    public func delete(look id: String) async -> Bool {
        guard let client, let doc = await suiteDocument() else { return false }
        if applied == "look:" + id { applied = nil }
        return await write(HomeLights.remove(look: id, from: doc), client)
    }

    private func write(_ doc: [String: Any], _ client: LightsClient, layer: LightsLayer = .suite) async -> Bool {
        busy = true; defer { busy = false }
        do {
            let data = try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys])
            try await client.writeLibrary(layer, document: data)
            error = nil
            await loadLooks()
            return true
        } catch { self.error = error as? LightsError ?? LightsError(code: "invalid_params", message: "\(error)"); return false }
    }
}

/// What the preset editor edits.
public struct PresetDraft: Equatable, Sendable {
    /// nil for a new look.
    public var id: String?
    public var title: String
    public var color: String?
    public var transition: String?
    public var fixtures: Set<String>
    /// Take the states from what the lights show now; always for a new look.
    public var capture: Bool
    /// A look that recalls a bridge scene keeps it unless `capture`.
    public var scene: String?
    public init(id: String?, title: String, color: String?, transition: String?, fixtures: Set<String>, capture: Bool, scene: String? = nil) {
        self.id = id; self.title = title; self.color = color; self.transition = transition
        self.fixtures = fixtures; self.capture = capture; self.scene = scene
    }
}
