import AppKit
import CoreLocation
import MapKit
import SwiftUI
import Testing
@testable import TrailMate

// Parent of the suites that host the real MapArea. Each test builds a window and
// waits for it in real time, so they take turns.
@Suite(.serialized) enum HostedMapAreaTests {}

// Hosts the real MapArea the way ContentView does: in the detail column of a
// split view, under a title bar the content runs beneath. Those two are what
// give the map its safe area. The window sits far off every screen, and mouse
// and key events are handed to it directly, never posted to the system.
@MainActor
final class MapAreaWindow {
    let session: SessionWorkflowHarness
    let window: NSWindow
    private var eventNumber = 0

    nonisolated static let taipei = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 25.033, longitude: 121.565),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    )

    // The joystick is armed for the selected session from launch, which is the
    // state issue #87 was reported in.
    init(width: CGFloat = 1100, height: CGFloat = 700, region: MKCoordinateRegion = taipei,
         locale: Locale = .current) async throws {
        session = try SessionWorkflowHarness()
        MapCameraPersistence.save(region, to: session.app.defaults)
        window = OffScreenWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: MapAreaInSplitView()
                .environment(session.app)
                .defaultAppStorage(session.app.defaults)
                .environment(\.locale, locale)
        )
        window.setContentSize(NSSize(width: width, height: height))
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
        session.app.simState.joystickIsActive = true
        // The stick's 168 pt arrive in a layout after the first.
        let isLaidOut = await wait { map?.safeAreaInsets.bottom == 168 }
        try #require(isLaidOut, "the map never made room for the joystick")
        if let map { TestMaps.keep(map) }
        await settle()
    }

    // orderOut rather than close: closing would run the app delegate's
    // window-closed policy in the test host.
    func finish() async {
        window.orderOut(nil)
        window.contentViewController = nil
        await session.finish()
    }

    var app: AppState { session.app }

    var map: MKMapView? { window.contentView.flatMap { Self.first(MKMapView.self, in: $0) } }

    // Both in real time, because SwiftUI layout and MapKit run on the run loop.
    // Wait for what should happen; settle only before checking that nothing did.
    func wait(until condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            await settle(.milliseconds(20))
        }
        return condition()
    }

    func settle(_ duration: Duration = .milliseconds(200)) async {
        try? await Task.sleep(for: duration)
    }

    func hitView(at point: NSPoint) -> NSView? {
        guard let frame = window.contentView?.superview else { return nil }
        return frame.hitTest(point)
    }

    var sidebarField: NSTextField? {
        window.contentView.flatMap { Self.first(NSTextField.self, in: $0) }
    }

    // MapKit exposes no API for its own controls, so they are found by class name.
    func control(named fragment: String) -> NSView? {
        map.flatMap { Self.first(in: $0) { String(describing: type(of: $0)).contains(fragment) } }
    }

    func mouse(_ type: NSEvent.EventType, at point: NSPoint, flags: NSEvent.ModifierFlags = []) {
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: eventNumber, clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ) else { return }
        window.sendEvent(event)
    }

    func key(_ type: NSEvent.EventType, _ characters: String, code: UInt16) {
        guard let event = NSEvent.keyEvent(
            with: type, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: code
        ) else { return }
        window.sendEvent(event)
    }

    private static func first<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
        first(in: view) { $0 is T } as? T
    }

    private static func first(in view: NSView, where matches: (NSView) -> Bool) -> NSView? {
        if matches(view) { return view }
        for subview in view.subviews {
            if let found = first(in: subview, where: matches) { return found }
        }
        return nil
    }
}

private struct MapAreaInSplitView: View {
    @State private var text = ""

    var body: some View {
        NavigationSplitView {
            // A field to hold the keyboard, as the sidebar's coordinate entry does.
            List { TextField(text: $text) { Text(verbatim: "Field") } }
                .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        } detail: {
            MapArea()
        }
        .navigationTitle(Text(verbatim: "MapArea"))
    }
}

// AppKit pulls windows back on screen, and only a key window routes key events.
private final class OffScreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
