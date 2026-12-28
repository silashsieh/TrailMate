import Foundation
import UserNotifications

@MainActor
@Observable
final class SessionNotifications {
    private let defaults: UserDefaults
    private let center: any LocalNotificationCenter
    private let viewingMainWindow: () -> Bool
    private(set) var enabled: Set<SessionNotice.Category>
    private(set) var denied = false
    private var requested = false
    private var stopped = false
    var sleeping = false
    private var pending: Task<Void, Never>?
    weak var app: AppState?

    init(defaults: UserDefaults, center: (any LocalNotificationCenter)? = nil,
         viewingMainWindow: @escaping () -> Bool = { SystemNotificationCenter.viewingMainWindow }) {
        self.defaults = defaults
        self.center = center ?? Self.defaultCenter()
        self.viewingMainWindow = viewingMainWindow
        enabled = Set(SessionNotice.Category.allCases.filter {
            defaults.object(forKey: $0.key) as? Bool ?? ($0 == .lost)
        })
        self.center.onOpen = { [weak self] id, udid in
            guard let app = self?.app else { return }
            // A user can reassign a slot while a notification is in the
            // system list. Prefer the live phone, then its original slot.
            let target: DeviceSession?
            if let udid {
                target = app.sessions.first { $0.connectedUDID == udid }
                    ?? app.sessions.first { $0.id == id && $0.connectedUDID == nil && $0.selectedDeviceUDID == udid }
            } else {
                target = app.sessions.first { $0.id == id }
            }
            if let target { app.selectedSessionID = target.id }
            app.showMainWindow?()
        }
    }

    private static func defaultCenter() -> any LocalNotificationCenter {
        #if DEBUG
        if UITestSupport.isTesting && !UITestSupport.manualSystemServices {
            return TestNotificationCenter()
        }
        #endif
        return SystemNotificationCenter()
    }

    func set(_ category: SessionNotice.Category, enabled value: Bool) {
        guard enabled.contains(category) != value else { return }
        defaults.set(value, forKey: category.key)
        if value {
            enabled.insert(category)
            requestPermissionIfNeeded()
        } else {
            enabled.remove(category)
        }
    }

    func refresh() {
        enqueue { _ = await $0.authorization() }
    }

    private func authorization() async -> UNAuthorizationStatus {
        let status = await center.authorization()
        denied = status == .denied
        return status
    }

    func requestPermissionIfNeeded() {
        guard !requested, !enabled.isEmpty else { return }
        requested = true
        enqueue { service in
            guard await service.authorization() == .notDetermined, !service.stopped else { return }
            try await service.center.requestPermission()
            _ = await service.authorization()
        }
    }

    func send(_ event: SessionNotice, for session: DeviceSession, udid: String? = nil) {
        guard !sleeping, let app, let index = app.sessions.firstIndex(where: { $0 === session }),
              enabled.contains(event.category), !viewingMainWindow() else { return }
        let name = session.deviceName ?? String(localized: "Device \(index + 1)")
        let message = LocalMessage(
            identifier: udid.map { "connection." + $0 } ?? UUID().uuidString,
            sessionID: session.id, udid: udid ?? session.connectedUDID, event: event,
            body: event.body(device: name, multiple: app.sessions.count > 1)
        )
        enqueue { service in
            let status = await service.authorization()
            guard status == .authorized || status == .provisional,
                  !service.stopped, !service.sleeping, service.enabled.contains(event.category),
                  service.app?.sessions.contains(where: { $0.id == message.sessionID }) == true,
                  !service.viewingMainWindow() else { return }
            try await service.center.post(message)
        }
    }

    // Permission and delivery can suspend. Serialize them so a late "lost"
    // cannot overwrite a more recent outcome with the same request ID.
    private func enqueue(_ operation: @escaping @MainActor (SessionNotifications) async throws -> Void) {
        guard !stopped else { return }
        let previous = pending
        pending = Task { [weak self] in
            await previous?.value
            guard let self, !stopped else { return }
            do {
                try await operation(self)
            } catch {
                app?.addLog("Notification error: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        stopped = true
        center.onOpen = nil
    }

    #if DEBUG
    func waitForDelivery() async { await pending?.value }
    #endif
}
