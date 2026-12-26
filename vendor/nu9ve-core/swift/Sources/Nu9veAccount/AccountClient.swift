import Foundation
import Nu9veAgentLink

/// The app side of the suite account (nu9ve-agent-v1 §5.2, `cloud_v1`): who is logged in on this machine, logging
/// in in the system browser, the account's devices, renaming and revoking them, and logging out.
///
/// The app never holds a token or a key: the agent runs its account module for each call. Without the agent, or
/// with one that does not announce `cloud_v1` (before 0.10.0, or without the module beside it), `isAvailable` is
/// false and the app shows no account.
///
/// Logging in does not block: `login()` answers with the URL as soon as there is one, the browser opens (unless
/// asked not to), and `waitForLogin()` asks `state()` until the person is back or the login failed.
public final class AccountClient: Sendable {
    public static let capability = "cloud_v1"

    public let link: AgentLink
    /// How long a call waits for the agent. The agent waits up to 60 s for the network or the module.
    public let timeout: Duration

    public init(engines: URL, timeout: Duration = .seconds(75)) {
        link = AgentLink(engines: engines)
        self.timeout = timeout
    }

    /// A client for the agent of this machine, or `nil` without a registry folder.
    public static func standard() -> AccountClient? { AgentLink.enginesFolder().map { AccountClient(engines: $0) } }

    /// The agent is there, alive, and serves the account.
    public var isAvailable: Bool { link.serves(Self.capability) }

    // MARK: methods (§5.2)

    /// Who is logged in, this machine as the account sees it, and the login in progress or the last that failed.
    public func state() async throws -> AccountState {
        try await call("cloud_state", [:], as: AccountState.self)
    }

    /// Starts a login in the system browser, or answers the one in progress (unless `restart`). `deviceName`
    /// names this machine when it registers; without one, the module uses the computer's name. `claim` also asks for
    /// what `claimLicense` needs (agent 0.22); give it with `restart`, since a login in progress may not ask for it. The
    /// session of now stays until the new one ends well.
    public func login(deviceName: String? = nil, openBrowser: Bool = true, restart: Bool = false, claim: Bool = false) async throws -> AccountLoginWaiting {
        var p: [String: Any] = ["open_browser": openBrowser]
        if let deviceName { p["device_name"] = deviceName }
        if restart { p["restart"] = true }
        if claim { p["claim"] = true }
        let progress = try await call("cloud_login", p, as: AccountLogin.self)
        guard case .waiting(let waiting) = progress else {
            throw AccountError(code: "invalid_response", message: "cloud_login no respondió un login en curso.")
        }
        return waiting
    }

    /// Asks `state()` every `every` until the login in progress ends: the state after it, logged in or with
    /// `login` as `.failed`. Cancelling the task stops asking, not the login: `cancelLogin()` does that.
    public func waitForLogin(every: Duration = .seconds(1)) async throws -> AccountState {
        while true {
            let now = try await state()
            if case .waiting = now.login {
                try await Task.sleep(for: every)
                continue
            }
            return now
        }
    }

    /// Stops the login in progress. `true` if there was one.
    @discardableResult
    public func cancelLogin() async throws -> Bool {
        try await call("cloud_login_cancel", [:], as: Cancelled.self).cancelled
    }

    /// Closes this machine's session. The machine stays registered in the account.
    public func logout() async throws {
        _ = try await data("cloud_logout", [:])
    }

    /// The account's devices, with `current` on this one.
    public func devices() async throws -> [AccountDevice] {
        try await call("cloud_devices", [:], as: Devices.self).devices
    }

    /// Renames a device; without `thumbprint`, this machine.
    public func rename(_ name: String, thumbprint: String? = nil) async throws -> AccountDevice {
        var p: [String: Any] = ["name": name]
        if let thumbprint {
            try Self.check(thumbprint)
            p["key_thumbprint"] = thumbprint
        }
        return try await call("cloud_device_rename", p, as: AccountDevice.self)
    }

    /// Revokes a device. Revoking this machine also erases its key and session here.
    public func revoke(_ thumbprint: String) async throws -> AccountRevocation {
        try Self.check(thumbprint)
        return try await call("cloud_device_revoke", ["key_thumbprint": thumbprint], as: AccountRevocation.self)
    }

    /// The licenses of the account for `product`, or all of them, revoked ones included (`cloud_licenses`, agent
    /// 0.18). The files come as the cloud gave them: the app checks each signature with its own keys before keeping
    /// one. An older agent answers `unknown_method`; a session from before it, `auth_error` until the next login.
    public func licenses(product: String? = nil) async throws -> [AccountLicense] {
        try await call("cloud_licenses", product.map { ["product": $0] } ?? [:], as: Licenses.self).licenses
    }

    /// Keeps a license without account in this one (`cloud_license_claim`, agent 0.22): the same license, signed for
    /// the account. A license goes to one account only, so the app asks the person first; then it checks the signature
    /// with its own keys, and that `id` and `product` are the same, before replacing its file.
    ///
    /// `missing_scope`: this session cannot; `login(restart: true, claim: true)` gives one that can. `already_claimed`,
    /// `license_revoked` and `bad_license` are the cloud's refusals. An older agent answers `unknown_method`.
    public func claimLicense(file: String) async throws -> AccountLicense {
        try await call("cloud_license_claim", ["file": file], as: Claimed.self).license
    }

    /// A device's key thumbprint: 43 base64url characters (§5.2).
    public static func isThumbprint(_ s: String) -> Bool {
        s.utf8.count == 43 && s.utf8.allSatisfy { c in
            (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x5F
        }
    }

    static func check(_ thumbprint: String) throws {
        guard isThumbprint(thumbprint) else {
            throw AccountError(code: "invalid_params", message: "Una huella son 43 caracteres base64url.")
        }
    }

    // MARK: transport

    struct Cancelled: Decodable, Sendable { let cancelled: Bool }
    struct Devices: Decodable, Sendable { let devices: [AccountDevice] }
    struct Licenses: Decodable, Sendable { let licenses: [AccountLicense] }
    struct Claimed: Decodable, Sendable { let license: AccountLicense }

    func call<T: Decodable & Sendable>(_ method: String, _ params: [String: Any], as type: T.Type) async throws -> T {
        let bytes = try await data(method, params)
        do { return try AccountState.decoder.decode(T.self, from: bytes) } catch {
            throw AccountError(code: "invalid_response", message: "\(method): \(error)")
        }
    }

    func data(_ method: String, _ params: [String: Any]) async throws -> Data {
        do {
            return try await link.call(method, params: params, capability: Self.capability, timeout: timeout)
        } catch let e as AgentLinkError {
            throw AccountError(code: e.code, message: e.message)
        }
    }
}

/// An error of the account (§5.2: `not_logged_in`, `device_revoked`, `cloud_unreachable`, `auth_error`,
/// `cloud_error`, `cloud_module_error`, `invalid_params`, and those of `claimLicense`) or of the link to the agent (`engine_unavailable`,
/// `not_supported`, `timeout`…). A `cloud_error` message comes from the cloud: show it as text, nothing more.
public struct AccountError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: String, message: String
    public init(code: String, message: String) { self.code = code; self.message = message }
    public var description: String { "\(code): \(message)" }

    /// The person has to log in (again).
    public var needsLogin: Bool { code == "not_logged_in" || code == "device_revoked" }
    /// No network, or the cloud or the agent did not answer: trying later may work.
    public var isTransient: Bool { ["cloud_unreachable", "timeout", "engine_unavailable", "connection_lost"].contains(code) }
}
