import Foundation
import Nu9veJSON
import Nu9veTranscript

/// A word of a final utterance, with its time in seconds from the start of the audio.
public struct SpeechWord: Sendable, Equatable {
    public let start: Double
    public let end: Double
    public let word: String
    public let confidence: Double?

    public init(start: Double, end: Double, word: String, confidence: Double? = nil) {
        self.start = start
        self.end = end
        self.word = word
        self.confidence = confidence
    }
}

/// What a speech engine reports while it listens.
public enum SpeechEvent: Sendable, Equatable {
    /// The text of utterance `u` so far; the next partial of the same `u` replaces it.
    case partial(u: Int64, text: String, at: Double)
    /// Utterance `u` closed, with its time range and its words.
    case final(u: Int64, text: String, start: Double, end: Double, words: [SpeechWord])
}

/// One session of live transcription: turns the events of an engine into the lines of `captions.ndjson`
/// (nu9ve-transcript-v1 §4) and, at the end, into a transcript in normal form (§2, §3). Engine independent.
public struct SpeechSession: Sendable {
    public let provider: String
    public let model: String
    public let revision: String?
    /// The BCP 47 tag of the language heard.
    public let language: String?
    /// The instant of second 0 with the recording clock (recording v1 §5), when the audio is aligned to one.
    public let epochUS: Int64?

    public private(set) var finals: [(u: Int64, text: String, start: Double, end: Double, words: [SpeechWord])] = []
    private var closed: Set<Int64> = []
    private var lastTime = 0.0

    public init(provider: String, model: String, revision: String? = nil, language: String?, epochUS: Int64? = nil) {
        self.provider = provider
        self.model = model
        self.revision = revision
        self.language = language
        self.epochUS = epochUS
    }

    /// Takes one event and gives the caption line to append (without its newline), or nil when there is nothing
    /// new to say: a partial of a closed utterance, or a second final of the same one.
    public mutating func apply(_ event: SpeechEvent) -> Data? {
        let line: JSONValue
        switch event {
        case .partial(let u, let text, let at):
            guard !closed.contains(u) else { return nil }
            lastTime = max(lastTime, at)
            line = Self.caption(t: at, u: u, kind: "partial", text: text)
        case .final(let u, let text, let start, let end, let words):
            guard closed.insert(u).inserted else { return nil }
            finals.append((u, text, start, end, words))
            lastTime = max(lastTime, end)
            line = Self.caption(t: end, u: u, kind: "final", text: text)
        }
        let data = Data(line.canonicalText.utf8)
        return Transcript.captionProblem(data) == nil ? data : nil
    }

    static func caption(t: Double, u: Int64, kind: String, text: String) -> JSONValue {
        // §4: captions carry no control characters; a newline inside an utterance becomes a space.
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.map {
            $0.value < 0x20 || (0x7F...0x9F).contains($0.value) ? " " : $0
        }))
        return ["t": JSONValue.double(max(0, t)) ?? 0, "u": .int64(u), "kind": .string(kind), "text": .string(clean)]
    }

    /// The transcript so far, in normal form: the finals as segments and their words. `duration` is the length of
    /// the audio when it is known; otherwise the end of the last thing heard.
    public func transcript(duration: Double? = nil) -> JSONValue {
        let ordered = finals.sorted { $0.u < $1.u }
        var doc: JSONObject = [
            "contract": .string(Transcript.contract),
            "provider": .string(provider),
            "model": .string(model),
            "duration": JSONValue.double(max(0, duration ?? lastTime)) ?? 0,
            "text": .string(ordered.map(\.text).joined(separator: " ")),
            "words": .array(ordered.flatMap(\.words).map { w in
                var row: JSONObject = ["start": JSONValue.double(w.start) ?? 0, "end": JSONValue.double(w.end) ?? 0,
                                       "word": .string(w.word)]
                if let c = w.confidence, c.isFinite { row["confidence"] = JSONValue.double(min(1, max(0, c))) }
                return .object(row)
            }),
            "segments": .array(ordered.map { f in
                ["start": JSONValue.double(f.start) ?? 0, "end": JSONValue.double(f.end) ?? 0, "text": .string(f.text)]
            }),
            "events": [],
        ]
        if let revision { doc["revision"] = .string(revision) }
        if let language { doc["language"] = .string(language) }
        if let epochUS { doc["epoch_us"] = .int64(epochUS) }
        let value = JSONValue.object(doc)
        // A field an engine filled badly (a provider with capitals, say) is dropped rather than failing the note.
        guard Transcript.shapeProblem(value) == nil else {
            for key in ["revision", "language", "epoch_us", "model", "provider"] { doc[key] = Optional<JSONValue>.none }
            return Transcript.normalize(.object(doc))
        }
        return Transcript.normalize(value)
    }
}

/// Appends the lines of `captions.ndjson` (nu9ve-transcript-v1 §4): append only, `0600`, one line per call.
public final class CaptionsWriter: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()

    public init(url: URL) throws {
        fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path]) }
    }

    deinit { close(fd) }

    /// Writes `line` and its newline; a line that is not one of §4 is not written.
    public func append(_ line: Data) throws {
        guard Transcript.captionProblem(line) == nil else { return }
        let bytes = [UInt8](line) + [UInt8(ascii: "\n")]
        lock.lock()
        defer { lock.unlock() }
        let written = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard written == bytes.count else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

/// The language to ask an engine for, from the `speech.language` setting (nu9ve-settings-v1 §4).
public enum SpeechLanguage {
    /// BCP 47 tags to try in order: the setting with the region of the current locale first, when the setting has
    /// none, then the setting itself. `auto` means the current locale, for engines without detection.
    public static func candidates(setting: String, current: String) -> [String] {
        let tag = setting == "auto" ? current : setting
        let parts = tag.split(separator: "-")
        let currentParts = current.split(separator: "-")
        guard parts.count == 1, currentParts.count > 1, let region = currentParts.last, region.count == 2 else {
            return [tag]
        }
        return ["\(tag)-\(region)", tag]
    }
}
