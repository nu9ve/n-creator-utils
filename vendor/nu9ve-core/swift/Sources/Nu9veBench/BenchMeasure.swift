import Darwin
import Foundation
import Synchronization

/// What a measurement gives a run: repetitions, status, metrics and, for a failure, its error. A soak adds its
/// quality and params. `BenchRun(…, measured:)` takes it whole.
public struct BenchMeasured: Sendable {
    public var repeats: UInt64
    public var warmup: UInt64
    public var status: BenchRun.Status
    public var metrics: BenchMetrics?
    public var error: (code: String, message: String)?
    public var quality: [BenchQuality] = []
    public var params: BenchObject?

    public init(repeats: UInt64, warmup: UInt64, status: BenchRun.Status, metrics: BenchMetrics? = nil,
                error: (code: String, message: String)? = nil, quality: [BenchQuality] = [], params: BenchObject? = nil) {
        self.repeats = repeats
        self.warmup = warmup
        self.status = status
        self.metrics = metrics
        self.error = error
        self.quality = quality
        self.params = params
    }

    /// A run that was not measured: `skipped` or `not_ported` (§2.1).
    public static func notMeasured(_ status: BenchRun.Status) -> BenchMeasured {
        BenchMeasured(repeats: 0, warmup: 0, status: status)
    }
}

/// §5.2: how a soak runs.
public struct BenchSoak: Sendable {
    public var iterations: UInt64
    public var warmup: UInt64
    /// The limit of the memory slope, in bytes per iteration, decided by the app.
    public var slopeLimit: Double
    public var intervalMs: UInt64 = 50
    /// The process sampled: this one when nil. On iOS only this one can be sampled.
    public var pid: Int32?
    public var maxSamples: Int = 2000

    public init(iterations: UInt64, warmup: UInt64 = 0, slopeLimit: Double, intervalMs: UInt64 = 50, pid: Int32? = nil,
                maxSamples: Int = 2000) {
        self.iterations = iterations
        self.warmup = warmup
        self.slopeLimit = slopeLimit
        self.intervalMs = intervalMs
        self.pid = pid
        self.maxSamples = maxSamples
    }
}

extension Bench {
    static func wallNanos() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
    static func cpuNanos() -> UInt64 { clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) }
    static func millis(_ nanos: UInt64) -> Double { Double(nanos) / 1_000_000 }

    /// The name of an error's type, never its text, which may carry a path of the person (§9).
    static func errorName(_ error: any Error) -> String { String(describing: type(of: error)) }

    /// Times `operation` in this process: `warmup` runs discarded, then `repeats` runs with the wall time and
    /// the CPU time of this process (user + system) of each one, and, with `peakMemory`, the physical footprint
    /// peak of the process (`measure: "footprint"`, see `peakFootprint()`).
    ///
    /// An error thrown by the operation ends the measurement: a `failed` result with code `operation_failed`
    /// (the error's type name as the message) and what was measured before it.
    public static func measure(
        repeats: UInt64 = 5,
        warmup: UInt64 = 1,
        peakMemory: Bool = true,
        isolation: isolated (any Actor)? = #isolation,
        _ operation: () async throws -> Void
    ) async -> BenchMeasured {
        var wall: [Double] = [], cpu: [Double] = []
        func summary() -> BenchMetrics? {
            guard !wall.isEmpty else { return nil }
            var metrics = BenchMetrics(wallMs: BenchDistribution(samples: wall), cpuMs: BenchDistribution(samples: cpu))
            if peakMemory, let peak = peakFootprint() { metrics.peakMemory = BenchPeakMemory(bytes: peak, measure: .footprint) }
            return metrics
        }
        for index in 0..<(warmup + repeats) {
            let startWall = wallNanos(), startCPU = cpuNanos()
            do {
                try await operation()
            } catch {
                let phase = index < warmup ? "warmup run \(index)" : "run \(index - warmup)"
                return BenchMeasured(repeats: UInt64(wall.count), warmup: warmup, status: .failed, metrics: summary(),
                                     error: ("operation_failed", "\(phase) failed: \(errorName(error))"))
            }
            let endCPU = cpuNanos(), endWall = wallNanos()
            if index < warmup { continue }
            wall.append(millis(endWall &- startWall))
            cpu.append(millis(endCPU >= startCPU ? endCPU - startCPU : 0))
        }
        return BenchMeasured(repeats: repeats, warmup: warmup, status: .ok, metrics: summary())
    }

    /// §5.2: runs `step` `warmup + iterations` times while a thread samples the process every `intervalMs`.
    ///
    /// One repetition with the wall and CPU time of the measured iterations, `peak_memory` (the highest resident
    /// sample, `rss`, as the references), `resources` over the whole soak and `throughput` in `iter/s`; quality with
    /// the slope of the resident memory on the iterations finished after the warmup (`le` its limit) and the growth
    /// from the end of the warmup to the end; params with `iterations`, `warmup_iterations` and `interval_ms`.
    /// An error in `step` (`step_failed`) or a process that cannot be sampled (`sample_failed`) gives a failed result.
    public static func measureSoak(
        _ soak: BenchSoak,
        isolation: isolated (any Actor)? = #isolation,
        _ step: () async throws -> Void
    ) async -> BenchMeasured {
        precondition(soak.iterations >= 1 && soak.slopeLimit.isFinite, "a soak needs at least one iteration and a finite slope limit")
        let interval = max(1, soak.intervalMs)
        let params = BenchObject([
            ("iterations", .uint64(soak.iterations)), ("warmup_iterations", .uint64(soak.warmup)), ("interval_ms", .uint64(interval))
        ])
        func failed(_ code: String, _ message: String) -> BenchMeasured {
            BenchMeasured(repeats: 0, warmup: soak.warmup, status: .failed, error: (code, message), params: params)
        }

        guard let first = processSample(pid: soak.pid) else { return failed("sample_failed", "the process could not be sampled") }
        let sampler = SoakSampler(pid: soak.pid, first: first)
        sampler.start(intervalMs: interval)
        defer { sampler.stop() }

        for index in 0..<soak.warmup {
            do { try await step() } catch {
                return failed("step_failed", "warmup iteration \(index) failed: \(errorName(error))")
            }
            sampler.finished.store(index + 1, ordering: .relaxed)
        }
        guard let start = sampler.mark(soak.warmup) else { return failed("sample_failed", "the process could not be sampled") }
        let clock = wallNanos()
        for index in 0..<soak.iterations {
            do { try await step() } catch {
                return failed("step_failed", "iteration \(index) failed: \(errorName(error))")
            }
            sampler.finished.store(soak.warmup + index + 1, ordering: .relaxed)
        }
        let wall = millis(wallNanos() &- clock)
        guard let end = sampler.mark(soak.warmup + soak.iterations) else {
            return failed("sample_failed", "the process could not be sampled")
        }
        let points = sampler.stop()

        let after = points.filter { $0.finished >= soak.warmup }
        let slope = memorySlope(iterations: after.map { Double($0.finished) }, rss: after.map { Double($0.sample.rssBytes) }) ?? 0
        let samples = points.map(\.sample)
        var metrics = BenchMetrics(
            wallMs: BenchDistribution(samples: [wall]),
            cpuMs: BenchDistribution(samples: [Double(end.cpuMs >= start.cpuMs ? end.cpuMs - start.cpuMs : 0)]),
            peakMemory: BenchPeakMemory(bytes: samples.map(\.rssBytes).max() ?? 0, measure: .rss)
        )
        if wall > 0 { metrics.throughput = (Double(soak.iterations) / (wall / 1000), "iter/s") }
        metrics.resources = resources(intervalMs: interval, samples: samples, maxSamples: soak.maxSamples)
        let growth = Int64(clamping: end.rssBytes) &- Int64(clamping: start.rssBytes)
        let quality = [
            BenchQuality(metric: soakSlope, value: .double(slope), limit: .double(soak.slopeLimit), op: .le, pass: slope <= soak.slopeLimit),
            BenchQuality(metric: soakGrowth, value: .int(growth), pass: nil)
        ]
        return BenchMeasured(repeats: 1, warmup: 0, status: .ok, metrics: metrics, quality: quality, params: params)
    }
}

/// The sampling thread of a soak: each sample with how many iterations had finished, which the slope needs.
final class SoakSampler: Sendable {
    struct Point: Sendable {
        let finished: UInt64
        let sample: BenchProcessSample
    }

    let pid: Int32?
    let finished = Atomic<UInt64>(0)
    private let state: Mutex<(points: [Point], stopped: Bool)>
    private let wake = DispatchSemaphore(value: 0)

    init(pid: Int32?, first: BenchProcessSample) {
        self.pid = pid
        state = Mutex(([Point(finished: 0, sample: first)], false))
    }

    func start(intervalMs: UInt64) {
        Thread.detachNewThread { [self] in
            while wake.wait(timeout: .now() + .milliseconds(Int(intervalMs))) == .timedOut {
                guard let sample = Bench.processSample(pid: pid) else { continue }
                let count = finished.load(ordering: .relaxed)
                let stopped = state.withLock { state in
                    if !state.stopped { state.points.append(Point(finished: count, sample: sample)) }
                    return state.stopped
                }
                if stopped { return }
            }
        }
    }

    /// A sample taken now, at `count` finished iterations.
    func mark(_ count: UInt64) -> BenchProcessSample? {
        guard let sample = Bench.processSample(pid: pid) else { return nil }
        state.withLock { $0.points.append(Point(finished: count, sample: sample)) }
        return sample
    }

    /// Stops the thread; no sample is added after this. Returns the samples in order. Safe to call twice.
    @discardableResult
    func stop() -> [Point] {
        let (points, wasStopped) = state.withLock { state in
            defer { state.stopped = true }
            return (state.points, state.stopped)
        }
        if !wasStopped { wake.signal() }
        return points
    }
}
