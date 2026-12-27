import AppKit
import UserNotifications

@MainActor
protocol LocalNotificationCenter: AnyObject {
    var onOpen: ((UUID, String?) -> Void)? { get set }
    func authorization() async -> UNAuthorizationStatus
    func requestPermission() async throws
    func post(_ message: LocalMessage) async throws
}

struct LocalMessage {
    let identifier: String
    let sessionID: UUID
    let udid: String?
    let event: SessionNotice
    let body: String
}

@MainActor
final class SystemNotificationCenter: NSObject, LocalNotificationCenter, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    var onOpen: ((UUID, String?) -> Void)?

    override init() {
        super.init()
        center.delegate = self
    }

    func authorization() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestPermission() async throws {
        _ = try await center.requestAuthorization(options: [.alert])
    }

    func post(_ message: LocalMessage) async throws {
        let content = UNMutableNotificationContent()
        content.title = message.event.category.title
        content.body = message.body
        content.userInfo = ["session": message.sessionID.uuidString]
        content.userInfo["device"] = message.udid
        try await center.add(UNNotificationRequest(identifier: message.identifier, content: content, trigger: nil))
    }

    // An open Settings window alone must not swallow a banner. Check again
    // here in case focus has changed since the request was submitted.
    static var viewingMainWindow: Bool {
        NSApp.isActive && NSApp.windows.contains {
            $0.identifier?.rawValue == "main" && $0.isVisible && !$0.isMiniaturized
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor in
            completionHandler(Self.viewingMainWindow ? [] : [.banner, .list])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let id = response.notification.request.content.userInfo["session"] as? String,
              let sessionID = UUID(uuidString: id) else {
            completionHandler()
            return
        }
        let udid = response.notification.request.content.userInfo["device"] as? String
        Task { @MainActor in
            onOpen?(sessionID, udid)
            completionHandler()
        }
    }
}

#if DEBUG
@MainActor
final class TestNotificationCenter: LocalNotificationCenter {
    var onOpen: ((UUID, String?) -> Void)?
    func authorization() async -> UNAuthorizationStatus {
        ProcessInfo.processInfo.arguments.contains("--uitest-notifications-denied") ? .denied : .authorized
    }
    func requestPermission() async throws {}
    func post(_ message: LocalMessage) async throws {}
}
#endif
