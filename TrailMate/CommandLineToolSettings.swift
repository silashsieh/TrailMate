import AppKit
import SwiftUI

// The rows in Settings > AI Control that install the `trailmate` command and,
// once it is there, show how to register it with an MCP client.
struct CommandLineToolSettings: View {
    var installer = CommandLineToolInstaller.live

    // The link lives outside the app and can change behind its back, so it is
    // read again whenever Settings appears and after every attempt.
    @State private var status = CommandLineToolInstaller.Status.notInstalled
    @State private var problem: String?
    @State private var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Command-line tool")
                Spacer()
                if isWorking { ProgressView().controlSize(.small) }
                buttons.disabled(isWorking)
            }
            statusText
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
            if let problem {
                Text(verbatim: problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("settings.commandLineTool.problem")
            }
        }
        .onAppear { status = installer.status }

        if status == .installed {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("MCP server")
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(registration, forType: .string)
                    }
                    .accessibilityIdentifier("settings.mcp.copy")
                }
                Text("Add this to the configuration file of an MCP client, such as Claude Desktop:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: registration)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var registration: String { MCPRegistration.json(command: installer.linkURL) }

    @ViewBuilder private var buttons: some View {
        switch status {
        case .notInstalled, .occupied:
            Button("Install") { perform(installer.install) }
                .accessibilityIdentifier("settings.commandLineTool.install")
        case .linkedToOtherCopy, .linkedToMissingCopy:
            Button("Use This Copy") { perform(installer.install) }
                .accessibilityIdentifier("settings.commandLineTool.install")
            uninstallButton
        case .installed:
            uninstallButton
        }
    }

    private var uninstallButton: some View {
        Button("Uninstall") { perform(installer.uninstall) }
            .accessibilityIdentifier("settings.commandLineTool.uninstall")
    }

    @ViewBuilder private var statusText: some View {
        switch status {
        case .notInstalled, .occupied:
            Text("Adds the trailmate command to \(installer.linkURL.deletingLastPathComponent().path), so scripts, AI agents, and MCP clients can control TrailMate. macOS may ask for an administrator password.")
        case .linkedToOtherCopy(let path):
            Text("The trailmate command belongs to another copy of TrailMate: \(path)")
        case .linkedToMissingCopy(let path):
            Text("The trailmate command does not work, because the copy of TrailMate it points to was moved, renamed, or deleted. Click “Use This Copy” to repair it. Missing file: \(path)")
        case .installed:
            Text("Installed at \(installer.linkURL.path). Run “trailmate --help” in Terminal to get started.")
        }
    }

    private func perform(_ change: @escaping () async throws -> Void) {
        isWorking = true
        problem = nil
        Task {
            do {
                try await change()
            } catch {
                problem = error.localizedDescription
            }
            status = installer.status
            isWorking = false
        }
    }
}
