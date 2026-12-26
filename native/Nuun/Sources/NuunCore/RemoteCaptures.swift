import Foundation

// «Capturas en la M4» (docs/features/stalker-other-mac.md, E2): what the paired Macs offer to nüün through the
// suite agent (`remote_captures`), read for Inicio. Names, titles and projects come from the other Mac: they are
// shown as that Mac's data (`_untrusted`), never acted on. Mover is the default; Copiar keeps the original there.
// Freeing the original on the other Mac is E3: this only plans and copies.

public struct RemoteCaptureSession: Identifiable, Sendable, Equatable {
    public let offerID: String
    public let bundle: String
    public let sessionID: String
    public let title: String
    public let projectHint: String
    public let createdAtLocal: String
    public let durationSeconds: Double
    public let bytes: Double
    public let files: Int
    public let imported: Bool
    /// The video to look at, as the offer names it, and its size; "" when the session has none.
    public let previewPath: String
    public let previewBytes: Int64
    public var id: String { offerID }

    /// That video as a file of the other Mac, to play it without copying it.
    public func video(on device: String) -> LinkFile? {
        guard !previewPath.isEmpty, previewBytes > 0 else { return nil }
        return LinkFile(device: device, offerID: offerID, path: previewPath, bytes: previewBytes)
    }

    /// The name shown: the session's title from the other Mac, or its bundle without `.stalker`.
    public var shownTitle: String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return bundle.hasSuffix(".stalker") ? String(bundle.dropLast(8)) : bundle
    }
}

public struct RemoteCaptureDevice: Identifiable, Sendable, Equatable {
    public let deviceID: String
    public let name: String
    public let online: Bool
    /// Why it is not online: `no_address`, `unreachable`, `refused`, `not_paired`…
    public let reason: String
    public let sessions: [RemoteCaptureSession]
    public var id: String { deviceID }

    /// The sessions still to bring: offered and not in this Mac's catalog yet.
    public var pending: [RemoteCaptureSession] { sessions.filter { !$0.imported } }
    public var pendingBytes: Double { pending.reduce(0) { $0 + $1.bytes } }
    /// The oldest of the pending sessions (its local time, `YYYY-MM-DDTHH:MM±HH:MM`).
    public var pendingSince: String? { pending.map(\.createdAtLocal).filter { !$0.isEmpty }.min() }
    /// The name the other Mac gave itself.
    public var shownName: String { name.isEmpty ? String(localized: "otra Mac") : name }
    /// The pending sessions that already have a project: what «Mover N» brings together.
    public func assigned(_ chosen: [String: String]) -> [RemoteCaptureSession] {
        pending.filter { !RemoteCaptures.project(of: $0, on: deviceID, chosen: chosen).isEmpty }
    }
    /// The heading: «Capturas en la M4».
    public var heading: String { String(localized: "Capturas en \(shownName)") }

    /// What the row says next to the heading.
    public var summary: String {
        if !online {
            return reason == "no_address" ? String(localized: "sin dirección en la red local") : String(localized: "no está en línea")
        }
        guard !pending.isEmpty else { return String(localized: "nada pendiente") }
        let size = ByteCountFormatter.string(fromByteCount: Int64(pendingBytes), countStyle: .file)
        var text = pending.count == 1 ? String(localized: "1 sesión · \(size)") : String(localized: "\(pending.count) sesiones · \(size)")
        if let since = pendingSince, since.count >= 10 { text += String(localized: " · desde el \(String(since.prefix(10)))") }
        return text
    }
}

public enum RemoteCaptures {
    /// What `discover` needs to suggest a card's project by the sessions of the other Macs: when, how long and which
    /// project that Mac says. Only a suggestion the person accepts.
    public static func nearby(_ devices: [RemoteCaptureDevice]) -> JSONValue {
        .array(devices.flatMap(\.sessions).filter { !$0.projectHint.isEmpty }.prefix(500).map {
            .object(["session_id": .string($0.sessionID), "created_at_local": .string($0.createdAtLocal),
                     "duration_seconds": .number($0.durationSeconds), "name": .string($0.projectHint)])
        })
    }

    /// The answer of `remote_captures`. Devices without anything to show and online are left out of Inicio.
    public static func devices(_ data: JSONValue) -> [RemoteCaptureDevice] {
        data["devices"].array.map { device in
            RemoteCaptureDevice(
                deviceID: device["device_id"].string,
                name: String(device["name_untrusted"].string.prefix(64)),
                online: device["online"].bool,
                reason: device["reason"].string,
                sessions: device["sessions"].array.map(session))
        }
    }

    static func session(_ value: JSONValue) -> RemoteCaptureSession {
        RemoteCaptureSession(
            offerID: value["offer_id"].string, bundle: value["bundle"].string, sessionID: value["session_id"].string,
            title: String(value["title_untrusted"].string.prefix(200)),
            projectHint: value["project_hint_untrusted"]["name"].string,
            createdAtLocal: value["created_at_local"].string, durationSeconds: value["duration_seconds"].double,
            bytes: value["bytes"].double, files: Int(value["files"].double), imported: value["imported"].bool,
            previewPath: value["preview_path"].string, previewBytes: Int64(value["preview_bytes"].double))
    }

    /// The Macs Stalker's panel offers to bring from: here now, with something to bring. One that is away is said in
    /// Equipos, not here.
    public static func shown(_ devices: [RemoteCaptureDevice]) -> [RemoteCaptureDevice] {
        devices.filter { $0.online && !$0.pending.isEmpty }
    }

    /// Where a choice is kept: by session, so it stays when that Mac offers the recording again.
    public static func key(_ device: String, _ session: RemoteCaptureSession) -> String { device + "/" + session.sessionID.lowercased() }

    /// The project of a session: what was chosen here (cleared counts as none), or what the other Mac suggests.
    public static func project(of session: RemoteCaptureSession, on device: String, chosen: [String: String]) -> String {
        (chosen[key(device, session)] ?? session.projectHint).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The parameters of `remote_capture_plan_document` for one offered session.
    public static func planParameters(device: String, session: RemoteCaptureSession, move: Bool, project: String,
                                      profile: String, country: String, city: String, archive: String,
                                      policy: [String: JSONValue]) -> [String: JSONValue] {
        var params: [String: JSONValue] = ["device": .string(device), "offer_id": .string(session.offerID),
            "mode": .string(move ? "move" : "copy"), "archive": .string(archive), "project": .string(project),
            "profile": .string(profile), "country": .string(country), "city": .string(city)]
        params.merge(policy) { _, new in new }
        return params
    }

    /// Engine codes of this flow said in the person's words.
    public static func problem(_ code: String) -> String? {
        switch code {
        case "no_agent": String(localized: "El agente de la suite no corre en esta Mac: hace falta para ver lo de otra Mac")
        case "agent_outdated": String(localized: "Actualiza el agente de la suite (0.13.0 o más nuevo) para ver lo de otra Mac")
        case "peer_unreachable", "unreachable", "refused": String(localized: "La otra Mac no responde por la red local")
        case "not_paired": String(localized: "Esa Mac no está emparejada con esta")
        default: nil
        }
    }
}
