#if canImport(UserNotifications)
import Foundation
import UserNotifications

/// The macOS adapter of nu9ve-notifications-v1 §8: `UNUserNotificationCenter`, published by the app itself. The
/// framework raises an exception in a process without a real app bundle (`swift run`, the tests), so `install`
/// gives `UnavailableNotificationAdapter` there.
public final class UserNotificationAdapter: NotificationAdapter {
    /// Whether this process runs from an app bundle with an identifier, which the framework requires.
    public static var bundled: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    /// The adapter for this process, with the click delegate installed. Call it once, before the app finishes
    /// launching, so a click with the app closed reaches `opened`. `opened` gets the identifier the system gives
    /// back, on no particular thread; the app validates it before it navigates (§4), for example with
    /// `NotificationText.activation`. `presenting` is how a copy that arrives with the app in front is shown: it
    /// was queued while it was not.
    public static func install(
        presenting: UNNotificationPresentationOptions = [.banner, .list, .sound],
        authorizing: UNAuthorizationOptions = [.alert, .sound],
        opened: @escaping @Sendable (String) -> Void
    ) -> any NotificationAdapter {
        guard bundled else { return UnavailableNotificationAdapter() }
        return UserNotificationAdapter(presenting: presenting, authorizing: authorizing, opened: opened)
    }

    /// The center holds its delegate weakly: the adapter keeps it.
    private let delegate: Delegate
    private let authorizing: UNAuthorizationOptions

    private init(
        presenting: UNNotificationPresentationOptions,
        authorizing: UNAuthorizationOptions,
        opened: @escaping @Sendable (String) -> Void
    ) {
        delegate = Delegate(presenting: presenting, opened: opened)
        self.authorizing = authorizing
        UNUserNotificationCenter.current().delegate = delegate
    }

    public func permission() async -> NotificationPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: .granted
        }
    }

    public func request() async -> NotificationPermission {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: authorizing)
        return await permission()
    }

    public func deliver(_ plan: NotificationPlan) async -> NotificationFault? {
        if let invalid = plan.check() { return invalid }
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = plan.body
        if plan.sound { content.sound = .default }
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: plan.id, content: content, trigger: nil))
            return nil
        } catch let error as UNError where error.code == .notificationsNotAllowed {
            return .permanent("notifications_disabled")
        } catch {
            return .retryable("system_error")
        }
    }

    private final class Delegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
        let presenting: UNNotificationPresentationOptions
        let opened: @Sendable (String) -> Void

        init(presenting: UNNotificationPresentationOptions, opened: @escaping @Sendable (String) -> Void) {
            self.presenting = presenting
            self.opened = opened
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter,
            willPresent notification: UNNotification
        ) async -> UNNotificationPresentationOptions {
            presenting
        }

        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
            opened(response.notification.request.identifier)
        }
    }
}
#endif
