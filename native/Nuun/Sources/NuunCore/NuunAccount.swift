import Foundation
import Nu9veAccount

/// The suite account in nüün (nu9ve-agent-v1 §5.2), with the core's `SuiteAccountStore`: Ajustes › Cuenta, Inicio ›
/// Equipos and the Bandeja use the same settings.
public extension SuiteAccountStore {
    /// With the space (§5.3): nüün shows its key and brings the notes of other devices.
    static func nuun(client: AccountClient? = nuunClient(), poll: Duration = .seconds(1)) -> SuiteAccountStore {
        SuiteAccountStore(client: client, includesSpace: true, poll: poll)
    }

    /// The agent of the engine environment (in the sandbox, its QA agent). A QA run (`--qa-…`) without its own
    /// `NU9VE_ENGINES_DIR` has no account: its captures never show the person's.
    nonisolated static func nuunClient(arguments: [String] = ProcessInfo.processInfo.arguments,
                                       environment: [String: String] = EngineEnvironment.values) -> AccountClient? {
        // A catalog capture never has one, whatever the environment it was launched from says.
        arguments.contains("--qa-screens") ? nil : defaultClient(isQA: arguments.contains { $0.hasPrefix("--qa-") }, environment: environment)
    }
}
