import Nu9veMIDI
import NuunCore
import SwiftUI

/// The labels for the bottom row of the Launchpad, directly above the Inicio footer.
struct HomeLightPadStrip: View {
    let model: Model

    var body: some View {
        let panel = model.homeLightPanel
        if model.controllerLightsAvailable && !panel.buttons.isEmpty {
            Group {
                if panel.back { selector(panel) }
                else {
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            (panel.scenes ? Text("Escenas") : Text(verbatim: "Launchpad")).fontWeight(.medium)
                            ScrollView(.horizontal) {
                                HStack(spacing: 6) {
                                    ForEach(panel.buttons.filter { button in
                                        if case .all = button.label { return false }
                                        return true
                                    }) { listButton($0) }
                                }
                                .padding(.vertical, 2)
                            }
                            .scrollIndicators(.automatic)
                        }
                        if panel.buttons.contains(where: { if case .all = $0.label { return true }; return false }) {
                            HStack(spacing: 6) {
                                Text("Todas").fontWeight(.medium)
                                ForEach(panel.buttons) { button in
                                    if case .all = button.label { listButton(button) }
                                }
                            }
                        }
                    }
                }
            }
            .font(.caption)
            .padding(.horizontal, 20).padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    private func selector(_ panel: HomeLightPads.Panel) -> some View {
        let byControl = Dictionary(panel.buttons.map { ($0.control, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(spacing: 5) {
            HStack(spacing: 8) {
                Button("Volver", systemImage: "chevron.left") { press(CatchupCycle.cancel) }
                    .labelStyle(.iconOnly)
                Text(panel.title ?? "").fontWeight(.medium).lineLimit(1)
                ForEach(panel.buttons.filter { $0.label == .previous || $0.label == .next }) { listButton($0) }
            }
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(3...6, id: \.self) { row in
                    GridRow {
                        ForEach(1...8, id: \.self) { column in
                            let control = "pad-\(row)-\(column)"
                            if let button = byControl[control] { gridButton(button) }
                            else { gridCell.fill(.quaternary.opacity(0.45)).frame(width: 34, height: 24).accessibilityHidden(true) }
                        }
                    }
                }
            }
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
                case .choice(.temperature(let value)): Text(verbatim: "\(1_000_000 / value)")
                default: Image(systemName: "sparkles")
                }
            }
            .foregroundStyle(.black)
            .font(.caption2.weight(.semibold))
            .frame(width: 34, height: 24)
            .overlay(gridCell.strokeBorder(.primary.opacity(0.2)))
            .contentShape(gridCell)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(button.label))
        .help(label(button.label))
    }

    private func listButton(_ button: HomeLightPads.Button) -> some View {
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
