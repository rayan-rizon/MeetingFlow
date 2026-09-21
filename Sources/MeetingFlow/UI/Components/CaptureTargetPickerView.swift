import SwiftUI

/// Compact native window chooser. Capture remains a separate explicit action so
/// merely inspecting the list never uploads pixels or consumes AI credits.
struct CaptureTargetPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: ScreenCaptureViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "macwindow.badge.plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.statusInfo)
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
                            let isSelected = viewModel.selectedTarget?.id == target.id
                            Button {
                                viewModel.selectTarget(target)
                            } label: {
                                HStack(spacing: 10) {
                                    // Selection lives on the leading glyph. It
                                    // used to be a static `macwindow` icon here
                                    // with the tick on the far right — at this
                                    // size the window glyph reads as an empty
                                    // checkbox, so selecting a row appeared to
                                    // leave "the checkbox" unticked. One
                                    // indicator, in the position the eye checks.
                                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(isSelected ? Color.statusInfo : .secondary)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(target.displayName)
                                            .lineLimit(1)
                                            .font(.system(size: 12, weight: .medium))
                                        Text(target.detail)
                                            .lineLimit(1)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                                .background(
                                    isSelected ? Color.statusInfo.opacity(0.10) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                            .accessibilityLabel("\(target.displayName), \(target.detail)")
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
                    // Let SwiftUI dismiss its own presentation before it writes
                    // the `isPresented` binding. Mutating the published source
                    // directly from inside the popover caused a macOS runtime
                    // warning about publishing during a view update.
                    dismiss()
                }
                .buttonStyle(.pill)
                Button("Capture window") {
                    // The result should be visible as soon as capture starts;
                    // leaving this popover open covers the answer and Screen insight.
                    dismiss()
                    viewModel.captureSelectedTarget()
                }
                .buttonStyle(.borderedProminent)
                .tint(.statusInfo)
                .disabled(viewModel.selectedTarget == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 390)
    }
}
