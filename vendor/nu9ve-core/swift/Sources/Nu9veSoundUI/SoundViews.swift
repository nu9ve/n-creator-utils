#if os(macOS)
import Nu9vePeriod
import Nu9veSound
import SwiftUI

// nu9ve-sound-v1 §7 in SwiftUI. The colors come from `\.skinControls`, as the other skin controls. The texts are keys in
// Spanish: an app in another language translates them in its own catalog.

/// The first-sound line, discreet and dismissable, above the page: «Los sonidos de la interfaz están encendidos ·
/// Silenciar · Ajustes». Nothing while `showNotice` is false.
public struct SoundNoticeLine: View {
    var sounds: AppSounds
    var openSettings: (() -> Void)?
    @Environment(\.skinControls) private var colors

    /// `openSettings` nil: the line is already in the settings, and has no «Ajustes».
    public init(sounds: AppSounds, openSettings: (() -> Void)? = nil) {
        self.sounds = sounds
        self.openSettings = openSettings
    }

    public var body: some View {
        if sounds.showNotice {
            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2").foregroundStyle(colors.muted).accessibilityHidden(true)
                Text("Los sonidos de la interfaz están encendidos").font(.callout).foregroundStyle(colors.ink)
                Button("Silenciar") { sounds.mute(); sounds.showNotice = false }
                if let openSettings {
                    Button("Ajustes") { sounds.showNotice = false; openSettings() }
                }
                Spacer(minLength: 0)
                Button { sounds.showNotice = false } label: { Image(systemName: "xmark") }
                    .accessibilityLabel(Text("Cerrar"))
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(colors.surface)
        }
    }
}

/// The rows of Ajustes › Apariencia › Sonidos (§7): on or muted, the master volume, a volume per channel, and what
/// happens while the app plays and while this machine records. No container and no title: they go in the app's
/// `VStack`, or in a `Section` of its form.
public struct SoundSettingsRows: View {
    /// The rows an app may show in another page, or that this machine may lack.
    public struct Rows: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// «Al reproducir o grabar».
        public static let whilePlaying = Rows(rawValue: 1)
        /// «Mientras se graba». An app with a page about recording puts `SoundRecordingPicker` there instead.
        public static let whileRecording = Rows(rawValue: 2)
        /// «Háptica»: only in an app with haptic responses.
        public static let haptics = Rows(rawValue: 4)
        /// What §7 asks of every app.
        public static let standard: Rows = [.whilePlaying, .whileRecording]
    }

    /// A channel and its name.
    public struct Channel: Identifiable {
        public var category: SoundCategory
        public var title: LocalizedStringKey
        public var id: String { category.rawValue }

        public init(_ category: SoundCategory, title: LocalizedStringKey) {
            self.category = category
            self.title = title
        }

        public static var interface: Channel { Channel(.interface, title: "Interfaz") }
        public static var alerts: Channel { Channel(.alerts, title: "Resultados") }
        public static var notifications: Channel { Channel(.notifications, title: "Avisos") }
    }

    var sounds: AppSounds
    var appName: String
    var channels: [Channel]
    var rows: Rows
    @Environment(\.skinControls) private var colors

    /// `appName`: who stays quiet, in the line about the system's own setting. `channels`: the ones the app plays, its
    /// own included.
    public init(sounds: AppSounds, appName: String,
                channels: [Channel] = [.interface, .alerts, .notifications], rows: Rows = .standard) {
        self.sounds = sounds
        self.appName = appName
        self.channels = channels
        self.rows = rows
    }

    public var body: some View {
        let settings = sounds.settings
        Toggle("Sonidos de interfaz", isOn: bind(\.enabled))
        if !AppSounds.systemEffectsOn {
            note("macOS tiene apagados los efectos de sonido de la interfaz (Ajustes del Sistema › Sonido), así que \(appName) calla aunque estén encendidos aquí.")
        }
        if !sounds.hasVoice {
            note("Este skin todavía no tiene voz: con él, \(appName) calla.")
        }
        Group {
            volume(Self.master, bind(\.volume))
            ForEach(channels) { channel in
                volume(channel.title, Binding(get: { sounds.settings.level(of: channel.category) },
                                              set: { value in sounds.change { $0.mix[channel.category] = value } }))
            }
            if rows.contains(.whilePlaying) {
                row(Self.whilePlaying) {
                    Picker(Self.whilePlaying, selection: bind(\.quietWhilePlaying)) {
                        Text("Seguir sonando").tag(false)
                        Text("Callar").tag(true)
                    }
                    .labelsHidden().fixedSize()
                }
            }
            if rows.contains(.whileRecording) {
                row(Self.whileRecording) { SoundRecordingPicker(sounds: sounds).labelsHidden().fixedSize() }
                note("Vale cuando graba cualquier app de la suite. Callar la interfaz deja sonar los resultados y los avisos.")
            }
        }
        .disabled(!settings.enabled)
        if rows.contains(.haptics) { Toggle("Háptica", isOn: bind(\.haptics)) }
    }

    private func bind<Value>(_ field: WritableKeyPath<SoundSettings, Value>) -> Binding<Value> {
        Binding(get: { sounds.settings[keyPath: field] }, set: { value in sounds.change { $0[keyPath: field] = value } })
    }

    /// Bounded: in a form of columns, a long line would push the labels out of the window.
    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(colors.muted).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 360, alignment: .leading)
    }

    private static let master: LocalizedStringKey = "Volumen general"
    private static let whilePlaying: LocalizedStringKey = "Al reproducir o grabar"
    private static let whileRecording: LocalizedStringKey = "Mientras se graba"

    /// Every label shown, in order.
    private var labels: [LocalizedStringKey] {
        [Self.master] + channels.map(\.title) + (rows.contains(.whilePlaying) ? [Self.whilePlaying] : [])
            + (rows.contains(.whileRecording) ? [Self.whileRecording] : [])
    }

    /// A label and its control. The label is as wide as the widest one, so outside a `Form`, which would align them,
    /// every control still starts at the same place.
    private func row(_ title: LocalizedStringKey, @ViewBuilder control: () -> some View) -> some View {
        LabeledContent {
            control()
        } label: {
            ZStack(alignment: .leading) {
                ForEach(Array(labels.enumerated()), id: \.offset) { Text($0.element).hidden() }
                Text(title)
            }
        }
    }

    private func volume(_ title: LocalizedStringKey, _ value: Binding<Double>) -> some View {
        row(title) {
            HStack {
                Slider(value: value, in: 0...1).frame(maxWidth: 220).accessibilityLabel(Text(title))
                Text(verbatim: "\(Int((value.wrappedValue * 100).rounded())) %").monospacedDigit()
                    .frame(width: 44, alignment: .trailing).foregroundStyle(colors.muted)
            }
        }
    }
}

/// «Mientras se graba» (§6): keep sounding, quiet the interface or quiet everything.
public struct SoundRecordingPicker<Label: View>: View {
    var sounds: AppSounds
    var label: Label

    public init(sounds: AppSounds, @ViewBuilder label: () -> Label) {
        self.sounds = sounds
        self.label = label()
    }

    public var body: some View {
        Picker(selection: Binding(get: { sounds.settings.whileRecording },
                                  set: { policy in sounds.change { $0.whileRecording = policy } })) {
            Text("Seguir sonando").tag(SoundRecordingPolicy.keepPlaying)
            Text("Callar la interfaz").tag(SoundRecordingPolicy.quietInterface)
            Text("Callar todo").tag(SoundRecordingPolicy.quietAll)
        } label: {
            label
        }
        .disabled(!sounds.settings.enabled)
    }
}

extension SoundRecordingPicker where Label == Text {
    public init(sounds: AppSounds) {
        self.init(sounds: sounds) { Text("Mientras se graba") }
    }
}
#endif
