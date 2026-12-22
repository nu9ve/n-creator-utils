#if os(macOS)
import AppKit
import AVFoundation
import CoreMedia
import CoreVideo
import ScreenCaptureKit

/// The window as the window server composes it: glass, vibrancy and Metal included. ScreenCaptureKit gives a process
/// its own windows without the screen-recording permission (`getCurrentProcessShareableContent`, macOS 14.4), also
/// when other windows cover them. The window must be ordered in, with an alpha above 0.
extension ShellSnapshot {
    /// Why a live capture was not possible.
    public enum LiveFailure: Error, Equatable {
        /// The window server does not list the window: it is not ordered in, or there is no graphic session.
        case windowNotOnScreen
        /// The recording ended with this reason.
        case recording(String)
    }

    /// The window at the scale of its display, as composed on screen.
    @MainActor
    public static func liveBitmap(of window: NSWindow) async throws -> NSBitmapImageRep {
        let filter = try await liveFilter(of: window)
        let configuration = liveConfiguration(filter, maxWidth: nil)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return NSBitmapImageRep(cgImage: image)
    }

    /// Records the window to an H.264 `.mp4` for `seconds` at 30 frames per second, while `play` runs (what the clip
    /// shows). `maxWidth` is in pixels.
    ///
    /// Frame by frame and not with an `SCStream`: during a stream, macOS replaces the window's three buttons with its
    /// «being shared» pill, and the clip would show it.
    @MainActor
    public static func recordLive(
        _ window: NSWindow,
        seconds: Double,
        to url: URL,
        maxWidth: Int = 1280,
        play: (@MainActor () async throws -> Void)? = nil
    ) async throws {
        let filter = try await liveFilter(of: window)
        let configuration = liveConfiguration(filter, maxWidth: maxWidth)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: configuration.width,
            AVVideoHeightKey: configuration.height
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        guard writer.startWriting() else { throw LiveFailure.recording(String(describing: writer.error)) }
        writer.startSession(atSourceTime: .zero)

        let playing = Task { @MainActor in try await play?() }
        defer { playing.cancel() }
        let start = ContinuousClock.now
        var next = Duration.zero
        var frames = 0
        while next < .seconds(seconds) {
            try await Task.sleep(until: start + next)
            let at = ContinuousClock.now - start
            let sample = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: configuration)
            if input.isReadyForMoreMediaData, let image = sample.imageBuffer {
                if adaptor.append(image, withPresentationTime: CMTime(seconds: at / .seconds(1), preferredTimescale: 600)) {
                    frames += 1
                }
            }
            // A slow capture skips frames; it does not slow the clip down.
            next = max(next + .milliseconds(33), ContinuousClock.now - start)
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed, frames > 1 else {
            throw LiveFailure.recording(writer.error.map { String(describing: $0) } ?? "\(frames) frames")
        }
        // `play` may outlast the clip; an error it already gave means that the clip does not show what it should.
        playing.cancel()
        do { try await playing.value } catch is CancellationError {}
    }

    @MainActor
    private static func liveFilter(of window: NSWindow) async throws -> SCContentFilter {
        let id = CGWindowID(max(0, window.windowNumber))
        let found: SCWindow? = try await withCheckedThrowingContinuation { continuation in
            SCShareableContent.getCurrentProcessShareableContent { content, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    nonisolated(unsafe) let match = content?.windows.first { $0.windowID == id }
                    continuation.resume(returning: match)
                }
            }
        }
        guard let found else { throw LiveFailure.windowNotOnScreen }
        return SCContentFilter(desktopIndependentWindow: found)
    }

    private static func liveConfiguration(_ filter: SCContentFilter, maxWidth: Int?) -> SCStreamConfiguration {
        let scale = Double(filter.pointPixelScale)
        let width = filter.contentRect.width * scale
        let shrink = maxWidth.map { min(1, Double($0) / max(1, width)) } ?? 1
        let configuration = SCStreamConfiguration()
        // Even sizes: H.264 takes no odd ones.
        configuration.width = max(2, Int(width * shrink / 2) * 2)
        configuration.height = max(2, Int(filter.contentRect.height * scale * shrink / 2) * 2)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        return configuration
    }
}

#endif
