import AVKit
import NuMacShell
import NuunCore
import SwiftUI

/// Looking at a recording of another Mac before bringing it (stalker-other-mac.md §10).
struct RemotePreview: Identifiable {
    let title: String
    let deviceName: String
    let file: LinkFile
    var id: LinkFile { file }
}

extension Model {
    /// The pictures of this Mac's recordings, with the rest of nüün's state (the sandbox has its own).
    nonisolated static var capturePreviewsFolder: URL {
        let home = ProcessInfo.processInfo.environment["NU9VE_MEDIA_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/n-creator-utils", isDirectory: true)
        return home.appendingPathComponent("capture-previews", isDirectory: true)
    }

    /// The Mac that recorded: three frames of each pending session, for the others to see. One pass at a time, apart
    /// from the offers of the sessions, which never wait for a picture.
    func publishCapturePreviews() {
        guard capturesRead, let link = SuiteLinks.nuunLink() else { return }
        let sessions = CapturePreviews.sessions(pendingCaptures), before = capturePreviewTask
        before?.cancel()
        capturePreviewTask = Task.detached(priority: .utility) {
            await before?.value
            guard !Task.isCancelled else { return }
            try? await CapturePreviews.publish(link, sessions, folder: Model.capturePreviewsFolder)
        }
    }

    /// The Mac that looks: which pictures the others offer. Without them a recording is listed the same.
    func readRemoteStrips(_ devices: [RemoteCaptureDevice]) async {
        let link = SuiteLinks.nuunLink()
        var found: [String: LinkFile] = [:]
        for device in RemoteCaptures.shown(devices) {
            for (session, file) in (try? await CapturePreviews.offered(link, device: device.deviceID)) ?? [:] {
                found[device.deviceID + "/" + session] = file
            }
        }
        guard !Task.isCancelled else { return }
        remoteStrips = found
        let kept = Set(found.values)
        remoteStripImages = remoteStripImages.filter { kept.contains($0.key) }
    }

    func remoteStrip(_ device: RemoteCaptureDevice, _ session: RemoteCaptureSession) -> LinkFile? {
        remoteStrips[device.deviceID + "/" + session.sessionID.lowercased()]
    }

    func loadRemoteStrip(_ file: LinkFile) async {
        guard remoteStripImages[file] == nil, let data = try? await LinkFiles.small(SuiteLinks.nuunLink(), file),
              let image = CapturePreviews.image(data) else { return }
        remoteStripImages[file] = image
    }
}

/// A recording of another Mac, shown like one of Stalker's here: its middle, and the beginning and the end under the
/// pointer. A click selects, and the space bar or a double click plays it.
struct RemoteThumbnail: View {
    @Bindable var model: Model
    /// The three frames; nil when the other Mac does not make them yet.
    let file: LinkFile?
    let play: (() -> Void)?
    @State private var hovered: Int?
    @FocusState private var focused: Bool
    @Environment(\.creatorPalette) private var palette
    private static let size = CGSize(width: 112, height: 63)
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(palette.raised.opacity(0.35))
            if let file, let image = model.remoteStripImages[file], let frame = CapturePreviews.frame(hovered ?? 1, of: image) {
                Image(decorative: frame, scale: 1).resizable().scaledToFit()
            } else { Image(systemName: "film").font(.title2).foregroundStyle(.secondary) }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay(alignment: .bottom) {
            if let hovered, file.flatMap({ model.remoteStripImages[$0] }) != nil {
                HStack(spacing: 3) {
                    ForEach(CapturePreviews.positions.indices, id: \.self) { index in
                        Capsule().fill(index == hovered ? .white : .white.opacity(0.4)).frame(height: 3)
                    }
                }.padding(7).background(.black.opacity(0.65))
            }
        }
        .clipped()
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(focused ? palette.accentText : .clear, lineWidth: 2) }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard case .active(let place) = phase else { hovered = nil; return }
            let count = CapturePreviews.positions.count
            let next = min(max(Int(place.x / Self.size.width * CGFloat(count)), 0), count - 1)
            if hovered != next { hovered = next }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onTapGesture(count: 2) { play?() }
        .onTapGesture { focused = true }
        .onKeyPress(.space) { play?(); return .handled }
        .help("Vista rápida: selecciona y pulsa espacio, o doble clic")
        .task(id: file) { if let file { await model.loadRemoteStrip(file) } }
    }
}

/// The recording playing from the other Mac: nothing is copied here.
struct RemotePreviewSheet: View {
    let preview: RemotePreview
    @Environment(\.closeSheet) private var dismiss
    @State private var player: AVPlayer?
    @State private var video: LinkVideo?
    @State private var ready = false
    @State private var failed = false
    @State private var attempt = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: preview.title).font(.headline).lineLimit(1).truncationMode(.middle)
            ZStack {
                Color.black
                if let player { LinkPlayerView(player: player) }
                if failed {
                    VStack(spacing: 8) {
                        Text("No se pudo ver la grabación. Revisa que \(preview.deviceName) siga encendida y en la misma red.")
                            .multilineTextAlignment(.center).foregroundStyle(.white)
                        Button("Reintentar") { attempt += 1 }
                    }.padding(20)
                } else if !ready { ProgressView().controlSize(.small).environment(\.colorScheme, .dark) }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            HStack {
                Text("Se ve directo desde \(preview.deviceName); no se copia nada.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cerrar") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(minWidth: 420, idealWidth: 760, maxWidth: 760)
        .task(id: attempt) { await open() }
        .onDisappear { close() }
    }

    private func open() async {
        close()
        ready = false; failed = false
        guard let socket = try? await LinkFiles.socket(SuiteLinks.nuunLink()) else { failed = true; return }
        guard !Task.isCancelled else { return }
        let video = LinkVideo(file: preview.file, socket: socket)
        let item = AVPlayerItem(asset: video.asset())
        let player = PlaybackRegistry.shared.tracked(AVPlayer(playerItem: item))
        self.video = video; self.player = player
        player.play()
        for await status in item.publisher(for: \.status).values {
            if Task.isCancelled { return }
            if status == .readyToPlay { ready = true }
            if status == .failed { failed = true; return }
        }
    }

    private func close() {
        player?.pause(); player?.replaceCurrentItem(with: nil); player = nil
        video?.stop(); video = nil
    }
}

private struct LinkPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }
}
