import Foundation
import Nu9veAgentLinkTesting

/// A fake of the suite account (nu9ve-agent-v1 §5.2) for the tests of an app's «Account» screen: an agent that
/// announces `cloud_v1` and keeps an account in memory, so the screen can go through logging in, the devices,
/// renaming, revoking and logging out without a browser, a module or the network.
///
/// Since 0.12 (§5.3) it also keeps a space (its key ready on this Mac, with a waiting iPhone when logged in) and
/// the sources of other devices: `addPending`, `addFeed` and `setSpace` shape them; `syncNowCalls` counts passes.
///
/// Since 0.13 (§5.4) it keeps what this Mac publishes: the apps turned on (`publishing`), the documents turned on
/// and the ones that went out (`publishedDocs(_:)`), a document of another device to read (`addForeignDoc`), and
/// `holdDocTurns(_:)` to make the next documents wait for their turn.
///
/// Since 0.22 it keeps a license in the account: `setClaim(file:)` says what the cloud signs for the next
/// `cloud_license_claim`, and `setClaimScope(_:)` whether the session has that permission (a login with `claim` gives it).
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
    private var here = "ready"
    private var epoch = 1
    private var pending: [[String: Any]] = []
    private var holders: [[String: Any]] = []
    private var feeds: [[String: Any]] = []
    private var syncEnabled = true
    private var syncCalls = 0
    private var creating: [String]?
    private var apps: [String: String] = [:]
    private var docsOn: [String: [Data]] = [:]
    private var waitTurns = false
    private var foreignDocs: [String: [[String: Any]]] = [:]
    private var lastPublished: [[String: Any]] = []
    private var licenses: [[String: Any]] = []
    private var claim: [String: Any]?
    private var claimScope = false
    private var loginClaims = false
    let principal = "00000000-0000-4000-8000-000000000001"

    public static let space = "k7q2m9x4b8c1d5f6g0h3j7n2p4"
    public static let phone = "telefono-de-prueba-000000000000000000000000"
    public static let phoneDevice = "8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607"
    /// The six words of the waiting phone.
    public static let phoneWords = ["ficción", "diana", "noche", "aduana", "sangre", "atento"]
    /// The 24 words `cloud_space_create` gives, and `cloud_space_recover` takes.
    public static let recoveryWords = ["semana", "obra", "demora", "pomelo", "arduo", "erizo", "grieta", "funda",
                                       "ceniza", "peine", "famoso", "uña", "vivo", "niebla", "red", "gaita", "maleta",
                                       "agotar", "trozo", "laico", "ámbito", "líder", "órbita", "máscara"]

    /// `loggedIn` starts with a session and two devices: this machine and another one.
    public init(loggedIn: Bool = false, capabilities: [String] = ["devices_v1", "cloud_v1"]) throws {
        self.loggedIn = loggedIn
        devices = loggedIn ? [
            Self.device(name: "Mac de prueba", thumbprint: Self.thisMachine, platform: "macos"),
            Self.device(name: "PC del estudio", thumbprint: Self.otherMachine, platform: "windows")
        ] : []
        if loggedIn {
            pending = [["key_thumbprint": Self.phone, "name": "iPhone", "platform": "ios",
                        "created_at": "2026-12-16T18:02:00Z", "words": Self.phoneWords]]
            holders = [["key_thumbprint": Self.thisMachine, "name": "Mac de prueba", "platform": "macos"]]
        }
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
            claimScope = loginClaims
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

    /// Where this Mac stands with the space's key: `no_space`, `needs_approval` or `ready`.
    public func setSpace(here: String) { lock.withLock { self.here = here } }

    /// Another device waits to be approved.
    public func addPending(name: String, platform: String, thumbprint: String, words: [String]) {
        lock.withLock {
            pending.append(["key_thumbprint": thumbprint, "name": name, "platform": platform,
                            "created_at": "2026-12-16T18:02:00Z", "words": words])
        }
    }

    /// A source of another device, as `cloud_sync_state` shows it.
    public func addFeed(deviceID: String = FakeAccount.phoneDevice, name: String = "iPhone", app: String,
                        state: String = "ok", items: Int = 1, active: Bool = true, message: String? = nil) {
        lock.withLock {
            var feed: [String: Any] = [
                "device": ["device_id": deviceID, "name": name, "platform": "ios", "key_thumbprint": Self.phone,
                           "active": active],
                "app": app, "state": state, "seq_applied": items, "items": items,
                "last_change_at": "2026-12-16T18:02:12Z", "conflicts": 0]
            if let message { feed["message"] = message }
            feeds.append(feed)
        }
    }

    /// The apps whose folder this Mac publishes, with their history (`none` or `all`).
    public var publishing: [String: String] { lock.withLock { apps } }

    /// The documents of `doc` that went out, oldest first (JSON with sorted keys); nil if it is not turned on.
    public func publishedDocs(_ doc: String) -> [Data]? { lock.withLock { docsOn[doc] } }

    /// While on, a document given to `cloud_doc_publish` waits for its turn instead of going out.
    public func holdDocTurns(_ on: Bool) { lock.withLock { waitTurns = on } }

    /// Another device published `document` as its `doc`: `cloud_doc_read` gives it.
    public func addForeignDoc(_ doc: String, deviceID: String = FakeAccount.phoneDevice, document: [String: Any]) {
        lock.withLock {
            foreignDocs[doc, default: []].append(["device_id": deviceID, "writer": Self.phone,
                                                  "version": (foreignDocs[doc]?.count ?? 0) + 1,
                                                  "written_at": "2026-12-18T10:00:00Z", "document_untrusted": document])
        }
    }

    /// The account has this license; one with the same `id` is replaced (revoked meanwhile, for example).
    public func setLicense(id: String, product: String, updatesUntil: String, revoked: Bool = false, file: String?) {
        lock.withLock {
            licenses.removeAll { $0["id"] as? String == id }
            licenses.append(Self.license(id: id, product: product, updatesUntil: updatesUntil, revoked: revoked, source: "purchase", file: file))
        }
    }

    static func license(id: String, product: String, updatesUntil: String, revoked: Bool, source: String, file: String?) -> [String: Any] {
        ["id": id, "product": product, "edition": "full", "kind": source == "claim" ? "gift" : "purchase", "licensee": "Eva",
         "issued_at": "2026-12-14T18:30:00Z", "updates_until": updatesUntil, "state": revoked ? "revoked" : "active",
         "revoked_at": revoked ? "2026-12-20T10:00:00Z" : NSNull() as Any, "source": source, "order": NSNull(),
         "file": file ?? NSNull() as Any]
    }

    /// What the cloud answers to the next claims: that license, with `file` as it signs it for the account. Without it a
    /// claim is `bad_license`. For a refusal, `fail("cloud_license_claim", code: "already_claimed")`.
    public func setClaim(id: String, product: String, updatesUntil: String, file: String) {
        lock.withLock {
            claim = Self.license(id: id, product: product, updatesUntil: updatesUntil, revoked: false, source: "claim", file: file)
        }
    }

    /// Whether the session may claim; a session from before may not, and answers `missing_scope`.
    public func setClaimScope(_ on: Bool) { lock.withLock { claimScope = on } }

    /// The account no longer has any license.
    public func removeLicenses() { lock.withLock { licenses = [] } }

    /// How many passes apps asked for (`cloud_sync_now`).
    public var syncNowCalls: Int { lock.withLock { syncCalls } }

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
                loginClaims = params["claim"] as? Bool == true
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
            case "cloud_licenses":
                guard loggedIn else { return needLogin }
                let product = params["product"] as? String
                return ["data": ["licenses": licenses.filter { product == nil || $0["product"] as? String == product }]]
            case "cloud_license_claim":
                guard loggedIn else { return needLogin }
                guard let file = params["file"] as? String, !file.isEmpty else { return error("invalid_params", "file.") }
                guard claimScope else { return error("missing_scope", "Vuelve a entrar para dar ese permiso.") }
                guard let claim else { return error("bad_license", "Esa licencia no sirve.") }
                licenses.removeAll { $0["id"] as? String == claim["id"] as? String }
                licenses.append(claim)
                return ["data": ["license": claim]]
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
            case "cloud_space_state":
                guard loggedIn else { return needLogin }
                var data: [String: Any] = ["space_id": Self.space, "here": here, "rotate": false,
                                           "pending": pending, "holders": holders, "recovery": here != "no_space"]
                data["epoch"] = here == "no_space" ? NSNull() : epoch
                return ["data": data]
            case "cloud_space_create":
                guard loggedIn else { return needLogin }
                creating = Self.recoveryWords
                return ["data": ["words": Self.recoveryWords, "token": "crear-0001"]]
            case "cloud_space_create_confirm":
                guard creating != nil, params["token"] as? String == "crear-0001" else {
                    return error("invalid_params", "Ese token no es de una llave por confirmar.")
                }
                creating = nil; here = "ready"; epoch = 1
                return ["data": ["epoch": 1]]
            case "cloud_space_recover":
                guard let typed = params["words"] as? String,
                      typed.split(separator: " ").count == 24 else {
                    return error("invalid_params", "wrong_count")
                }
                here = "ready"
                return ["data": ["epoch": epoch]]
            case "cloud_device_approve", "cloud_device_reject":
                guard loggedIn else { return needLogin }
                guard here == "ready" else { return error("space_locked", "Esta Mac no tiene la llave.") }
                let target = params["key_thumbprint"] as? String
                guard let i = pending.firstIndex(where: { $0["key_thumbprint"] as? String == target }) else {
                    return error("not_pending", "Ese dispositivo no espera aprobación.")
                }
                if method == "cloud_device_reject" {
                    pending.remove(at: i)
                    return ["data": ["key_thumbprint": target!, "state": "rejected"]]
                }
                guard params["words"] as? [String] == pending[i]["words"] as? [String] else {
                    return error("words_mismatch", "Las palabras no son las de esa llave.")
                }
                let device = pending.remove(at: i)
                holders.append(["key_thumbprint": target!, "name": device["name"]!, "platform": device["platform"]!])
                return ["data": ["epoch": epoch]]
            case "cloud_sync_state":
                return ["data": ["enabled": syncEnabled, "feeds": feeds, "published": lastPublished,
                                 "publish_error": NSNull(),
                                 "last_poll_at": syncCalls > 0 ? "2026-12-16T18:03:00Z" : NSNull(),
                                 "next_poll_at": syncCalls > 0 ? "2026-12-16T18:18:00Z" : NSNull()]]
            case "cloud_sync_set":
                syncEnabled = params["enabled"] as? Bool ?? syncEnabled
                return ["data": ["enabled": syncEnabled]]
            case "cloud_sync_now":
                syncCalls += 1
                lastPublished = apps.keys.sorted().map { ["app": $0, "published": true, "seq": 1, "compacted": false] }
                return ["data": ["started": true]]
            case "cloud_sync_forget":
                let before = feeds.count
                feeds.removeAll { ($0["device"] as? [String: Any])?["device_id"] as? String == params["device_id"] as? String
                    && $0["app"] as? String == params["app"] as? String }
                return ["data": ["removed": feeds.count < before]]
            case "cloud_publish_state":
                let appList = apps.keys.sorted().map { app -> [String: Any] in
                    ["app": app, "history": apps[app]!, "seq": 0, "state": "waiting", "published_at": NSNull()]
                }
                let docList = docsOn.keys.sorted().map { doc -> [String: Any] in
                    ["doc": doc, "version": docsOn[doc]!.count,
                     "published_at": docsOn[doc]!.isEmpty ? NSNull() : "2026-12-18T10:00:00Z" as Any,
                     "waiting": false, "due_at": NSNull()]
                }
                return ["data": ["apps": appList, "docs": docList]]
            case "cloud_publish_set":
                guard loggedIn else { return needLogin }
                guard let app = params["app"] as? String, let on = params["enabled"] as? Bool else {
                    return error("invalid_params", "app y enabled.")
                }
                if on { apps[app] = params["history"] as? Bool == true ? "all" : "none" } else { apps[app] = nil }
                return ["data": ["app": app, "enabled": on]]
            case "cloud_doc_set":
                guard loggedIn else { return needLogin }
                guard let doc = params["doc"] as? String, let on = params["enabled"] as? Bool else {
                    return error("invalid_params", "doc y enabled.")
                }
                if on { docsOn[doc] = docsOn[doc] ?? [] } else { docsOn[doc] = nil }
                return ["data": ["doc": doc, "enabled": on]]
            case "cloud_doc_publish":
                guard loggedIn else { return needLogin }
                guard let doc = params["doc"] as? String, let document = params["document"] as? [String: Any],
                      let json = try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys]) else {
                    return error("invalid_params", "doc y document.")
                }
                guard let sent = docsOn[doc] else {
                    return error("not_enabled", "Esta máquina no publica ese documento.")
                }
                if waitTurns {
                    return ["data": ["doc": doc, "published": false, "version": sent.count, "waiting": true,
                                     "due_at": "2026-12-18T10:01:00Z"]]
                }
                if sent.last == json {
                    return ["data": ["doc": doc, "published": false, "version": sent.count, "waiting": false]]
                }
                docsOn[doc]!.append(json)
                return ["data": ["doc": doc, "published": true, "version": sent.count + 1, "waiting": false]]
            case "cloud_doc_read":
                guard loggedIn else { return needLogin }
                let doc = params["doc"] as? String ?? ""
                return ["data": ["doc": doc, "docs": foreignDocs[doc] ?? [], "refused": 0]]
            default:
                return error("unknown_method", method)
            }
        }
    }
}
