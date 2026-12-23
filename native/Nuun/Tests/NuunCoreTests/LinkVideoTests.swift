import AVFoundation
import CryptoKit
import Darwin
import Foundation
import Nu9veAgentLink
import Nu9veAgentLinkTesting
import Testing
@testable import NuunCore

/// The agent's link socket, serving one file by ranges (nu9ve-link-v1 §5): a header, the bytes and a closing.
private final class FakeLinkSocket: @unchecked Sendable {
    let path = "/tmp/nuun-link-\(UUID().uuidString.prefix(8)).sock"
    private let listener: Int32
    private let content: Data
    private let lock = NSLock()
    private var ranges: [Range<Int>] = []
    /// Closes the next reply longer than this after so many bytes.
    private var cut: Int?
    private let refusal: String?
    var asked: [Range<Int>] { lock.withLock { ranges } }

    init(_ content: Data, cutAfter: Int? = nil, refusal: String? = nil) throws {
        self.content = content; cut = cutAfter; self.refusal = refusal
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes); $0[bytes.count] = 0 }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(listener, 16) == 0 else { throw POSIXError(.EIO) }
        chmod(path, 0o600)
        Thread.detachNewThread { [self] in
            while true {
                let fd = accept(listener, nil, nil)
                guard fd >= 0 else { return }
                Thread.detachNewThread { self.answer(fd) }
            }
        }
    }

    func stop() { shutdown(listener, SHUT_RDWR); close(listener); unlink(path) }

    private func answer(_ fd: Int32) {
        defer { close(fd) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        func read(_ count: Int) -> Data? {
            var data = Data(count: count)
            return data.withUnsafeMutableBytes { recv(fd, $0.baseAddress!, count, MSG_WAITALL) } == count ? data : nil
        }
        @discardableResult func send(_ data: Data) -> Bool {
            data.withUnsafeBytes { raw in
                var sent = 0
                while sent < raw.count {
                    let n = write(fd, raw.baseAddress!.advanced(by: sent), raw.count - sent)
                    if n <= 0 { return false }
                    sent += n
                }
                return true
            }
        }
        func frame(_ value: [String: Any]) {
            let body = try! JSONSerialization.data(withJSONObject: value)
            send(withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body)
        }
        guard let size = read(4), let body = read(size.reduce(0) { $0 << 8 | Int($1) }),
              let request = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let offset = request["offset"] as? Int, let length = request["length"] as? Int else { return }
        if let refusal { frame(["ok": false, "error": ["code": refusal, "message": ""]]); return }
        lock.withLock { ranges.append(offset..<offset + length) }
        frame(["ok": true, "data": ["bytes": content.count, "offset": offset, "length": length, "ends": offset + length == content.count]])
        let stop = lock.withLock { () -> Int? in
            guard let cut, length > cut else { return nil }
            self.cut = nil
            return cut
        }
        guard send(content.subdata(in: offset..<offset + (stop ?? length))), stop == nil else { return }
        let ends = offset + length == content.count
        frame(["ok": true, "data": ["sha256": ends ? SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined() as Any : NSNull()]])
    }
}

/// Looking at a recording of another Mac without copying it, and the three frames the Mac that recorded offers.
@Suite(.serialized) struct LinkVideoTests {
    /// A movie of noise (it does not compress), larger than the two ends kept, with its index at the end.
    private static func movie(in folder: URL) async throws -> URL {
        let url = folder.appendingPathComponent("screen.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.shouldOptimizeForNetworkUse = false
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0..<60 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, nil, &made)
            let buffer = try #require(made)
            CVPixelBufferLockBaseAddress(buffer, [])
            arc4random_buf(CVPixelBufferGetBaseAddress(buffer)!, CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            #expect(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    private static func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nuun-link-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    @Test func aMoviePlaysByRangesWithoutACopy() async throws {
        try await Self.withFolder { folder in
            let content = try Data(contentsOf: await Self.movie(in: folder))
            let ends = Int(LinkVideo.headBytes + LinkVideo.tailBytes)
            try #require(content.count > ends + 500_000)
            let server = try FakeLinkSocket(content)
            defer { server.stop() }
            let file = LinkFile(device: "m4", offerID: "a", path: "clase.stalker/screen.mov", bytes: Int64(content.count))
            let video = LinkVideo(file: file, socket: server.path)
            defer { video.stop() }
            let asset = video.asset()
            #expect(abs(try await asset.load(.duration).seconds - 6) < 0.2)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
            for second in [0.1, 3.0, 5.5] {
                #expect(try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image.width == 640)
            }
            #expect(video.failure == nil)
            // Only one read reaches the end, which is what makes the other Mac hash the whole file.
            #expect(server.asked.filter { $0.upperBound == content.count }.count == 1)
        }
    }

    @Test func aCutGoesOnFromWhereItWasAndARefusalIsSaid() async throws {
        try await Self.withFolder { folder in
            let content = try Data(contentsOf: await Self.movie(in: folder))
            let server = try FakeLinkSocket(content, cutAfter: 300_000)
            defer { server.stop() }
            let file = LinkFile(device: "m4", offerID: "a", path: "screen.mov", bytes: Int64(content.count))
            let video = LinkVideo(file: file, socket: server.path)
            #expect(try await video.asset().load(.duration).seconds > 2)
            video.stop()

            let gone = try FakeLinkSocket(content, refusal: "not_offered")
            defer { gone.stop() }
            let missing = LinkVideo(file: file, socket: gone.path)
            await #expect(throws: (any Error).self) { _ = try await missing.asset().load(.duration) }
        }
    }

    @Test func aReadStopsAtOnceWhenCancelled() throws {
        let server = try FakeLinkSocket(Data(count: 50_000_000))
        defer { server.stop() }
        let read = LinkRead()
        var got = 0
        #expect(throws: AgentLinkError.self) {
            try read.run(socket: server.path, file: LinkFile(device: "m4", offerID: "a", path: "x.mov", bytes: 50_000_000), offset: 0, length: 40_000_000) {
                got += $0.count
                read.cancel()
            }
        }
        #expect(got < 40_000_000)
    }

    @Test func threeFramesAreMadeOnceAndGoWithTheirSession() async throws {
        try await Self.withFolder { folder in
            let movie = try await Self.movie(in: folder)
            let previews = folder.appendingPathComponent("previews")
            try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
            let other = previews.appendingPathComponent("notas.txt")
            try Data("x".utf8).write(to: other)
            let id = "a2c64750-8de8-4a62-8658-0637980ae443"
            let pending = try JSONValue.parse(Data("""
            [{"session_id": "\(id.uppercased())", "path": "\(folder.path)", "preview_path": "screen.mov"},
             {"session_id": "\(UUID().uuidString)", "path": "\(folder.path)", "preview_path": ""},
             {"session_id": "../fuera", "path": "\(folder.path)", "preview_path": "screen.mov"}]
            """.utf8)).array
            let sessions = CapturePreviews.sessions(pending)
            #expect(sessions == [.init(id: id, video: folder.appendingPathComponent("screen.mov"))])
            #expect(await CapturePreviews.make(sessions, in: previews) == [id + ".jpg"])
            let picture = previews.appendingPathComponent(id + ".jpg")
            let image = try #require(CapturePreviews.image(try Data(contentsOf: picture)))
            #expect(image.width == 1440 && image.height == 270)
            #expect((0..<3).allSatisfy { CapturePreviews.frame($0, of: image)?.width == 480 })
            let made = try FileManager.default.attributesOfItem(atPath: picture.path)
            #expect(await CapturePreviews.make(sessions, in: previews) == [id + ".jpg"])
            #expect(try FileManager.default.attributesOfItem(atPath: picture.path)[.systemFileNumber] as? Int == made[.systemFileNumber] as? Int)

            // The offer is kept while it says what is there, and renewed when it is old or the picture changed.
            let now = Date()
            func offer(_ expires: TimeInterval, bytes: Int) throws -> JSONValue {
                try JSONValue.parse(Data("""
                {"app": "nuun-preview", "offer_id": "p", "expires_at": "\((now + expires).formatted(.iso8601))",
                 "files": [{"path": "\(id).jpg", "bytes": \(bytes), "modified": "\((made[.modificationDate] as! Date).formatted(.iso8601).dropLast()).123456789Z"}]}
                """.utf8))
            }
            let size = made[.size] as! Int
            let good = try offer(CapturePreviews.life, bytes: size)
            #expect(CapturePreviews.current(good, names: [id + ".jpg"], folder: previews, now: now))
            #expect(!CapturePreviews.current(good, names: [], folder: previews, now: now))
            #expect(!CapturePreviews.current(try offer(3600, bytes: size), names: [id + ".jpg"], folder: previews, now: now))
            #expect(!CapturePreviews.current(try offer(CapturePreviews.life, bytes: 1), names: [id + ".jpg"], folder: previews, now: now))
            #expect(CapturePreviews.files([good], device: "m4") == [id: LinkFile(device: "m4", offerID: "p", path: id + ".jpg", bytes: Int64(size))])

            #expect(await CapturePreviews.make([], in: previews).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: picture.path))
            #expect(FileManager.default.fileExists(atPath: other.path))
            #expect(FileManager.default.fileExists(atPath: movie.path))
        }
    }

    /// Offered once, kept while nothing changes, and withdrawn with the last session; never mixed with nüün's offers.
    @Test func theFramesAreOfferedApartAndWithdrawn() async throws {
        try await Self.withFolder { folder in
            _ = try await Self.movie(in: folder)
            let previews = folder.appendingPathComponent("previews")
            let offered = Offers()
            let agent = try FakeSuiteAgent(capabilities: ["link_v1"]) { method, params in ["data": offered.answer(method, params)] }
            defer { agent.stop() }
            let link = AgentLink(engines: agent.engines)
            let session = CapturePreviews.Session(id: "a2c64750-8de8-4a62-8658-0637980ae443", video: folder.appendingPathComponent("screen.mov"))
            try await CapturePreviews.publish(link, [session], folder: previews)
            try await CapturePreviews.publish(link, [session], folder: previews)
            #expect(offered.calls == ["link_offers", "link_offer", "link_offers"])
            #expect(offered.apps == [CapturePreviews.app])
            try await CapturePreviews.publish(link, [], folder: previews)
            #expect(offered.calls.suffix(2) == ["link_offers", "link_withdraw"])
        }
    }
}

private final class Offers: @unchecked Sendable {
    private let lock = NSLock()
    private var offers: [[String: Any]] = []
    private(set) var calls: [String] = []
    private(set) var apps: Set<String> = []
    func answer(_ method: String, _ params: [String: Any]) -> [String: Any] {
        lock.withLock {
            calls.append(method)
            if let app = params["app"] as? String { apps.insert(app) }
            switch method {
            case "link_offer":
                let root = params["root"] as! String
                let files = (params["files"] as! [[String: Any]]).map { file -> [String: Any] in
                    let info = try! FileManager.default.attributesOfItem(atPath: root + "/" + (file["path"] as! String))
                    return ["path": file["path"]!, "bytes": info[.size]!, "modified": (info[.modificationDate] as! Date).formatted(.iso8601)]
                }
                let offer: [String: Any] = ["app": params["app"]!, "offer_id": "p\(calls.count)", "files": files,
                                            "expires_at": Date().addingTimeInterval(Double(params["expires_in"] as! Int)).formatted(.iso8601)]
                offers.append(offer)
                return offer
            case "link_withdraw": offers.removeAll { $0["offer_id"] as? String == params["offer_id"] as? String }; return [:]
            default: return ["offers": offers]
            }
        }
    }
}
