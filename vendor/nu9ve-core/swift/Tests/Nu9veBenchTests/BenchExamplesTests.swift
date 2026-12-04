import Foundation
import Testing
@testable import Nu9veBench

/// nu9ve-bench-v1 in Swift against data/bench-examples-v1.json, written by the Python reference
/// (scripts/bench-examples.py with scripts/nu9ve_bench.py): the same cases as rust/nu9ve-bench/tests.
enum BenchExamples {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("data/bench-examples-v1.json")
    static let root: BenchValue = { try! BenchValue(parsing: Data(contentsOf: url)) }()
    static func list(_ key: String) -> [BenchValue] { root[key]?.arrayValue ?? [] }
}

private func name(_ item: BenchValue) -> String { item["name"]?.stringValue ?? "" }

@Test func validRunsHaveNoProblem() {
    let cases = BenchExamples.list("valid")
    #expect(cases.count >= 15)
    for item in cases {
        #expect(Bench.lineProblem(item["text"]?.stringValue ?? "") == nil, "\(name(item))")
    }
}

@Test func invalidRunsNameTheSameProblem() {
    let cases = BenchExamples.list("invalid")
    #expect(cases.count >= 40)
    for item in cases {
        let got = Bench.lineProblem(item["text"]?.stringValue ?? "")?.rawValue
        #expect(got == item["problem"]?.stringValue, "\(name(item))")
    }
}

@Test func distributionsMatchTheReference() {
    let cases = BenchExamples.list("distributions")
    #expect(!cases.isEmpty)
    for item in cases {
        let samples = (item["samples"]?.arrayValue ?? []).map(\.double)
        let got = BenchDistribution(samples: samples)
        #expect(got.median == item["median"]?.double, "median of \(samples)")
        #expect(got.p95 == item["p95"]?.double, "p95 of \(samples)")
        #expect(got.min == item["min"]?.double, "min of \(samples)")
        #expect(got.max == item["max"]?.double, "max of \(samples)")
    }
}

@Test func logsReadLikeTheReference() {
    let cases = BenchExamples.list("logs")
    #expect(!cases.isEmpty)
    for item in cases {
        let log = Bench.readLog(item["text"]?.stringValue ?? "")
        let ids = log.runs.compactMap { $0["run_id"]?.stringValue }
        #expect(ids == (item["runs"]?.arrayValue ?? []).compactMap(\.stringValue), "\(name(item))")
        let problems = log.problems.map { "\($0.line):\($0.problem.rawValue)" }
        let want = (item["problems"]?.arrayValue ?? []).map {
            "\($0["line"]?.numberValue?.text ?? ""):\($0["problem"]?.stringValue ?? "")"
        }
        #expect(problems == want, "\(name(item))")
        #expect(log.duplicates == (item["duplicates"]?.arrayValue ?? []).compactMap(\.stringValue), "\(name(item))")
        #expect(log.partialLastLine == item["partial_last_line"]?.boolValue, "\(name(item))")
    }
}

@Test func comparisonsMatchTheReference() throws {
    let cases = BenchExamples.list("comparisons")
    #expect(!cases.isEmpty)
    for item in cases {
        let baseline = try BenchValue(parsing: item["baseline"]?.stringValue ?? "")
        let candidate = try BenchValue(parsing: item["candidate"]?.stringValue ?? "")
        let want = item["result"]!
        switch Bench.compare(baseline: baseline, candidate: candidate) {
        case .notComparable(let reason):
            #expect(want["comparable"] == .bool(false), "\(name(item))")
            #expect(want["reason"]?.stringValue == reason, "\(name(item))")
        case .comparable(let speedup, let flags):
            #expect(want["comparable"] == .bool(true), "\(name(item))")
            #expect(speedup == (want["speedup"]?.isNull ?? true ? nil : want["speedup"]?.double), "\(name(item))")
            #expect(flags == (want["flags"]?.arrayValue ?? []).compactMap(\.stringValue), "\(name(item))")
        }
    }
}

@Test func slopesGiveTheSameBits() {
    let cases = BenchExamples.list("slopes")
    #expect(cases.count >= 5)
    for item in cases {
        let got = Bench.memorySlope(iterations: (item["iterations"]?.arrayValue ?? []).map(\.double),
                                    rss: (item["rss_bytes"]?.arrayValue ?? []).map(\.double))
        if item["slope"]?.isNull ?? true {
            #expect(got == nil, "\(name(item))")
        } else {
            #expect(got?.bitPattern == item["slope"]?.double.bitPattern, "\(name(item))")
        }
    }
}

@Test func reductionsMatchTheReference() {
    let cases = BenchExamples.list("reductions")
    #expect(!cases.isEmpty)
    for item in cases {
        let samples = (item["samples"]?.arrayValue ?? []).map {
            BenchProcessSample(rssBytes: $0["rss_bytes"]!.numberValue!.uint64!, cpuMs: $0["cpu_ms"]!.numberValue!.uint64!)
        }
        let got = Bench.resources(intervalMs: item["interval_ms"]!.numberValue!.uint64!, samples: samples,
                                  maxSamples: Int(item["max_samples"]!.numberValue!.int64!))
        #expect(got.value == item["result"], "\(name(item))")
    }
}

@Test func theAtlasTranslationIsValid() {
    let runs = BenchExamples.root["atlas"]?["runs"]?.arrayValue ?? []
    #expect(!runs.isEmpty)
    for run in runs {
        #expect(Bench.lineProblem(run.stringValue ?? "") == nil)
    }
}

@Test func validRunsReadBackAsTheyWereWritten() throws {
    for item in BenchExamples.list("valid") {
        let text = item["text"]?.stringValue ?? ""
        let value = try BenchValue(parsing: text)
        #expect(try BenchValue(parsing: value.jsonText) == value, "\(name(item))")
    }
}
