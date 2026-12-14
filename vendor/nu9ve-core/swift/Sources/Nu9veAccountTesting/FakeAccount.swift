import Foundation
import Nu9veAgentLinkTesting

/// A fake of the suite account (nu9ve-agent-v1 §5.2) for the tests of an app's «Account» screen: an agent that
/// announces `cloud_v1` and keeps an account in memory, so the screen can go through logging in, the devices,
/// renaming, revoking and logging out without a browser, a module or the network.
///
/// `cloud_login` answers a waiting login at once; the test then calls `finishLogin()` (the person came back) or
/// `failLogin(code:message:)`. `fail(_:code:message:)` makes the next calls of one method fail, to show errors.
///
///     let account = try FakeAccount()
///     defer { account.stop() }
///     let client = AccountClient(engines: account.engines)
public final class FakeAccount: @unchecked Sendable {
    /// The agent underneath: its folder, socket and every request it got.
    public private(set) var agent: FakeSuiteAgent!
    /// The registry folder to give `AccountClient(engines:)`.
    public var engines: URL { agent.engines }

    public static let thisMachine = "esta-maquina-de-prueba-00000000000000000000"
    public static let otherMachine = "otra-maquina-de-prueba-00000000000000000000"

    private let lock = NSLock()
    private var loggedIn: Bool
    private var revoked = false
    private var login: [String: Any]?
    private var devices: [[String: Any]]
    private var failures: [String: (code: String, message: String)] = [:]
    let principal = "00000000-0000-4000-8000-000000000001"

    /// `loggedIn` starts with a session and two devices: this machine and another one.
    public init(loggedIn: Bool = false, capabilities: [String] = ["devices_v1", "cloud_v1"]) throws {
        self.loggedIn = loggedIn
        devices = loggedIn ? [
            Self.device(name: "Mac de prueba", thumbprint: Self.thisMachine, platform: "macos"),
            Self.device(name: "PC del estudio", thumbprint: Self.otherMachine, platform: "windows")
        ] : []
        agent = try FakeSuiteAgent(capabilities: capabilities) { [unowned self] method, params in
            self.answer(method, params)
        }
    }

    public func stop() { agent.stop() }

    static func device(name: String, thumbprint: String, platform: String) -> [String: Any] {
        ["name": name, "platform": platform, "key_thumbprint": thumbprint, "created_at": "2026-12-14T11:58:29Z",
         "last_seen_at": "2026-12-14T12:18:17Z"]
    }

    // MARK: what the test does

    /// The person came back from the browser: logged in, and this machine registered.
    public func finishLogin() {
        lock.withLock {
            login = nil; loggedIn = true; revoked = false
            if !devices.contains(where: { $0["key_thumbprint"] as? String == Self.thisMachine }) {
                devices.insert(Self.device(name: "Mac de prueba", thumbprint: Self.thisMachine, platform: "macos"), at: 0)
            }
        }
    }

    /// The login failed (the person refused, the browser timed out…).
    public func failLogin(code: String = "auth_error", message: String = "El usuario no dio su consentimiento.") {
        lock.withLock { login = ["state": "failed", "code": code, "message": message] }
    }

    /// The account revoked this machine from elsewhere.
    public func revokeThisMachineElsewhere() {
        lock.withLock {
            loggedIn = false; revoked = true
            devices.removeAll { $0["key_thumbprint"] as? String == Self.thisMachine }
        }
    }

    /// Every next call of `method` fails with this error, until `fail(method, code: nil)`.
    public func fail(_ method: String, code: String?, message: String = "") {
        lock.withLock {
            if let code { failures[method] = (code, message) } else { failures[method] = nil }
        }
    }

    // MARK: the agent's side

    private func answer(_ method: String, _ params: [String: Any]) -> [String: Any] {
        lock.withLock {
            if let f = failures[method] { return ["error": ["code": f.code, "message": f.message]] }
            let current = devices.map { d -> [String: Any] in
                var d = d
                d["current"] = d["key_thumbprint"] as? String == Self.thisMachine
                return d
            }
            func error(_ code: String, _ message: String) -> [String: Any] { ["error": ["code": code, "message": message]] }
            let needLogin = revoked ? error("device_revoked", "La cuenta revocó esta máquina.")
                                    : error("not_logged_in", "No hay sesión en esta máquina.")
            switch method {
            case "cloud_state":
                var data: [String: Any] = ["logged_in": loggedIn, "login": login ?? NSNull()]
                if loggedIn {
                    data["principal"] = principal
                    data["scopes"] = ["devices:manage"]
                    data["device"] = current.first { $0["current"] as? Bool == true } ?? NSNull()
                } else if revoked {
                    data["revoked"] = true
                }
                return ["data": data]
            case "cloud_login":
                if let l = login, l["state"] as? String == "waiting", params["restart"] as? Bool != true {
                    return ["data": l]
                }
                login = ["state": "waiting", "url": "http://localhost:8790/auth?client_id=nu9ve-agent",
                         "since": "2026-12-14T12:00:00Z"]
                return ["data": login!]
            case "cloud_login_cancel":
                let was = login?["state"] as? String == "waiting"
                if was { login = nil }
                return ["data": ["cancelled": was]]
            case "cloud_logout":
                loggedIn = false
                return ["data": ["logged_in": false]]
            case "cloud_devices":
                return loggedIn ? ["data": ["devices": current]] : needLogin
            case "cloud_device_rename":
                guard loggedIn else { return needLogin }
                let target = params["key_thumbprint"] as? String ?? Self.thisMachine
                guard let i = devices.firstIndex(where: { $0["key_thumbprint"] as? String == target }),
                      let name = params["name"] as? String, !name.isEmpty else {
                    return error("cloud_error", "No existe ese dispositivo.")
                }
                devices[i]["name"] = name
                var d = devices[i]
                d["current"] = target == Self.thisMachine
                return ["data": d]
            case "cloud_device_revoke":
                guard loggedIn else { return needLogin }
                guard let target = params["key_thumbprint"] as? String,
                      devices.contains(where: { $0["key_thumbprint"] as? String == target }) else {
                    return error("cloud_error", "No existe ese dispositivo.")
                }
                devices.removeAll { $0["key_thumbprint"] as? String == target }
                if target == Self.thisMachine { loggedIn = false }
                return ["data": ["key_thumbprint": target, "revoked_at": "2026-12-14T12:30:00Z"]]
            default:
                return error("unknown_method", method)
            }
        }
    }
}
