import Nu9veMIDI
import NuunCore
import SwiftUI

/// Centered preview of the Launchpad's physical grid, only in expanded Lights.
struct HomeLightPadStrip: View {
    let model: Model

    var body: some View {
        let panel = model.homeLightPanel
        if model.controllerLightsAvailable && !panel.buttons.isEmpty {
            let pads = Dictionary(panel.buttons.map { ($0.control, $0) }, uniquingKeysWith: { first, _ in first })
            VStack(spacing: 5) {
                Text(panel.title ?? (panel.scenes ? String(localized: "Escenas") : "Launchpad"))
                    .font(.caption.weight(.medium)).lineLimit(1)
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    ForEach(1...8, id: \.self) { row in
                        GridRow {
                            ForEach(1...8, id: \.self) { column in
                                let control = "pad-\(row)-\(column)"
                                if let button = pads[control] { gridButton(button) }
                                else if control == panel.cancelControl {
                                    Button { press(CatchupCycle.cancel) } label: {
                                        gridCell.fill(.red).overlay(Image(systemName: "arrow.uturn.backward")
                                            .font(.caption2.weight(.semibold)).foregroundStyle(.black))
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Volver")
                                    .help("Volver")
                                } else {
                                    gridCell.fill(.quaternary.opacity(0.45)).frame(width: 24, height: 24)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private var gridCell: RoundedRectangle { RoundedRectangle(cornerRadius: 4) }

    private func gridButton(_ button: HomeLightPads.Button) -> some View {
        Button { press(button.id) } label: {
            ZStack {
                gridCell.fill(color(button.light).opacity(button.light.dim ? 0.5 : 1))
                switch button.label {
                case .choice(.color): EmptyView()
                case .choice(.on): Image(systemName: "power")
                case .choice(.off): Image(systemName: "poweroff")
                case .choice(.brightness(let value)): Text(verbatim: "\(value)%")
                case .choice(.temperature): Image(systemName: "thermometer.medium")
                case .target(let name, _): Text(verbatim: String(name.prefix(3))).lineLimit(1)
                case .all(let level): Text(verbatim: String(level))
                case .previous, .moreLights: Image(systemName: "chevron.left")
                case .scenes, .next: Image(systemName: "chevron.right")
                default: Image(systemName: "sparkles")
                }
            }
            .foregroundStyle(.black)
            .font(.caption2.weight(.semibold))
            .frame(width: 24, height: 24)
            .overlay(gridCell.strokeBorder(.primary.opacity(0.2)))
            .contentShape(gridCell)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(button.label))
        .help(label(button.label))
    }

    private func press(_ action: String) { model.catchupSurface?.pressLightPad(action) }

    private func label(_ label: HomeLightPads.Button.Label) -> Text {
        switch label {
        case .target(let name, false), .choice(.named(let name)): Text(verbatim: name)
        case .target(let name, true): Text("Escenas de \(name)")
        case .choice(.on): Text("Encender")
        case .choice(.off): Text("Apagar")
        case .choice(.brightness(let value)): Text("Brillo \(value)%")
        case .choice(.temperature(let value)): Text("Temperatura \(1_000_000 / value) K")
        case .choice(.color(let value, let pale)): pale ? Text("\(colorName(value)) claro") : colorName(value)
        case .room(.warm): Text("Cálida")
        case .room(.neutral): Text("Neutra")
        case .room(.cool): Text("Fría")
        case .all(0): Text("Apagar todo")
        case .all(let level): Text("Todas al \(level)%")
        case .previous: Text("Luces: página anterior")
        case .next: Text("Luces: página siguiente")
        case .moreLights: Text("Más focos")
        case .scenes: Text("Escenas")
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
