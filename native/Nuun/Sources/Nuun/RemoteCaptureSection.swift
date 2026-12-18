import NuMacShell
import SwiftUI
import NuunCore

/// «Capturas en la M4» inside Inicio's Stalker panel (docs/features/stalker-other-mac.md, E2): per paired Mac, the
/// finished sessions it offers, each with a project and «Mover» (default) or «Copiar». Names and titles come from
/// the other Mac and are shown as its data. Moving here only copies and verifies; that Mac frees its original later
/// with this Mac's receipt (E3).
struct RemoteCaptureSection: View {
    @Environment(\.creatorPalette) private var palette
    @Bindable var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.remoteCaptureError.isEmpty {
                Nu9veBanner(.warning, message: model.remoteCaptureError,
                            action: Nu9veInlineAction("Reintentar") { model.refreshRemoteCaptures() })
            }
            ForEach(model.shownRemoteCaptures) { device in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: device.online ? "desktopcomputer" : "desktopcomputer.trianglebadge.exclamationmark")
                            .foregroundStyle(device.online ? Color.secondary : palette.warning)
                        Text(verbatim: device.heading).fontWeight(.medium).lineLimit(1)
                        Text(device.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .padding(.vertical, 4)
                    if device.online {
                        ForEach(device.pending) { session in
                            RemoteCaptureRow(model: model, device: device, session: session).padding(.vertical, 5)
                            Divider()
                        }
                    }
                }
            }
        }
    }
}

struct RemoteCaptureRow: View {
    @Bindable var model: Model
    let device: RemoteCaptureDevice
    let session: RemoteCaptureSession
    @State private var project = ""
    private var title: String { project.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var details: String {
        var parts = [bytesLabel(session.bytes)]
        if session.createdAtLocal.count >= 16 {
            parts.append(String(session.createdAtLocal.prefix(16)).replacingOccurrences(of: "T", with: " "))
        }
        if session.durationSeconds > 0 { parts.append(Duration.seconds(session.durationSeconds).formatted(.time(pattern: .hourMinuteSecond))) }
        return parts.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: session.shownTitle).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
            }
            HStack(spacing: 6) {
                ProjectPicker(model: model, text: $project,
                              placeholder: session.projectHint.isEmpty ? "Proyecto" : "Proyecto (sugerido)",
                              prefer: [session.projectHint, model.lastTagged].filter { !$0.isEmpty }, chips: 0,
                              onPick: { project = $0 }, onSubmit: {})
                    .frame(minWidth: 140, maxWidth: 240)
                Spacer(minLength: 4)
                // Mover is the default: the other Mac keeps its original until it reads this Mac's receipt (E3).
                Menu("Mover") {
                    Button("Copiar y dejar el original en \(device.name.isEmpty ? String(localized: "la otra Mac") : device.name)") {
                        model.planRemoteCapture(device, session, move: false, project: title)
                    }
                } primaryAction: {
                    model.planRemoteCapture(device, session, move: true, project: title)
                }
                .menuStyle(.borderedButton).fixedSize().controlSize(.small)
                .disabled(title.isEmpty || model.busy)
                .help("Copia y verifica en tus discos; la otra Mac libera su original cuando lee el recibo")
            }
        }
        .onAppear { if project.isEmpty { project = session.projectHint.isEmpty ? model.project : session.projectHint } }
    }
}
