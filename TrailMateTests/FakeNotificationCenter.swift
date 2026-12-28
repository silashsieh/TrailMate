import Foundation
import UserNotifications
@testable import TrailMate

@MainActor
final class FakeNotificationCenter: LocalNotificationCenter {
    var onOpen: ((UUID, String?) -> Void)?
    var status: UNAuthorizationStatus = .authorized
    var answer: UNAuthorizationStatus = .authorized
    var requests = 0
    var messages: [LocalMessage] = []
    var viewing = false
    var failDelivery = false

    func authorization() async -> UNAuthorizationStatus {
        await Task.yield()
        return status
    }

    func requestPermission() async throws {
        requests += 1
        await Task.yield()
        status = answer
    }

    func post(_ message: LocalMessage) async throws {
        if failDelivery { throw CocoaError(.fileWriteUnknown) }
        messages.append(message)
    }
}
