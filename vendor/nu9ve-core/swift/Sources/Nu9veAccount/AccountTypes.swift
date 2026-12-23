import Foundation

/// `cloud_state` (§5.2).
public struct AccountState: Decodable, Sendable, Equatable {
    public let loggedIn: Bool
    /// The account's id, when logged in.
    public let principal: String?
    public let scopes: [String]
    /// This machine as the account has it, or `nil` when it is not registered (or not logged in).
    public let device: AccountDevice?
    /// The account revoked this machine: its key is gone, and logging in again makes a new one.
    public let revoked: Bool
    /// The login in progress, the last one that failed, or `nil`.
    public let login: AccountLogin?

    public init(loggedIn: Bool, principal: String? = nil, scopes: [String] = [], device: AccountDevice? = nil,
                revoked: Bool = false, login: AccountLogin? = nil) {
        self.loggedIn = loggedIn; self.principal = principal; self.scopes = scopes
        self.device = device; self.revoked = revoked; self.login = login
    }

    enum CodingKeys: String, CodingKey { case loggedIn, principal, scopes, device, revoked, login }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        loggedIn = try c.decode(Bool.self, forKey: .loggedIn)
        principal = try c.decodeIfPresent(String.self, forKey: .principal)
        scopes = try c.decodeIfPresent([String].self, forKey: .scopes) ?? []
        device = try c.decodeIfPresent(AccountDevice.self, forKey: .device)
        revoked = try c.decodeIfPresent(Bool.self, forKey: .revoked) ?? false
        login = try c.decodeIfPresent(AccountLogin.self, forKey: .login)
    }

    /// The agent's JSON is snake_case.
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()
}

/// A login, as `cloud_state` and `cloud_login` show it.
public enum AccountLogin: Decodable, Sendable, Equatable {
    /// Waiting for the person in the browser.
    case waiting(AccountLoginWaiting)
    /// The last login failed; it stays until the next one starts.
    case failed(code: String, message: String)

    enum CodingKeys: String, CodingKey { case state, url, since, code, message }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .state) {
        case "waiting":
            self = .waiting(AccountLoginWaiting(url: try c.decode(URL.self, forKey: .url),
                                                since: try c.decode(String.self, forKey: .since)))
        case "failed":
            self = .failed(code: try c.decodeIfPresent(String.self, forKey: .code) ?? "cloud_module_error",
                           message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .state, in: c, debugDescription: "login state \(other)")
        }
    }
}

/// A login waiting for the person: the URL to show in case the browser did not open, and since when (UTC, ISO 8601).
public struct AccountLoginWaiting: Sendable, Equatable {
    public let url: URL
    public let since: String
    public init(url: URL, since: String) { self.url = url; self.since = since }
}

/// A device of the account.
public struct AccountDevice: Decodable, Sendable, Equatable, Identifiable {
    public let name: String
    /// `macos`, `windows`, `linux`…, as the module registered it.
    public let platform: String
    /// The device's identity: its key's thumbprint, 43 base64url characters.
    public let keyThumbprint: String
    /// UTC, ISO 8601.
    public let createdAt: String
    public let lastSeenAt: String?
    /// This machine.
    public let current: Bool

    public var id: String { keyThumbprint }

    public init(name: String, platform: String, keyThumbprint: String, createdAt: String, lastSeenAt: String? = nil,
                current: Bool = false) {
        self.name = name; self.platform = platform; self.keyThumbprint = keyThumbprint
        self.createdAt = createdAt; self.lastSeenAt = lastSeenAt; self.current = current
    }

    enum CodingKeys: String, CodingKey { case name, platform, keyThumbprint, createdAt, lastSeenAt, current }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? ""
        keyThumbprint = try c.decode(String.self, forKey: .keyThumbprint)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        lastSeenAt = try c.decodeIfPresent(String.self, forKey: .lastSeenAt)
        current = try c.decodeIfPresent(Bool.self, forKey: .current) ?? false
    }
}

/// `cloud_device_revoke`.
public struct AccountRevocation: Decodable, Sendable, Equatable {
    public let keyThumbprint: String
    /// UTC, ISO 8601.
    public let revokedAt: String
}

/// A license of the account (`cloud_licenses`).
public struct AccountLicense: Decodable, Sendable, Equatable, Identifiable {
    public let id: String
    public let product: String
    /// `YYYY-MM-DD`: the last build date it covers.
    public let updatesUntil: String
    /// Refunded or withdrawn: the app lets go of it.
    public let revoked: Bool
    /// The license file as text, not checked; nil when it was born revoked.
    public let file: String?

    public init(id: String, product: String, updatesUntil: String, revoked: Bool = false, file: String?) {
        self.id = id; self.product = product; self.updatesUntil = updatesUntil; self.revoked = revoked; self.file = file
    }

    enum CodingKeys: String, CodingKey { case id, product, updatesUntil, state, file }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        product = try c.decode(String.self, forKey: .product)
        updatesUntil = try c.decode(String.self, forKey: .updatesUntil)
        // A state this client does not know is not a revocation: it must not take a license away.
        revoked = try c.decode(String.self, forKey: .state) == "revoked"
        file = try c.decodeIfPresent(String.self, forKey: .file)
    }
}
