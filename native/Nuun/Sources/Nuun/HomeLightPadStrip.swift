import Nu9veMIDI
import NuunCore
import SwiftUI

/// The labels for the bottom row of the Launchpad, directly above the Inicio footer.
struct HomeLightPadStrip: View {
    let model: Model

    var body: some View {
        let panel = model.homeLightPanel
        if model.controllerLightsAvailable && !panel.buttons.isEmpty {
            HStack(spacing: 8) {
                if panel.back {
                    Button("Volver", systemImage: "chevron.left") { press(CatchupCycle.cancel) }
                        .labelStyle(.iconOnly)
                }
                Text(panel.title ?? String(localized: "Luces"))
                    .fontWeight(.medium).lineLimit(1)
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(panel.buttons) { button in
                            Button { press(button.id) } label: {
                                HStack(spacing: 4) {
                                    Text(position(button.control))
                                        .font(.caption2.monospacedDigit())
                                        .padding(.horizontal, 3)
                                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                                    Image(systemName: "circle.fill").imageScale(.small)
                                        .foregroundStyle(color(button.light))
                                        .opacity(button.light.dim ? 0.55 : 1)
                                        .accessibilityHidden(true)
                                    label(button.label).lineLimit(1)
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.automatic)
            }
            .font(.caption)
            .padding(.horizontal, 20).padding(.vertical, 5)
            .background(.bar)
        }
    }

    private func press(_ action: String) { model.catchupSurface?.pressLightPad(action) }

    private func position(_ control: String) -> String {
        control.hasPrefix("pad-") ? control.dropFirst(4).replacingOccurrences(of: "-", with: "·") : control
    }

    private func label(_ label: HomeLightPads.Button.Label) -> Text {
        switch label {
        case .target(let name, false), .choice(.named(let name)): Text(verbatim: name)
        case .target(let name, true): Text("Escenas de \(name)")
        case .choice(.on): Text("Encender")
        case .choice(.off): Text("Apagar")
        case .choice(.brightness(let value)): Text("Brillo \(value)%")
        case .choice(.temperature(let value)): Text("Temperatura \(1_000_000 / value) K")
        case .choice(.color(let value)): colorName(value)
        case .previous: Text("Luces: página anterior")
        case .next: Text("Luces: página siguiente")
        }
    }

    private func colorName(_ value: MIDIColor) -> Text {
        switch value {
        case .red: Text("Rojo")
        case .orange: Text("Naranja")
        case .yellow: Text("Amarillo")
        case .green: Text("Verde")
        case .cyan: Text("Cian")
        case .blue: Text("Azul")
        case .purple: Text("Morado")
        case .pink: Text("Rosa")
        case .white: Text("Blanco")
        }
    }

    private func color(_ light: MIDILight) -> Color {
        if let rgb = light.rgb {
            return Color(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
        }
        switch light.color {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .cyan: return .cyan
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        case .white, nil: return .secondary
        }
    }
}
