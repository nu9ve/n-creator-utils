import NuunCore
import SwiftUI

// «Mover 4» on the other Mac's group (stalker-other-mac.md §11): one reviewed plan per recording, all shown together
// and applied with one «Aplicar», on the same run as «Poner al día». A recording without a project stays in the list.

/// One recording of another Mac being prepared in a run.
struct RemoteMove {
    let device: RemoteCaptureDevice
    let session: RemoteCaptureSession
    let move: Bool
    let project: String
    var source: String { "nu9ve-link://\(device.deviceID)/\(session.offerID)" }
    var key: String { "stalker:" + source }
    var item: SaveAllItem {
        SaveAllItem(id: key, title: session.shownTitle,
                    detail: [project, device.shownName, bytesLabel(session.bytes)].joined(separator: " · "), action: .plan(key))
    }
}

extension Model {
    /// The project of a recording: what was chosen here, or what Stalker suggests from that Mac.
    func remoteProject(_ device: RemoteCaptureDevice, _ session: RemoteCaptureSession) -> String {
        RemoteCaptures.project(of: session, on: device.deviceID, chosen: remoteProjects)
    }

    func moveRemoteCaptures(_ device: RemoteCaptureDevice, move: Bool) {
        guard !busy, !saveAllUpdating else { return }
        guard !archive.isEmpty else { error = String(localized: "Elige el disco de archivo antes de traer sesiones de otra Mac"); return }
        let moves = device.assigned(remoteProjects).map {
            RemoteMove(device: device, session: $0, move: move, project: remoteProject(device, $0))
        }
        guard !moves.isEmpty else { return }
        forgetRemoteMoves(except: Set(moves.map(\.key)))
        remoteMoves = Dictionary(moves.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for item in moves.map(\.item) { catchupOutcomes[item.id] = nil }
        startFlowRun(moves.map(\.item), title: String(localized: "Traer de \(device.shownName)"))
        flowRun?.snapshot = Dictionary(moves.map { ($0.key, $0.item) }, uniquingKeysWith: { a, _ in a })
        flowRun?.loading = Set(moves.map(\.key))
        Task { for step in moves { await prepareRemoteMove(step.key) } }
    }

    /// The plan of one recording joins the run. What fails says why on its own row and does not stop the others.
    func prepareRemoteMove(_ key: String) async {
        guard let step = remoteMoves[key], flowRun?.stage == .review else { return }
        flowRun?.loading.insert(key)
        catchupOutcomes[key] = nil
        defer { flowRun?.loading.remove(key) }
        do {
            let document = try await oneShot("remote_capture_plan_document", remotePlanParameters(step.device, step.session, move: step.move, project: step.project)).string
            // The run was closed, or the recording taken out of it, while its plan was being read.
            guard remoteMoves[key] != nil, flowRun?.ids.contains(key) == true else { return }
            try await saveDraft(["key": .string(key), "document": .string(document), "include": .bool(true)])
            flowRun?.review = nil
        } catch {
            let code = (error as? BackendFailure)?.code ?? ""
            catchupOutcomes[key] = RemoteCaptures.problem(code) ?? error.localizedDescription
        }
    }

    /// Closing the run forgets its plans: the recordings are still offered, and «Mover» reads them again.
    func forgetRemoteMoves(except kept: Set<String> = []) {
        let keys = remoteMoves.keys.filter { !kept.contains($0) }.sorted()
        guard !keys.isEmpty else { return }
        for key in keys { remoteMoves[key] = nil }
        Task {
            // One asked for again meanwhile keeps its new plan.
            for key in keys where remoteMoves[key] == nil {
                do { try await saveDraft(["key": .string(key)]) } catch { self.error = error.localizedDescription }
            }
        }
    }

    func remotePlanParameters(_ device: RemoteCaptureDevice, _ session: RemoteCaptureSession, move: Bool, project: String) -> [String: JSONValue] {
        let onlineWork = volumes.contains { $0["id"].string == work && $0["online"].bool }
        return RemoteCaptures.planParameters(device: device.deviceID, session: session, move: move, project: project,
            profile: profile, country: country, city: city, archive: archive,
            policy: IngestPolicy.parameters(archiveOnly: noWork || !onlineWork, skipWork: noWork, deferWork: deferWork, work: work))
    }
}
