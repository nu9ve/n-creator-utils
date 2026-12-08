import Foundation

// nu9ve-notifications-v1 in Swift, the same rules as the crate nu9ve-notify: both run data/notify-vectors-v1.json.
// The in-app record is the truth; a system notification is a copy that may fail, be withheld or expire without
// anything being lost. The queue decides what is told and when; an adapter only shows a plan (§8).

/// The limits of §5. `NotificationLimits()` has the contract's values.
public struct NotificationLimits: Sendable, Equatable {
    /// At most this many copies in `window`; the rest are withheld with the reason `limit`.
    public var perWindow: Int
    public var window: TimeInterval
    /// A copy that could not go out in this time is not sent late.
    public var expiry: TimeInterval
    /// Waits before the 2nd attempt, the 3rd…; after the last one a retryable failure fails for good.
    public var retries: [TimeInterval]
    /// Finished deliveries kept for Settings (§5 «conviene»: a history).
    public var history: Int

    public init(
        perWindow: Int = 30,
        window: TimeInterval = 3600,
        expiry: TimeInterval = 12 * 3600,
        retries: [TimeInterval] = [30, 120, 300, 900, 1800],
        history: Int = 100
    ) {
        self.perWindow = perWindow
        self.window = window
        self.expiry = expiry
        self.retries = retries
        self.history = history
    }
}

/// How an adapter failed. `code` is stable; a permanent fault is not retried (§5).
public struct NotificationFault: Error, Sendable, Equatable {
    public var code: String
    public var retryable: Bool

    public init(code: String, retryable: Bool) {
        self.code = code
        self.retryable = retryable
    }
    public static func permanent(_ code: String) -> NotificationFault { NotificationFault(code: code, retryable: false) }
    public static func retryable(_ code: String) -> NotificationFault { NotificationFault(code: code, retryable: true) }
}

/// What the adapter shows (§8): bounded, versioned, with nothing left for the adapter to decide.
public struct NotificationPlan: Sendable, Equatable {
    /// The version of the plan; an adapter refuses any other.
    public static let version = 1
    /// §4 and §8: the bounds of a plan, in Unicode scalars.
    public static let titleLimit = 80
    public static let bodyLimit = 240
    public static let idLimit = 512

    public var version: Int
    /// The system request identifier: a retry replaces, never duplicates (§5). The click comes back with it.
    public var id: String
    public var title: String
    public var body: String
    /// The system sound, or none.
    public var sound: Bool

    public init(id: String, title: String, body: String, sound: Bool, version: Int = NotificationPlan.version) {
        self.version = version
        self.id = id
        self.title = title
        self.body = body
        self.sound = sound
    }

    /// §8: an invalid plan is a permanent error (`invalid_plan`). The identifier, title and body are not empty,
    /// carry no control or bidi characters and stay within their limits; the body may break once, with `\n`,
    /// for the note of §4. The app may add its own rule for the identifier, for example with `activation`.
    public func check() -> NotificationFault? {
        func bounded(_ text: String, _ limit: Int, breaks: Int) -> Bool {
            let scalars = text.unicodeScalars
            return !scalars.isEmpty && scalars.count <= limit
                && scalars.count(where: { $0 == "\n" }) <= breaks
                && !scalars.contains { ($0.properties.generalCategory == .control && $0 != "\n") || NotificationText.bidi.contains($0) }
        }
        guard version == Self.version,
              bounded(id, Self.idLimit, breaks: 0),
              bounded(title, Self.titleLimit, breaks: 0),
              bounded(body, Self.bodyLimit, breaks: 1)
        else { return .permanent("invalid_plan") }
        return nil
    }
}

public enum NotificationText {
    static let bidi: Set<Unicode.Scalar> = [
        "\u{061C}", "\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
        "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"
    ]

    /// Observed text made safe to show outside the app (§4): no control or bidi characters, one line with single
    /// spaces, full paths reduced to their last part, at most `limit` Unicode scalars (the last one `…` when cut).
    public static func clean(_ text: String, limit: Int) -> String {
        var words: [[Unicode.Scalar]] = []
        var word: [Unicode.Scalar] = []
        for scalar in text.unicodeScalars {
            if bidi.contains(scalar) { continue }
            if scalar.properties.generalCategory == .control || scalar.properties.isWhitespace {
                if !word.isEmpty { words.append(word); word = [] }
            } else {
                word.append(scalar)
            }
        }
        if !word.isEmpty { words.append(word) }
        let joined: [Unicode.Scalar] = Array(words.map(lastPart).joined(separator: [" "]))
        if joined.count <= limit { return string(joined) }
        if limit <= 0 { return "" }
        return string(Array(joined.prefix(limit - 1)) + ["…"])
    }

    /// A full path keeps only its last part; anything else stays as it is.
    private static func lastPart(_ word: [Unicode.Scalar]) -> [Unicode.Scalar] {
        let starts = { (prefix: String) in word.starts(with: prefix.unicodeScalars) }
        let drive = word.count >= 3 && word[0].isASCII && word[0].properties.isAlphabetic && word[1] == ":" && word[2] == "\\"
        guard starts("/") || starts("~/") || starts("\\\\") || drive else { return word }
        let parts = word.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        return parts.last.map(Array.init) ?? ["…"]
    }

    private static func string(_ scalars: [Unicode.Scalar]) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// What a clicked identifier names, if it is one of the app's: `prefix` and then a part that passes the app's
    /// `valid`. Anything else opens the app without navigating (§4).
    public static func activation(_ id: String, prefix: String, valid: (String) -> Bool) -> String? {
        guard id.unicodeScalars.starts(with: prefix.unicodeScalars) else { return nil }
        var rest = String.UnicodeScalarView()
        rest.append(contentsOf: id.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
        let part = String(rest)
        return valid(part) ? part : nil
    }
}

public enum NotificationPermission: String, Sendable, Equatable {
    case granted
    case denied
    case notDetermined = "not_determined"
    /// No adapter on this system, or no real app bundle to publish as (§8).
    case unavailable

    /// Why a copy is withheld under this permission, or nil when it may go out.
    public var withholdReason: String? {
        switch self {
        case .granted: nil
        case .denied: "notifications_disabled"
        case .notDetermined: "permission_pending"
        case .unavailable: "unavailable"
        }
    }
}

/// The states of §1.
public enum NotificationStatus: String, Sendable, Equatable {
    case queued, sending, sent, failed, withheld, expired

    public var finished: Bool { self != .queued && self != .sending }
}

/// One copy and how it went.
public struct NotificationDelivery: Sendable, Equatable {
    public var id: String
    /// The app's kind of notification (§2), as its catalog names it.
    public var kind: String?
    public var status: NotificationStatus
    /// Why it was withheld, failed or is being retried.
    public var reason: String?
    public var attempts: Int
    public var plan: NotificationPlan
    public var created: Date
    /// When a waiting copy is due.
    public var next: Date
}

/// What the app knows when something happens (§2, §3).
public struct NotificationGate: Sendable, Equatable {
    /// The system channel is on.
    public var enabled: Bool
    /// The person wants this kind or element: the scope and its exceptions, decided by the app.
    public var wanted: Bool
    /// The app is in front and the person sees it already.
    public var frontmost: Bool

    public init(enabled: Bool, wanted: Bool, frontmost: Bool) {
        self.enabled = enabled
        self.wanted = wanted
        self.frontmost = frontmost
    }
}

/// What `offer` did with a copy.
public enum Offered: String, Sendable, Equatable {
    case queued
    /// A copy with the same identifier was waiting; it now carries the new plan.
    case replaced
    /// Past the limit of the window: kept as `withheld` with the reason `limit`.
    case withheld
    /// Not queued: the channel is off.
    case channelOff = "channel_off"
    /// Not queued: the person turned this kind off.
    case unwanted
    /// Not queued: the app is in front.
    case frontmost
}

/// The deliveries, oldest first: the live ones and the last finished ones.
public struct NotificationQueue: Sendable {
    public let limits: NotificationLimits
    /// Every delivery, oldest first.
    public private(set) var deliveries: [NotificationDelivery] = []

    public init(limits: NotificationLimits = NotificationLimits()) {
        self.limits = limits
    }

    /// The last `count` deliveries, newest first.
    public func recent(_ count: Int) -> [NotificationDelivery] { Array(deliveries.reversed().prefix(count)) }

    /// Something happened: queues a copy only if the channel is on, the kind is wanted and the app is not in
    /// front, in that order. A source turned off queues nothing (§3).
    public mutating func offer(_ plan: NotificationPlan, kind: String?, gate: NotificationGate, now: Date) -> Offered {
        if !gate.enabled { return .channelOff }
        if !gate.wanted { return .unwanted }
        if gate.frontmost { return .frontmost }
        return enqueue(plan, kind: kind, now: now)
    }

    /// Queues a copy without the gate (the test notification of Settings). One with the same identifier still
    /// waiting is replaced, not doubled (§5); past the limit it is withheld and kept as such.
    @discardableResult
    public mutating func enqueue(_ plan: NotificationPlan, kind: String?, now: Date) -> Offered {
        if let i = deliveries.firstIndex(where: { $0.id == plan.id && $0.status == .queued }) {
            deliveries[i].plan = plan
            deliveries[i].kind = kind
            return .replaced
        }
        let counted = deliveries.count { $0.status != .withheld && Self.age(now, $0.created) < limits.window }
        let over = counted >= limits.perWindow
        deliveries.append(NotificationDelivery(
            id: plan.id, kind: kind, status: over ? .withheld : .queued, reason: over ? "limit" : nil,
            attempts: 0, plan: plan, created: now, next: now
        ))
        trim()
        return over ? .withheld : .queued
    }

    /// Expires what waited too long, then takes the first copy due, as `sending`.
    public mutating func due(now: Date) -> NotificationPlan? {
        for i in deliveries.indices where deliveries[i].status == .queued && Self.age(now, deliveries[i].created) >= limits.expiry {
            deliveries[i].status = .expired
            deliveries[i].reason = "expired"
        }
        guard let i = deliveries.firstIndex(where: { $0.status == .queued && $0.next <= now }) else { return nil }
        deliveries[i].status = .sending
        deliveries[i].attempts += 1
        return deliveries[i].plan
    }

    /// When the next waiting copy is due, if any waits.
    public func nextDue() -> Date? {
        deliveries.filter { $0.status == .queued }.map(\.next).min()
    }

    /// Records how a send went (nil is success): a retryable fault waits and tries again while `limits.retries` lasts.
    public mutating func finish(_ id: String, fault: NotificationFault?, now: Date) {
        guard let i = deliveries.firstIndex(where: { $0.id == id && $0.status == .sending }) else { return }
        if let fault {
            let attempt = deliveries[i].attempts - 1
            if fault.retryable, attempt >= 0, attempt < limits.retries.count {
                deliveries[i].status = .queued
                deliveries[i].next = now.addingTimeInterval(limits.retries[attempt])
            } else {
                deliveries[i].status = .failed
            }
            deliveries[i].reason = fault.code
        } else {
            deliveries[i].status = .sent
            deliveries[i].reason = nil
        }
        trim()
    }

    /// Withholds one live copy with its reason (permission refused, channel turned off while sending).
    public mutating func withhold(_ id: String, reason: String) {
        if let i = deliveries.firstIndex(where: { $0.id == id && !$0.status.finished }) {
            deliveries[i].status = .withheld
            deliveries[i].reason = reason
        }
        trim()
    }

    /// What waits goes when the channel is turned off or a library is restored: nobody gets a burst of old copies
    /// later (§3).
    public mutating func withholdWaiting(reason: String) {
        for i in deliveries.indices where deliveries[i].status == .queued {
            deliveries[i].status = .withheld
            deliveries[i].reason = reason
        }
        trim()
    }

    /// How many copies were withheld for `reason` in the current window, for Settings to say so (§5).
    public func withheldInWindow(now: Date, reason: String) -> Int {
        deliveries.count { $0.status == .withheld && $0.reason == reason && Self.age(now, $0.created) < limits.window }
    }

    private mutating func trim() {
        var finished = deliveries.count { $0.status.finished }
        guard finished > limits.history else { return }
        deliveries.removeAll { delivery in
            guard finished > limits.history, delivery.status.finished else { return false }
            finished -= 1
            return true
        }
    }

    /// How long ago `then` was; a clock that went back reads as zero.
    private static func age(_ now: Date, _ then: Date) -> TimeInterval { max(0, now.timeIntervalSince(then)) }
}
