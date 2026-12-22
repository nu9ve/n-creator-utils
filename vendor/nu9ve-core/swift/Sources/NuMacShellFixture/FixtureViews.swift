#if os(macOS)
import MetalKit
import Nu9veTheme
import SwiftUI

extension ThemeColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

struct LibraryView: View {
    let model: FixtureModel

    var body: some View {
        let roles = model.roles
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(["Biblioteca", "Recientes", "Favoritas"], id: \.self) { name in
                    Text(name)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(name == "Biblioteca" ? roles.accentSoft.color : .clear,
                                    in: .rect(cornerRadius: model.skin.controlRadius))
                }
                Spacer()
            }
            .padding(12).frame(width: 200).background(roles.surface.color)
            Rectangle().fill(roles.line.color).frame(width: 1)
            Group {
                switch model.page {
                case .library: grid
                case .detail: DetailView(model: model)
                case .player: PlayerView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .font(model.skin == .terminal ? .body.monospaced() : .body)
        .foregroundStyle(roles.ink.color)
        .background(roles.canvas.color)
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
            ForEach(1..<13) { index in
                VStack(alignment: .leading) {
                    Text("Pieza \(index)").bold()
                    Text("\(index * 7) notas").foregroundStyle(model.roles.muted.color)
                }
                .padding(14).frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                .background(model.roles.surface.color, in: .rect(cornerRadius: model.skin.panelRadius))
                .overlay(RoundedRectangle(cornerRadius: model.skin.panelRadius).stroke(model.roles.line.color))
            }
        }
        .padding(18).frame(maxHeight: .infinity, alignment: .top)
    }
}

struct DetailView: View {
    let model: FixtureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Pieza 3").font(.largeTitle.bold())
            Text("21 notas · 2:14 · demostración").foregroundStyle(model.roles.muted.color)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<48) { index in
                    Rectangle().fill(model.roles.accent.color)
                        .frame(width: 10, height: 30 + 120 * abs(sin(Double(index) / 4)))
                }
            }
            Spacer()
        }
        .padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What `cacheDisplay` cannot draw: Metal behind Liquid Glass, and something that moves.
struct PlayerView: View {
    let model: FixtureModel

    var body: some View {
        ZStack {
            MetalWash(color: model.roles.accent)
            VStack(spacing: 40) {
                Circle().fill(model.roles.surface.color).frame(width: 90, height: 90)
                    .offset(x: model.playing ? 260 : -260)
                    .animation(.easeInOut(duration: 1).repeatCount(3, autoreverses: true), value: model.playing)
                glass(Text("Pieza 3 — reproduciendo").font(.title2).padding(22))
            }
        }
    }

    @ViewBuilder private func glass(_ label: some View) -> some View {
        if #available(macOS 26, *) {
            label.glassEffect()
        } else {
            label.background(.ultraThinMaterial, in: .capsule)
        }
    }
}

struct MetalWash: NSViewRepresentable {
    let color: ThemeColor

    func makeCoordinator() -> Wash { Wash() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        context.coordinator.queue = view.device?.makeCommandQueue()
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        view.clearColor = MTLClearColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
    }

    final class Wash: NSObject, MTKViewDelegate {
        var queue: (any MTLCommandQueue)?
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in view: MTKView) {
            guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let buffer = queue?.makeCommandBuffer() else { return }
            buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
            buffer.present(drawable)
            buffer.commit()
        }
    }
}

struct SettingsView: View {
    let model: FixtureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Apariencia").font(.title2.bold())
            ForEach(ThemeSkin.allCases) { skin in
                HStack {
                    Image(systemName: skin == model.skin ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(model.roles.accent.color)
                    Text(skin.rawValue)
                }
            }
            Spacer()
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(model.roles.ink.color)
        .background(model.roles.canvas.color)
    }
}
#endif
