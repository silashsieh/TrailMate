import SwiftUI
import UniformTypeIdentifiers

struct LibraryExportMenu: View {
    private let makeFile: () -> LibraryFile
    private let gpxItem: (() -> LibraryItem)?

    init(item: @escaping () -> LibraryItem) {
        makeFile = { LibraryFile(items: [item()]) }
        gpxItem = item
    }

    init(folder: String, items: @escaping () -> [LibraryItem]) {
        makeFile = { LibraryFile(folder: folder, items: items()) }
        gpxItem = nil
    }

    var body: some View {
        Button("Share…", systemImage: "square.and.arrow.up") { share() }
        if let gpxItem {
            Button("Export as GPX…") { exportGPX(gpxItem()) }
        }
    }

    private func share() {
        guard let window = NSApp.mainWindow, let view = window.contentView else { return }
        let file = makeFile()
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let anchor = view.bounds.contains(point) ? point : CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        // Prepare the actual file before presenting services so validation
        // and disk errors have a visible recovery path.
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try LibraryShareFiles.current.write(file)
                }.value
                guard window.isVisible else { return }
                let picker = NSSharingServicePicker(items: [url])
                picker.show(relativeTo: NSRect(origin: anchor, size: CGSize(width: 1, height: 1)), of: view, preferredEdge: .maxY)
            } catch {
                let problem = error as? LibraryFile.Failure
                showError(
                    String(localized: "Can’t Share Items"),
                    problem == .invalid ? String(localized: "Check the names and coordinates, then try again.")
                        : problem?.message ?? String(localized: "Check available disk space and try again.")
                )
            }
        }
    }

    private func exportGPX(_ item: LibraryItem) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "gpx") ?? .xml]
        panel.nameFieldStringValue = LibraryShareFiles.stem(item.name) + ".gpx"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try GPXService.generate(item: item).write(to: url, atomically: true, encoding: .utf8)
                }.value
            } catch {
                showError(String(localized: "Can’t Export GPX"),
                          String(localized: "Choose another folder or check available disk space and try again."))
            }
        }
    }

    private func showError(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
