import Foundation

/// §3: what was measured. `app` and `engine` follow `^[a-z][a-z0-9-]{0,31}$`; the engine of a Swift app is `swift`.
public struct BenchSubject: Sendable, Hashable {
    public var app: String
    public var engine: String
    public var version: String?
    /// Abbreviated or full hexadecimal hash (7 to 40 digits), or nil.
    public var commit: String?
    /// The checkout had uncommitted changes; nil when not known.
    public var dirty: Bool?

    public init(app: String, engine: String = "swift", version: String? = nil, commit: String? = nil, dirty: Bool? = nil) {
        self.app = app
        self.engine = engine
        self.version = version
        self.commit = commit
        self.dirty = dirty
    }

    var value: BenchValue {
        .object(BenchObject([
            ("app", .string(app)), ("engine", .string(engine)), ("version", version.map(BenchValue.string) ?? .null),
            ("commit", commit.map(BenchValue.string) ?? .null), ("dirty", dirty.map(BenchValue.bool) ?? .null)
        ]))
    }
}

/// §4: the machine, never its name, the user or a serial number. `Bench.machine()` reads this one.
public struct BenchMachine: Sendable, Hashable {
    public var model: String?
    public var chip: String?
    public var cpuCores: Int?
    public var memoryBytes: UInt64?
    public var os: String?
    /// `aarch64` or `x86_64`.
    public var arch: String?

    public init(model: String?, chip: String?, cpuCores: Int?, memoryBytes: UInt64?, os: String?, arch: String?) {
        self.model = model
        self.chip = chip
        self.cpuCores = cpuCores
        self.memoryBytes = memoryBytes
        self.os = os
        self.arch = arch
    }

    var value: BenchValue {
        .object(BenchObject([
            ("model", model.map(BenchValue.string) ?? .null), ("chip", chip.map(BenchValue.string) ?? .null),
            ("cpu_cores", cpuCores.map(BenchValue.int) ?? .null), ("memory_bytes", memoryBytes.map(BenchValue.uint64) ?? .null),
            ("os", os.map(BenchValue.string) ?? .null), ("arch", arch.map(BenchValue.string) ?? .null)
        ]))
    }
}

/// §5: an input by its stable, generic name (never a path of the person) and the SHA-256 of its content.
public struct BenchInput: Sendable, Hashable {
    public var name: String
    public var sha256: String
    public var bytes: UInt64?

    public init(name: String, sha256: String, bytes: UInt64?) {
        self.name = name
        self.sha256 = sha256
        self.bytes = bytes
    }

    var value: BenchValue {
        .object(BenchObject([("name", .string(name)), ("sha256", .string(sha256)), ("bytes", bytes.map(BenchValue.uint64) ?? .null)]))
    }
}

/// §5: the samples of each repetition in order, with the summary the contract asks for, exact.
public struct BenchDistribution: Sendable, Hashable {
    public let samples: [Double]
    public let median: Double
    public let p95: Double
    public let min: Double
    public let max: Double

    /// At least one sample, all finite and ≥ 0.
    public init(samples: [Double]) {
        precondition(!samples.isEmpty, "a distribution needs at least one sample")
        self.samples = samples
        median = Bench.median(samples)
        p95 = Bench.p95(samples)
        min = samples.min()!
        max = samples.max()!
    }

    var value: BenchValue {
        func number(_ x: Double) -> BenchValue { BenchValue.double(x) ?? .null }
        return .object(BenchObject([
            ("samples", .array(samples.map(number))), ("median", number(median)), ("p95", number(p95)),
            ("min", number(min)), ("max", number(max))
        ]))
    }
}

/// §5: the peak memory of the whole run.
public struct BenchPeakMemory: Sendable, Hashable {
    public enum Measure: String, Sendable, Hashable { case rss, footprint, unknown }
    public enum Scope: String, Sendable, Hashable { case process, tree }

    public var bytes: UInt64
    public var measure: Measure
    public var scope: Scope

    public init(bytes: UInt64, measure: Measure, scope: Scope = .process) {
        self.bytes = bytes
        self.measure = measure
        self.scope = scope
    }

    var value: BenchValue {
        .object(BenchObject([("bytes", .uint64(bytes)), ("measure", .string(measure.rawValue)), ("scope", .string(scope.rawValue))]))
    }
}

/// §5.1: resident memory and accumulated CPU time of one process over the run.
public struct BenchResources: Sendable, Hashable {
    public var intervalMs: UInt64
    public var rssBytes: [UInt64]
    public var cpuMs: [UInt64]

    public init(intervalMs: UInt64, rssBytes: [UInt64], cpuMs: [UInt64]) {
        self.intervalMs = intervalMs
        self.rssBytes = rssBytes
        self.cpuMs = cpuMs
    }

    var value: BenchValue {
        .object(BenchObject([
            ("interval_ms", .uint64(intervalMs)), ("rss_bytes", .array(rssBytes.map(BenchValue.uint64))),
            ("cpu_ms", .array(cpuMs.map(BenchValue.uint64)))
        ]))
    }
}

/// §5: the metrics of a run. `wall_ms` is required for an `ok` run, except a quality-only one (§6.1).
public struct BenchMetrics: Sendable, Hashable {
    public var wallMs: BenchDistribution?
    public var cpuMs: BenchDistribution?
    public var startupMs: BenchDistribution?
    public var peakMemory: BenchPeakMemory?
    public var tempDiskBytes: UInt64?
    /// `value` > 0 and a short `unit` (`frames/s`, `iter/s`).
    public var throughput: (value: Double, unit: String)?
    public var resources: BenchResources?

    public init(wallMs: BenchDistribution? = nil, cpuMs: BenchDistribution? = nil, startupMs: BenchDistribution? = nil,
                peakMemory: BenchPeakMemory? = nil, tempDiskBytes: UInt64? = nil,
                throughput: (value: Double, unit: String)? = nil, resources: BenchResources? = nil) {
        self.wallMs = wallMs
        self.cpuMs = cpuMs
        self.startupMs = startupMs
        self.peakMemory = peakMemory
        self.tempDiskBytes = tempDiskBytes
        self.throughput = throughput
        self.resources = resources
    }

    public static func == (lhs: BenchMetrics, rhs: BenchMetrics) -> Bool { lhs.value == rhs.value }
    public func hash(into hasher: inout Hasher) { hasher.combine(value) }

    var value: BenchValue {
        var object = BenchObject()
        object["wall_ms"] = wallMs?.value
        object["cpu_ms"] = cpuMs?.value
        object["startup_ms"] = startupMs?.value
        object["peak_memory"] = peakMemory?.value
        object["temp_disk_bytes"] = tempDiskBytes.map { .object(BenchObject([("bytes", .uint64($0))])) }
        object["throughput"] = throughput.map {
            .object(BenchObject([("value", BenchValue.double($0.value) ?? .null), ("unit", .string($0.unit))]))
        }
        object["resources"] = resources?.value
        return .object(object)
    }
}

/// §6: one quality measure, compared with a reference or absolute.
public struct BenchQuality: Sendable, Hashable {
    public enum Value: Sendable, Hashable {
        case bool(Bool)
        case int(Int64)
        case double(Double)

        var json: BenchValue {
            switch self {
            case .bool(let flag): .bool(flag)
            case .int(let number): .int64(number)
            case .double(let number): BenchValue.double(number) ?? .null
            }
        }
    }

    public enum Op: String, Sendable, Hashable { case le, ge, eq }

    public var metric: String
    public var value: Value
    /// The `engine` of another run (`python`), a golden (`golden`), a short name; nil for an absolute measure.
    public var reference: String?
    public var limit: Value?
    public var op: Op?
    /// With a limit, exactly the result of `op`; without one, the producer's judgement or nil.
    public var pass: Bool?

    public init(metric: String, value: Value, reference: String? = nil, limit: Value? = nil, op: Op? = nil, pass: Bool?) {
        self.metric = metric
        self.value = value
        self.reference = reference
        self.limit = limit
        self.op = op
        self.pass = pass
    }

    /// A measure with a threshold: `pass` is computed from `op`, as §6 asks. A request count against its
    /// budget, for instance: `.checked("requests", .int(12), limit: .int(15), op: .le)`.
    public static func checked(_ metric: String, _ value: Value, limit: Value, op: Op, reference: String? = nil) -> BenchQuality {
        let passed: Bool
        switch (value, limit) {
        case (.bool(let a), .bool(let b)): passed = a == b
        default:
            let (x, y) = (value.number, limit.number)
            passed = op == .le ? x <= y : op == .ge ? x >= y : x == y
        }
        return BenchQuality(metric: metric, value: value, reference: reference, limit: limit, op: op, pass: passed)
    }

    var json: BenchValue {
        var object = BenchObject([("metric", .string(metric)), ("value", value.json), ("reference", reference.map(BenchValue.string) ?? .null)])
        if let limit { object["limit"] = limit.json }
        if let op { object["op"] = .string(op.rawValue) }
        object["pass"] = pass.map(BenchValue.bool) ?? .null
        return .object(object)
    }
}

extension BenchQuality.Value {
    var number: Double {
        switch self {
        case .bool(let flag): flag ? 1 : 0
        case .int(let number): Double(number)
        case .double(let number): number
        }
    }
}

/// One benchmark run (§2), written by `Bench.append` after it passes the validator.
public struct BenchRun: Sendable, Hashable {
    public enum Cache: String, Sendable, Hashable { case cold, warm, unknown }
    public enum Status: String, Sendable, Hashable {
        case ok, failed, skipped
        case notPorted = "not_ported"
    }
    public enum Privacy: String, Sendable, Hashable { case `public`, restricted, personal }
    public enum Source: Sendable, Hashable {
        /// What measured: `Nu9veBench 1` by default, or the app's harness.
        case measured(tool: String)
        /// From an earlier format, relative to its repository (§7).
        case imported(origin: String)
    }

    public var runID: String
    /// RFC 3339 in UTC with `Z`, or a civil day `YYYY-MM-DD` for an imported run.
    public var at: String
    public var suite: String
    public var `case`: String
    public var category: String
    public var subject: BenchSubject
    public var machine: BenchMachine
    public var inputs: [BenchInput]
    /// A JSON object with the parameters that change the result. Follows §9: no paths of the person.
    public var params: BenchObject?
    public var cache: Cache
    public var repeats: UInt64
    public var warmup: UInt64
    public var status: Status
    public var metrics: BenchMetrics?
    public var quality: [BenchQuality]?
    /// `code` and `message`, required when `status` is `failed`.
    public var error: (code: String, message: String)?
    public var privacy: Privacy
    public var source: Source
    public var note: String?

    /// A run measured now, with a fresh id. `machine` is this one unless given.
    public init(suite: String, case: String, category: String, subject: BenchSubject, machine: BenchMachine = Bench.machine(),
                inputs: [BenchInput] = [], params: BenchObject? = nil, cache: Cache, privacy: Privacy,
                measured: BenchMeasured, quality: [BenchQuality]? = nil, note: String? = nil,
                source: Source = .measured(tool: Bench.tool)) {
        runID = Bench.newRunID()
        at = Bench.nowUTC()
        self.suite = suite
        self.case = `case`
        self.category = category
        self.subject = subject
        self.machine = machine
        self.inputs = inputs
        var allParams = params
        if let extra = measured.params {
            var merged = allParams ?? BenchObject()
            for member in extra where !merged.has(member.key) { merged[member.key] = member.value }
            allParams = merged
        }
        self.params = allParams
        self.cache = cache
        repeats = measured.repeats
        warmup = measured.warmup
        status = measured.status
        metrics = measured.metrics
        let measuredQuality = measured.quality
        self.quality = quality.map { measuredQuality + $0 } ?? (measuredQuality.isEmpty ? nil : measuredQuality)
        error = measured.error
        self.privacy = privacy
        self.source = source
        self.note = note
    }

    public static func == (lhs: BenchRun, rhs: BenchRun) -> Bool { lhs.value == rhs.value }
    public func hash(into hasher: inout Hasher) { hasher.combine(value) }

    /// The run as JSON, in the contract's field order.
    public var value: BenchValue {
        var object = BenchObject([
            ("contract", .string(Bench.contract)), ("run_id", .string(runID)), ("at", .string(at)), ("suite", .string(suite)),
            ("case", .string(`case`)), ("category", .string(category)), ("subject", subject.value), ("machine", machine.value),
            ("inputs", .array(inputs.map(\.value)))
        ])
        object["params"] = params.map(BenchValue.object)
        object["cache"] = .string(cache.rawValue)
        object["repeats"] = .uint64(repeats)
        object["warmup"] = .uint64(warmup)
        object["status"] = .string(status.rawValue)
        object["metrics"] = metrics?.value
        object["quality"] = quality.map { .array($0.map(\.json)) }
        object["error"] = error.map { .object(BenchObject([("code", .string($0.code)), ("message", .string($0.message))])) }
        object["privacy"] = .string(privacy.rawValue)
        switch source {
        case .measured(let tool): object["source"] = .object(BenchObject([("kind", "measured"), ("tool", .string(tool))]))
        case .imported(let origin): object["source"] = .object(BenchObject([("kind", "imported"), ("origin", .string(origin))]))
        }
        object["note"] = note.map(BenchValue.string)
        return .object(object)
    }

    /// The first problem of the run, as the reader would report it; nil when it follows the contract.
    public var problem: BenchProblem? {
        let value = value
        if let problem = Bench.runProblem(value) { return problem }
        return value.jsonText.utf8.count > Bench.maxLine ? .tooLarge : nil
    }
}

extension BenchValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByNilLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(nilLiteral: ()) { self = .null }
}
