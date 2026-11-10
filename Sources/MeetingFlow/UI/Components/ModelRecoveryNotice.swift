import SwiftUI

/// Persistent setup recovery is shared by Settings and the live overlay.
struct ModelRecoveryNotice: View {
    @ObservedObject private var state = WhisperState.shared
    @State private var retrying = false
    @AppStorage("transcriptionRoutingMode") private var routing = TranscriptionRoutingMode.defaultMode.rawValue

    var body: some View {
        if routing != TranscriptionRoutingMode.cloudQuality.rawValue, let message = state.failureMessage {
            VStack(alignment: .leading, spacing: 8) {
                Label("Offline transcription needs attention", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(message).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(retrying ? "Retrying…" : "Retry setup") {
                        retrying = true
                        Task {
                            do { try await WhisperEngine.shared.loadModel(retry: true) }
                            catch { /* The engine publishes the persistent recovery state. */ }
                            retrying = false
                        }
                    }
                    .disabled(retrying || state.isDownloading)
                    if state.canRepairDownload {
                        Button("Download again") {
                            retrying = true
                            Task {
                                do { try await WhisperEngine.shared.loadModel(retry: true, repairDownload: true) }
                                catch { /* Engine retains recovery copy. */ }
                                retrying = false
                            }
                        }
                        .disabled(retrying || state.isDownloading)
                        .help("Removes only the selected model’s cached download and downloads it again. Requires internet.")
                    }
                }
                Text("Choose another option in Settings › Audio & Models. Cloud transcription requires internet and credits.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(12)
            .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .contain)
        }
    }
}
