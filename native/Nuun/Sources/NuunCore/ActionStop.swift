import Foundation

/// U3: how an applied plan stopped. A paused one goes on with «Reanudar»; a failed one, with «Reintentar». Either way
/// the same reviewed plan continues and what was verified or released is kept (the engine's journal).
public enum ActionStop: Equatable, Sendable {
    case paused
    case failed(String)

    public enum Next: Equatable, Sendable { case resume, retry }

    public init(_ error: Error) {
        if let failure = error as? BackendFailure, failure.code == "cancelled" { self = .paused }
        else { self = .failed(error.localizedDescription) }
    }

    /// What the apply button does for a plan that is not completed. A plan left `applying` (nüün closed or the engine
    /// stopped midway, so this session saw no error) resumes too.
    public static func next(_ stop: ActionStop?, state: String) -> Next? {
        switch stop {
        case .paused: .resume
        case .failed: .retry
        case nil: state == "applying" ? .resume : nil
        }
    }
}
