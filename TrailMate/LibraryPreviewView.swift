import SwiftUI

struct LibraryPreviewView: View {
    let preview: LibraryPreview
    let importer: LibraryImport
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int>
    @State private var cursor: Int? = 0
    @State private var saving = false
    @State private var saveFailed = false
    @FocusState private var listFocused: Bool

    init(preview: LibraryPreview, importer: LibraryImport) {
        self.preview = preview
        self.importer = importer
        _selected = State(initialValue: preview.initialSelection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add to Library")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            if let folder = preview.folder {
                Label { Text(verbatim: folder).lineLimit(1) } icon: { Image(systemName: "folder") }
                    .help(folder)
            }
            List(preview.rows, selection: $cursor) { row in
                checkbox(row).tag(row.id)
            }
            .listStyle(.bordered)
            .frame(height: min(350, max(100, CGFloat(preview.rows.count) * 48 + 10)))
            .focused($listFocused)
            .onAppear { listFocused = true }
            .onKeyPress(.space) {
                guard let cursor else { return .ignored }
                toggle(cursor)
                return .handled
            }
            HStack {
                Button("Select All") { selected = Set(preview.rows.indices) }
                Button("Deselect All") { selected.removeAll() }
                Spacer()
                Text("\(selected.count) of \(preview.rows.count) selected")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Divider()
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    saving = true
                    Task {
                        do {
                            try await importer.add(selected, from: preview)
                            dismiss()
                        } catch {
                            saving = false
                            saveFailed = true
                        }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
        }
        .frame(width: 470)
        .padding(20)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .alert("Can’t Add Items", isPresented: $saveFailed) {
            Button("OK") {}
        } message: {
            Text("Check available disk space and try again.")
        }
    }

    private func checkbox(_ row: LibraryPreview.Row) -> some View {
        let kind = row.distance == nil ? String(localized: "Location") : String(localized: "Route")
        let length = row.distance.map { meters in
            meters >= 1000
                ? String(format: String(localized: "%.2f km"), meters / 1000)
                : String(format: String(localized: "%.0f m"), meters)
        }
        let duplicate = row.duplicate ? String(localized: "Already in Library") : nil
        let detail = [kind, length, duplicate].compactMap { $0 }.joined(separator: " · ")
        return Toggle(isOn: Binding(
            get: { selected.contains(row.id) },
            set: { checked in
                if checked { selected.insert(row.id) } else { selected.remove(row.id) }
                cursor = row.id
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.item.name).lineLimit(1)
                Text(verbatim: detail).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
        }
        .toggleStyle(.checkbox)
        .help(row.item.name)
        .accessibilityLabel(Text(verbatim: "\(row.item.name), \(detail)"))
        .accessibilityIdentifier("library.item.\(row.id)")
    }

    private func toggle(_ id: Int) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }
}
