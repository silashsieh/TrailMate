import Foundation
import Testing
@testable import TrailMate

// Paths only: nothing here opens a socket, least of all the app's real one.
struct SocketLocationTests {
    @Test func defaultIsWhereTheAppListens() {
        #expect(SocketLocation.appDefault == AppRuntimePaths.live.aiSocketURL.path)
        #expect(SocketLocation.resolve(environment: [:]) == AppRuntimePaths.live.aiSocketURL.path)
    }

    @Test func explicitPathWinsOverEnvironmentWhichWinsOverDefault() {
        let environment = ["TRAILMATE_SOCKET": "/tmp/environment.sock"]
        #expect(SocketLocation.resolve(environment: environment) == "/tmp/environment.sock")
        #expect(SocketLocation.resolve(explicit: "/tmp/explicit.sock", environment: environment) == "/tmp/explicit.sock")
        #expect(SocketLocation.resolve(explicit: "~/t.sock", environment: environment) == NSHomeDirectory() + "/t.sock")
    }

    @Test func blankVariableIsIgnoredButABlankPathIsNot() {
        #expect(SocketLocation.resolve(environment: ["TRAILMATE_SOCKET": " "]) == SocketLocation.appDefault)
        #expect(SocketLocation.resolve(environment: ["TRAILMATE_SOCKET": ""]) == SocketLocation.appDefault)
        // The command line refuses it before it gets this far.
        #expect(SocketLocation.resolve(explicit: "", environment: ["TRAILMATE_SOCKET": "/tmp/environment.sock"]) == "")
    }
}
