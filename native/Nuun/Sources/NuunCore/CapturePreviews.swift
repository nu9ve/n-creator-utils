import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Nu9veAgentLink
import UniformTypeIdentifiers

// Three frames of each recording for the other Macs (docs/features/stalker-other-mac.md §10). The Mac that recorded
// makes them, since it has the video, and offers them apart from the sessions, as the app `nuun-preview`: a nüün that
// does not know them sees the same offers as before. One small picture per session, because each file read from
// another Mac costs a connection.

public enum CapturePreviews {
    public static let app = "nuun-preview"
    public static let positions = [0.1, 0.5, 0.9]
    /// Each frame's place in the picture.
    static let cell = CGSize(width: 480, height: 270)
    /// As long as the offers of the sessions (remote_capture.rs `OFFER_TTL`), renewed with less than half left.
    static let life: TimeInterval = 3 * 86_400

    public struct Session: Sendable, Equatable {
        public let id: String
        public let video: URL
        public init(id: String, video: URL) { self.id = id; self.video = video }
    }

    /// The sessions of `capture_overview`'s `pending` that have a video.
    public static func sessions(_ pending: [JSONValue]) -> [Session] {
        pending.compactMap { capture in
            guard let id = UUID(uuidString: capture["session_id"].string), !capture["preview_path"].string.isEmpty else { return nil }
            return Session(id: id.uuidString.lowercased(),
                           video: URL(fileURLWithPath: capture["path"].string).appendingPathComponent(capture["preview_path"].string))
        }
    }

    // MARK: The Mac that recorded

    /// Makes the pictures that are missing in `folder` and offers them all; those of sessions already gone go.
    public static func publish(_ link: AgentLink?, _ sessions: [Session], folder: URL) async throws {
        guard let link, link.serves("link_v1") else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = await make(sessions, in: folder)
        guard !Task.isCancelled else { return }
        func ask(_ method: String, _ params: [String: Any]) async throws -> JSONValue {
            try JSONValue.parse(await link.call(method, params: params, capability: "link_v1", timeout: .seconds(20)))
        }
        let mine = try await ask("link_offers", ["app": app])["offers"].array.filter { $0["app"].string == app }
        var keep: String?
        if !names.isEmpty {
            if let good = mine.first(where: { current($0, names: names, folder: folder) }) { keep = good["offer_id"].string } else {
                keep = try await ask("link_offer", ["app": app, "root": folder.path, "files": names.map { ["path": $0] },
                                                    "expires_in": Int(life)])["offer_id"].string
            }
        }
        for offer in mine where offer["offer_id"].string != keep {
            _ = try? await ask("link_withdraw", ["offer_id": offer["offer_id"].string])
        }
    }

    /// The names of the pictures there are now, sorted. One is made again when its video changed.
    static func make(_ sessions: [Session], in folder: URL) async -> [String] {
        let files = FileManager.default
        func modified(_ url: URL) -> Date? { (try? files.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
        var names: Set<String> = []
        for session in sessions {
            guard !Task.isCancelled else { return [] }
            let name = session.id + ".jpg", picture = folder.appendingPathComponent(name)
            guard let recorded = modified(session.video) else { continue }
            if let made = modified(picture), made >= recorded { names.insert(name); continue }
            if let data = await strip(of: session.video), (try? data.write(to: picture, options: .atomic)) != nil { names.insert(name) }
        }
        // Only its own pictures: a name that is a session's, and nothing else that may be in the folder.
        for old in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where !names.contains(old) {
            if old.hasSuffix(".jpg"), UUID(uuidString: String(old.dropLast(4))) != nil {
                try? files.removeItem(at: folder.appendingPathComponent(old))
            }
        }
        return names.sorted()
    }

    /// The offer still serves exactly these pictures as they are, for long enough.
    static func current(_ offer: JSONValue, names: [String], folder: URL, now: Date = Date()) -> Bool {
        func date(_ text: String) -> Date? { try? Date(String(text.prefix(19)) + "Z", strategy: .iso8601) }
        guard let expires = date(offer["expires_at"].string), expires.timeIntervalSince(now) > life / 2,
              offer["files"].array.map(\.["path"].string).sorted() == names else { return false }
        return offer["files"].array.allSatisfy { file in
            guard let info = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(file["path"].string).path),
                  let changed = info[.modificationDate] as? Date, let offered = date(file["modified"].string) else { return false }
            return (info[.size] as? NSNumber)?.doubleValue == file["bytes"].double && abs(changed.timeIntervalSince(offered)) < 2
        }
    }

    /// The frames of a video side by side, as a JPEG; nil when it has none that can be read.
    static func strip(of video: URL) async -> Data? {
        let asset = AVURLAsset(url: video)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = cell
        guard let context = CGContext(data: nil, width: Int(cell.width) * positions.count, height: Int(cell.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        var drawn = 0
        for (index, position) in positions.enumerated() {
            guard let frame = try? await generator.image(at: CMTime(seconds: duration * position, preferredTimescale: 600)).image else { continue }
            let size = CGSize(width: frame.width, height: frame.height)
            let scale = min(cell.width / size.width, cell.height / size.height)
            let fitted = CGSize(width: size.width * scale, height: size.height * scale)
            context.draw(frame, in: CGRect(x: CGFloat(index) * cell.width + (cell.width - fitted.width) / 2,
                                           y: (cell.height - fitted.height) / 2, width: fitted.width, height: fitted.height))
            drawn += 1
        }
        guard drawn > 0, let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }

    // MARK: The Mac that looks

    /// The pictures `device` offers, by session. Empty with a nüün there that does not make them yet.
    public static func offered(_ link: AgentLink?, device: String) async throws -> [String: LinkFile] {
        guard let link else { return [:] }
        let data = try JSONValue.parse(await link.call("link_remote", params: ["device": device, "app": app], capability: "link_v1", timeout: .seconds(20)))
        return files(data["offers_untrusted"].array, device: device)
    }

    static func files(_ offers: [JSONValue], device: String) -> [String: LinkFile] {
        var found: [String: LinkFile] = [:]
        for offer in offers where offer["app"].string == app {
            for file in offer["files"].array {
                let name = file["path"].string
                guard name.hasSuffix(".jpg"), let id = UUID(uuidString: String(name.dropLast(4))) else { continue }
                found[id.uuidString.lowercased()] = LinkFile(device: device, offerID: offer["offer_id"].string, path: name,
                                                             bytes: Int64(file["bytes"].double))
            }
        }
        return found
    }

    /// One frame of a picture: 0 the beginning, 1 the middle, 2 the end.
    public static func frame(_ index: Int, of picture: CGImage) -> CGImage? {
        let width = picture.width / positions.count
        return picture.cropping(to: CGRect(x: index * width, y: 0, width: width, height: picture.height))
    }

    /// The picture, decoded small: it comes from another machine.
    public static func image(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(cell.width) * positions.count] as CFDictionary)
    }
}
