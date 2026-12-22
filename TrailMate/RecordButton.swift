import SwiftUI

struct RecordButton: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let recording = appState.simState.isRecording
        Button {
            appState.toggleRecording()
        } label: {
            HStack(spacing: 6) {
                if recording {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(.red)
                        .frame(width: 10, height: 10)
                } else {
                    Circle()
                        .fill(.red)
                        .frame(width: 12, height: 12)
                }
                Text(recording
                     ? "Stop · \(appState.simState.recordingPointCount) pts"
                     : "Record")
                    .font(.callout)
                    .monospacedDigit()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}
