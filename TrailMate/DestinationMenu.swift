import CoreLocation
import SwiftUI

// Right-click destination menu: same actions as DestinationActionBar (the long-press
// capsule), presented as a native context menu at the pointer — macOS convention, and
// consistent with the sidebar rows' .contextMenu. Every action drives the local red dot
// (the device mirrors it when connected), so none gate on connection; only origin-
// dependent actions disable until a position exists.
struct DestinationMenu: View {
    let coordinate: CLLocationCoordinate2D
    // A plain parameter: NSHostingMenu is not part of the window's view tree, so
    // it inherits no environment.
    let appState: AppState

    var body: some View {
        Section(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude)) {
            Button {
                appState.teleport(to: coordinate)
            } label: {
                Label("Teleport", systemImage: "bolt.fill")
            }

            // Unlike long-press (which teleports instantly when there's no origin), a
            // context menu always opens; origin-dependent actions just disable instead.
            Button {
                appState.travelDirectly(to: coordinate)
            } label: {
                Label("Go directly", systemImage: "arrow.up.right.circle")
            }
            .disabled(appState.simState.simulatedCoordinate == nil)

            Button {
                Task { await appState.routeFromCurrent(to: coordinate) }
            } label: {
                Label("Route here", systemImage: "map.fill")
            }
            .disabled(appState.simState.simulatedCoordinate == nil || appState.isCalculatingRoute)
        }

        if !appState.routeCoordinates.isEmpty {
            Section {
                Button {
                    Task { await appState.appendDirectly(to: coordinate) }
                } label: {
                    Label("Append direct", systemImage: "arrow.forward.to.line")
                }

                Button {
                    Task { await appState.appendRoute(to: coordinate) }
                } label: {
                    Label("Append route", systemImage: "arrow.triangle.branch")
                }
                .disabled(appState.isCalculatingRoute)
            }
        }

        Section {
            Button {
                appState.pendingWanderCenter = coordinate
                appState.showWanderSheet = true
            } label: {
                Label("Wander nearby…", systemImage: "shuffle.circle")
            }
            .disabled(appState.isCalculatingRoute)

            Button {
                appState.copyCoordinate(coordinate)
            } label: {
                Label("Copy Coordinate", systemImage: "doc.on.doc")
            }
        }
    }
}
