import AppKit
import NuMacShell
import Nu9veAccount
import Nu9veAgentOffer
import SwiftUI
import NuunCore

struct SettingsView: View {
    @Bindable var model: Model
    @AppStorage("settingsSection") private var section = "profiles"
    @AppStorage(DevelopmentStatus.key) private var showDevelopment = true
    @Environment(\.creatorPalette) private var palette
    @State private var id = ""
    @State private var name = ""
    @State private var raw = ""
    @State private var clipperProfile = ""
    @State private var work = ""
    @State private var archive = ""
    @State private var deviceName = ""
    /// Ajustes › Cuenta: with an agent that announces cloud_v1 (nu9ve-agent-v1 §5.2), or with none, to offer it there.
    @State private var account = SuiteAccountStore.nuun()
    private let sections: [(String, LocalizedStringKey, String)] = [("profiles", "Perfiles", "person.crop.square"), ("disks", "Discos", "externaldrive"),
        ("suite", "Suite", "point.3.connected.trianglepath.dotted"), ("account", "Cuenta", "person.crop.circle"),
        ("conversations", "Conversaciones", "bubble.left.and.text.bubble.right"),
        ("ingest", "Ingreso", "sdcard"), ("capture", "Capturas", "record.circle"),
        ("snapshots", "Respaldos del catálogo", "clock.arrow.circlepath"), ("appearance", "Apariencia", "paintpalette"),
        ("language", "Idioma", "globe"), ("runtime", "Diagnóstico", "stethoscope")]
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(sections.filter { $0.0 != "account" || account.isAvailable || offersAgent }, id: \.0) { key, title, icon in
                    Button { section = key } label: {
                        Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(section == key ? palette.accentSoft : .clear, in: palette.control)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
            }.frame(width: 170).padding(10)
            Divider()
            Group {
                switch section {
                case "profiles": profiles
                case "disks": disks
                case "account" where account.isAvailable: AccountSettings(store: account, model: model)
                case "account" where offersAgent: accountWithoutAgent
                case "suite", "account": suite
                case "conversations": ConversationsSettings(model: model)
                case "ingest": IngestSettings(model: model)
                case "appearance": AppearanceSettings()
                case "capture": captures
                case "language": LanguageSettings()
                case "snapshots": CatalogSnapshotsSettings(model: model)
                default: runtime
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .windowNotices(model, visible: model.settingsOwnsNotices)
        // nu9ve-agent-v1 §5: every time Settings opens, the agent's state again.
        .task { await model.loadSuiteAgent(); account.checkAvailability() }
        .onChange(of: model.agentOffer.phase) { _, phase in
            if phase == .activated { Task { await model.agentActivated(); account.checkAvailability() } }
        }
        .onAppear {
            guard id.isEmpty else { return }
            // Saving must not blank what the current profile already has.
            if let saved = model.profiles.first(where: { $0["id"].string == model.profile }) { load(saved) }
            else { id = model.profile; name = model.profile; raw = model.profile + "_raw"; work = model.work; archive = model.archive }
        }
    }
    var profiles: some View {
        SettingsPage("Perfiles", symbol: "person.crop.square", id: "profiles",
                     info: "Un perfil es un canal o contexto creativo (por ejemplo, tu canal o una marca). El proyecto y país/ciudad siguen siendo independientes.",
                     parts: [SkinTab("nuun", "En nüün"), SkinTab("suite", "En la suite")], scrolls: { $0 == "suite" }) { part in
            if part == "suite" { SuiteProfilesSection(model: model) } else { profileEditor }
        }
    }
    /// The profiles on the left, the chosen one (or a new one) on the right; in a narrow window, the profiles above.
    private var profileEditor: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView { VStack(alignment: .leading, spacing: 2) { profileRows } }
                    newProfile
                }
                .frame(width: 150)
                Divider()
                profileForm
            }
            .frame(idealWidth: 480, maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    ScrollView(.horizontal) { HStack(spacing: 4) { profileRows } }.scrollIndicators(.never)
                    newProfile
                }
                Divider()
                profileForm
            }
        }
    }
    private var newProfile: some View {
        Button("Nuevo", systemImage: "plus") { id = ""; name = ""; raw = ""; clipperProfile = ""; work = model.work; archive = model.archive }.fixedSize()
    }
    @ViewBuilder private var profileRows: some View {
        ForEach(model.profiles, id: \.["id"].string) { value in
            let key = value["id"].string
            Button { load(value) } label: {
                HStack(spacing: 6) {
                    Image(systemName: key == model.profile ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(key == model.profile ? palette.success : palette.muted)
                        .accessibilityLabel(key == model.profile ? Text("En uso") : Text("Sin usar"))
                    Text(value["name"].string).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(key == id ? palette.accentSoft : .clear, in: palette.control)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(Text(verbatim: key + " · " + value["raw_dir"].string))
            .accessibilityAddTraits(key == id ? .isSelected : [])
        }
        if model.profiles.isEmpty {
            Text("Aún no hay perfiles guardados.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var profileForm: some View {
        let editing = model.profiles.first { $0["id"].string == id }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(editing.map { LocalizedStringKey($0["name"].string) } ?? "Perfil nuevo").font(palette.heading(.headline))
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                    SettingsRow("Nombre") { TextField("Mi canal", text: $name) }
                    SettingsRow("ID") { TextField("mi-canal", text: $id) }
                    SettingsRow("Carpeta de raws", info: "Ruta relativa dentro del espacio de trabajo del SSD. Se añade /PROYECTO. Cambiarla no mueve copias anteriores ni cambia planes ya revisados. Ejemplo: SSD / 001_proyectos / mi-canal_raw / PROYECTO.") {
                        TextField("mi-canal_raw", text: $raw)
                    }
                    SettingsRow("En Clipper", info: "Cómo se llama este perfil en Clipper. Vacío: sin indicar, y Clipper decide por su cuenta. No cambia rutas ni copias anteriores.") {
                        TextField("mi-canal", text: $clipperProfile)
                    }
                    SettingsRow("SSD sugerido") { volume(role: "work", value: $work) }
                    SettingsRow("Respaldo sugerido", info: "Los discos sugeridos se aplican al elegir el perfil; el plan siempre muestra los destinos reales.") {
                        volume(role: "archive", value: $archive)
                    }
                }
                HStack {
                    if let editing, editing["id"].string != model.profile {
                        Button("Usar este perfil") { model.selectProfile(editing["id"].string) }
                    }
                    Spacer()
                    Button("Guardar perfil") { save() }.buttonStyle(Nu9veButtonStyle(prominent: true))
                        .disabled(id.isEmpty || name.isEmpty || raw.isEmpty)
                }
            }
            .padding(.trailing, 4)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
    var disks: some View {
        SettingsPage("Discos", symbol: "externaldrive", id: "disks", parts: [SkinTab("disks", "Discos", count: model.volumes.count), SkinTab("device", "Esta máquina")]) { part in
            if part == "device" { device } else { diskList }
        }
        .task { await model.loadSuiteDevice(); deviceName = model.suiteDeviceName }
    }
    @ViewBuilder private var diskList: some View {
        HStack {
            Menu("Añadir disco…") {
                Button("Disco de respaldo…") { model.registerVolume(role: "archive") }
                Button("SSD para editar…") { model.registerVolume(role: "work") }
            }.fixedSize()
            Button("Adoptar este disco…") { model.adoptSuiteVolume() }.disabled(model.busy)
        }
        ForEach(model.volumes, id: \.["id"].string) { value in
            HStack(spacing: 10) {
                Image(systemName: value["online"].bool ? "externaldrive.fill.badge.checkmark" : "externaldrive.badge.xmark")
                    .font(.title3).foregroundStyle(value["online"].bool ? palette.success : palette.muted).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(value["name"].string).fontWeight(.semibold)
                        Text(value["role"].string == "archive" ? "Respaldo" : "Edición").font(.caption).padding(.horizontal, 6).padding(.vertical, 1)
                            .background(palette.accentSoft, in: palette.control)
                        if !value["online"].bool { Text("Ausente").font(.caption).foregroundStyle(.secondary) }
                    }
                    let place = value["root"].string + "/" + value["prefix"].string
                    Text(verbatim: place).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(Text(verbatim: place))
                }
                Spacer(minLength: 6)
                SquareIconMenu("Acciones del disco", systemImage: "ellipsis") {
                    Button("Registrar en la suite") { model.registerSuiteVolume(value) }
                    Button("Publicar índice…") { model.publishSuiteIndex(value) }.disabled(!value["online"].bool)
                }.disabled(model.busy)
            }
            .modifier(Panel(padding: 8))
        }
        if model.volumes.isEmpty { Nu9veEmptyState("Aún no hay discos registrados.", systemImage: "externaldrive", compact: true) }
    }
    @ViewBuilder private var device: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            SettingsRow("Nombre") {
                TextField("M1, M4…", text: $deviceName).frame(maxWidth: 180)
                Button("Guardar nombre") { model.renameSuiteDevice(deviceName) }.fixedSize()
                    .disabled(model.busy || deviceName.trimmingCharacters(in: .whitespaces).isEmpty || deviceName == model.suiteDeviceName)
            }
        }
        // With the agent installed, device.json is its own: nüün reads and renames it, never creates it (device §9.2).
        Text(!model.suiteDeviceName.isEmpty ? "Así lo ve la suite en los discos que registra esta máquina."
             : ["absent", "unavailable"].contains(model.suiteAgent.state) ? "Se crea al registrar el primer disco en la suite." : "Lo crea el agente de la suite.")
            .font(.caption).foregroundStyle(.secondary)
        Divider()
        HStack(spacing: 6) {
            Button("Respaldar catálogo y perfiles") { model.backupMetadata() }.disabled(model.archive.isEmpty || model.busy)
            SettingsInfo("Incluye proyectos, etiquetas, perfiles, decisiones y registro de operaciones. También se guarda después del ingreso y antes/después de liberar.")
        }
    }
    /// Cuenta also shows with no agent, to offer it, and with the one just activated here, to say so (§3.2).
    private var offersAgent: Bool { model.suiteAgent.offersInstall || model.agentOffer.phase == .activated }

    private var accountWithoutAgent: some View {
        SettingsPage("Cuenta de la suite", symbol: "person.crop.circle", id: "account") { _ in
            AgentOfferInline(offer: model.agentOffer)
        }
    }

    /// The suite agent (nu9ve-agent-v1 §5). nüün works complete without it; with it, the suite sees this machine.
    var suite: some View {
        SettingsPage("Agente de la suite", symbol: "point.3.connected.trianglepath.dotted", id: "suite",
                     info: "Un solo agente por máquina guarda la identidad de este dispositivo y la comparte con tus otras máquinas. nüün funciona igual sin él.") { _ in
            let agent = model.suiteAgent
            HStack(spacing: 8) {
                Image(systemName: agent.isRunning ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(agent.isRunning ? palette.success : palette.muted)
                switch agent.state {
                case "running": Text("El agente corre · \(agent.installedVersion)")
                case "installed": Text("El agente está instalado pero no corre · \(agent.installedVersion)")
                case "outdated": Text("Hay una versión nueva del agente: \(agent.bundledVersion) (instalada: \(agent.installedVersion))")
                case "absent": Text("El agente no está instalado en esta máquina")
                default: Text("No se pudo consultar el agente")
                }
            }
            AgentOfferInline(offer: model.agentOffer)
            HStack {
                if agent.offersUpdate { Button("Actualizar") { model.installSuiteAgent() } }
                // In QA (`NU9VE_AGENT_DIR`) there is no system startup to kick: the agent is started by hand.
                if agent.state == "installed" && !model.agentIsQA { Button("Arrancar") { model.startSuiteAgent() } }
                Button("Volver a consultar") { Task { await model.loadSuiteAgent() } }
            }.disabled(model.busy)
            if let version = model.agentOffer.updatedVersion {
                Text(verbatim: model.agentOffer.text.updated(to: version)).font(.caption).foregroundStyle(palette.success)
                    .onDisappear { model.agentOffer.updatedVersion = nil }
            }
            if agent.state == "unavailable" && !agent.problem.isEmpty {
                Text(agent.problem).font(.caption).foregroundStyle(palette.warning).textSelection(.enabled)
            }
            if agent.state == "installed" && model.agentIsQA {
                Text("Agente de prueba: se arranca a mano con nu9ve agent serve.").font(.caption).foregroundStyle(.secondary)
            }
            Text("Instalar sólo ocurre cuando lo pides. Un agente más viejo se actualiza solo al abrir nüün firmada desde Aplicaciones. nüün nunca arranca su propia copia del agente.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    var captures: some View {
        SettingsPage("Capturas", symbol: "record.circle", id: "capture",
                     info: "La bandeja sólo ofrece sesiones terminadas. Los originales, micrófono, eventos y pistas se conservan juntos dentro del bundle archivado.",
                     parts: [SkinTab("stalker", "Stalker"), SkinTab("clipper", "Clipper")]) { part in
            if part == "clipper" { clipperTool } else { stalkerLibrary }
        }
    }
    @ViewBuilder private var stalkerLibrary: some View {
        HStack(spacing: 6) {
            TextField("Carpeta de capturas Stalker", text: $model.captureRoot)
            Button("Elegir…") {
                pickURL(message: String(localized: "Elige la biblioteca de Stalker")) { url in model.captureRoot = url.path; model.watchCaptures() }
            }
            SettingsInfo("Vacío: biblioteca publicada por Stalker. Una carpeta manual se añade a la actual y a las anteriores.")
        }
        Button("Guardar y redescubrir bibliotecas") { model.watchCaptures() }
        ForEach(model.captureRoots, id: \.self) { root in
            Label { Text(verbatim: root).lineLimit(1).truncationMode(.middle).textSelection(.enabled) } icon: { Image(systemName: "folder") }
                .font(.caption).help(Text(verbatim: root))
        }
        if !model.captureError.isEmpty { Nu9veBanner(.warning, message: model.captureError) }
        Divider()
        HStack(spacing: 6) {
            Toggle("Conservar el original Stalker después del respaldo", isOn: $model.retainStalkerSource)
                .onChange(of: model.retainStalkerSource) { _, _ in model.watchCaptures() }
            SettingsInfo("Desactivado: tras verificar el respaldo y el disco de trabajo, se revisa Clipper y se libera el original en el mismo plan. Si hay dependencias desconocidas, colas o fallos, se conserva para liberar después desde Espacio. Las pistas y el bundle completo quedan en el respaldo.")
        }
    }
    @ViewBuilder private var clipperTool: some View {
        HStack(spacing: 6) {
            TextField("Ejecutable de Clipper (para dependencias y reenlace)", text: $model.clipperExecutable)
            Button("Elegir…") {
                pickURL(directories: false, hidden: true) { url in model.clipperExecutable = url.path; model.watchCaptures() }
            }
            SettingsInfo("Sin Clipper disponible, proyectos desconectados o exportaciones en cola, liberar espacio queda bloqueado.")
        }
        Button("Guardar") { model.watchCaptures() }
    }
    var runtime: some View {
        SettingsPage("Diagnóstico", symbol: "stethoscope", id: "runtime") { _ in
            HStack(spacing: 6) {
                Toggle("Mostrar lo que falta (desarrollo)", isOn: $showDevelopment)
                SettingsInfo("Lo que falta construir o probar con equipo real va aparte, en Flujos → En desarrollo. Apagado, nüün se ve como la usaría cualquier persona. Antes de publicar, esa sección debe quedar vacía.")
            }
            Divider()
            Text("Build: " + (Bundle.main.object(forInfoDictionaryKey: "Nu9veBuildID") as? String ?? "desde código")).textSelection(.enabled)
            Text(model.enginePath.isEmpty ? String(localized: "Sin el motor de nüün en esta instalación: nada puede responder.")
                 : String(localized: "Motor en Rust: ") + model.enginePath).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if !model.packagedBackend {
                TextField("Motor", text: $model.enginePath)
                Button("Aplicar motor") { model.configure() }.disabled(model.busy)
            }
            Text(engineSummary).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            Text("Una ventana · tres modos · miniaturas bajo demanda · sin sondeo periódico en reposo.").font(.caption)
            Text("Instalación local de desarrollo; la firma de distribución y la notarización siguen siendo gates de release.").font(.caption).foregroundStyle(.secondary)
        }
    }
    /// How each read was answered so far: by the long-lived reader (`rpc-serve`) or in one shot (`rpc`).
    var engineSummary: String {
        let answered = model.reader?.answeredBy ?? [:]
        guard !answered.isEmpty else { return "" }
        let served = answered.filter { $0.value == "rpc-serve" }.keys.sorted(), once = answered.filter { $0.value == "rpc" }.keys.sorted()
        return "rpc-serve: " + (served.isEmpty ? "—" : served.joined(separator: ", ")) + "\nrpc: " + (once.isEmpty ? "—" : once.joined(separator: ", "))
    }
    func volume(role: String, value: Binding<String>) -> some View {
        SkinSelect(title: "", selection: value,
                   options: [("", String(localized: "Sin sugerencia"))] + model.volumes.filter { $0["role"].string == role }.map { ($0["id"].string, $0["name"].string) })
    }
    func load(_ value: JSONValue) { id = value["id"].string; name = value["name"].string; raw = value["raw_dir"].string; work = value["work"].string; archive = value["archive"].string; clipperProfile = value["clipper_profile"].string }
    func save() {
        let params: [String: JSONValue] = ["id": .string(id), "name": .string(name), "raw_dir": .string(raw), "work": .string(work), "archive": .string(archive),
                                             "clipper_profile": clipperProfile.trimmingCharacters(in: .whitespaces).isEmpty ? .null : .string(clipperProfile.trimmingCharacters(in: .whitespaces))]
        model.operation(String(localized: "Guardando perfil"), scope: .settings) { _ = try await model.client!.call("save_profile", params); model.message = String(localized: "Perfil guardado; los planes anteriores no cambian") }
    }
}

struct IngestSettings: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    @AppStorage("autoInspect") private var autoInspect = true
    @AppStorage("showQuickImporter") private var showQuickImporter = true
    var body: some View {
        SettingsPage("Ingreso", symbol: "sdcard", id: "ingest",
                     info: "Entrada → Flujo → Resultado. El botón final autoriza el plan mostrado, incluida la limpieza verificada que hayas elegido. Las excepciones se resuelven en la misma pantalla.") { _ in
            Toggle("Inspeccionar automáticamente la SD al abrir Ingreso", isOn: $autoInspect)
            Text("Desactivado: elegir una fuente no recorre sus archivos hasta que abres Contenido o revisas el plan.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle("Mostrar el importador rápido al conectar una tarjeta", isOn: $showQuickImporter)
            Text("Sólo con un disco de respaldo o de trabajo conectado. No inicia copias ni limpia automáticamente.").font(.caption).foregroundStyle(.secondary)
            Button("Probar vista del importador…") { model.openImporter?() }
        }
    }
}

struct LanguageSettings: View {
    @Environment(\.creatorPalette) private var palette
    @State private var language = (UserDefaults.standard.array(forKey: "AppleLanguages") as? [String])?.first.flatMap { ["es", "en"].contains(String($0.prefix(2))) ? String($0.prefix(2)) : nil } ?? ""
    @State private var changed = false
    var body: some View {
        SettingsPage("Idioma", symbol: "globe", id: "language") { _ in
            Picker("Idioma de la app", selection: $language) {
                Text("Igual que el sistema").tag("")
                Text("Español").tag("es")
                Text("English").tag("en")
            }.pickerStyle(.radioGroup)
            .onChange(of: language) { _, value in
                if value.isEmpty { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
                else { UserDefaults.standard.set([value], forKey: "AppleLanguages") }
                changed = true
            }
            Text("El cambio se aplica al reiniciar nüün. Los mensajes técnicos del motor pueden aparecer en inglés.").font(.caption).foregroundStyle(.secondary)
            if changed {
                Button("Reiniciar nüün ahora") {
                    let configuration = NSWorkspace.OpenConfiguration(); configuration.createsNewApplicationInstance = true
                    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
                        Task { @MainActor in NSApp.terminate(nil) }
                    }
                }
            }
        }
    }
}
