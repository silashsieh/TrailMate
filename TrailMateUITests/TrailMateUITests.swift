import XCTest

// Smoke-level UI tests: launch the real app and assert the primary surfaces
// exist and open. Deliberately device-free and data-free — nothing here
// clicks Connect against a real device (the tunnel raises an admin auth
// dialog) or assumes saved locations/routes exist, so the suite runs the
// same on a clean CI user and on a dev Mac. Connected-only flows run against
// the DEBUG-only mock backend via --uitest-mock-connection.
//
// Query notes (from the accessibility hierarchy): SwiftUI sidebar section
// headers and buttons expose accessibility *labels*, but Form/row Texts
// expose *values* — hence the value predicates.
final class TrailMateUITests: XCTestCase {
    private var app: XCUIApplication!
    private var isolatedRuntimeRoot: URL!

    @MainActor
    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        let isolationID = UUID().uuidString
        isolatedRuntimeRoot = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("TrailMate-UITests-\(isolationID)", isDirectory: true)
        try? FileManager.default.removeItem(at: isolatedRuntimeRoot)
        // Base flag for every UI test: suppresses the real device lister so no
        // Local Network permission dialog appears on a clean CI user. Tests
        // append the specific --uitest-* hooks they need before launching.
        app.launchArguments = ["--uitest"]
        // One name for all tests. The app empties the domain when it sees a new
        // runtime root (see UITestSupport.defaults).
        app.launchEnvironment["TRAILMATE_TEST_DEFAULTS_SUITE"] = "com.sh.TrailMate.UITests"
        app.launchEnvironment["TRAILMATE_TEST_RUNTIME_ROOT"] = isolatedRuntimeRoot.path
    }

    @MainActor
    override func tearDownWithError() throws {
        app.terminate()
        app = nil
        try? FileManager.default.removeItem(at: isolatedRuntimeRoot)
        isolatedRuntimeRoot = nil
    }

    private func staticText(withValue value: String, in element: XCUIElement) -> XCUIElement {
        element.staticTexts.matching(NSPredicate(format: "value == %@", value)).firstMatch
    }

    private func switchValue(_ element: XCUIElement) -> String {
        String(describing: element.value ?? "")
    }

    @discardableResult
    private func openSettings() -> XCUIElement {
        XCTAssertTrue(app.windows["TrailMate"].waitForExistence(timeout: 15))
        app.typeKey(",", modifierFlags: .command)
        let settings = app.windows["com_apple_SwiftUI_Settings_window"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        return settings
    }

    // Connect to the mock backend (requires launching with
    // --uitest-mock-connection): pick "Mock iPhone", click Connect, wait for the
    // connected state. The device switcher's connected gate is the Disconnect
    // button (shown only when the selected session is connected) — more robust
    // than the row's status caption, which lives inside the row Button. No admin
    // prompt — the tunnel and daemon are mocked out.
    private func connectMockDevice(in window: XCUIElement) {
        let picker = window.popUpButtons.firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        picker.click()
        let item = app.menuItems["USB · Mock iPhone"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.click()
        let connect = window.buttons["Connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 5))
        connect.click()
        XCTAssertTrue(window.buttons["Disconnect"].waitForExistence(timeout: 10))
    }

    // The Wander sheet is normally reached via a connected-only map
    // long-press; --uitest-open-wander opens it at launch instead, so the
    // persistence test stays deterministic (the map flow trips XCUITest's
    // alert-interruption handling on CI). Launch with the flag, then grab it.
    private func wanderSheet() -> XCUIElement {
        let sheet = app.windows["TrailMate"].sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        return sheet
    }

    @MainActor
    func testLaunchShowsMainWindowWithConnectionControls() throws {
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        XCTAssertTrue(window.staticTexts["Devices"].exists)
        // Exists but stays untouched: clicking Connect raises an admin dialog.
        XCTAssertTrue(window.buttons["Connect"].exists)
    }

    @MainActor
    func testSidebarShowsLogSection() throws {
        // The log is collapsed by default (epic 025), so "View Full Log" only
        // renders when the disclosure is open; --uitest-expand-log forces it
        // open deterministically (without mutating the persisted preference).
        app.launchArguments += ["--uitest-expand-log"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        XCTAssertTrue(window.staticTexts["Log"].exists)
        // Disabled until something is logged, so existence only.
        XCTAssertTrue(window.buttons["View Full Log"].exists)
    }

    @MainActor
    func testSettingsWindowShowsRealismAndLaunchControls() throws {
        app.launch()
        let settings = openSettings()
        XCTAssertTrue(staticText(withValue: "GPS noise σ", in: settings).waitForExistence(timeout: 5))
        XCTAssertTrue(settings.sliders.firstMatch.exists)
        XCTAssertTrue(staticText(withValue: "Restore last location on launch", in: settings).exists)
        XCTAssertTrue(settings.switches.firstMatch.exists)
        XCTAssertTrue(
            settings.switches["settings.updates.automaticChecks"]
                .waitForExistence(timeout: 5)
        )
        XCTAssertTrue(settings.switches["settings.updates.automaticDownloads"].exists)

        app.typeKey("w", modifierFlags: .command)
        XCTAssertFalse(settings.waitForExistence(timeout: 2))
    }

    @MainActor
    func testKeepMacAwakeDefaultsOnAndPersistsAcrossRelaunch() {
        app.launch()
        let toggle = openSettings().switches["settings.keepMacAwake"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(switchValue(toggle), "1")
        toggle.click()
        XCTAssertEqual(switchValue(toggle), "0")
        app.terminate()
        app.launch()
        XCTAssertEqual(switchValue(openSettings().switches["settings.keepMacAwake"]), "0")
    }

    @MainActor
    func testNotificationDefaultsAndOptOutSurviveRelaunch() {
        app.launch()
        let categories = ["lost", "reconnected", "failed", "finished", "stopped"]
        var settings = openSettings()
        let first = settings.switches["notifications.lost"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        settings.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -390)
        for name in categories {
            let toggle = settings.switches["notifications." + name]
            XCTAssertEqual(switchValue(toggle), name == "lost" ? "1" : "0")
            if name != "lost" { toggle.click() }
            XCTAssertEqual(switchValue(toggle), "1")
            toggle.click()
            XCTAssertEqual(switchValue(toggle), "0")
        }
        XCTAssertFalse(settings.buttons["notifications.openSettings"].exists)
        app.terminate()
        app.launch()
        settings = openSettings()
        for name in categories {
            XCTAssertEqual(switchValue(settings.switches["notifications." + name]), "0")
        }
    }

    @MainActor
    func testNotificationDenialShowsSettingsLinkAndLeavesConnectUsable() {
        app.launchArguments += ["--uitest-mock-connection", "--uitest-notifications-denied"]
        app.launch()
        let settings = openSettings()
        let link = settings.buttons["notifications.openSettings"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        XCTAssertTrue(link.isEnabled)
        XCTAssertTrue(staticText(withValue: "Notifications are disabled in System Settings.", in: settings).exists)
        app.typeKey("w", modifierFlags: .command)
        connectMockDevice(in: app.windows["TrailMate"])
    }

    @MainActor
    func testSettingsTogglePersistsAcrossRelaunch() throws {
        app.launch()
        var settings = openSettings()
        var toggle = settings.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))

        // Flip the restore-on-launch toggle and confirm the UI registered it.
        let original = switchValue(toggle)
        toggle.click()
        let flipped = switchValue(toggle)
        XCTAssertNotEqual(original, flipped)

        // Full quit + relaunch: the flipped value must come back from disk.
        app.terminate()
        app.launch()
        settings = openSettings()
        toggle = settings.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(switchValue(toggle), flipped)

        // Restore the per-test domain before this test ends.
        toggle.click()
        XCTAssertEqual(switchValue(toggle), original)
    }

    @MainActor
    func testLanguagePickerPersistsAcrossRelaunch() throws {
        app.launch()
        var settings = openSettings()
        let picker = settings.popUpButtons["settings.language"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(String(describing: picker.value ?? ""), "System Default")

        // Only ever toggle System Default ↔ English: a missed reset can't leave
        // a non-English UI that would break the other suites' assertions.
        picker.click()
        app.menuItems["English"].click()
        XCTAssertEqual(String(describing: picker.value ?? ""), "English")

        // Relaunch: the choice persists.
        app.terminate()
        app.launch()
        settings = openSettings()
        let restored = settings.popUpButtons["settings.language"]
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(String(describing: restored.value ?? ""), "English")

        // Reset to System Default inside this test's isolated domain.
        restored.click()
        app.menuItems["System Default"].click()
        XCTAssertEqual(String(describing: restored.value ?? ""), "System Default")
    }

    // Epic 028 removed connection-gating: the control surface is usable with no
    // device attached (everything drives the local red dot, which a device later
    // mirrors on connect). So the core sections must render at a plain launch,
    // before any Connect — no mock backend needed.
    @MainActor
    func testCoreControlsRenderWithoutConnection() throws {
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        // Section headers are exposed as accessibility labels.
        XCTAssertTrue(window.staticTexts["Go to Location"].exists)
        XCTAssertTrue(window.staticTexts["Route"].exists)
        XCTAssertTrue(window.staticTexts["Joystick"].exists)
        // A concrete offline control: the coordinate-entry field (epic 027).
        XCTAssertTrue(window.textFields["lat, lon"].exists)
        // Sanity: we never connected, so the connected-state action isn't shown.
        XCTAssertFalse(window.buttons["Disconnect"].exists)
    }

    // Epic 026: the connected device's name and status surface in the sidebar
    // switcher row (the status pill). Reframed from the old "connection gates the
    // UI" check to "the connected state mirrors the device's identity."
    @MainActor
    func testMockConnectionShowsConnectedDeviceNameAndStatus() throws {
        app.launchArguments += ["--uitest-mock-connection"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        connectMockDevice(in: window)
        // Connected: the action surface offers Disconnect...
        XCTAssertTrue(window.buttons["Disconnect"].waitForExistence(timeout: 5))
        // ...and the switcher row shows the mock device's name (epic 026). The
        // row is a Button wrapping name + status, so match on its label.
        let deviceRow = window.buttons
            .containing(NSPredicate(format: "label CONTAINS %@", "Mock iPhone")).firstMatch
        XCTAssertTrue(deviceRow.waitForExistence(timeout: 5))
        XCTAssertTrue(deviceRow.label.contains("Connected"))
    }

    @MainActor
    func testWanderPresetsPersistAcrossRelaunch() throws {
        app.launchArguments += ["--uitest-open-wander"]
        app.launch()

        // Switch the radius to Custom and type a distinctive value. The sheet
        // persists every change (epic 018), so no wander is ever started and
        // Close loses nothing.
        var sheet = wanderSheet()
        sheet.buttons["wander.radius.custom"].click()
        let radiusField = sheet.textFields["meters"]
        XCTAssertTrue(radiusField.waitForExistence(timeout: 5))
        radiusField.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("850")
        sheet.buttons["Close"].click()

        // Relaunch: the sheet must reopen in Custom mode with the typed value.
        app.terminate()
        app.launch()
        sheet = wanderSheet()
        let restoredField = sheet.textFields["meters"]
        XCTAssertTrue(restoredField.waitForExistence(timeout: 5))
        XCTAssertEqual(String(describing: restoredField.value ?? ""), "850")

        // Park the isolated domain on the factory-default preset.
        sheet.buttons["wander.radius.500"].click()
        sheet.buttons["Close"].click()
    }

    // Epic 027: the coordinate field commits a decimal-degrees pair to the red
    // dot; "Go" stays disabled until the text parses, and once a position
    // exists the "Copy Current Coordinate" affordance appears. Runs with no
    // device — exercising epic 028's offline model end to end.
    @MainActor
    func testCoordinateEntryEnablesGoAndRevealsCopy() throws {
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))

        let field = window.textFields["lat, lon"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let go = window.buttons["Go"]
        XCTAssertTrue(go.exists)
        // Empty (and, below, garbage) text leaves Go disabled.
        XCTAssertFalse(go.isEnabled)

        field.click()
        app.typeText("not a coordinate")
        XCTAssertFalse(go.isEnabled)

        // A valid decimal-degrees pair enables Go; committing it places the dot.
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("25.0330, 121.5654")
        XCTAssertTrue(go.isEnabled)
        go.click()

        // With a position set, the copy affordance appears (it's hidden until
        // simulatedCoordinate != nil).
        XCTAssertTrue(window.buttons["Copy Current Coordinate"].waitForExistence(timeout: 5))
    }

    // Epic 025: the sidebar log is collapsed by default and the expand/collapse
    // choice persists across launches. Drives the real DisclosureGroup (not the
    // --uitest-expand-log forced binding) so the persisted @AppStorage path is
    // what's under test. The log is the sidebar's only disclosure, and its
    // triangle — not the label text — is the toggle target. "View Full Log"
    // renders only while expanded, so its presence is the expansion probe.
    @MainActor
    func testLogExpansionPersistsAcrossRelaunch() throws {
        app.launch()
        var window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))

        let viewFullLog = { window.buttons["View Full Log"] }
        let logToggle = { window.disclosureTriangles.firstMatch }
        // XCUITest can stall trying to reveal a disclosure in the second
        // scroll view. Scroll that view directly before clicking the triangle.
        func toggleLog() {
            window.scrollViews.element(boundBy: 1).scroll(byDeltaX: 0, deltaY: -800)
            XCTAssertTrue(logToggle().wait(for: \.isHittable, toEqual: true, timeout: 5))
            logToggle().click()
        }
        XCTAssertTrue(logToggle().waitForExistence(timeout: 5))
        // Normalize to collapsed — the choice persists, so the starting state
        // isn't guaranteed.
        if viewFullLog().exists { toggleLog() }
        XCTAssertFalse(viewFullLog().waitForExistence(timeout: 2))

        // Expand, relaunch: the log must come back expanded.
        toggleLog()
        XCTAssertTrue(viewFullLog().waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        XCTAssertTrue(viewFullLog().waitForExistence(timeout: 5))

        // Collapse, relaunch: the log must come back collapsed — which also
        // restores the factory default inside this test's isolated domain.
        toggleLog()
        XCTAssertFalse(viewFullLog().waitForExistence(timeout: 2))
        app.terminate()
        app.launch()
        window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        XCTAssertFalse(viewFullLog().waitForExistence(timeout: 2))
    }

    // Epic 030: the sheet's two modes share the center and the radius but swap
    // what sits under them — Random keeps the duration presets, Sweeping trades
    // them for a lane spacing and derives distance/time from the geometry — and
    // the mode itself is a remembered preference, like the presets around it.
    // The segmented Picker exposes its segments as RadioButtons.
    @MainActor
    func testWanderSweepingModeSwapsControlsAndPersists() throws {
        app.launchArguments += ["--uitest-open-wander"]
        app.launch()

        // Random is the factory default: duration presets, no spacing field.
        var sheet = wanderSheet()
        XCTAssertTrue(sheet.buttons["wander.duration.30"].waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.textFields["wander.sweep.spacing"].exists)

        sheet.radioButtons["Sweeping"].click()
        let spacing = sheet.textFields["wander.sweep.spacing"]
        XCTAssertTrue(spacing.waitForExistence(timeout: 5))
        XCTAssertEqual(String(describing: spacing.value ?? ""), "70")
        // No duration control when sweeping — the route's length fixes its time.
        XCTAssertFalse(sheet.buttons["wander.duration.30"].waitForExistence(timeout: 2))
        // Radius stays shared, and Start only enables once the geometry built.
        XCTAssertTrue(sheet.buttons["wander.radius.500"].exists)
        XCTAssertTrue(sheet.buttons["Start"].isEnabled)

        // Type a distinctive spacing. Every change persists (epic 018), so Close
        // starts no sweep and loses nothing.
        spacing.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("120")
        sheet.buttons["Close"].click()

        // Relaunch: the sheet must reopen already in Sweeping, with that spacing.
        app.terminate()
        app.launch()
        sheet = wanderSheet()
        let sweeping = sheet.radioButtons["Sweeping"]
        XCTAssertTrue(sweeping.waitForExistence(timeout: 15))
        XCTAssertEqual(switchValue(sweeping), "1")
        let restored = sheet.textFields["wander.sweep.spacing"]
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(String(describing: restored.value ?? ""), "120")

        // Switch back: the duration presets return. Park the sheet on the factory
        // defaults (Random, 70 m) so suite order can't inherit this test's state.
        restored.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("70")
        sheet.radioButtons["Random"].click()
        XCTAssertTrue(sheet.buttons["wander.duration.30"].waitForExistence(timeout: 5))
        XCTAssertFalse(sheet.textFields["wander.sweep.spacing"].exists)
        sheet.buttons["Close"].click()
    }

    // A canned polyline enters the same local actor as an imported or drawn
    // route. No MapKit search, GPX file panel, device, or network is involved.
    @MainActor
    func testOfflineRoutePlayStopAndSaveThroughSidebar() throws {
        app.launchArguments += ["--uitest-offline-route"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        let saveRoute = window.buttons["Save Route…"]
        XCTAssertTrue(saveRoute.waitForExistence(timeout: 10))
        XCTAssertFalse(window.buttons["Disconnect"].exists)

        let awake = window.staticTexts["devices.awake"]
        XCTAssertFalse(awake.exists)
        window.scrollViews.element(boundBy: 1).scroll(byDeltaX: 0, deltaY: -300)
        window.buttons["Play"].click()
        XCTAssertTrue(window.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertTrue(awake.waitForExistence(timeout: 5))
        window.buttons["Stop"].click()
        XCTAssertTrue(awake.waitForNonExistence(timeout: 5))
        XCTAssertTrue(window.buttons["Play"].waitForExistence(timeout: 5))

        saveRoute.click()
        let alert = window.sheets.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(staticText(withValue: "Save Route", in: alert).exists)
        let name = alert.textFields.firstMatch
        XCTAssertTrue(name.exists)
        name.click()
        name.typeText("Offline UI route")
        alert.buttons["Save"].click()
        XCTAssertTrue(window.staticTexts["Saved Routes"].waitForExistence(timeout: 5))
        XCTAssertTrue(staticText(withValue: "Offline UI route", in: window)
            .waitForExistence(timeout: 5))
        let routeFiles = try FileManager.default.contentsOfDirectory(
            at: isolatedRuntimeRoot.appendingPathComponent("routes"),
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(routeFiles.filter { $0.pathExtension == "json" && $0.lastPathComponent != "order.json" }.count, 1)
    }

    @MainActor
    func testOneAwakeIndicatorFollowsPowerAndLastDisconnect() {
        app.launchArguments += ["--uitest-two-devices"]
        app.launch()
        let window = app.windows["TrailMate"]
        let indicators = window.staticTexts.matching(identifier: "devices.awake")
        let awake = indicators.firstMatch
        XCTAssertTrue(awake.waitForExistence(timeout: 10))
        XCTAssertEqual(indicators.count, 1)
        let toggle = openSettings().switches["settings.keepMacAwake"]
        toggle.click()
        XCTAssertTrue(awake.waitForNonExistence(timeout: 5))
        toggle.click()
        XCTAssertTrue(awake.waitForExistence(timeout: 5))
        app.typeKey("w", modifierFlags: .command)
        window.buttons["Disconnect"].click()
        XCTAssertTrue(window.buttons["Connect"].waitForExistence(timeout: 5))
        XCTAssertTrue(awake.exists)
        window.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Alpha iPhone")).firstMatch.click()
        window.buttons["Disconnect"].click()
        XCTAssertTrue(awake.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testLibraryPreviewKeyboardAndConfirmation() {
        app.launchArguments += ["--uitest-saved-route-drag", "--uitest-library-preview"]
        app.launch()
        let window = app.windows["TrailMate"]
        let sheet = window.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15))
        let duplicate = sheet.checkBoxes["library.item.0"]
        let point = sheet.checkBoxes["library.item.1"]
        XCTAssertEqual(switchValue(duplicate), "0")
        XCTAssertEqual(switchValue(point), "1")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertFalse(sheet.buttons["Add"].isEnabled)
        point.click()
        sheet.buttons["Add"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        window.scrollViews.element(boundBy: 1).scroll(byDeltaX: 0, deltaY: -800)
        let gate = window.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Gate")).firstMatch
        XCTAssertTrue(gate.waitForExistence(timeout: 5))
        XCTAssertTrue(staticText(withValue: "Drag route B", in: window).exists)
        XCTAssertFalse(window.buttons["Play"].exists)
    }

    @MainActor
    func testDevicesStayPinnedWhenSelectingASavedRoute() {
        app.launchArguments += ["--uitest-two-devices", "--uitest-saved-route-drag"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        let disconnect = window.buttons["Disconnect"]
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5))
        let position = disconnect.frame
        XCTAssertFalse(window.buttons["Play"].exists)
        let route = staticText(withValue: "Drag route A", in: window)
        window.scrollViews.element(boundBy: 1).scroll(byDeltaX: 0, deltaY: -800)
        route.click()
        XCTAssertTrue(window.buttons["Play"].waitForExistence(timeout: 5))
        window.scrollViews.element(boundBy: 1).scroll(byDeltaX: 0, deltaY: -800)
        window.disclosureTriangles.firstMatch.click()
        XCTAssertTrue(window.buttons["View Full Log"].waitForExistence(timeout: 5))
        XCTAssertTrue(disconnect.isHittable)
        XCTAssertEqual(disconnect.frame.minY, position.minY, accuracy: 1)
        XCTAssertTrue(window.buttons["Add Device"].isHittable)
    }

    @MainActor
    func testShortWindowKeepsBothListsUsableWithManyDevices() {
        app.launchArguments += ["--uitest-minimum-window", "--uitest-two-devices"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        XCTAssertLessThan(window.frame.height, 650)
        let add = window.buttons["Add Device"]
        let panes = window.scrollViews
        for _ in 0..<6 {
            panes.element(boundBy: 0).scroll(byDeltaX: 0, deltaY: -800)
            add.click()
        }
        XCTAssertGreaterThanOrEqual(panes.count, 2)
        let devices = panes.element(boundBy: 0).frame
        let controls = panes.element(boundBy: 1).frame
        let awake = window.staticTexts["devices.awake"]
        XCTAssertTrue(awake.exists)
        XCTAssertLessThanOrEqual(awake.frame.maxY, controls.minY + 1)
        XCTAssertLessThanOrEqual(devices.maxY, controls.minY + 1)
        XCTAssertGreaterThanOrEqual(controls.height, devices.height - 55) // toolbar
        let previous = add.frame
        panes.element(boundBy: 1).scroll(byDeltaX: 0, deltaY: -800)
        let log = window.disclosureTriangles.firstMatch
        XCTAssertTrue(log.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(add.frame.minY, previous.minY, accuracy: 1)
    }

    @MainActor
    func testDevicePaneShrinksOnConnectAndRemovalAndGrowsOnDisconnect() {
        app.launchArguments += ["--uitest-mock-connection"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        window.buttons["Add Device"].click()
        let controls = window.scrollViews.element(boundBy: 1)
        let before = controls.frame.minY
        connectMockDevice(in: window)
        let awake = window.staticTexts["devices.awake"]
        XCTAssertTrue(awake.waitForExistence(timeout: 5))
        let connected = controls.frame.minY
        XCTAssertLessThan(connected, before - 15)
        XCTAssertLessThan(awake.frame.minY - window.buttons["Disconnect"].frame.maxY, 30)
        let empty = window.buttons.containing(NSPredicate(format: "label CONTAINS %@", "No device")).firstMatch
        empty.rightClick()
        app.menuItems["Remove"].click()
        XCTAssertTrue(empty.waitForNonExistence(timeout: 5))
        let single = controls.frame.minY
        XCTAssertLessThan(single, connected - 20)
        let devices = window.scrollViews.element(boundBy: 0)
        for delta in [-120.0, 120.0] {
            devices.scroll(byDeltaX: 0, deltaY: delta)
            XCTAssertEqual(controls.frame.minY, single, accuracy: 1)
        }
        XCTAssertLessThan(awake.frame.minY - window.buttons["Disconnect"].frame.maxY, 30)
        window.buttons["Disconnect"].click()
        XCTAssertTrue(awake.waitForNonExistence(timeout: 5))
        XCTAssertGreaterThan(controls.frame.minY, single + 15)
    }

    @MainActor
    func testAddingAndRemovingADeviceFromThePinnedList() {
        app.launchArguments += ["--uitest-two-devices"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        window.buttons["Add Device"].click()
        XCTAssertTrue(window.buttons["Connect"].waitForExistence(timeout: 5))
        let slot = window.buttons.containing(NSPredicate(format: "label CONTAINS %@", "No device")).firstMatch
        slot.rightClick()
        app.menuItems["Remove"].click()
        XCTAssertTrue(window.buttons["Disconnect"].waitForExistence(timeout: 5))
        XCTAssertFalse(slot.exists)
    }

    @MainActor
    func testSelectedDeviceOwnsRouteAndRecordingControls() throws {
        app.launchArguments += ["--uitest-two-devices"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        let alpha = window.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Alpha iPhone")).firstMatch
        let beta = window.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Beta iPhone")).firstMatch
        XCTAssertTrue(alpha.waitForExistence(timeout: 10))
        XCTAssertTrue(beta.waitForExistence(timeout: 10))
        XCTAssertTrue(alpha.label.contains("Connected"))
        XCTAssertTrue(beta.label.contains("Connected"))

        alpha.click()
        XCTAssertTrue(window.buttons["Save Route…"].waitForExistence(timeout: 10))
        let record = window.buttons["Record"]
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        record.click()
        XCTAssertTrue(window.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stop ·")).firstMatch
            .waitForExistence(timeout: 5))

        beta.click()
        XCTAssertFalse(window.buttons["Save Route…"].exists)
        XCTAssertTrue(window.buttons["Record"].waitForExistence(timeout: 5))
        alpha.click()
        XCTAssertTrue(window.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stop ·")).firstMatch
            .waitForExistence(timeout: 5))
        // Explicit Stop persists only to this test's temporary recording root.
        window.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Stop ·")).firstMatch.click()

        // Saving after session switches and recording must still present the
        // route-name dialog and persist the selected session's route.
        window.buttons["Save Route…"].click()
        let saveSheet = window.sheets.firstMatch
        XCTAssertTrue(saveSheet.waitForExistence(timeout: 5))
        let name = saveSheet.textFields.firstMatch
        XCTAssertTrue(name.exists)
        name.click()
        name.typeText("Alpha route")
        saveSheet.buttons["Save"].click()
        XCTAssertTrue(staticText(withValue: "Alpha route", in: window)
            .waitForExistence(timeout: 5))
        let routeFiles = try FileManager.default.contentsOfDirectory(
            at: isolatedRuntimeRoot.appendingPathComponent("routes"),
            includingPropertiesForKeys: nil
        )
        XCTAssertEqual(routeFiles.filter { $0.pathExtension == "json" && $0.lastPathComponent != "order.json" }.count, 1)
    }

    // Real mouse events, which hosted unit tests cannot send to the stick. Use
    // click(forDuration:thenDragTo:) for drags: press(forDuration:thenDragTo:)
    // compiles on macOS but moves nothing.
    @MainActor
    func testDraggingTheJoystickMovesTheDotUntilReleased() throws {
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        window.radioButtons["Drive"].click()
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).rightClick()
        app.menuItems["Teleport"].click()
        let position = window.staticTexts
            .matching(NSPredicate(format: "value BEGINSWITH %@", "Local position: ")).firstMatch
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        func longitude() throws -> Double {
            let text = String(describing: position.value ?? "")
            return try XCTUnwrap(text.split(separator: " ").last.flatMap { Double($0) }, text)
        }
        let start = try longitude()

        // The stick is a 120 pt circle, 24 pt from the corner.
        let stick = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -84, dy: -84))
        stick.click(forDuration: 0.1, thenDragTo: stick.withOffset(CGVector(dx: 40, dy: 0)),
                    withVelocity: .default, thenHoldForDuration: 4)
        XCTAssertGreaterThan(try longitude(), start)

        Thread.sleep(forTimeInterval: 1)
        let rest = try longitude()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(try longitude(), rest)
    }

    // The strip beside the joystick took no input in v2.3 (#87). The menu's header
    // is the coordinate under the pointer, so it changes only if the map moved.
    @MainActor
    func testTheMapBesideTheJoystickTakesDragsAndRightClicks() throws {
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        let corner = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1))
        for start in [CGVector(dx: -220, dy: -84), CGVector(dx: -420, dy: -30)] {
            let spot = corner.withOffset(start)
            func coordinateUnderSpot() -> String {
                spot.rightClick()
                XCTAssertTrue(app.menuItems["Teleport"].waitForExistence(timeout: 5))
                let header = app.menuItems.matching(NSPredicate(format: "title MATCHES %@", "-?[0-9.]+, -?[0-9.]+")).firstMatch
                let title = header.exists ? header.title : ""
                app.typeKey(.escape, modifierFlags: [])
                return title
            }
            let before = coordinateUnderSpot()
            XCTAssertFalse(before.isEmpty)
            spot.click(forDuration: 0.1, thenDragTo: spot.withOffset(CGVector(dx: -60, dy: -60)),
                       withVelocity: .default, thenHoldForDuration: 0.3)
            Thread.sleep(forTimeInterval: 1)
            XCTAssertNotEqual(coordinateUnderSpot(), before)
        }
    }

    @MainActor
    func testCancelRetryReturnsToManualConnect() throws {
        app.launchArguments += ["--uitest-reconnecting"]
        app.launch()
        let window = app.windows["TrailMate"]
        XCTAssertTrue(window.waitForExistence(timeout: 15))
        XCTAssertTrue(window.staticTexts["connection.reconnectStatus"].waitForExistence(timeout: 5))
        XCTAssertTrue(window.buttons["connection.cancelRetry"].waitForExistence(timeout: 5))
        window.buttons["connection.cancelRetry"].click()
        XCTAssertFalse(window.buttons["connection.cancelRetry"].waitForExistence(timeout: 2))
        XCTAssertTrue(window.buttons["Connect"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testUpdaterPreferencesRoundTripAndCommandExists() throws {
        app.launch()
        let applicationMenu = app.menuBars.menuBarItems["TrailMate"]
        XCTAssertTrue(applicationMenu.waitForExistence(timeout: 10))
        applicationMenu.click()
        let check = app.menuItems["Check for Updates…"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        XCTAssertTrue(check.isEnabled)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        var settings = openSettings()
        var checks = settings.switches["settings.updates.automaticChecks"]
        var downloads = settings.switches["settings.updates.automaticDownloads"]
        XCTAssertTrue(checks.waitForExistence(timeout: 5))
        let originalChecks = switchValue(checks)
        let originalDownloads = switchValue(downloads)
        if originalChecks == "0" { checks.click() }
        downloads.click()
        let changedDownloads = switchValue(downloads)
        XCTAssertNotEqual(originalDownloads, changedDownloads)
        checks.click()
        XCTAssertFalse(downloads.isEnabled)

        app.terminate()
        app.launch()
        settings = openSettings()
        checks = settings.switches["settings.updates.automaticChecks"]
        downloads = settings.switches["settings.updates.automaticDownloads"]
        XCTAssertEqual(switchValue(checks), "0")
        XCTAssertFalse(downloads.isEnabled)
        checks.click()
        XCTAssertEqual(switchValue(downloads), changedDownloads)
    }

    @MainActor
    func testMenuBarDockPreferencesKeepAReopenPath() throws {
        app.launch()
        var settings = openSettings()
        var menuBar = settings.switches["settings.menuBar.show"]
        var hideDock = settings.switches["settings.dock.hideWhenClosed"]
        XCTAssertTrue(menuBar.waitForExistence(timeout: 5))
        XCTAssertTrue(hideDock.isEnabled)
        menuBar.click()
        XCTAssertFalse(hideDock.isEnabled)

        app.terminate()
        app.launch()
        settings = openSettings()
        menuBar = settings.switches["settings.menuBar.show"]
        hideDock = settings.switches["settings.dock.hideWhenClosed"]
        XCTAssertEqual(switchValue(menuBar), "0")
        XCTAssertFalse(hideDock.isEnabled)
        menuBar.click()
        XCTAssertTrue(hideDock.isEnabled)
    }

    // XCUITest identifies the row text but its synthetic press-drag never
    // reaches SwiftUI's indexed drop destination on macOS 27. The same
    // isolated fixture does persist a real full-row drag, so F08 remains a
    // mandatory manual release check instead of a false automated failure.
    @MainActor
    func testSavedRouteDragPersistsOrder() throws {
        throw XCTSkip("SwiftUI saved-row dragging requires the F08 manual release check")
    }
}
