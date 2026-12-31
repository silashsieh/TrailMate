import Foundation
import CoreLocation
import AppKit

#if DEBUG
// Launch-argument switches for UI tests, DEBUG-only so release builds carry
// no test hooks.
nonisolated enum UITestSupport {
    static let defaultsSuiteEnvironmentKey = "TRAILMATE_TEST_DEFAULTS_SUITE"
    static let runtimeRootEnvironmentKey = "TRAILMATE_TEST_RUNTIME_ROOT"

    // Unit tests host their bundle in TrailMate.app. Starting Sparkle there can
    // present its first-run consent window on a clean runner and keep the host
    // alive after the suite finishes. UI tests carry an explicit launch flag;
    // hosted unit tests carry Xcode's configuration or bundle-injection value.
    static let isTesting = isUITesting
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || ProcessInfo.processInfo.environment["DYLD_INSERT_LIBRARIES"]?
            .contains("libXCTestBundleInject.dylib") == true

    // True for any UI-test launch (every flag below starts with --uitest, and
    // the harness also passes a bare --uitest). Used to skip the real device
    // lister so its Bonjour/usbmux scan never raises the macOS Local Network
    // permission dialog, which blocks automation on a clean CI user.
    static let isUITesting = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--uitest") }

    static let runtimePaths: AppRuntimePaths = {
        let environment = ProcessInfo.processInfo.environment
        let root: URL
        if let explicitRoot = environment[runtimeRootEnvironmentKey], !explicitRoot.isEmpty {
            root = URL(fileURLWithPath: explicitRoot, isDirectory: true)
        } else {
            // Hosted unit tests do not control the launch environment, so the
            // process id gives each host its own root. Short enough for
            // sockaddr_un.sun_path.
            root = URL(fileURLWithPath: "/tmp", isDirectory: true)
                .appendingPathComponent("com.sh.TrailMate.Tests.\(ProcessInfo.processInfo.processIdentifier)",
                                        isDirectory: true)
        }
        return AppRuntimePaths(rootDirectory: root)
    }()

    // The domain has a fixed name, because cfprefsd keeps a file open for every
    // name it has seen. The runtime root is new for each test, so a different
    // one recorded in the domain means an earlier test left these settings. A
    // relaunch inside one UI test has the same root and keeps them. The app has
    // to do this: the UI-test runner is sandboxed and cannot reach the domain.
    nonisolated(unsafe) static let defaults: UserDefaults = {
        let environment = ProcessInfo.processInfo.environment
        let explicitSuite = environment[defaultsSuiteEnvironmentKey] ?? ""
        let suite = explicitSuite.isEmpty ? "com.sh.TrailMate.Tests.Host" : explicitSuite
        let defaults = UserDefaults(suiteName: suite)!
        let ownerKey = "testRuntimeRoot"
        let owner = runtimePaths.rootDirectory.path
        if defaults.string(forKey: ownerKey) != owner {
            defaults.removePersistentDomain(forName: suite)
            defaults.set(owner, forKey: ownerKey)
        }
        return defaults
    }()

    // Replaces device discovery and the tunnel+daemon pair with mocks so
    // connected-only UI flows are testable with no device, tunnel, or admin
    // prompt (see docs/project-plan/testing.md).
    static let mockConnection = ProcessInfo.processInfo.arguments.contains("--uitest-mock-connection")

    // Only for a separately launched, isolated hands-on check with a mock phone.
    // Neither XCTest suite opts into system assertions or notification prompts.
    static let manualSystemServices = mockConnection
        && ProcessInfo.processInfo.arguments.contains("--manual-system-services")

    // Opens the Wander sheet at launch (with a synthetic center) so the
    // persistence test doesn't depend on the map long-press flow, which is
    // flaky under XCUITest's alert-interruption handling on CI.
    static let openWander = ProcessInfo.processInfo.arguments.contains("--uitest-open-wander")

    // Forces the sidebar Log disclosure open at launch. The log is collapsed by
    // default (epic 025) and the choice persists across launches, so the smoke
    // test can't assume the section's contents are rendered; this hook makes
    // them deterministically present without touching the persisted preference.
    static let expandLog = ProcessInfo.processInfo.arguments.contains("--uitest-expand-log")

    static let twoDevices = ProcessInfo.processInfo.arguments.contains("--uitest-two-devices")
    static let offlineRoute = ProcessInfo.processInfo.arguments.contains("--uitest-offline-route")
    static let reconnecting = ProcessInfo.processInfo.arguments.contains("--uitest-reconnecting")
    static let savedRouteDrag = ProcessInfo.processInfo.arguments.contains("--uitest-saved-route-drag")

    static let dragRouteAID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!
    static let dragRouteBID = UUID(uuidString: "00000000-0000-4000-8000-0000000000B2")!

    // A recovery fixture parks its retry clock until cancellation. UI tests
    // can inspect/cancel the first attempt without waiting five real seconds.
    static let parkedRecoveryTime = MonotonicTimeSource(
        now: { .zero },
        sleep: { _ in try await Task.sleep(for: .seconds(86_400)) }
    )

    // AppKit remembers the last size in the app domain, outside the test
    // suite. Reset it so a minimum-size run cannot shrink subsequent tests.
    @MainActor
    static func sizeMainWindow() {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return }
        var frame = window.frame
        let top = frame.maxY
        let minimum = max(window.minSize.height,
                          window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).height)
        frame.size.height = ProcessInfo.processInfo.arguments.contains("--uitest-minimum-window") ? minimum : 700
        frame.origin.y = top - frame.height
        window.setFrame(frame, display: true)
    }

    @MainActor
    static func configureFixture(_ app: AppState) {
        if twoDevices {
            let alpha = app.selectedSession
            alpha.deviceName = "Alpha iPhone"
            app.addSession()
            let beta = app.selectedSession
            beta.deviceName = "Beta iPhone"
            Task { @MainActor in
                await alpha.bindConnectedForTesting(udid: "UITEST-ALPHA", backend: MockSimulationBackend())
                await beta.bindConnectedForTesting(udid: "UITEST-BETA", backend: MockSimulationBackend())
                await alpha.loadDrawnRoute([
                    .init(latitude: 25.0339, longitude: 121.5645),
                    .init(latitude: 25.0349, longitude: 121.5655),
                ])
            }
        }
        if offlineRoute {
            Task { @MainActor in
                await app.loadDrawnRoute([
                    .init(latitude: 25.0339, longitude: 121.5645),
                    .init(latitude: 25.0349, longitude: 121.5655),
                ])
            }
        }
        if reconnecting {
            app.selectedSession.deviceName = "Recovering iPhone"
            app.selectedSession.beginRecoveryForUITesting(udid: "UITEST-RECOVERY")
        }
        if savedRouteDrag {
            for (id, name, timestamp) in [
                (dragRouteAID, "Drag route A", 1_000.0),
                (dragRouteBID, "Drag route B", 2_000.0),
            ] {
                let route = SavedRoute(
                    id: id,
                    name: name,
                    createdAt: Date(timeIntervalSince1970: timestamp),
                    transportModeRaw: TransportMode.walk.rawValue,
                    customSpeedKmh: nil,
                    coordinates: [
                        .init(lat: 25.0339, lon: 121.5645),
                        .init(lat: 25.0349, lon: 121.5655),
                    ],
                    source: "direct",
                    sourceDetail: nil,
                    fromWaypoint: nil,
                    toWaypoint: nil,
                    stopWaypoints: nil,
                    category: nil
                )
                try? app.savedRoutes.save(route)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--uitest-library-preview"),
           let route = app.savedRoutes.routes.first {
            app.savedRoutes.setCategory("Field", for: route)
            let file = LibraryFile(folder: "Field", items: [
                .route(route), .location(.init(name: "Gate", latitude: 25, longitude: 121))
            ])
            let url = runtimePaths.rootDirectory.appendingPathComponent("sample.trailmate")
            do {
                try file.encoded().write(to: url)
                app.libraryImport.open([url])
            } catch {
                assertionFailure("Could not prepare the library fixture")
            }
        }
    }
}
#endif
