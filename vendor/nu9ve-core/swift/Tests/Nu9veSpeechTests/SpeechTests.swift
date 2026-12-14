import AVFAudio
import Foundation
import Nu9veJSON
import Nu9veTranscript
import Testing
@testable import Nu9veSpeech

private func text(_ line: Data?) -> String? { line.map { String(decoding: $0, as: UTF8.self) } }

@Test func aSessionWritesCaptionsAndATranscriptInNormalForm() throws {
    var session = SpeechSession(provider: "apple_speech", model: "SpeechTranscriber", revision: "Version 26.5",
                                language: "es-MX", epochUS: 1_765_648_931_000_000)
    var view = Transcript.CaptionsView()
    let events: [SpeechEvent] = [
        .partial(u: 0, text: "Hola", at: 0.5),
        .partial(u: 0, text: "Hola, esto", at: 0.8),
        .final(u: 0, text: "Hola, esto es una nota.", start: 0, end: 1.6, words: [
            SpeechWord(start: 0, end: 0.54, word: "Hola,", confidence: 0.83),
            SpeechWord(start: 0.54, end: 0.72, word: "esto", confidence: 0.99),
            SpeechWord(start: 0.72, end: 0.9, word: "es"),
            SpeechWord(start: 0.9, end: 1.14, word: "una"),
            SpeechWord(start: 1.14, end: 1.6, word: "nota."),
        ]),
        .partial(u: 0, text: "tarde", at: 1.7),
        .partial(u: 1, text: "Mañana", at: 2.4),
    ]
    var lines: [Data] = []
    for event in events {
        if let line = session.apply(event) { lines.append(line); view.read(line) }
    }
    #expect(lines.count == 4, "a partial of a closed utterance writes nothing")
    #expect(text(lines[2]) == #"{"kind":"final","t":1.6,"text":"Hola, esto es una nota.","u":0}"#)
    #expect(view.finalTexts == ["Hola, esto es una nota."])
    #expect(view.partial?.text == "Mañana")
    #expect(session.apply(.final(u: 0, text: "otra vez", start: 0, end: 1, words: [])) == nil)

    let transcript = session.transcript(duration: 4.2)
    #expect(Transcript.problem(of: transcript) == nil)
    #expect(transcript["text"] == "Hola, esto es una nota.")
    #expect(transcript["language"] == "es-MX")
    #expect(transcript["epoch_us"] == .int64(1_765_648_931_000_000))
    #expect(transcript["words"]?.arrayValue?.count == 5)
    #expect(transcript["segments"]?.arrayValue?.count == 1)
}

@Test func aTranscriptWithoutDurationEndsAtTheLastThingHeard() {
    var session = SpeechSession(provider: "apple_speech", model: "SpeechTranscriber", language: nil)
    _ = session.apply(.final(u: 0, text: "sí", start: 0.2, end: 0.6, words: [SpeechWord(start: 0.2, end: 0.6, word: "sí")]))
    let transcript = session.transcript()
    #expect(transcript["duration"]?.numberValue?.double == 0.6)
    #expect(Transcript.problem(of: transcript) == nil)
}

@Test func aBadFieldOfAnEngineIsDroppedNotFatal() {
    var session = SpeechSession(provider: "Apple Speech", model: "x", language: "Spanish")
    _ = session.apply(.final(u: 0, text: "sí", start: 0, end: 1, words: []))
    let transcript = session.transcript()
    #expect(Transcript.problem(of: transcript) == nil)
    #expect(transcript["provider"] == nil)
}

@Test func captionLinesCarryNoControlCharacters() {
    var session = SpeechSession(provider: "apple_speech", model: "x", language: nil)
    let line = session.apply(.partial(u: 0, text: "a\nb", at: 0.1))
    #expect(text(line) == #"{"kind":"partial","t":0.1,"text":"a b","u":0}"#)
}

@Test func theCaptionsWriterAppendsLines() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("captions-\(uid()).ndjson")
    defer { try? FileManager.default.removeItem(at: url) }
    let writer = try CaptionsWriter(url: url)
    try writer.append(Data(#"{"t":0.1,"u":0,"kind":"partial","text":"ho"}"#.utf8))
    try writer.append(Data("no es una línea".utf8))
    try writer.append(Data(#"{"t":0.5,"u":0,"kind":"final","text":"Hola."}"#.utf8))
    let written = try String(contentsOf: url, encoding: .utf8)
    #expect(written.split(separator: "\n").count == 2)
    let mode = (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue
    #expect(mode & 0o777 == 0o600)
}

@Test func theLanguageToAskFor() {
    #expect(SpeechLanguage.candidates(setting: "es", current: "es-MX") == ["es-MX", "es"])
    #expect(SpeechLanguage.candidates(setting: "es", current: "en-US") == ["es-US", "es"])
    #expect(SpeechLanguage.candidates(setting: "es-ES", current: "es-MX") == ["es-ES"])
    #expect(SpeechLanguage.candidates(setting: "auto", current: "es-MX") == ["es-MX"])
    #expect(SpeechLanguage.candidates(setting: "es", current: "es") == ["es"])
}

/// Apple's engine on real Spanish audio made with `say`. It downloads the Spanish model the first time, so it runs
/// only with `NU9VE_SPEECH_LIVE=1`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_SPEECH_LIVE"] == "1" && AppleSpeechEngine.isAvailable))
func appleSpeechTranscribesSpanish() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(uid())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let audio = dir.appendingPathComponent("nota.aiff")
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-v", "Eddy (Spanish (Mexico))", "-o", audio.path,
                     "Hola, esto es una nota de voz. Mañana revisamos el contrato."]
    try say.run()
    say.waitUntilExit()
    #expect(say.terminationStatus == 0)

    let engine = AppleSpeechEngine()
    let language = try await engine.prepare(language: "es")
    #expect(language.hasPrefix("es"))
    var session = SpeechSession(provider: engine.provider, model: engine.model, revision: engine.revision,
                                language: language)
    let captions = try CaptionsWriter(url: dir.appendingPathComponent("captions.ndjson"))
    var partials = 0
    for try await event in engine.transcribe(.file(audio), language: language) {
        if case .partial = event { partials += 1 }
        if let line = session.apply(event) { try captions.append(line) }
    }
    let transcript = session.transcript()
    #expect(Transcript.problem(of: transcript) == nil)
    let said = transcript["text"]?.stringValue?.lowercased() ?? ""
    #expect(said.contains("nota de voz"), "\(said)")
    #expect(said.contains("contrato"), "\(said)")
    #expect(partials > 0)
    #expect((transcript["words"]?.arrayValue?.count ?? 0) >= 8)
}

/// The same audio as live buffers of 4096 frames in the file's own format, as a capture would hand them over: the
/// engine converts them to its format. Only with `NU9VE_SPEECH_LIVE=1`.
@Test(.enabled(if: ProcessInfo.processInfo.environment["NU9VE_SPEECH_LIVE"] == "1" && AppleSpeechEngine.isAvailable))
func appleSpeechTranscribesLiveBuffers() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("speech-\(uid())", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let audio = dir.appendingPathComponent("nota.aiff")
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-v", "Eddy (Spanish (Mexico))", "-o", audio.path, "Guarda esta idea para el proyecto de luces."]
    try say.run()
    say.waitUntilExit()

    let file = try AVAudioFile(forReading: audio)
    let (buffers, sink) = AsyncStream<SpeechAudio>.makeStream()
    while file.framePosition < file.length {
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096)!
        try file.read(into: buffer)
        sink.yield(SpeechAudio(buffer))
    }
    sink.finish()

    let engine = AppleSpeechEngine()
    let language = try await engine.prepare(language: "es")
    var session = SpeechSession(provider: engine.provider, model: engine.model, language: language)
    for try await event in engine.transcribe(.buffers(buffers), language: language) { _ = session.apply(event) }
    let said = session.transcript()["text"]?.stringValue?.lowercased() ?? ""
    #expect(said.contains("idea"), "\(said)")
    #expect(said.contains("luces"), "\(said)")
}
