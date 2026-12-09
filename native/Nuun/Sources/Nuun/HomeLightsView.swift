import AppKit
import NuMacShell
import SwiftUI
import Nu9veLights
import NuunCore

/// Casa / luces on Inicio, the way «Enlaces» is: compact in the quick column (a gallery of presets and a few cards),
/// whole and configurable when expanded. Everything goes through the suite agent (`HomeLightsStore`); without lights
/// the section is not there at all. Design: docs/features/home-lights.md.
struct HomeLightsSection: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var store: HomeLightsStore
    @Binding var expanded: Bool
    var padPanel = HomeLightPads.Panel()
    @State private var showCatalog = false
    @State private var editorSession: LightPresetEditorSession?
    @State private var showAllCards = false
    private let compactCards = 4

    var body: some View {
        if store.isVisible || expanded {
            VStack(alignment: .leading, spacing: expanded ? 12 : 8) {
                header
                if store.isVisible {
                    if !store.favoritePresets.isEmpty { gallery }
                    if expanded { full }
                    else {
                        compactGrid
                        if let title = padPanel.title {
                            Label(title, systemImage: "square.grid.3x3").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("No hay luces disponibles").foregroundStyle(.secondary)
                }
                if let error = store.error {
                    Text(lightsErrorText(error)).font(.caption).foregroundStyle(palette.warning).textSelection(.enabled).lineLimit(3)
                }
                skips
            }
            .frame(maxHeight: expanded ? .infinity : nil, alignment: .top)
            .modifier(Panel())
            .onChange(of: expanded) { _, open in if !open { editorSession = nil; showCatalog = false } }
        }
    }

    private var lit: Int { store.inventory?.fixtures.filter { $0.shown.on == true }.count ?? 0 }

    /// What the last command did not touch, as the agent says it (§8): never shown as changed.
    @ViewBuilder private var skips: some View {
        if !store.skipped.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(store.skipped.enumerated()), id: \.offset) { _, skip in
                    let text = store.skipText(skip)
                    Label {
                        Text(verbatim: text.name).fontWeight(.medium) + Text(verbatim: " · ")
                            + Text(text.message.map { String($0) } ?? skipReason(skip.reason))
                    } icon: { Image(systemName: "minus.circle") }
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var header: some View {
        HomeSectionHeader(symbol: "lightbulb.2", title: "Luces",
                          detail: Text(lit == 0 ? String(localized: "Todas apagadas") : String(localized: "\(lit) encendidas"))) {
            if store.busy { ProgressView().controlSize(.small) }
            if expanded {
                Button(showCatalog ? "Volver a focos" : "Configurar escenas", systemImage: "star") {
                    showCatalog.toggle()
                    editorSession = nil
                }
                SquareIconButton("Actualizar", systemImage: "arrow.clockwise") { Task { await store.reload() } }
                Button("Volver a Inicio", systemImage: "arrow.left") { expanded = false }
            } else {
                if store.inventory?.localNetworkRefused == true {
                    // §10.1: a refused local network hides the Kasa it has not met yet; say so outside the panel too.
                    Image(systemName: "network.slash").foregroundStyle(palette.warning)
                        .help("macOS no deja al agente usar la red local: Ajustes del Sistema → Privacidad y seguridad → Red local → nu9ve.")
                        .accessibilityLabel("Sin red local")
                }
                if !padPanel.buttons.isEmpty {
                    Image(systemName: "square.grid.3x3").foregroundStyle(.secondary)
                        .help("Launchpad activo").accessibilityLabel("Launchpad activo")
                }
                SquareIconButton("Ver luces", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
            }
        }
    }

    // MARK: presets

    /// One tap puts a scene of the bridge or a look of the suite; expanded, the suite's looks can be edited.
    private var gallery: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(store.favoritePresets) { preset in
                    PresetChip(preset: preset, editing: expanded && preset.editable && editorSession?.draft.id == lookID(preset)) {
                        Task { await store.apply(preset) }
                    } edit: {
                        guard expanded, preset.editable, let id = lookID(preset) else { return nil }
                        return { Task { await openEditor(for: id) } }
                    }
                    .disabled(store.busy)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.never)
    }

    private func lookID(_ preset: HomeLights.Preset) -> String? {
        if case .look(let id) = preset.source { return id }
        return nil
    }

    // MARK: compact

    private var compactGrid: some View {
        let cards = store.cards
        let shown = showAllCards ? cards : Array(cards.prefix(compactCards))
        return VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(shown) { card in
                    LightCardTile(card: card, pad: padPanel.buttons.first(where: { $0.targetID == card.id })?.control) { Task { await store.toggle(card.id, on: !card.on) } }
                        .disabled(!card.writable || store.busy)
                }
            }
            if cards.count > compactCards {
                Button(showAllCards ? String(localized: "Ver menos") : String(localized: "Ver las \(cards.count)")) { showAllCards.toggle() }
                    .buttonStyle(.link).font(.caption)
            }
        }
    }

    // MARK: expanded

    private var full: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                ScrollView { expandedContent }.frame(minWidth: editorSession == nil ? 320 : 470, maxWidth: .infinity, alignment: .leading)
                if editorSession != nil { ScrollView { editor }.frame(width: 300) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if editorSession != nil { editor }
                    expandedContent
                }
            }
        }
    }

    @ViewBuilder private var expandedContent: some View {
        if showCatalog && editorSession == nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionTitle("Escenas")
                    Spacer()
                    Button("Nuevo preset", systemImage: "plus") { Task { await openEditor(for: nil) } }
                }
                ForEach(store.sceneCatalog) { preset in
                    HStack(spacing: 8) {
                        PresetChip(preset: preset, editing: editorSession?.draft.id == lookID(preset)) {
                            Task { await store.apply(preset) }
                        } edit: {
                            guard preset.editable, let id = lookID(preset) else { return nil }
                            return { Task { await openEditor(for: id) } }
                        }
                        Spacer()
                        let favorite = store.isFavorite(preset)
                        Button {
                            Task { await store.toggleFavorite(preset) }
                        } label: {
                            Image(systemName: favorite ? "star.fill" : "star")
                        }
                        .help(favorite ? "Quitar de favoritos" : "Añadir a favoritos")
                        .accessibilityLabel(favorite ? "Quitar de favoritos" : "Añadir a favoritos")
                    }
                    .disabled(store.busy)
                }
            }
        } else {
            rooms
        }
    }

    @ViewBuilder private var rooms: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.inventory?.localNetworkRefused == true {
                Label("macOS no deja al agente usar la red local: Ajustes del Sistema → Privacidad y seguridad → Red local → nu9ve.",
                      systemImage: "network.slash")
                    .font(.caption).foregroundStyle(palette.warning).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(store.inventory?.bridges.filter { $0.state != "paired" } ?? [], id: \.id) { bridge in
                HStack(spacing: 6) {
                    Image(systemName: bridge.state == "needs_pairing" ? "link.badge.plus" : "wifi.exclamationmark").foregroundStyle(palette.warning)
                    Text(bridge.name ?? bridge.brand.capitalized).lineLimit(1)
                    Text(store.pairing == bridge.id ? String(localized: "Pulsa el botón del puente; nüün lo espera")
                         : bridge.state == "needs_pairing" ? String(localized: "Sin emparejar") : String(localized: "No contesta"))
                        .font(.caption).foregroundStyle(store.pairing == bridge.id ? palette.warning : .secondary)
                    Spacer()
                    if store.pairing == bridge.id { ProgressView().controlSize(.small) }
                    else if bridge.state == "needs_pairing" {
                        Button("Emparejar") { Task { await store.pair(bridge.id) } }.controlSize(.small).disabled(store.pairing != nil)
                            .help("Pulsa el botón del puente; nüün vuelve a intentar mientras tanto")
                    }
                }
                .font(.callout)
            }
            ForEach(store.cards) { card in
                VStack(alignment: .leading, spacing: 6) {
                    let single = card.kind == .fixture ? store.inventory?.fixture(card.id) : nil
                    LightControlRow(store: store, target: card.id, title: card.title, on: card.on, brightness: card.brightness,
                                    preview: card.preview, reachable: card.reachable, writable: card.writable,
                                    capabilities: single?.capabilities ?? (card.dimmable ? ["on", "brightness"] : ["on"]), prominent: true,
                                    readOnly: single.map(HomeLights.isReadOnly) ?? false,
                                    readOnlyText: single.flatMap(HomeLights.readOnlyText), mirek: single?.shown.mirek)
                    if card.kind == .group {
                        ForEach(card.members.compactMap { store.inventory?.fixture($0) }, id: \.id) { fixture in
                            LightControlRow(store: store, target: fixture.id, title: fixture.name, on: fixture.shown.on == true,
                                            brightness: fixture.shown.brightness, preview: HomeLights.shownPreview(fixture),
                                            reachable: fixture.reachable, writable: HomeLights.isWritable(fixture),
                                            capabilities: fixture.capabilities, readOnly: HomeLights.isReadOnly(fixture),
                                            readOnlyText: HomeLights.readOnlyText(fixture), mirek: fixture.shown.mirek)
                                .padding(.leading, 18)
                        }
                    }
                }
                .padding(8)
                .background(palette.surface.opacity(0.35), in: palette.control)
            }
        }
    }

    // MARK: editor

    private func openEditor(for id: String?) async {
        guard let draft = await store.draft(editing: id), expanded, editorSession?.isSaving != true else { return }
        editorSession = LightPresetEditorSession(draft: draft)
    }

    @ViewBuilder private var editor: some View {
        if let session = editorSession {
            @Bindable var session = session
            let d = session.draft
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(d.id == nil ? "Nuevo preset" : "Editar preset")
                Text("Se guarda como look de la suite: lo ven Stalker y las demás apps.").font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Nombre", text: $session.draft.title).textFieldStyle(.roundedBorder)
                HStack {
                    ColorPicker("Color del botón", selection: Binding(
                        get: { swatch(session.draft.color) ?? .gray },
                        set: { session.draft.color = hexOf($0) }), supportsOpacity: false)
                    if d.color != nil { Button("Sin color") { session.draft.color = nil }.buttonStyle(.link).font(.caption) }
                }
                Picker("Transición", selection: $session.draft.transition) {
                    Text("Por omisión").tag(String?.none)
                    ForEach(store.transitions, id: \.id) { t in Text(verbatim: t.title).tag(Optional(t.id)) }
                }
                if d.id != nil {
                    Toggle("Tomar lo que muestran las luces ahora", isOn: $session.draft.capture)
                    if d.scene != nil && !d.capture { Text("Recuerda una escena del puente.").font(.caption).foregroundStyle(.secondary) }
                }
                if d.capture || d.id == nil {
                    Text("Luces del preset").font(.caption.weight(.semibold))
                    Text("Ajusta las luces antes de guardar. Se guardará el estado confirmado de las que marques: encendido, brillo y color o temperatura según el foco.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(store.inventory?.fixtures.filter { !HomeLights.isReadOnly($0) && $0.state.on != nil } ?? [], id: \.id) { f in
                        Toggle(isOn: Binding(get: { session.draft.fixtures.contains(f.id) }, set: { on in
                            if on { session.draft.fixtures.insert(f.id) } else { session.draft.fixtures.remove(f.id) }
                        })) {
                            HStack(spacing: 6) {
                                Circle().fill(swatch(f.preview) ?? Color.secondary.opacity(0.25)).frame(width: 10, height: 10)
                                Text(verbatim: f.name).lineLimit(1)
                                Text(f.state.on == true ? String(localized: "encendida") : String(localized: "apagada"))
                                    .font(.caption2).foregroundStyle(.secondary)
                                if f.state.on == true, let level = f.state.brightness, f.capabilities.contains("brightness") {
                                    Text(level / 100, format: .percent.precision(.fractionLength(0...1)))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                    }
                }
                HStack {
                    Button("Cancelar") { editorSession = nil }
                    Spacer()
                    Button("Guardar") {
                        guard !session.isSaving else { return }
                        let submitted = session.draft
                        session.isSaving = true
                        Task {
                            let saved = await store.save(submitted)
                            session.isSaving = false
                            if saved, editorSession === session { editorSession = nil }
                        }
                    }
                    .buttonStyle(Nu9veButtonStyle(prominent: true))
                    .disabled(store.busy || d.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || ((d.capture || d.id == nil) && d.fixtures.isEmpty))
                }
                if let id = d.id {
                    Button("Quitar preset", role: .destructive) {
                        session.isSaving = true
                        Task {
                            let deleted = await store.delete(look: id)
                            session.isSaving = false
                            if deleted, editorSession === session { editorSession = nil }
                        }
                    }
                    .disabled(store.busy)
                }
            }
            .disabled(session.isSaving)
            .modifier(Panel())
        }
    }
}

// SwiftUI controls may read their bindings while the editor is being removed.
@MainActor @Observable
private final class LightPresetEditorSession {
    var draft: PresetDraft
    var isSaving = false

    init(draft: PresetDraft) { self.draft = draft }
}

// MARK: pieces

/// A chip of the gallery: its color, its name, the room of a scene; marked while it is the active one.
private struct PresetChip: View {
    @Environment(\.creatorPalette) private var palette
    let preset: HomeLights.Preset
    let editing: Bool
    let action: () -> Void
    let edit: () -> (() -> Void)?
    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 6) {
                    Circle().fill(swatch(preset.color) ?? palette.muted.opacity(0.35)).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(palette.line, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: preset.title).font(.callout.weight(.medium)).lineLimit(1)
                        Text(preset.detail.map { String(localized: "Escena · \($0)") }
                             ?? (preset.editable ? String(localized: "Look de la suite") : String(localized: "Look de nüün")))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 10).frame(height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let edit = edit() {
                Button(action: edit) { Image(systemName: "pencil").font(.caption).frame(width: 22, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Editar preset").accessibilityLabel("Editar preset")
            }
        }
        .background(preset.active ? palette.accentSoft : palette.surface.opacity(0.6), in: palette.control)
        .overlay(palette.control.stroke(editing ? palette.accentText : (preset.active ? palette.accentText.opacity(0.6) : palette.line), lineWidth: editing ? 2 : 1))
        .help(preset.active ? String(localized: "Activa ahora") : String(localized: "Poner"))
    }
}

/// A room or a fixture in the compact grid: a click turns it on or off.
private struct LightCardTile: View {
    @Environment(\.creatorPalette) private var palette
    let card: HomeLights.Card
    var pad: String? = nil
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(card.on ? (swatch(card.preview) ?? palette.warning) : palette.muted.opacity(0.18))
                    Image(systemName: card.kind == .group ? "square.split.2x2" : (card.on ? "lightbulb.fill" : "lightbulb"))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(card.on ? Color.black.opacity(0.65) : Color.secondary)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: card.title).font(.callout.weight(.medium)).lineLimit(1)
                    Text(status).font(.caption2).foregroundStyle(card.reachable ? Color.secondary : palette.warning).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let pad {
                    Text(pad.hasPrefix("pad-") ? pad.dropFirst(4).replacingOccurrences(of: "-", with: "·") : pad)
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 3)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                        .help("Pad del Launchpad")
                }
            }
            .padding(7).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(palette.surface.opacity(card.on ? 0.8 : 0.4), in: palette.control)
        .overlay(palette.control.stroke(palette.line, lineWidth: 1))
        .opacity(card.readOnly ? 0.5 : 1)
        .help(card.readOnly ? String(localized: "Sólo lectura") : card.on ? String(localized: "Apagar") : String(localized: "Encender"))
    }
    private var status: String {
        if card.readOnly { return String(localized: "Sólo lectura") }
        if !card.reachable { return String(localized: "No contesta") }
        guard card.on else { return String(localized: "Apagada") }
        if let b = card.brightness { return String(localized: "\(Int(b.rounded())) %") }
        return String(localized: "Encendida")
    }
}

/// One target with what it can do: on and off, brightness, color and white temperature. Sliders send when let go;
/// the color well waits a moment between changes. The agent merges what is still queued (§7).
private struct LightControlRow: View {
    @Environment(\.creatorPalette) private var palette
    let store: HomeLightsStore
    let target: String
    let title: String
    let on: Bool
    let brightness: Double?
    let preview: String?
    let reachable: Bool
    let writable: Bool
    let capabilities: [String]
    var prominent = false
    var readOnly = false
    /// Why the agent cannot write it (`read_only.message`, §2).
    var readOnlyText: String?
    var mirek: Int?
    @State private var level: Double = 0
    @State private var warmth: Double = 300
    @State private var pending: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(on ? (swatch(preview) ?? palette.warning) : palette.muted.opacity(0.2)).frame(width: 12, height: 12)
                .overlay(Circle().stroke(palette.line, lineWidth: 1))
            Text(verbatim: title).font(prominent ? .callout.weight(.semibold) : .callout).lineLimit(1).frame(minWidth: 70, alignment: .leading)
            if readOnly {
                // Dimmed and without controls: nothing sent to it would change it.
                Text(readOnlyText.map { String($0) } ?? String(localized: "Sólo lectura")).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(2).help(readOnlyText ?? "")
                Spacer(minLength: 4)
            } else {
                if !reachable { Text("No contesta").font(.caption2).foregroundStyle(palette.warning) }
                Spacer(minLength: 4)
                controls
            }
        }
        .opacity(readOnly ? 0.5 : 1)
        .disabled(!writable || readOnly)
        .onAppear { sync() }
        .onChange(of: brightness) { _, _ in sync() }
        .onChange(of: mirek) { _, _ in sync() }
        .onDisappear { pending?.cancel() }
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: 12) {
            if capabilities.contains("brightness") {
                VStack(alignment: .leading, spacing: 3) {
                    controlLabel(Text("Brillo"), value: Text("\(Int(level.rounded()))%"))
                    Slider(value: $level, in: 1...100) { editing in
                        if !editing { Task { await store.brightness(target, level) } }
                    }
                    .controlSize(.small)
                    .accessibilityLabel(Text("Brillo de \(title)"))
                }
                .frame(width: 110)
            }
            if capabilities.contains("temperature") {
                VStack(alignment: .leading, spacing: 3) {
                    controlLabel(Text("Temperatura"), value: Text("\(1_000_000 / Int(warmth.rounded())) K"))
                    Slider(value: $warmth, in: 153...500) { editing in
                        if !editing { Task { await store.temperature(target, mirek: Int(warmth.rounded())) } }
                    }
                    .controlSize(.small)
                    .help("Temperatura: fría a cálida")
                    .accessibilityLabel(Text("Temperatura de \(title)"))
                }
                .frame(width: 120)
            }
            if capabilities.contains("color") {
                VStack(alignment: .leading, spacing: 3) {
                    controlLabel(Text("Color"))
                    ColorPicker("Color", selection: Binding(get: { swatch(preview) ?? .white }, set: { color in
                        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                        let (r, g, b) = (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
                        pending?.cancel()
                        pending = Task {
                            try? await Task.sleep(for: .milliseconds(150))
                            guard !Task.isCancelled else { return }
                            await store.color(target, red: r, green: g, blue: b)
                        }
                    }), supportsOpacity: false).labelsHidden().frame(width: 36)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                controlLabel(Text("Encendido"))
                Toggle("Encendida", isOn: Binding(get: { on }, set: { value in Task { await store.toggle(target, on: value) } }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
            }
        }
    }

    private func controlLabel(_ title: Text, value: Text? = nil) -> some View {
        HStack(spacing: 4) {
            title
            if let value { Spacer(minLength: 0); value.monospacedDigit() }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func sync() {
        level = brightness ?? 100
        if let mirek { warmth = Double(mirek) }
    }
}

func swatch(_ hex: String?) -> Color? {
    HomeLights.rgb(hex: hex).map { Color(.sRGB, red: $0.0, green: $0.1, blue: $0.2, opacity: 1) }
}

private func hexOf(_ color: Color) -> String? {
    guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
    return HomeLights.hex((Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)))
}

/// A skip without a message from the agent (§8).
func skipReason(_ reason: String) -> String {
    switch reason {
    case "not_found": String(localized: "Ya no está; no se cambió.")
    case "unsupported": String(localized: "No puede hacer eso ahora; no se cambió.")
    default: String(localized: "No se cambió (\(reason)).")
    }
}

/// The agent's codes (§8) in words; the message only when it says something the person can use.
func lightsErrorText(_ error: LightsError) -> String {
    switch error.code {
    case "link_button": String(localized: "No se pulsó el botón del puente a tiempo; púlsalo y vuelve a emparejar.")
    case "rejected": String(localized: "\(error.message) dijo que no al cambio: se queda como estaba.")
    case "failed": String(localized: "No se pudo mandar el cambio a \(error.message): se queda como estaba.")
    case "needs_pairing": String(localized: "Ese puente falta por emparejar.")
    case "pin_mismatch": String(localized: "El puente presentó otro certificado; vuelve a emparejarlo.")
    case "unreachable": String(localized: "El puente no contesta.")
    case "not_found", "unsupported": String(localized: "Esa luz no puede hacer eso o ya no está.")
    case "empty_state": String(localized: "Elige al menos una luz con estado conocido.")
    case "invalid_library": String(localized: "El archivo de looks de la suite no es válido y nüün no lo sobrescribe: \(error.message)")
    case "engine_unavailable", "timeout", "connection_lost", "not_supported": String(localized: "El agente de la suite no respondió.")
    default: String(localized: "Las luces no respondieron (\(error.code)).")
    }
}
