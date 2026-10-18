import SwiftUI

// MARK: - TranscriptSearchBar
//
// Compact search bar that slides in at the top of the transcript panel.
// Supports live filtering + shows pinned transcript count.

struct TranscriptSearchBar: View {
    @Binding var searchQuery: String
    @Binding var isSearching: Bool
    var pinnedCount: Int
    /// Lines that contain the query; nil while the field is empty.
    var matchCount: Int? = nil

    @FocusState private var isFocused: Bool

    private func dismissSearch() {
        withAnimation(.spring(response: 0.3)) {
            searchQuery = ""
            isSearching = false
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search transcript…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .focused($isFocused)

            if let matchCount {
                Text(matchCount == 0 ? "No matches" : "\(matchCount) \(matchCount == 1 ? "line" : "lines")")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .accessibilityLabel(matchCount == 0 ? "No matches" : "\(matchCount) matching lines")
            }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if pinnedCount > 0 {
                Divider()
                    .frame(height: 14)

                HStack(spacing: 3) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8))
                    Text("\(pinnedCount)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                }
                .foregroundStyle(Color.brandOrange)
                .accessibilityLabel("\(pinnedCount) pinned lines")
            }

            Button(action: dismissSearch) {
                Text("Done")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
        )
        // Same inset as the transcript card below, with a gap under it: flush
        // against the card, the half-scrolled top line read as running into
        // the search field.
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .onAppear { isFocused = true }
        // Escape is what every other macOS search field does; without it the
        // only way out of search was to find and click "Done".
        .onExitCommand { dismissSearch() }
    }
}

