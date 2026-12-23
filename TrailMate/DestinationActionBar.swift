import SwiftUI
import CoreLocation

struct DestinationActionBar: View {
    enum Action { case teleport, direct, route, wander, appendDirect, appendRoute, copy, cancel }

    let coord: CLLocationCoordinate2D
    let onAction: (Action) -> Void

    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 8) {
            Text(String(format: "%.5f, %.5f", coord.latitude, coord.longitude))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Divider().frame(height: 14)

            Button {
                onAction(.teleport)
            } label: {
                Label("Teleport", systemImage: "bolt.fill")
            }
            .buttonStyle(.borderless)

            Button {
                onAction(.direct)
            } label: {
                Label("Go directly", systemImage: "arrow.up.right.circle")
            }
            .buttonStyle(.borderless)

            Button {
                onAction(.route)
            } label: {
                if appState.isCalculatingRoute {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.small)
                        Text("Routing…")
                    }
                } else {
                    Label("Route here", systemImage: "map.fill")
                }
            }
            .buttonStyle(.borderless)
            .disabled(appState.isCalculatingRoute)

            if !appState.routeCoordinates.isEmpty {
                Divider().frame(height: 14)

                Button {
                    onAction(.appendDirect)
                } label: {
                    Label("Append direct", systemImage: "arrow.forward.to.line")
                }
                .buttonStyle(.borderless)

                Button {
                    onAction(.appendRoute)
                } label: {
                    Label("Append route", systemImage: "arrow.triangle.branch")
                }
                .buttonStyle(.borderless)
                .disabled(appState.isCalculatingRoute)
            }

            Divider().frame(height: 14)

            Button {
                onAction(.wander)
            } label: {
                Label("Wander nearby…", systemImage: "shuffle.circle")
            }
            .buttonStyle(.borderless)
            .disabled(appState.isCalculatingRoute)

            Divider().frame(height: 14)

            Button {
                onAction(.copy)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderless)

            Button {
                onAction(.cancel)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
    }
}
