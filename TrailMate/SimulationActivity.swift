import Foundation

// Only the simulation actor holds and invokes the returned end operation.
// Keep the opaque Foundation token inside it, confined to that actor.
nonisolated struct SimulationActivity: Sendable {
    let begin: @Sendable (ProcessInfo.ActivityOptions) -> () -> Void

    static var current: Self {
        #if DEBUG
        if UITestSupport.isTesting && !UITestSupport.manualSystemServices {
            return Self { _ in {} }
        }
        #endif
        return Self { options in
            let token = ProcessInfo.processInfo.beginActivity(options: options, reason: "TrailMate simulation loop")
            return { ProcessInfo.processInfo.endActivity(token) }
        }
    }
}
