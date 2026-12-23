import AVFoundation
import Foundation
import Nu9veAgentLink
import UniformTypeIdentifiers

/// A video of another Mac as an `AVURLAsset`, played as it arrives and never written here. Opening each range costs
/// about a second (a TLS connection per range), and a movie's index is often at its end, so the first and the last
/// bytes are asked for together at the start and kept; the rest is streamed where the player asks, and cut when it
/// jumps elsewhere.
public final class LinkVideo: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    public let file: LinkFile
    private let socket: String
    private let queue = DispatchQueue(label: "nuun.link-video")
    private let head: Edge
    /// Up to the very end, so nothing else asks for it: reaching the end makes the other Mac read the whole file.
    private let tail: Edge?
    /// The player's requests under way; only on `queue`.
    private var active: [ObjectIdentifier: LinkRead] = [:]
    private let lock = NSLock()
    private var failed: String?

    /// The code of the error that stopped it (`interrupted`, `not_offered`…).
    public var failure: String? { lock.withLock { failed } }

    static let headBytes: Int64 = 512 << 10
    static let tailBytes: Int64 = 2 << 20

    public init(file: LinkFile, socket: String) {
        self.file = file; self.socket = socket
        let first = min(file.bytes, Self.headBytes)
        head = Edge(start: 0, length: first)
        let start = max(first, file.bytes - Self.tailBytes)
        tail = start < file.bytes ? Edge(start: start, length: file.bytes - start) : nil
        super.init()
        for edge in [head, tail].compactMap({ $0 }) {
            DispatchQueue.global(qos: .userInitiated).async { edge.load(file: file, socket: socket) }
        }
    }

    /// The asset, which asks this object for its bytes: keep both while it plays.
    public func asset() -> AVURLAsset {
        let name = file.path.split(separator: "/").last.map(String.init) ?? "video.mov"
        var parts = URLComponents()
        parts.scheme = "nuun-link"; parts.host = "video"; parts.path = "/" + name
        let asset = AVURLAsset(url: parts.url ?? URL(string: "nuun-link://video/video.mov")!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }

    public func stop() {
        head.read.cancel(); tail?.read.cancel()
        queue.async { self.active.values.forEach { $0.cancel() }; self.active = [:] }
    }

    public func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            let type = UTType(filenameExtension: (file.path as NSString).pathExtension) ?? .quickTimeMovie
            info.contentType = type.identifier
            info.contentLength = file.bytes
            info.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else { request.finishLoading(); return true }
        let start = data.requestedOffset
        let end = data.requestsAllDataToEndOfResource ? file.bytes : min(file.bytes, start + Int64(data.requestedLength))
        let read = LinkRead()
        active[ObjectIdentifier(request)] = read
        let box = Box(request)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var problem: (any Error)?
            do { try serve(from: start, to: end, read) { box.request.dataRequest?.respond(with: $0) } } catch { problem = error }
            queue.async {
                // A request the player dropped, or `stop`, has nobody waiting for its end.
                guard self.active.removeValue(forKey: ObjectIdentifier(box.request)) != nil else { return }
                if let problem {
                    self.lock.withLock { self.failed = (problem as? AgentLinkError)?.code ?? "interrupted" }
                    box.request.finishLoading(with: problem)
                } else { box.request.finishLoading() }
            }
        }
        return true
    }

    public func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        active.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }

    /// The bytes `start..<end`, from the two ends kept or from the other Mac. A cut in the middle goes on from there.
    private func serve(from start: Int64, to end: Int64, _ read: LinkRead, _ sink: (Data) -> Void) throws {
        var at = start
        var cuts = 0
        let tailStart = tail?.start ?? file.bytes
        while at < end {
            guard !read.isCancelled else { throw AgentLinkError(code: "cancelled", message: "") }
            if let edge = at < head.length ? head : at >= tailStart ? tail : nil {
                let part = try edge.bytes(from: at, to: end)
                sink(part)
                at += Int64(part.count)
                continue
            }
            do {
                try read.run(socket: socket, file: file, offset: at, length: min(end, tailStart) - at) { sink($0); at += Int64($0.count) }
            } catch let error as AgentLinkError {
                guard !read.isCancelled, ["interrupted", "unreachable"].contains(error.code), cuts < 2 else { throw error }
                cuts += 1
            }
        }
    }

    private struct Box: @unchecked Sendable {
        let request: AVAssetResourceLoadingRequest
        init(_ request: AVAssetResourceLoadingRequest) { self.request = request }
    }

    /// One end of the file, read once; whoever needs it waits for it.
    private final class Edge: @unchecked Sendable {
        let start: Int64, length: Int64
        let read = LinkRead()
        private let ready = NSCondition()
        private var result: Result<Data, any Error>?
        init(start: Int64, length: Int64) { self.start = start; self.length = length }

        func load(file: LinkFile, socket: String) {
            var data = Data()
            var outcome: Result<Data, any Error>
            var tries = 0
            repeat {
                data = Data()
                tries += 1
                outcome = Result { try read.run(socket: socket, file: file, offset: start, length: length) { data.append($0) }; return data }
                if case .success = outcome { break }
            } while tries < 3 && !read.isCancelled
            ready.lock(); result = outcome; ready.broadcast(); ready.unlock()
        }

        func bytes(from: Int64, to end: Int64) throws -> Data {
            ready.lock()
            while result == nil { ready.wait() }
            let data = result!
            ready.unlock()
            return try data.get().subdata(in: Int(from - start)..<Int(min(end, start + length) - start))
        }
    }
}
