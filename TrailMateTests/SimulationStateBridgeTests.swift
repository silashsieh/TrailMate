import CoreLocation
import Foundation
import Observation
import Testing
@testable import TrailMate

// Epic 041: which bridge writes wake a SwiftUI view. The map dot moves up to
// 10 times a second, so a write that changes nothing, or a map move that wakes
// a view, costs a body evaluation every time.
@MainActor
struct SimulationStateBridgeTests {
    private let taipei = CLLocationCoordinate2D(latitude: 25.0330, longitude: 121.5654)
    private let paris = CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522)

    @Test func applyingTheSameSnapshotTwiceFiresNoObservation() throws {
        try withBridge { bridge in
            let snap = snapshot(at: taipei)
            bridge.apply(snap)
            #expect(!fires({ readEveryField(of: bridge) }) { bridge.apply(snap) })
        }
    }

    // Control for the test above: a real change must still get through, for the
    // guarded coordinate and for a field the macro guards.
    @Test func applyingAChangedSnapshotFires() throws {
        try withBridge { bridge in
            bridge.apply(snapshot(at: taipei))
            #expect(fires({ _ = bridge.simulatedCoordinate }) { bridge.apply(snapshot(at: paris)) })
            #expect(fires({ _ = bridge.navigationProgress }) { bridge.apply(snapshot(at: paris, progress: 0.9)) })
            #expect(fires({ _ = bridge.simulatedCoordinate }) { bridge.apply(snapshot(at: nil, progress: 0.9)) })
            #expect(bridge.simulatedCoordinate == nil)
        }
    }

    @Test func movingTheMapDotWakesOnlyReadersOfMapCoordinate() throws {
        try withBridge { bridge in
            bridge.apply(snapshot(at: taipei))
            #expect(!fires({ readEveryFieldButTheMapDot(of: bridge) }) { bridge.moveMapDot(to: paris) })
            #expect(CLLocationCoordinate2D.isSame(bridge.mapCoordinate, paris))
            #expect(CLLocationCoordinate2D.isSame(bridge.simulatedCoordinate, taipei))

            #expect(!fires({ _ = bridge.mapCoordinate }) { bridge.moveMapDot(to: paris) })
            #expect(fires({ _ = bridge.mapCoordinate }) { bridge.moveMapDot(to: nil) })
        }
    }

    @Test func delayedSleepTransitionsCannotOverwriteANewerValue() throws {
        try withBridge { bridge in
            bridge.applySleepProtection(false, revision: 2)
            #expect(!fires({ _ = bridge.preventsIdleSleep }) {
                bridge.applySleepProtection(true, revision: 1)
            })
            #expect(!bridge.preventsIdleSleep)
            bridge.applySleepProtection(true, revision: 3)
            bridge.applySleepProtection(false, revision: 2)
            #expect(bridge.preventsIdleSleep)
        }
    }

    @Test func isSameComparesBothAxesAndNil() {
        let sameLatitude = CLLocationCoordinate2D(latitude: taipei.latitude, longitude: 0)
        let sameLongitude = CLLocationCoordinate2D(latitude: 0, longitude: taipei.longitude)
        #expect(CLLocationCoordinate2D.isSame(taipei, taipei))
        #expect(CLLocationCoordinate2D.isSame(nil, nil))
        #expect(!CLLocationCoordinate2D.isSame(taipei, nil))
        #expect(!CLLocationCoordinate2D.isSame(nil, taipei))
        #expect(!CLLocationCoordinate2D.isSame(taipei, sameLatitude))
        #expect(!CLLocationCoordinate2D.isSame(taipei, sameLongitude))
    }

    // MARK: - Helpers

    private func withBridge(_ body: (SimulationStateBridge) throws -> Void) throws {
        let runtime = try IsolatedTestRuntime()
        defer { runtime.cleanup() }
        try body(SimulationStateBridge(defaults: runtime.defaults))
    }

    // Whether `write` notifies a reader of whatever `read` touches. Observation
    // calls onChange synchronously, from inside the write.
    private func fires(_ read: () -> Void, on write: () -> Void) -> Bool {
        let flag = Flag()
        withObservationTracking(read, onChange: { flag.raise() })
        write()
        return flag.isRaised
    }

    private nonisolated final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false
        var isRaised: Bool { lock.withLock { raised } }
        func raise() { lock.withLock { raised = true } }
    }

    private func snapshot(at coordinate: CLLocationCoordinate2D?, progress: Double = 0.4) -> SimSnapshot {
        SimSnapshot(
            simulatedCoordinate: coordinate,
            navigationPlaybackState: .playing,
            navigationProgress: progress,
            navigationElapsedDistance: 120,
            navigationTotalDistance: 300,
            navigationCompletedLoops: 1,
            joystickIsActive: true,
            joystickControllerName: "Controller",
            routeDeviationMeters: 3.5,
            recordingPointCount: 7,
            isRecording: true
        )
    }

    private func readEveryField(of bridge: SimulationStateBridge) {
        readEveryFieldButTheMapDot(of: bridge)
        _ = bridge.mapCoordinate
    }

    private func readEveryFieldButTheMapDot(of bridge: SimulationStateBridge) {
        _ = bridge.simulatedCoordinate
        _ = bridge.navigationPlaybackState
        _ = bridge.navigationProgress
        _ = bridge.navigationElapsedDistance
        _ = bridge.navigationTotalDistance
        _ = bridge.navigationCompletedLoops
        _ = bridge.joystickIsActive
        _ = bridge.joystickControllerName
        _ = bridge.routeDeviationMeters
        _ = bridge.recordingPointCount
        _ = bridge.isRecording
    }
}
