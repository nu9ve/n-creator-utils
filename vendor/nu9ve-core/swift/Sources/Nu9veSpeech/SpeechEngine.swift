import AVFAudio
import Foundation

/// A buffer of audio for an engine. `AVAudioPCMBuffer` is not `Sendable`: whoever makes one hands it over and
/// does not touch it again.
public struct SpeechAudio: @unchecked Sendable {
    public let buffer: AVAudioPCMBuffer
    public init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
}

/// Where the audio comes from.
public enum SpeechInput: Sendable {
    /// A file, read to its end.
    case file(URL)
    /// Live buffers (the microphone, a capture), until the stream finishes. All in the same format.
    case buffers(AsyncStream<SpeechAudio>)
}

/// Why an engine cannot listen.
public enum SpeechEngineError: Error, Sendable, Equatable {
    /// The engine needs a newer system (`SpeechAnalyzer` is macOS 26).
    case unavailable
    /// No language the engine has matches the setting.
    case unsupportedLanguage(String)
    /// The engine failed, with its message.
    case failed(String)
}

/// A speech-to-text engine. Apple's on-device engine is the first; an open streaming model can come later behind the
/// same protocol, and the app does not change.
public protocol SpeechEngine: Sendable {
    /// `provider` of nu9ve-transcript-v1 §2.1.
    var provider: String { get }
    /// `model` of nu9ve-transcript-v1 §2.1.
    var model: String { get }
    /// `revision` of nu9ve-transcript-v1 §2.1.
    var revision: String? { get }

    /// The BCP 47 tag the engine will listen in for the `speech.language` setting, preparing what it needs
    /// (downloading the model of that language the first time).
    func prepare(language setting: String) async throws -> String

    /// Listens to `input` in `language` (a tag `prepare` gave) and reports partials and finals until the input ends.
    /// Cancelling the stream stops the engine.
    func transcribe(_ input: SpeechInput, language: String) -> AsyncThrowingStream<SpeechEvent, any Error>
}
