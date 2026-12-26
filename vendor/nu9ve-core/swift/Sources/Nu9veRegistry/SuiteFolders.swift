import Foundation

/// The suite's own folders that a QA run moves under a root of its own (nu9ve-agent-v1 §1, nu9ve-registry-v1 §1 and
/// §10.1), each with the variable that names it.
///
/// The agent's four go together: with `NU9VE_AGENT_DIR` alone, an older agent still reads the person's engines and
/// installed apps, and a newer one finds none.
public enum SuiteFolder: String, CaseIterable, Sendable {
    case agent, engines, installed
    /// The machine's name and id: a file, not a folder.
    case device
    /// What only some apps use: disks with a marker, controller maps and the recording signal.
    case volumes, controllers, recording

    /// The four of every agent.
    public static let agentFolders: [SuiteFolder] = [.agent, .engines, .installed, .device]

    public var variable: String {
        self == .device ? "NU9VE_DEVICE_FILE" : "NU9VE_\(rawValue.uppercased())_DIR"
    }

    /// Its name inside the suite's folder.
    public var item: String { self == .device ? "device.json" : rawValue }

    /// The whole environment of a process, with these folders under `suite`. One given from outside in `base` stays.
    ///
    /// It creates nothing: the agent makes its own folders, private.
    public static func environment(
        under suite: URL, folders: [SuiteFolder] = agentFolders,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var environment = base
        for folder in folders where environment[folder.variable] == nil {
            environment[folder.variable] = suite.appendingPathComponent(folder.item).path
        }
        return environment
    }

    /// The suite's folder an environment already points to: the one that holds its `NU9VE_AGENT_DIR`. nil without
    /// that variable, or with a relative path, which names no agent (nu9ve-agent-v1 §1).
    public static func suite(in environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        guard let path = environment[SuiteFolder.agent.variable], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).deletingLastPathComponent()
    }
}
