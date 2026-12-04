import Darwin
import Foundation
import Testing
@testable import Nu9veBench

private let subject = BenchSubject(app: "core", engine: "swift", version: "0.1.0")

private func temporaryLog(_ name: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("nu9ve-bench-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent(name)
}

private func makeFolder(for url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
}

private func removeFolder(of url: URL) {
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
}

@Test func aMeasuredRunIsValidAndAppends() async throws {
    let measured = await Bench.measure(repeats: 5, warmup: 1) {
        var total: UInt64 = 0
        for n in 0..<100_000 as Range<UInt64> { total &+= n }
        #expect(total > 0)
    }
    #expect(measured.status == .ok)
    #expect(measured.metrics?.wallMs?.samples.count == 5)
    #expect(measured.metrics?.cpuMs?.samples.count == 5)
    #expect(measured.metrics?.peakMemory?.measure == .footprint)
    #expect((measured.metrics?.peakMemory?.bytes ?? 0) > 0)

    let run = BenchRun(suite: "core-selftest", case: "swift/sum", category: "cpu", subject: subject,
                       params: BenchObject([("n", .int(100_000))]), cache: .warm, privacy: .public, measured: measured)
    #expect(run.problem == nil)
    #expect(run.machine.arch == "aarch64" || run.machine.arch == "x86_64")

    let log = temporaryLog("core-selftest.ndjson")
    try makeFolder(for: log)
    defer { removeFolder(of: log) }
    try Bench.append(run, to: log)
    try Bench.append(run, to: log)
    let read = try Bench.read(log)
    #expect(read.runs.count == 1)
    #expect(read.duplicates == [run.runID])
    #expect(read.problems.isEmpty)
    #expect(!read.partialLastLine)
    #expect(read.runs.first == run.value)
}

@Test func anInvalidRunNeverReachesTheLog() throws {
    let log = temporaryLog("bad.ndjson")
    try makeFolder(for: log)
    defer { removeFolder(of: log) }
    var run = BenchRun(suite: "core-selftest", case: "swift/none", category: "cpu", subject: subject, cache: .warm,
                       privacy: .public, measured: BenchMeasured(repeats: 0, warmup: 0, status: .ok))
    #expect(run.problem == .missingMetrics)
    #expect(throws: BenchWriteError.invalid(.missingMetrics)) { try Bench.append(run, to: log) }
    run.params = BenchObject([("fixture", "/Users/someone/project")])
    run.status = .skipped
    #expect(throws: BenchWriteError.invalid(.personalPath)) { try Bench.append(run, to: log) }
    #expect(!FileManager.default.fileExists(atPath: log.path))
}

@Test func aFailingOperationGivesAFailedRunWithWhatWasMeasured() async {
    struct Broken: Error {}
    var calls = 0
    let measured = await Bench.measure(repeats: 4, warmup: 1) {
        calls += 1
        if calls == 4 { throw Broken() }
    }
    #expect(measured.status == .failed)
    #expect(measured.repeats == 2)
    #expect(measured.metrics?.wallMs?.samples.count == 2)
    #expect(measured.error?.code == "operation_failed")
    #expect(measured.error?.message == "run 2 failed: Broken")
    let run = BenchRun(suite: "core-selftest", case: "swift/broken", category: "cpu", subject: subject, cache: .warm,
                       privacy: .public, measured: measured)
    #expect(run.problem == nil)
}

@Test func requestCountsGoAsQuality() throws {
    let quality: [BenchQuality] = [
        .checked("requests", .int(12), limit: .int(15), op: .le),
        .checked("repeated_reads", .int(3), limit: .int(0), op: .le),
        .checked("busy_over_serial", .double(1.4), limit: .double(1.5), op: .le)
    ]
    #expect(quality.map(\.pass) == [true, false, true])
    let run = BenchRun(suite: "core-selftest", case: "swift/requests", category: "quality", subject: subject, cache: .warm,
                       privacy: .public, measured: BenchMeasured(repeats: 0, warmup: 0, status: .ok), quality: quality)
    #expect(run.problem == nil)
    let line = run.value.jsonText
    #expect(line.contains(#"{"metric":"requests","value":12,"reference":null,"limit":15,"op":"le","pass":true}"#))
    let log = temporaryLog("quality.ndjson")
    try makeFolder(for: log)
    defer { removeFolder(of: log) }
    try Bench.append(run, to: log)
}

@Test func aSoakFollowsTheContract() async throws {
    var kept: [[UInt8]] = []
    let measured = await Bench.measureSoak(BenchSoak(iterations: 200, warmup: 20, slopeLimit: 1e12, intervalMs: 1)) {
        kept.append([UInt8](repeating: 1, count: 64))
        try await Task.sleep(for: .microseconds(200))
    }
    #expect(kept.count == 220)
    #expect(measured.status == .ok)
    #expect(measured.repeats == 1)
    let resources = try #require(measured.metrics?.resources)
    #expect(resources.rssBytes.count >= 3)
    #expect(zip(resources.cpuMs, resources.cpuMs.dropFirst()).allSatisfy { $0 <= $1 })
    #expect(measured.quality.map(\.metric) == [Bench.soakSlope, Bench.soakGrowth])
    #expect(measured.quality.first?.pass == true)
    #expect(measured.params?["iterations"] == .int(200))
    let run = BenchRun(suite: "core-selftest", case: "swift/soak", category: "soak", subject: subject, cache: .warm,
                       privacy: .public, measured: measured)
    #expect(run.problem == nil)
    let log = temporaryLog("soak.ndjson")
    try makeFolder(for: log)
    defer { removeFolder(of: log) }
    try Bench.append(run, to: log)
}

@Test func aSoakStepThatThrowsFails() async {
    struct Broken: Error {}
    let measured = await Bench.measureSoak(BenchSoak(iterations: 5, slopeLimit: 0)) { throw Broken() }
    #expect(measured.status == .failed)
    #expect(measured.error?.code == "step_failed")
    let run = BenchRun(suite: "core-selftest", case: "swift/soak", category: "soak", subject: subject, cache: .warm,
                       privacy: .public, measured: measured)
    #expect(run.problem == nil)
}

@Test func thisMachineIsDescribedWithoutTheUser() {
    let machine = Bench.machine()
    #expect(machine.cpuCores ?? 0 >= 1)
    #expect((machine.memoryBytes ?? 0) > 0)
    #expect(machine.model != nil)
    #if os(macOS)
    #expect(machine.os?.hasPrefix("macOS ") ?? false)
    #expect(machine.chip != nil)
    #elseif targetEnvironment(simulator)
    // Its own machine key: never the Mac's nor the phone's.
    #expect(machine.os?.hasPrefix("iOS Simulator ") ?? false)
    #expect(machine.model?.hasSuffix("(Simulator)") ?? false)
    #else
    #expect(machine.os?.hasPrefix("iOS ") ?? false)
    #endif
}

@Test func thisProcessCanBeSampled() throws {
    let sample = try #require(Bench.processSample())
    #expect(sample.rssBytes > 0)
    #expect(Bench.processSample(pid: getpid()) != nil)
    #expect(Bench.processSample(pid: Int32.max) == nil)
    #expect((Bench.peakFootprint() ?? 0) > 0)
    #if os(macOS)
    #expect(Bench.processSample(pid: getppid()) != nil)
    #else
    #expect(Bench.processSample(pid: getppid()) == nil, "iOS samples only this process")
    #endif
}

@Test func concurrentWritersNeverInterleaveLines() async throws {
    let log = temporaryLog("parallel.ndjson")
    try makeFolder(for: log)
    defer { removeFolder(of: log) }
    let template = BenchRun(suite: "core-selftest", case: "swift/parallel", category: "cpu", subject: subject,
                            params: BenchObject([("padding", .string(String(repeating: "x", count: 8000)))]),
                            cache: .warm, privacy: .public,
                            measured: BenchMeasured(repeats: 1, warmup: 0, status: .ok,
                                                    metrics: BenchMetrics(wallMs: BenchDistribution(samples: [1.5]))))
    try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<64 {
            group.addTask {
                var run = template
                run.runID = Bench.newRunID()
                try Bench.append(run, to: log)
            }
        }
        try await group.waitForAll()
    }
    let read = try Bench.read(log)
    #expect(read.runs.count == 64)
    #expect(read.problems.isEmpty)
}

@Test func idsAndTimesHaveTheirShape() {
    #expect(BenchText.hex(Bench.newRunID(), 32...32))
    #expect(BenchText.utc(Bench.nowUTC()))
    #expect(Bench.importedRunID(origin: "atlas config/bench.json#baselines/0").count == 32)
}

@Test func aFileInputHasItsHash() throws {
    let url = temporaryLog("input.bin")
    try makeFolder(for: url)
    defer { removeFolder(of: url) }
    try Data("abc".utf8).write(to: url)
    let input = try BenchInput.file(name: "fixture/abc", url: url)
    #expect(input.sha256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(input.bytes == 3)
}
