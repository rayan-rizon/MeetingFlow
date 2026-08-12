import SwiftUI

/// Compact native window chooser. Capture remains a separate explicit action so
/// merely inspecting the list never uploads pixels or consumes AI credits.
struct CaptureTargetPickerView: View {
    @ObservedObject var viewModel: ScreenCaptureViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "macwindow.badge.plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choose a window")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Only this window will be sent for analysis.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    viewModel.presentTargetPicker()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh window list")
            }

            if viewModel.availableTargets.isEmpty {
                ContentUnavailableView(
                    "No windows available",
                    systemImage: "macwindow.badge.exclamationmark",
                    description: Text("Open the meeting or coding window, then refresh.")
                )
                .frame(height: 145)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(viewModel.availableTargets) { target in
                            Button {
                                viewModel.selectTarget(target)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "macwindow")
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(target.displayName)
                                            .lineLimit(1)
                                            .font(.system(size: 12, weight: .medium))
                                        Text(target.applicationName)
                                            .lineLimit(1)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    if viewModel.selectedTarget?.id == target.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.cyan)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                                .background(
                                    viewModel.selectedTarget?.id == target.id
                                        ? Color.cyan.opacity(0.10)
                                        : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(target.applicationName), \(target.displayName)")
                            .accessibilityValue(viewModel.selectedTarget?.id == target.id ? "Selected" : "Not selected")
                        }
                    }
                }
                .frame(minHeight: 100, maxHeight: 220)
            }

            HStack {
                Label("No full-screen fallback", systemImage: "hand.raised.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    viewModel.showTargetPicker = false
                }
                .buttonStyle(.bordered)
                Button("Capture window") {
                    viewModel.captureSelectedTarget()
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(viewModel.selectedTarget == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 390)
    }
}
