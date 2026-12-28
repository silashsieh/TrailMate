import Foundation
import Testing
import UserNotifications
@testable import TrailMate

@MainActor
struct SessionNotificationsTests {
    @MainActor
    private final class Harness {
        let runtime: IsolatedTestRuntime
        let center = FakeNotificationCenter()
        let service: SessionNotifications
        let app: AppState

        init() throws {
            runtime = try IsolatedTestRuntime()
            service = SessionNotifications(defaults: runtime.defaults, center: center,
                                           viewingMainWindow: { [center] in center.viewing })
            app = AppState(defaults: runtime.defaults, runtimePaths: runtime.runtimePaths, notifications: service)
        }

        func finish() async {
            await app.prepareForQuit()
            runtime.cleanup()
        }
    }

    @Test func defaultsAndAllCategoryChoicesPersist() async throws {
        let h = try Harness()
        #expect(h.service.enabled == [.lost])
        let session = h.app.selectedSession
        for category in SessionNotice.Category.allCases {
            h.service.set(category, enabled: true)
        }
        let enabled = SessionNotifications(defaults: h.runtime.defaults, center: FakeNotificationCenter())
        #expect(enabled.enabled == Set(SessionNotice.Category.allCases))
        for category in SessionNotice.Category.allCases {
            h.service.set(category, enabled: false)
        }
        for event in [SessionNotice.lost, .needsAuthorization, .gaveUp, .reconnected, .failed, .finished, .stopped] {
            h.service.send(event, for: session)
        }
        await h.service.waitForDelivery()
        #expect(h.center.messages.isEmpty)
        let restored = SessionNotifications(defaults: h.runtime.defaults, center: FakeNotificationCenter())
        #expect(restored.enabled.isEmpty)
        await h.finish()
    }

    @Test func permissionOnlyOnOptInOrSuccessAndDenialDoesNotNag() async throws {
        let h = try Harness()
        h.center.status = .notDetermined
        h.center.answer = .denied
        h.service.refresh()
        h.service.send(.lost, for: h.app.selectedSession, udid: "A")
        h.service.set(.lost, enabled: false)
        #expect(h.service.enabled.isEmpty)
        h.service.requestPermissionIfNeeded() // Connect succeeds with all alerts off.
        await h.service.waitForDelivery()
        #expect(h.center.requests == 0)
        #expect(h.center.messages.isEmpty)
        h.service.set(.lost, enabled: true)
        await h.service.waitForDelivery()
        #expect(h.center.requests == 1)
        h.service.set(.finished, enabled: true)
        h.service.requestPermissionIfNeeded()
        await h.service.waitForDelivery()
        #expect(h.center.requests == 1)
        #expect(h.service.denied)
        h.service.send(.finished, for: h.app.selectedSession)
        await h.service.waitForDelivery()
        #expect(h.center.messages.isEmpty)
        let relaunched = SessionNotifications(defaults: h.runtime.defaults, center: h.center)
        relaunched.requestPermissionIfNeeded()
        await relaunched.waitForDelivery()
        #expect(h.center.requests == 1)
        h.center.status = .authorized
        h.service.refresh()
        await h.service.waitForDelivery()
        #expect(!h.service.denied)
        await h.finish()
    }

    @Test func foregroundAtEitherEndOfDeliveryAndQuitAreSilent() async throws {
        let h = try Harness()
        let session = h.app.selectedSession
        h.center.viewing = true
        h.service.send(.lost, for: session, udid: "A")
        h.center.viewing = false
        await h.service.waitForDelivery()
        #expect(h.center.messages.isEmpty)
        h.service.send(.lost, for: session, udid: "A")
        h.center.viewing = true
        await h.service.waitForDelivery()
        #expect(h.center.messages.isEmpty)
        h.center.viewing = false
        h.service.send(.lost, for: session, udid: "A")
        await h.app.prepareForQuit()
        await h.service.waitForDelivery()
        #expect(h.center.messages.isEmpty)
        h.runtime.cleanup()
    }

    @Test func replacementPerPhoneAndClickRoutesToTheEventOwner() async throws {
        let h = try Harness()
        let a = h.app.selectedSession
        a.deviceName = "Alpha"
        h.service.set(.finished, enabled: true)
        h.service.set(.stopped, enabled: true)
        h.service.send(.lost, for: a, udid: "A")
        h.service.send(.gaveUp, for: a, udid: "A")
        h.app.addSession()
        let b = h.app.selectedSession
        b.deviceName = "Beta"
        h.service.send(.lost, for: b, udid: "B")
        h.service.send(.finished, for: a)
        h.service.send(.stopped, for: b)
        await h.service.waitForDelivery()
        let messages = h.center.messages
        try #require(messages.count == 5)
        #expect(messages.map(\.event) == [.lost, .gaveUp, .lost, .finished, .stopped])
        #expect(messages[0].identifier == messages[1].identifier)
        #expect(Set(messages.map(\.identifier)).count == 4)
        for i in [0, 1, 3] { #expect(messages[i].body.contains("Alpha")) }
        for i in [2, 4] { #expect(messages[i].body.contains("Beta")) }
        var opens = 0
        h.app.showMainWindow = { opens += 1 }
        h.center.onOpen?(messages[3].sessionID, messages[3].udid)
        #expect(h.app.selectedSession === a)
        #expect(opens == 1)
        h.service.send(.lost, for: a, udid: "A")
        h.app.removeSession(a)
        h.center.onOpen?(messages[0].sessionID, messages[0].udid)
        #expect(h.app.selectedSession === b)
        #expect(opens == 2)
        await h.service.waitForDelivery()
        #expect(h.center.messages.count == 5)
        await h.finish()
    }

    @Test func clickingAnOldAlertFollowsThePhoneWithoutSelectingAReusedSlot() async throws {
        let h = try Harness()
        let a = h.app.selectedSession
        a.selectedDeviceUDID = "A"
        h.service.send(.lost, for: a, udid: "A")
        await h.service.waitForDelivery()
        let alert = try #require(h.center.messages.first)
        h.app.addSession()
        let b = h.app.selectedSession
        h.center.onOpen?(alert.sessionID, alert.udid)
        #expect(h.app.selectedSession === a)
        await a.bindConnectedForTesting(udid: "C", backend: MockSimulationBackend())
        h.app.addSession()
        let c = h.app.selectedSession
        h.center.onOpen?(alert.sessionID, alert.udid)
        #expect(h.app.selectedSession === c)
        await b.bindConnectedForTesting(udid: "A", backend: MockSimulationBackend())
        h.center.onOpen?(alert.sessionID, alert.udid)
        #expect(h.app.selectedSession === b)
        await h.finish()
    }

    @Test func deliveryErrorsReachTheLogAndDoNotPreventTheNextEvent() async throws {
        let h = try Harness()
        h.center.failDelivery = true
        h.service.send(.lost, for: h.app.selectedSession, udid: "A")
        await h.service.waitForDelivery()
        #expect(h.app.logMessages.contains { $0.contains("Notification error") })
        h.center.failDelivery = false
        h.service.send(.lost, for: h.app.selectedSession, udid: "A")
        await h.service.waitForDelivery()
        #expect(h.center.messages.count == 1)
        await h.finish()
    }
}
