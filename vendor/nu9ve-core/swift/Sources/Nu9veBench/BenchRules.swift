import Foundation

/// nu9ve-bench-v1 (contracts/nu9ve-bench-v1.md) in Swift: the validator, the §5 summary, the §5.2 slope, the §5.1
/// reduction and the §8 comparison, with the same answers as `scripts/nu9ve_bench.py` and `rust/nu9ve-bench`
/// (checked against data/bench-examples-v1.json).
public enum Bench {
    public static let contract = "nu9ve-bench/1"
    /// §1: at most this many bytes in a line, without its newline.
    public static let maxLine = 64 * 1024
    /// §5.1: at most this many samples in each series of `resources`.
    public static let maxResourceSamples = 10_000
    /// §5.2: the quality metric of a soak with the memory growth per iteration, and its companion.
    public static let soakSlope = "memory_slope_bytes_per_iter"
    public static let soakGrowth = "rss_end_minus_start_bytes"

    static let maxSafe: UInt64 = (1 << 53) - 1
    static let distributions = ["wall_ms", "cpu_ms", "startup_ms"]
    static let metricNames: Set<String> = Set(distributions + ["peak_memory", "temp_disk_bytes", "throughput", "resources"])
}

/// Why a run or a line does not follow the contract: the codes of `run_problem` in the references.
public enum BenchProblem: String, Sendable, Hashable, CaseIterable, CustomStringConvertible {
    case notObject = "not_object"
    case missingField = "missing_field"
    case wrongType = "wrong_type"
    case badNumber = "bad_number"
    case unknownContract = "unknown_contract"
    case badRunID = "bad_run_id"
    case badTime = "bad_time"
    case badName = "bad_name"
    case badCase = "bad_case"
    case badSubject = "bad_subject"
    case badMachine = "bad_machine"
    case badInputs = "bad_inputs"
    case badParams = "bad_params"
    case badCache = "bad_cache"
    case badCount = "bad_count"
    case badStatus = "bad_status"
    case missingMetrics = "missing_metrics"
    case unexpectedMetrics = "unexpected_metrics"
    case badMetrics = "bad_metrics"
    case samplesMismatch = "samples_mismatch"
    case summaryMismatch = "summary_mismatch"
    case missingError = "missing_error"
    case badQuality = "bad_quality"
    case qualityMismatch = "quality_mismatch"
    case badSoak = "bad_soak"
    case badPrivacy = "bad_privacy"
    case badSource = "bad_source"
    case badNote = "bad_note"
    case personalPath = "personal_path"
    /// Only for a line of the log: over 64 KiB, or not JSON.
    case tooLarge = "too_large"
    case notJSON = "not_json"

    public var description: String { rawValue }
}

// MARK: - Values as the reference reads them

extension BenchValue {
    /// An integer of any size (`int` in Python): a number written without fraction or exponent.
    var isInt: Bool { numberValue?.isInteger ?? false }

    /// The magnitude of an integer when it fits in 64 bits, with its sign.
    var intParts: (negative: Bool, magnitude: UInt64)? {
        guard let number = numberValue, number.isInteger else { return nil }
        let negative = number.text.hasPrefix("-")
        guard let magnitude = UInt64(negative ? String(number.text.dropFirst()) : number.text) else { return nil }
        return (negative, magnitude)
    }

    /// `is_number`: an integer within ±(2^53 − 1), or a finite decimal.
    var isNumber: Bool {
        guard let number = numberValue else { return false }
        if number.isInteger { return intParts.map { $0.magnitude <= Bench.maxSafe } ?? false }
        return number.double.isFinite
    }

    /// `is_count`: an integer from 0 to 2^53 − 1.
    var isCount: Bool {
        guard let (negative, magnitude) = intParts else { return false }
        return magnitude <= Bench.maxSafe && (!negative || magnitude == 0)
    }

    var double: Double { numberValue?.double ?? .nan }

    var numbersOK: Bool {
        switch self {
        case .number: return isNumber
        case .array(let items): return items.allSatisfy(\.numbersOK)
        case .object(let object): return object.allSatisfy { $0.value.numbersOK }
        default: return true
        }
    }

    /// `nullable`: present and null, or present and passing `check`.
    static func nullable(_ value: BenchValue?, _ check: (BenchValue) -> Bool) -> Bool {
        guard let value else { return false }
        return value.isNull || check(value)
    }

    func string(_ check: (String) -> Bool) -> Bool { stringValue.map(check) ?? false }

    /// Every key and string inside, as the privacy rule (§9) scans them.
    func strings(into out: inout [String]) {
        switch self {
        case .string(let text): out.append(text)
        case .array(let items): items.forEach { $0.strings(into: &out) }
        case .object(let object):
            for member in object {
                out.append(member.key)
                member.value.strings(into: &out)
            }
        default: break
        }
    }
}

// MARK: - Patterns (ASCII, as the references' regular expressions)

enum BenchText {
    static func lowerAlnum(_ c: Unicode.Scalar) -> Bool { ("a"..."z").contains(c) || ("0"..."9").contains(c) }
    static func digits(_ text: Substring) -> Bool { !text.isEmpty && text.unicodeScalars.allSatisfy { ("0"..."9").contains($0) } }

    /// `^[a-z][a-z0-9-]{0,max-1}$`
    static func name(_ text: String, max: Int) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.first, ("a"..."z").contains(first), scalars.count <= max else { return false }
        return scalars.dropFirst().allSatisfy { lowerAlnum($0) || $0 == "-" }
    }

    /// `^[a-z0-9][a-z0-9._-]*(/[a-z0-9][a-z0-9._-]*)*$`
    static func casePath(_ text: String) -> Bool {
        text.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { part in
            guard let first = part.unicodeScalars.first, lowerAlnum(first) else { return false }
            return part.unicodeScalars.dropFirst().allSatisfy { lowerAlnum($0) || $0 == "." || $0 == "_" || $0 == "-" }
        }
    }

    static func hex(_ text: String, _ lengths: ClosedRange<Int>) -> Bool {
        lengths.contains(text.unicodeScalars.count)
            && text.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// `^[0-9]{4}-[0-9]{2}-[0-9]{2}$`
    static func day(_ text: Substring) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 3 && zip([4, 2, 2], parts).allSatisfy { $1.unicodeScalars.count == $0 && digits($1) }
    }

    /// `^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z$`
    static func utc(_ text: String) -> Bool {
        guard text.hasSuffix("Z") else { return false }
        let rest = text.dropLast()
        let halves = rest.split(separator: "T", omittingEmptySubsequences: false)
        guard halves.count == 2, day(halves[0]) else { return false }
        let clockAndFraction = halves[1].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let clock = clockAndFraction[0].split(separator: ":", omittingEmptySubsequences: false)
        guard clock.count == 3, clock.allSatisfy({ $0.unicodeScalars.count == 2 && digits($0) }) else { return false }
        if clockAndFraction.count == 2 {
            let fraction = clockAndFraction[1]
            return (1...9).contains(fraction.unicodeScalars.count) && digits(fraction)
        }
        return true
    }

    /// No control characters and no whitespace but the plain space: the same rule in every language.
    static func printable(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { c in
            c == " " || (c.value >= 0x20 && !(0x7F...0x9F).contains(c.value) && !c.properties.isWhitespace)
        }
    }

    static func length(_ text: String, _ range: ClosedRange<Int>) -> Bool { range.contains(text.unicodeScalars.count) }

    /// §9: a string that starts like a path of the person, or carries a Windows path.
    static func leaksPath(_ text: String) -> Bool {
        if text.hasPrefix("/") || text.hasPrefix("~") || text.contains("\\\\") { return true }
        let bytes = Array(text.utf8)
        guard bytes.count >= 3 else { return false }
        for i in 0...(bytes.count - 3) {
            let letter = bytes[i]
            if ((0x41...0x5A).contains(letter) || (0x61...0x7A).contains(letter)), bytes[i + 1] == 0x3A, bytes[i + 2] == 0x5C {
                return true
            }
        }
        return false
    }
}

// MARK: - §5

extension Bench {
    /// §5: odd count, the middle one; even, `(a + b) / 2` of the two in the middle. At least one sample.
    public static func median(_ samples: [Double]) -> Double {
        let ordered = samples.sorted()
        let n = ordered.count
        return n % 2 == 1 ? ordered[n / 2] : (ordered[n / 2 - 1] + ordered[n / 2]) / 2
    }

    /// §5: nearest rank, `k = (95 · n + 99) div 100` counted from 1. At least one sample.
    public static func p95(_ samples: [Double]) -> Double {
        let ordered = samples.sorted()
        let k = (95 * ordered.count + 99) / 100
        return ordered[k - 1]
    }

    static func distributionProblem(_ value: BenchValue, repeats: UInt64) -> BenchProblem? {
        guard let object = value.objectValue, let samples = object["samples"]?.arrayValue else { return .badMetrics }
        guard samples.allSatisfy({ $0.isNumber && $0.double >= 0 }) else { return .badMetrics }
        guard UInt64(samples.count) == repeats, !samples.isEmpty else { return .samplesMismatch }
        let keys = ["median", "p95", "min", "max"]
        guard keys.allSatisfy({ object[$0]?.isNumber ?? false }) else { return .badMetrics }
        let expected = BenchDistribution(samples: samples.map(\.double))
        let want = [expected.median, expected.p95, expected.min, expected.max]
        for (key, value) in zip(keys, want) where object[key]!.double != value {
            return .summaryMismatch
        }
        return nil
    }

    /// §5.1: exactly `interval_ms`, `rss_bytes` and `cpu_ms`, integers, 1 to 10 000 samples in both, CPU never going back.
    static func resourcesOK(_ value: BenchValue) -> Bool {
        guard let object = value.objectValue, Set(object.keys) == ["interval_ms", "rss_bytes", "cpu_ms"],
              let interval = object["interval_ms"], interval.isCount, interval.double >= 1,
              let rss = object["rss_bytes"]?.arrayValue, let cpu = object["cpu_ms"]?.arrayValue,
              (1...maxResourceSamples).contains(rss.count), rss.count == cpu.count,
              rss.allSatisfy(\.isCount), cpu.allSatisfy(\.isCount) else { return false }
        let times = cpu.compactMap { $0.intParts?.magnitude }
        return zip(times, times.dropFirst()).allSatisfy { $0 <= $1 }
    }

    static func metricsProblem(_ value: BenchValue, repeats: UInt64) -> BenchProblem? {
        guard let metrics = value.objectValue, metrics.keys.allSatisfy(metricNames.contains) else { return .badMetrics }
        for key in distributions {
            if let item = metrics[key], let problem = distributionProblem(item, repeats: repeats) { return problem }
        }
        if let memory = metrics["peak_memory"] {
            guard memory["bytes"]?.isCount ?? false,
                  ["rss", "footprint", "unknown"].contains(memory["measure"]?.stringValue ?? ""),
                  ["process", "tree"].contains(memory["scope"]?.stringValue ?? "") else { return .badMetrics }
        }
        if let disk = metrics["temp_disk_bytes"] {
            guard disk["bytes"]?.isCount ?? false else { return .badMetrics }
        }
        if let resources = metrics["resources"], !resourcesOK(resources) { return .badMetrics }
        if let rate = metrics["throughput"] {
            guard rate.objectValue != nil, let number = rate["value"], number.isNumber, number.double > 0,
                  let unit = rate["unit"]?.stringValue, BenchText.length(unit, 1...32), BenchText.printable(unit) else {
                return .badMetrics
            }
        }
        return nil
    }
}

// MARK: - §6

extension Bench {
    static func qualityProblem(_ value: BenchValue) -> BenchProblem? {
        guard let items = value.arrayValue else { return .badQuality }
        for entry in items {
            guard let item = entry.objectValue else { return .badQuality }
            guard let metric = item["metric"]?.stringValue, BenchText.length(metric, 1...128), BenchText.printable(metric) else {
                return .badQuality
            }
            guard let value = item["value"], value.boolValue != nil || value.isNumber else { return .badQuality }
            guard BenchValue.nullable(item["reference"], { $0.string { BenchText.length($0, 0...128) && BenchText.casePath($0) } }) else {
                return .badQuality
            }
            guard BenchValue.nullable(item["pass"], { $0.boolValue != nil }) else { return .badQuality }
            if let limit = item["limit"] {
                let isBool = value.boolValue != nil
                guard (limit.boolValue != nil) == isBool, limit.boolValue != nil || limit.isNumber else { return .badQuality }
                guard let op = item["op"]?.stringValue, ["le", "ge", "eq"].contains(op), !isBool || op == "eq" else {
                    return .badQuality
                }
                let passed: Bool
                if let flag = value.boolValue {
                    passed = flag == limit.boolValue
                } else {
                    let (x, y) = (value.double, limit.double)
                    passed = op == "le" ? x <= y : op == "ge" ? x >= y : x == y
                }
                if item["pass"]?.boolValue != passed { return .qualityMismatch }
            } else if item.has("op") {
                return .badQuality
            }
        }
        return nil
    }
}

// MARK: - §5.2

extension Bench {
    /// §5.2: the least-squares slope of `rss` on `iterations` (bytes per iteration), with plain sums in order in
    /// `f64`, or nil with fewer than two samples or all at the same iteration. The same bits as the references.
    public static func memorySlope(iterations: [Double], rss: [Double]) -> Double? {
        let n = iterations.count
        guard n >= 2, rss.count == n else { return nil }
        var totalX = 0.0, totalY = 0.0
        for (x, y) in zip(iterations, rss) {
            totalX += x
            totalY += y
        }
        let meanX = totalX / Double(n), meanY = totalY / Double(n)
        var sxy = 0.0, sxx = 0.0
        for (x, y) in zip(iterations, rss) {
            sxy += (x - meanX) * (y - meanY)
            sxx += (x - meanX) * (x - meanX)
        }
        return sxx > 0 ? sxy / sxx : nil
    }

    static func soakProblem(_ run: BenchObject) -> BenchProblem? {
        guard run["category"]?.stringValue == "soak", run["status"]?.stringValue == "ok" else { return nil }
        guard run["metrics"]?.objectValue?.has("resources") ?? false else { return .badSoak }
        var found: [String: BenchValue] = [:]
        for item in (run["quality"]?.arrayValue ?? []).reversed() {
            if let metric = item["metric"]?.stringValue { found[metric] = item }
        }
        let slopeOK = found[soakSlope].map {
            ($0["value"]?.isNumber ?? false) && ($0["limit"]?.isNumber ?? false) && $0["op"]?.stringValue == "le"
        } ?? false
        let growthOK = found[soakGrowth].map { ($0["value"]?.intParts?.magnitude).map { $0 <= maxSafe } ?? false } ?? false
        return slopeOK && growthOK ? nil : .badSoak
    }
}

// MARK: - §2 to §9

extension Bench {
    private enum Kind { case string, object, array, int }

    private static let required: [(String, Kind)] = [
        ("contract", .string), ("run_id", .string), ("at", .string), ("suite", .string), ("case", .string),
        ("category", .string), ("subject", .object), ("machine", .object), ("inputs", .array), ("cache", .string),
        ("repeats", .int), ("warmup", .int), ("status", .string), ("privacy", .string), ("source", .object)
    ]

    /// §6.1: an `ok` run of category `quality` with quality and no time.
    static func qualityOnly(_ run: BenchObject) -> Bool {
        run["category"]?.stringValue == "quality" && !(run["quality"]?.arrayValue?.isEmpty ?? true)
    }

    /// Nil when `run` (a parsed JSON value) follows the contract, otherwise the first problem, as `run_problem`.
    public static func runProblem(_ value: BenchValue) -> BenchProblem? {
        guard let run = value.objectValue else { return .notObject }
        for (name, kind) in required {
            guard let field = run[name] else { return .missingField }
            let ok: Bool
            switch kind {
            case .string: ok = field.stringValue != nil
            case .object: ok = field.objectValue != nil
            case .array: ok = field.arrayValue != nil
            case .int: ok = field.isInt
            }
            if !ok { return .wrongType }
        }
        guard value.numbersOK else { return .badNumber }
        let text = { (key: String) in run[key]!.stringValue! }
        guard text("contract") == contract else { return .unknownContract }
        guard BenchText.hex(text("run_id"), 32...32) else { return .badRunID }
        guard BenchText.utc(text("at")) || BenchText.day(Substring(text("at"))) else { return .badTime }
        guard BenchText.name(text("suite"), max: 64), BenchText.name(text("category"), max: 64) else { return .badName }
        guard text("case").unicodeScalars.count <= 128, BenchText.casePath(text("case")) else { return .badCase }

        let subject = run["subject"]!
        guard subject["app"]?.string({ BenchText.name($0, max: 32) }) ?? false,
              subject["engine"]?.string({ BenchText.name($0, max: 32) }) ?? false,
              BenchValue.nullable(subject["version"], { $0.string { BenchText.length($0, 1...64) } }),
              BenchValue.nullable(subject["commit"], { $0.string { BenchText.hex($0, 7...40) } }),
              BenchValue.nullable(subject["dirty"], { $0.boolValue != nil }) else { return .badSubject }

        let machine = run["machine"]!
        let shortText = { (value: BenchValue) in value.string { BenchText.length($0, 1...128) } }
        guard ["model", "chip", "cpu_cores", "memory_bytes", "os", "arch"].allSatisfy({ machine.objectValue!.has($0) }),
              ["model", "chip", "os"].allSatisfy({ BenchValue.nullable(machine[$0], shortText) }),
              BenchValue.nullable(machine["arch"], { ["aarch64", "x86_64"].contains($0.stringValue ?? "") }),
              BenchValue.nullable(machine["cpu_cores"], { $0.isInt && $0.double >= 1 }),
              BenchValue.nullable(machine["memory_bytes"], { $0.isCount && $0.double >= 1 }) else { return .badMachine }

        for item in run["inputs"]!.arrayValue! {
            guard let name = item["name"]?.stringValue, name.unicodeScalars.count <= 128, BenchText.casePath(name),
                  item["sha256"]?.string({ BenchText.hex($0, 64...64) }) ?? false,
                  BenchValue.nullable(item["bytes"], \.isCount) else { return .badInputs }
        }
        if let params = run["params"], params.objectValue == nil { return .badParams }
        guard ["cold", "warm", "unknown"].contains(text("cache")) else { return .badCache }
        guard run["repeats"]!.isCount, run["warmup"]!.isCount else { return .badCount }
        let repeats = run["repeats"]!.intParts!.magnitude

        let status = text("status")
        guard ["ok", "failed", "not_ported", "skipped"].contains(status) else { return .badStatus }
        if status == "ok", !qualityOnly(run), !(run["metrics"]?.objectValue?.has("wall_ms") ?? false) {
            return .missingMetrics
        }
        if status == "not_ported" || status == "skipped", run.has("metrics") || repeats != 0 { return .unexpectedMetrics }
        if let metrics = run["metrics"], let problem = metricsProblem(metrics, repeats: repeats) { return problem }
        if status == "failed" {
            guard let error = run["error"], let code = error["code"]?.stringValue, !code.isEmpty,
                  error["message"]?.stringValue != nil else { return .missingError }
        }
        if let quality = run["quality"], let problem = qualityProblem(quality) { return problem }
        if let problem = soakProblem(run) { return problem }

        guard ["public", "restricted", "personal"].contains(text("privacy")) else { return .badPrivacy }
        let source = run["source"]!
        switch source["kind"]?.stringValue {
        case "measured":
            guard source["tool"].map(shortText) ?? false else { return .badSource }
        case "imported":
            guard let origin = source["origin"]?.stringValue, BenchText.length(origin, 1...512), !BenchText.leaksPath(origin) else {
                return .badSource
            }
        default:
            return .badSource
        }
        if let note = run["note"] {
            guard let text = note.stringValue, text.unicodeScalars.count <= 500 else { return .badNote }
        }

        var exposed = run["inputs"]!.arrayValue!.compactMap { $0["name"]?.stringValue }
        run["params"]?.strings(into: &exposed)
        if let note = run["note"]?.stringValue { exposed.append(note) }
        if let message = run["error"]?["message"]?.stringValue { exposed.append(message) }
        if exposed.contains(where: BenchText.leaksPath) { return .personalPath }
        return nil
    }

    /// A line of the log (without its newline), as a reader sees it.
    public static func lineProblem(_ line: String) -> BenchProblem? {
        guard line.utf8.count <= maxLine else { return .tooLarge }
        guard let value = try? BenchValue(parsing: line) else { return .notJSON }
        return runProblem(value)
    }
}

// MARK: - §5.1 reduction

extension Bench {
    /// §5.1: halves the series (every other sample, keeping the last) until it fits, doubling the interval; CPU
    /// time never goes back in the series.
    public static func resources(intervalMs: UInt64, samples: [BenchProcessSample], maxSamples: Int = 2000) -> BenchResources {
        var kept = samples
        var interval = max(1, intervalMs)
        let limit = min(max(maxSamples, 2), maxResourceSamples)
        while kept.count > limit {
            let last = kept.count - 1
            kept = kept.enumerated().filter { $0.offset % 2 == 0 || $0.offset == last }.map(\.element)
            interval *= 2
        }
        var highest: UInt64 = 0
        let cpu = kept.map { sample in
            highest = max(highest, sample.cpuMs)
            return highest
        }
        return BenchResources(intervalMs: interval, rssBytes: kept.map(\.rssBytes), cpuMs: cpu)
    }
}

// MARK: - §8

/// §8: two runs compared.
public enum BenchComparison: Sendable, Equatable {
    /// Not comparable: `not_ok`, `other_case` or `other_inputs`.
    case notComparable(reason: String)
    /// `speedup` of the candidate over the baseline (nil without `wall_ms` or with a zero median), and what
    /// differs between them: `machine`, `cache`, `params`, `dirty`.
    case comparable(speedup: Double?, flags: [String])
}

extension Bench {
    public static func compare(baseline: BenchValue, candidate: BenchValue) -> BenchComparison {
        for run in [baseline, candidate] where runProblem(run) != nil || run["status"]?.stringValue != "ok" {
            return .notComparable(reason: "not_ok")
        }
        guard baseline["suite"] == candidate["suite"], baseline["case"] == candidate["case"] else {
            return .notComparable(reason: "other_case")
        }
        func inputsKey(_ run: BenchValue) -> [String] {
            run["inputs"]!.arrayValue!.map { "\($0["name"]!.stringValue!)\u{0}\($0["sha256"]!.stringValue!)" }.sorted()
        }
        guard inputsKey(baseline) == inputsKey(candidate) else { return .notComparable(reason: "other_inputs") }
        var flags: [String] = []
        let machineSame = ["model", "chip", "memory_bytes"].allSatisfy {
            baseline["machine"]![$0]!.sameValue(as: candidate["machine"]![$0]!)
        }
        if !machineSame { flags.append("machine") }
        if baseline["cache"] != candidate["cache"] { flags.append("cache") }
        let empty = BenchValue.object(BenchObject())
        if !(baseline["params"] ?? empty).sameValue(as: candidate["params"] ?? empty) { flags.append("params") }
        if baseline["subject"]!["dirty"] != .bool(false) || candidate["subject"]!["dirty"] != .bool(false) {
            flags.append("dirty")
        }
        func wallMedian(_ run: BenchValue) -> Double? { run["metrics"]?["wall_ms"]?["median"]?.double }
        var speedup: Double?
        if let a = wallMedian(baseline), let b = wallMedian(candidate), b != 0 { speedup = a / b }
        return .comparable(speedup: speedup, flags: flags)
    }
}
