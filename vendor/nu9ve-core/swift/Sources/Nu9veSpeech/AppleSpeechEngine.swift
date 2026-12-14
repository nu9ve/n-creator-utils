import AVFAudio
import CoreMedia
import Foundation
import Nu9veTranscript
import Speech

/// Apple's on-device engine: `SpeechAnalyzer` with `SpeechTranscriber`, in the app's process. macOS 26 and later;
/// on macOS 15 `AppleSpeechEngine.isAvailable` is false and the app hides the feature.
public struct AppleSpeechEngine: SpeechEngine {
    public let provider = "apple_speech"
    public let model = "SpeechTranscriber"
    public let revision: String? = ProcessInfo.processInfo.operatingSystemVersionString

    public init() {}

    /// Whether this system has the engine.
    public static var isAvailable: Bool {
        if #available(macOS 26, iOS 26, *) { return SpeechTranscriber.isAvailable }
        return false
    }

    public func prepare(language setting: String) async throws -> String {
        guard #available(macOS 26, iOS 26, *), SpeechTranscriber.isAvailable else { throw SpeechEngineError.unavailable }
        let locale = try await Self.locale(for: setting)
        let transcriber = Self.transcriber(locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        return locale.identifier(.bcp47)
    }

    public func transcribe(_ input: SpeechInput, language: String) -> AsyncThrowingStream<SpeechEvent, any Error> {
        AsyncThrowingStream { continuation in
            guard #available(macOS 26, iOS 26, *) else {
                continuation.finish(throwing: SpeechEngineError.unavailable)
                return
            }
            let task = Task {
                do {
                    try await Self.run(input, language: language) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    @available(macOS 26, iOS 26, *)
    static func locale(for setting: String) async throws -> Locale {
        let current = Locale.current.identifier(.bcp47)
        for tag in SpeechLanguage.candidates(setting: setting, current: current) {
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: tag)) {
                return locale
            }
        }
        throw SpeechEngineError.unsupportedLanguage(setting)
    }

    @available(macOS 26, iOS 26, *)
    static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults],
                          attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    }

    @available(macOS 26, iOS 26, *)
    static func run(_ input: SpeechInput, language: String, yield: @escaping @Sendable (SpeechEvent) -> Void) async throws {
        let locale = Locale(identifier: language)
        let transcriber = transcriber(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let reader = Task {
            var u: Int64 = 0
            for try await result in transcriber.results {
                let text = Transcript.clean(String(result.text.characters))
                if result.isFinal {
                    let words = result.text.runs.compactMap { run -> SpeechWord? in
                        guard let range = run.audioTimeRange else { return nil }
                        let word = Transcript.clean(String(result.text[run.range].characters))
                        guard !word.isEmpty else { return nil }
                        return SpeechWord(start: range.start.seconds, end: range.end.seconds, word: word,
                                          confidence: run.transcriptionConfidence)
                    }
                    yield(.final(u: u, text: text, start: result.range.start.seconds, end: result.range.end.seconds,
                                 words: words))
                    u += 1
                } else if !text.isEmpty {
                    yield(.partial(u: u, text: text, at: result.range.end.seconds))
                }
            }
        }
        do {
            try await withTaskCancellationHandler {
                switch input {
                case .file(let url):
                    let file = try AVAudioFile(forReading: url)
                    try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
                case .buffers(let buffers):
                    try await feed(buffers, to: analyzer, transcriber: transcriber)
                }
                try await reader.value
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            reader.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    /// Converts live buffers to the analyzer's format and feeds them until the stream ends.
    @available(macOS 26, iOS 26, *)
    static func feed(_ buffers: AsyncStream<SpeechAudio>, to analyzer: SpeechAnalyzer,
                     transcriber: SpeechTranscriber) async throws {
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        let (inputs, sink) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: inputs)
        var converter: AVAudioConverter?
        for await audio in buffers {
            let buffer = audio.buffer
            guard let format, buffer.format != format else {
                sink.yield(AnalyzerInput(buffer: buffer))
                continue
            }
            if converter == nil { converter = AVAudioConverter(from: buffer.format, to: format) }
            if let converter, let converted = convert(buffer, with: converter, to: format) {
                sink.yield(AnalyzerInput(buffer: converted))
            }
        }
        sink.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
    }

    /// One buffer through `converter`, which keeps its state between buffers so the resampling has no seams.
    static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter,
                        to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        let given = Given()
        // The converter calls back synchronously, within `convert`: the buffer never leaves this call.
        let input = SpeechAudio(buffer)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if given.done {
                inputStatus.pointee = .noDataNow
                return nil
            }
            given.done = true
            inputStatus.pointee = .haveData
            return input.buffer
        }
        return status == .error || output.frameLength == 0 ? nil : output
    }
}

/// Whether the converter already took the buffer of this call.
private final class Given: @unchecked Sendable {
    var done = false
}
