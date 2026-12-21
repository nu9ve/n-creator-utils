#if os(macOS)
import Darwin
import Foundation
import Nu9veRegistry

/// What `--auto` means for the offer (nu9ve-agent-v1 §3.2).
public enum AgentVerdict: Equatable, Sendable {
    /// No agent, and this is an official, installed app.
    case mayOffer
    /// There is an agent: nothing to offer.
    case present
    /// There was an older one, and it was updated to this version.
    case updated(String)
    /// QA (`NU9VE_AGENT_DIR`) with no agent in its folder: no sheet at launch.
    case qa
    /// No agent, and this copy of the app may not install it: §3.1's reason (`app_elsewhere`, `unsigned`…).
    case notFromHere(String)

    /// From this version on, `--auto` checks conditions 4 to 7 before it answers `ask_install`.
    static let checksItself = [0, 15, 0]

    /// `ownCheck` runs only with an older agent that says `ask_install`: the app checks conditions 4 to 7 itself.
    public init(_ reply: AgentReply, ownCheck: () async -> String?) async {
        switch reply.auto {
        case "update": self = .updated(reply.version ?? reply.bundledVersion ?? "")
        // Any other reason leaves an installed agent as it was: it is there.
        case _ where reply.installed != nil: self = .present
        case "keep": self = .present
        case "qa": self = .qa
        case "ask_install":
            if Self.isOlder(reply.bundledVersion), let reason = await ownCheck() {
                self = .notFromHere(reason)
            } else {
                self = .mayOffer
            }
        case let reason: self = .notFromHere(reason ?? "unknown")
        }
    }

    /// A version that cannot be read counts as older.
    static func isOlder(_ version: String?) -> Bool {
        let parts = (version ?? "").split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, !parts.contains(nil) else { return true }
        return parts.compactMap { $0 }.lexicographicallyPrecedes(checksItself)
    }

    /// Whether the sheet shows by itself at launch: once per app and machine, until the person answers.
    public func showsAtLaunch(answered: Bool) -> Bool { self == .mayOffer && !answered }
}

/// Conditions 4 to 7 of nu9ve-agent-v1 §3.1, for an app that carries an agent that does not check them first.
public enum AgentEligibility {
    /// §3.1: the Team IDs of the suite, as in the crate.
    public static let suiteTeams = ["CL6T53DD56"]

    /// Where the outermost `.app` that carries the agent is.
    public enum Location: String, Sendable {
        case applications, userApplications = "user_applications", elsewhere
    }

    /// The first condition that fails, or nil. `location` is nil outside an app; a team is nil without a valid
    /// signature of a team.
    public static func problem(location: Location?, appTeam: String?, agentTeam: String?) -> String? {
        guard let location else { return "not_in_app" }
        guard location != .elsewhere else { return "app_elsewhere" }
        guard let appTeam else { return "unsigned" }
        guard suiteTeams.contains(appTeam) else { return "team_not_suite" }
        return agentTeam == appTeam ? nil : "team_mismatch"
    }

    /// The same for `binary`, reading the disk and the signatures. It reads the whole bundle: not on the main actor.
    public static func problem(binary: URL, home: String = NSHomeDirectory()) -> String? {
        guard let path = realPath(binary.path), let bundle = outerApp(of: path) else { return "not_in_app" }
        let location = location(of: bundle, home: home)
        // Where it is comes first: a signature is slower.
        if location == .elsewhere { return "app_elsewhere" }
        var reason = "unsigned"
        for team in suiteTeams {
            switch InstalledApps.signatureProblem(bundle: bundle, team: team) {
            case nil:
                let agent = InstalledApps.signatureProblem(bundle: path, team: team) == nil ? team : nil
                return problem(location: location, appTeam: team, agentTeam: agent)
            case "team_mismatch": reason = "team_not_suite"
            default: break
            }
        }
        return reason
    }

    /// The outermost `.app` among the folders above `path`.
    static func outerApp(of path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let index = parts.dropLast().firstIndex(where: { $0.hasSuffix(".app") }) else { return nil }
        return "/" + parts[...index].joined(separator: "/")
    }

    static func location(of bundle: String, home: String) -> Location {
        let parent = (bundle as NSString).deletingLastPathComponent
        if parent == "/Applications" { return .applications }
        return parent == realPath(home + "/Applications") ? .userApplications : .elsewhere
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
#endif
