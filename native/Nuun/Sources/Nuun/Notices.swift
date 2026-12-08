import AppKit
import Nu9veNotify

/// nu9ve-notifications-v1 through the core's `Nu9veNotify` (2026-12-08): what nüün tells the system goes through one
/// queue, with the contract's limits (30 an hour, nothing older than 12 h, retries on a retryable failure), the
/// permission asked only when the first copy goes out, and observed text cleaned before it leaves the app (§4).
/// nüün has no long-lived engine yet, so the queue lives in the app (§1 allows it).
///
/// The two kinds (§2): `card` when a card arrives, `action` when a long action ends with nüün in the background.
/// Their identifiers carry the object: `card:<path>` and `action:<progress id>`. A click opens Ingreso for a card
/// and Actividad for an action; any other identifier just opens nüün.
@MainActor enum NuunNotices {
    static let cardPrefix = "card:"
    static let actionPrefix = "action:"
    private(set) static var notifier = Notifier(adapter: UnavailableNotificationAdapter())

    /// Before the app finishes launching, so a click with nüün closed still arrives. Without an app bundle
    /// (`swift run`, the tests) the adapter is the unavailable one and nothing is shown.
    static func install(opened: @escaping @MainActor (_ prefix: String, _ part: String?) -> Void) {
        let adapter = UserNotificationAdapter.install(presenting: [.banner], authorizing: [.alert]) { id in
            Task { @MainActor in
                if let path = NotificationText.activation(id, prefix: cardPrefix, valid: { $0.hasPrefix("/") }) {
                    opened(cardPrefix, path)
                } else if let action = NotificationText.activation(id, prefix: actionPrefix, valid: { !$0.isEmpty }) {
                    opened(actionPrefix, action)
                } else {
                    opened("", nil)
                }
            }
        }
        notifier = Notifier(adapter: adapter)
    }

    /// Offers one copy. Never when nüün is in front: the person already sees it (§2).
    static func offer(kind: String, id: String, title: String, body: String) {
        let plan = NotificationPlan(id: String(id.prefix(NotificationPlan.idLimit)),
                                    title: NotificationText.clean(title, limit: NotificationPlan.titleLimit),
                                    body: NotificationText.clean(body.isEmpty ? title : body, limit: NotificationPlan.bodyLimit),
                                    sound: false)
        let gate = NotificationGate(enabled: true, wanted: true, frontmost: NSApp.isActive)
        Task { await notifier.offer(plan, kind: kind, gate: gate) }
    }
}
