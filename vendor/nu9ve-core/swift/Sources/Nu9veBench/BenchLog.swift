import CryptoKit
import Darwin
import Foundation

/// A line the reader skipped, counted from 1, with its problem.
public struct BenchLogProblem: Sendable, Hashable {
    public let line: Int
    public let problem: BenchProblem
}

/// What a reader keeps from a log (§1).
public struct BenchLog: Sendable {
    /// Valid runs in order, the first of each `run_id`.
    public var runs: [BenchValue] = []
    public var problems: [BenchLogProblem] = []
    /// `run_id`s seen again after their first run.
    public var duplicates: [String] = []
    /// The text did not end in a newline: its last piece was being written and is ignored.
    public var partialLastLine = false
}

/// Why `Bench.append` wrote nothing.
public enum BenchWriteError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The run does not follow the contract (or is over 64 KiB): it never reaches the log.
    case invalid(BenchProblem)
    /// A system call failed, with its `errno`.
    case system(call: String, errno: Int32)
    /// Another writer held the lock for too long.
    case lockTimeout
    case shortWrite

    public var description: String {
        switch self {
        case .invalid(let problem): "not a nu9ve-bench/1 run: \(problem)"
        case .system(let call, let code): "\(call) failed: \(String(cString: strerror(code)))"
        case .lockTimeout: "the benchmark log stayed locked"
        case .shortWrite: "short write to the benchmark log"
        }
    }
}

extension Bench {
    /// §1: a half-written last line ignored, empty lines skipped, invalid lines reported (with their number) and
    /// skipped, the first run of each `run_id` kept.
    public static func readLog(_ text: String) -> BenchLog { readLog(data: Data(text.utf8)) }

    /// The same on the bytes of the file: a line that is not UTF-8 is reported as `not_json`.
    public static func readLog(data: Data) -> BenchLog {
        var pieces = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        var log = BenchLog()
        log.partialLastLine = !(pieces.last?.isEmpty ?? true)
        pieces.removeLast()
        var seen = Set<String>()
        for (index, bytes) in pieces.enumerated() {
            let problem: BenchProblem?
            var run: BenchValue?
            if let line = String(validating: bytes, as: UTF8.self) {
                if line.unicodeScalars.allSatisfy(\.properties.isWhitespace) { continue }
                if bytes.count > maxLine {
                    problem = .tooLarge
                } else if let value = try? BenchValue(parsing: line) {
                    run = value
                    problem = runProblem(value)
                } else {
                    problem = .notJSON
                }
            } else {
                problem = bytes.count > maxLine ? .tooLarge : .notJSON
            }
            if let problem {
                log.problems.append(BenchLogProblem(line: index + 1, problem: problem))
                continue
            }
            guard let run, let id = run["run_id"]?.stringValue else { continue }
            if seen.insert(id).inserted { log.runs.append(run) } else { log.duplicates.append(id) }
        }
        return log
    }

    public static func read(_ url: URL) throws -> BenchLog { readLog(data: try Data(contentsOf: url)) }

    /// §1: validates the run, then appends it as one line, in a single write, under the exclusive `flock` of the
    /// log itself (created if missing). An invalid run never reaches the log.
    public static func append(_ run: BenchRun, to url: URL) throws(BenchWriteError) {
        try append(run.value, to: url)
    }

    /// The same for a run already in JSON.
    public static func append(_ run: BenchValue, to url: URL, lockTimeout: Duration = .seconds(10)) throws(BenchWriteError) {
        if let problem = runProblem(run) { throw .invalid(problem) }
        let line = Array((run.jsonText + "\n").utf8)
        guard line.count - 1 <= maxLine else { throw .invalid(.tooLarge) }

        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644) } ?? -1
        }
        guard descriptor >= 0 else { throw .system(call: "open", errno: errno) }
        defer { close(descriptor) }

        let deadline = ContinuousClock.now + lockTimeout
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            guard code == EWOULDBLOCK || code == EINTR else { throw .system(call: "flock", errno: code) }
            guard ContinuousClock.now < deadline else { throw .lockTimeout }
            usleep(5_000)
        }
        let written = line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        guard written >= 0 else { throw .system(call: "write", errno: errno) }
        guard written == line.count else { throw .shortWrite }
    }

    /// A fresh `run_id`: 32 random lowercase hexadecimal digits.
    public static func newRunID() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<2).map { _ in
            let text = String(generator.next() as UInt64, radix: 16)
            return String(repeating: "0", count: 16 - text.count) + text
        }.joined()
    }

    /// The `run_id` of an imported run (§7): the first 32 hexadecimal digits of the SHA-256 of its origin.
    public static func importedRunID(origin: String) -> String {
        String(SHA256.hash(data: Data(origin.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    /// Now, in RFC 3339 UTC with microseconds: `2026-12-03T18:04:05.123456Z`.
    public static func nowUTC() -> String {
        var now = timespec()
        clock_gettime(CLOCK_REALTIME, &now)
        var seconds = now.tv_sec
        var parts = tm()
        gmtime_r(&seconds, &parts)
        return String(format: "%04d-%02d-%02dT%02d:%02d:%02d.%06dZ", parts.tm_year + 1900, parts.tm_mon + 1, parts.tm_mday,
                      parts.tm_hour, parts.tm_min, parts.tm_sec, Int(now.tv_nsec / 1000))
    }
}

extension BenchInput {
    /// §5: an input by its generic name, with the SHA-256 and size of the file at `url`, read in blocks.
    public static func file(name: String, url: URL) throws -> BenchInput {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        var size: UInt64 = 0
        while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty {
            hash.update(data: block)
            size += UInt64(block.count)
        }
        return BenchInput(name: name, sha256: hash.finalize().map { String(format: "%02x", $0) }.joined(), bytes: size)
    }

    /// An input given as bytes in memory (a generated fixture).
    public static func bytes(name: String, _ data: Data) -> BenchInput {
        BenchInput(name: name, sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), bytes: UInt64(data.count))
    }
}
