#if os(macOS)
import Foundation
import Synchronization

/// Runs the `nu9ve` binary the app carries: a closure, so a test gives a fake one.
public struct AgentRunner: Sendable {
    public struct Output: Sendable, Equatable {
        public var status: Int32
        public var stdout: Data
        public var stderr: String

        public init(status: Int32 = 0, stdout: Data = Data(), stderr: String = "") {
            self.status = status
            self.stdout = stdout
            self.stderr = stderr
        }
    }

    public var run: @Sendable (_ arguments: [String]) async throws -> Output

    public init(run: @escaping @Sendable (_ arguments: [String]) async throws -> Output) {
        self.run = run
    }

    /// The real one. `environment` is the whole environment the agent sees; nil: the app's own when it runs. An app that
    /// isolates its QA by other variables gives one with `NU9VE_AGENT_DIR`, or the person's agent would answer. An installer waits up to
    /// 60 s for another one (nu9ve-agent-v1 §4) and then stops the old agent, so `timeout` is longer. Past it the
    /// app stops waiting, and the installer is left to finish: stopping it halfway would be worse.
    public static func process(_ binary: URL, environment: [String: String]? = nil,
                               timeout: Duration = .seconds(180)) -> AgentRunner {
        AgentRunner { arguments in
            try await withCheckedThrowingContinuation { continuation in
                let once = Once(continuation)
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .init(timeout)) {
                    once.resume(.failure(AgentCommandError.timedOut))
                }
                // A thread of its own: it blocks until the process ends.
                Thread.detachNewThread { once.resume(Result { try launch(binary, arguments, environment) }) }
            }
        }
    }

    private static func launch(_ binary: URL, _ arguments: [String], _ environment: [String: String]?) throws -> Output {
        let process = Process()
        let stdout = Pipe(), stderr = Pipe()
        process.executableURL = binary
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        do { try process.run() } catch { throw AgentCommandError.notRunnable }
        // Both at once: a full pipe would stop the process.
        let errors = Mutex(Data())
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            let data = (try? stderr.fileHandleForReading.readToEnd()) ?? Data()
            errors.withLock { $0 = data }
        }
        let output = (try? stdout.fileHandleForReading.readToEnd()) ?? Data()
        group.wait()
        process.waitUntilExit()
        return Output(status: process.terminationStatus, stdout: output,
                      stderr: String(decoding: errors.withLock { $0 }, as: UTF8.self))
    }

    /// The first of the answer and the timeout wins.
    private final class Once: Sendable {
        private let continuation: Mutex<CheckedContinuation<Output, any Error>?>
        init(_ continuation: CheckedContinuation<Output, any Error>) { self.continuation = Mutex(continuation) }
        func resume(_ result: Result<Output, any Error>) {
            let waiting = continuation.withLock { value in
                defer { value = nil }
                return value
            }
            waiting?.resume(with: result)
        }
    }
}

private extension DispatchTimeInterval {
    init(_ duration: Duration) {
        let (seconds, attoseconds) = duration.components
        self = .milliseconds(Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000))
    }
}

/// Why the agent's binary gave no answer.
public enum AgentCommandError: Error, Equatable, Sendable {
    /// The app carries no binary there, or it does not run.
    case notRunnable
    case timedOut
    /// It ended with an error; its own words.
    case refused(String)
    case badReply
}

/// What `nu9ve agent install` answers, with and without `--auto` (nu9ve-agent-v1 §3.1).
public struct AgentReply: Equatable, Sendable {
    /// `--auto` only: `update`, `ask_install`, `keep` or the reason not to.
    public var auto: String?
    /// `install`, `update` or `keep`.
    public var action: String?
    /// The version already installed, when nothing changed.
    public var installed: String?
    /// The version now installed, after `install` or `update`.
    public var version: String?
    /// What the app carries.
    public var bundledVersion: String?
    public var bundledBuild: String?

    public init(_ output: AgentRunner.Output) throws(AgentCommandError) {
        guard output.status == 0 else {
            var words = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if words.hasPrefix("nu9ve agent: ") { words.removeFirst("nu9ve agent: ".count) }
            throw .refused(String(words.prefix(300)))
        }
        guard let object = try? JSONSerialization.jsonObject(with: output.stdout) as? [String: Any] else {
            throw .badReply
        }
        let bundled = object["bundled"] as? [String: Any]
        auto = object["auto"] as? String
        action = object["action"] as? String
        installed = (object["installed"] as? [String: Any])?["version"] as? String
        version = object["version"] as? String
        bundledVersion = bundled?["version"] as? String ?? version
        bundledBuild = bundled?["build"] as? String ?? object["build"] as? String
    }
}
#endif
