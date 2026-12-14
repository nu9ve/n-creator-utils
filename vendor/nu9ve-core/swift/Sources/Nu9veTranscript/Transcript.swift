import Foundation
import Nu9veJSON

/// nu9ve-transcript-v1: one document (§2), its normal form (§3) and the lines of live captions (§4), case by case
/// like the reference, `scripts/transcript-examples.py`.
public enum Transcript {
    public static let contract = "nu9ve-transcript/1"
    /// §1: a document is read up to this size.
    public static let maxDocument = 64 * 1024 * 1024
    /// §4: one line of `captions.ndjson`, without its newline.
    public static let maxCaptionLine = 16 * 1024
    static let maxSafe: Int64 = (1 << 53) - 1
    static let required = ["contract", "duration", "text", "words", "segments"]
    /// §3: a longer gap, or a longer segment, starts a new segment.
    static let gap = 0.9
    static let span = 8.0
    /// §3: the shortest a row lasts.
    static let minimum = 0.001

    // MARK: §2 one document

    static func control(_ s: Unicode.Scalar, allowLines: Bool = false) -> Bool {
        if allowLines && (s == "\n" || s == "\r" || s == "\t") { return false }
        return s.value < 0x20 || (0x7F...0x9F).contains(s.value)
    }

    static func shortText(_ value: JSONValue?, _ max: Int) -> Bool {
        guard let s = value?.stringValue else { return false }
        return (1...max).contains(s.unicodeScalars.count) && !s.unicodeScalars.contains { control($0) }
    }

    /// A finite JSON number as a double; booleans are not numbers.
    static func number(_ value: JSONValue?) -> Double? {
        guard let n = value?.numberValue?.double, n.isFinite else { return nil }
        return n
    }

    static func optional(_ doc: JSONObject, _ key: String, _ ok: (JSONValue) -> Bool) -> Bool {
        guard let value = doc[key], !value.isNull else { return true }
        return ok(value)
    }

    static func isLower(_ c: UInt8) -> Bool { (0x61...0x7A).contains(c) }
    static func isDigit(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) }
    static func isAlnum(_ c: UInt8) -> Bool { isDigit(c) || isLower(c) || (0x41...0x5A).contains(c) }

    static func isLanguage(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false).map { Array($0.utf8) }
        guard let first = parts.first, (2...3).contains(first.count), first.allSatisfy(isLower) else { return false }
        return parts.dropFirst().allSatisfy { (2...8).contains($0.count) && $0.allSatisfy(isAlnum) }
    }

    static func isProvider(_ value: String) -> Bool {
        let b = Array(value.utf8)
        guard (1...64).contains(b.count), isLower(b[0]) else { return false }
        return b.allSatisfy { isLower($0) || isDigit($0) || $0 == UInt8(ascii: "_") }
    }

    static func rowOK(_ value: JSONValue, textKey: String, extra: (JSONObject) -> Bool = { _ in true }) -> Bool {
        guard let row = value.objectValue, number(row["start"]) != nil, number(row["end"]) != nil,
              row[textKey]?.stringValue != nil else { return false }
        guard optional(row, "confidence", { number($0).map { 0...1 ~= $0 } ?? false }),
              optional(row, "speaker_id", { shortText($0, 64) }) else { return false }
        return extra(row)
    }

    static func rowsOK(_ value: JSONValue?, textKey: String, extra: (JSONObject) -> Bool = { _ in true }) -> Bool {
        guard let rows = value?.arrayValue else { return false }
        return rows.allSatisfy { rowOK($0, textKey: textKey, extra: extra) }
    }

    static func eventKindOK(_ row: JSONObject) -> Bool {
        guard let kind = row["kind"]?.stringValue else { return false }
        return kind.unicodeScalars.count <= 64 && !kind.unicodeScalars.contains { control($0) }
    }

    /// §2.4 without the normal form: the first reason `doc` is not a transcript, or nil.
    public static func shapeProblem(_ value: JSONValue) -> String? {
        guard let doc = value.objectValue else { return "not_object" }
        for key in required where doc[key] == nil { return "missing_" + key }
        guard doc["contract"]?.stringValue == contract else { return "unknown_contract" }
        guard let duration = number(doc["duration"]), duration >= 0 else { return "bad_duration" }
        guard optional(doc, "language", { $0.stringValue.map(isLanguage) ?? false }) else { return "bad_language" }
        guard optional(doc, "provider", { $0.stringValue.map(isProvider) ?? false }) else { return "bad_provider" }
        guard optional(doc, "model", { shortText($0, 256) }) else { return "bad_model" }
        guard optional(doc, "revision", { shortText($0, 128) }) else { return "bad_revision" }
        guard optional(doc, "epoch_us", { v in v.numberValue?.int64.map { 0...maxSafe ~= $0 } ?? false })
        else { return "bad_epoch" }
        guard doc["text"]?.stringValue != nil else { return "bad_text" }
        guard rowsOK(doc["words"], textKey: "word") else { return "bad_words" }
        guard rowsOK(doc["segments"], textKey: "text") else { return "bad_segments" }
        guard optional(doc, "events", { rowsOK($0, textKey: "text", extra: eventKindOK) }) else { return "bad_events" }
        return nil
    }

    /// §2.4 on a parsed value: nil when it is a transcript in normal form.
    public static func problem(of value: JSONValue) -> String? {
        if let found = shapeProblem(value) { return found }
        let normal = normalize(value)
        for key in ["text", "words", "segments", "events"] where !sameValue(normal[key]!, value[key] ?? .array([])) {
            return "not_canonical"
        }
        return nil
    }

    /// §2.4 on a document's bytes.
    public static func problem(of data: Data) -> String? {
        if data.count > maxDocument { return "too_large" }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return "bom" }
        guard let value = try? JSONValue(parsing: data) else { return "not_json" }
        return problem(of: value)
    }

    /// §3: equal JSON with numbers compared by their value, so `1` equals `1.0`.
    public static func sameValue(_ a: JSONValue, _ b: JSONValue) -> Bool {
        switch (a, b) {
        case (.number(let x), .number(let y)): return x.double == y.double
        case (.array(let x), .array(let y)): return x.count == y.count && zip(x, y).allSatisfy(sameValue)
        case (.object(let x), .object(let y)):
            return x.count == y.count && x.allSatisfy { key, value in y[key].map { sameValue(value, $0) } ?? false }
        default: return a == b
        }
    }

    // MARK: §3 the normal form

    /// Unicode's White_Space property, the only characters §3 trims.
    static func whiteSpace(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: return true
        default: return false
        }
    }

    /// §3 step 1: every control character becomes a space, then White_Space is trimmed from both ends.
    public static func clean(_ text: String, allowLines: Bool = false) -> String {
        var scalars = text.unicodeScalars.map { control($0, allowLines: allowLines) ? " " : $0 }
        while let last = scalars.last, whiteSpace(last) { scalars.removeLast() }
        let start = scalars.firstIndex { !whiteSpace($0) } ?? scalars.endIndex
        var out = String.UnicodeScalarView()
        out.append(contentsOf: scalars[start...])
        return String(out)
    }

    /// Python's `max` and `min` of two floats: the first unless the second is strictly beyond it.
    static func pyMax(_ a: Double, _ b: Double) -> Double { b > a ? b : a }
    static func pyMin(_ a: Double, _ b: Double) -> Double { b < a ? b : a }

    /// §3 step 2.
    public static func clamp(start: Double, end: Double, duration: Double, event: Bool) -> (start: Double, end: Double) {
        var start = pyMax(0, start)
        var end = pyMax(start + minimum, end)
        if duration > 0 {
            start = pyMin(start, event ? pyMax(0, duration - minimum) : duration)
            end = pyMin(pyMax(start + minimum, end), duration)
        }
        return (start, end)
    }

    static func double(_ value: Double) -> JSONValue { JSONValue.double(value) ?? .null }

    /// §3 step 3: stable by start, then end.
    static func byTime(_ rows: [JSONObject]) -> [JSONObject] {
        rows.enumerated().sorted { a, b in
            let ka = (number(a.element["start"])!, number(a.element["end"])!)
            let kb = (number(b.element["start"])!, number(b.element["end"])!)
            return ka != kb ? ka < kb : a.offset < b.offset
        }.map(\.element)
    }

    static func normalRows(_ rows: [JSONValue], textKey: String, duration: Double) -> [JSONValue] {
        let clamped = rows.map { value -> JSONObject in
            var row = value.objectValue!
            let t = clamp(start: number(row["start"])!, end: number(row["end"])!, duration: duration, event: false)
            row["start"] = double(t.start)
            row["end"] = double(t.end)
            row[textKey] = .string(clean(row[textKey]!.stringValue!))
            return row
        }
        return byTime(clamped).filter { row in
            !(row[textKey]!.stringValue!.isEmpty) && number(row["end"])! > number(row["start"])!
        }.map(JSONValue.object)
    }

    static func normalEvents(_ rows: [JSONValue], duration: Double) -> [JSONValue] {
        let clamped = rows.map { value -> JSONObject in
            var row = value.objectValue!
            let t = clamp(start: number(row["start"])!, end: number(row["end"])!, duration: duration, event: true)
            row["start"] = double(t.start)
            row["end"] = double(t.end)
            return row
        }
        return byTime(clamped).filter { !clean($0["text"]!.stringValue!).isEmpty }.map(JSONValue.object)
    }

    /// §3 step 5: words grouped while the gap is at most 0.9 s and the segment at most 8 s.
    static func segments(from words: [JSONValue]) -> [JSONValue] {
        var segments: [JSONValue] = []
        var current: [JSONValue] = []
        func flush() {
            let text = clean(current.map { $0["word"]!.stringValue! }.joined(separator: " "))
            segments.append(["start": current.first!["start"]!, "end": current.last!["end"]!, "text": .string(text)])
        }
        for word in words {
            if let first = current.first, let last = current.last,
               number(word["start"])! - number(last["end"])! > gap || number(word["end"])! - number(first["start"])! > span {
                flush()
                current = []
            }
            current.append(word)
        }
        if !current.isEmpty { flush() }
        return segments
    }

    /// §3: the normal form of a document that passes `shapeProblem`.
    public static func normalize(_ value: JSONValue) -> JSONValue {
        var doc = value.objectValue!
        let duration = number(doc["duration"])!
        let words = normalRows(doc["words"]!.arrayValue!, textKey: "word", duration: duration)
        var segments = normalRows(doc["segments"]!.arrayValue!, textKey: "text", duration: duration)
        if segments.isEmpty && !words.isEmpty { segments = Self.segments(from: words) }
        let events = normalEvents(doc["events"]?.arrayValue ?? [], duration: duration)
        var text = clean(doc["text"]!.stringValue!, allowLines: true)
        if text.isEmpty { text = clean(segments.map { $0["text"]!.stringValue! }.joined(separator: " ")) }
        doc["text"] = .string(text)
        doc["words"] = .array(words)
        doc["segments"] = .array(segments)
        doc["events"] = .array(events)
        return .object(doc)
    }

    // MARK: §4 live captions

    /// §4: the first reason a line of `captions.ndjson` is not one, or nil.
    public static func captionProblem(_ line: some Collection<UInt8>) -> String? {
        if line.count > maxCaptionLine { return "too_large" }
        guard let value = try? JSONValue(parsing: Data(line)) else { return "not_json" }
        guard let doc = value.objectValue else { return "not_object" }
        for key in ["t", "u", "kind", "text"] where doc[key] == nil { return "missing_" + key }
        guard let t = number(doc["t"]), t >= 0 else { return "bad_t" }
        guard let u = doc["u"]?.numberValue?.int64, 0...maxSafe ~= u else { return "bad_u" }
        guard let kind = doc["kind"]?.stringValue, kind == "partial" || kind == "final" else { return "bad_kind" }
        guard let text = doc["text"]?.stringValue, !text.unicodeScalars.contains(where: { control($0) }) else {
            return "bad_text"
        }
        return nil
    }

    /// §4: what a viewer shows: the finals in utterance order and the open partial, if any.
    public struct CaptionsView: Sendable, Equatable {
        public private(set) var finals: [Int64: String] = [:]
        public private(set) var partial: (u: Int64, text: String)?

        public init() {}

        /// The finals so far, in utterance order.
        public var finalTexts: [String] { finals.keys.sorted().map { finals[$0]! } }

        /// Reads one line; an invalid one is skipped.
        public mutating func read(_ line: some Collection<UInt8>) {
            guard captionProblem(line) == nil, let doc = try? JSONValue(parsing: Data(line)) else { return }
            let u = doc["u"]!.numberValue!.int64!
            let text = doc["text"]!.stringValue!
            if finals[u] != nil { return }
            if doc["kind"]?.stringValue == "final" {
                finals[u] = text
                if partial?.u == u { partial = nil }
            } else if partial.map({ u >= $0.u }) ?? true {
                partial = (u, text)
            }
        }

        public static func == (a: CaptionsView, b: CaptionsView) -> Bool {
            a.finals == b.finals && a.partial?.u == b.partial?.u && a.partial?.text == b.partial?.text
        }
    }
}
