import SwiftUI

// MARK: - TranscriptSearchBar
//
// Compact search bar that slides in at the top of the transcript panel.
// Supports live filtering + shows pinned transcript count.

struct TranscriptSearchBar: View {
    @Binding var searchQuery: String
    @Binding var isSearching: Bool
    var pinnedCount: Int

    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search transcript…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .focused($isFocused)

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
                .foregroundStyle(.orange.opacity(0.8))
            }

            Button {
                withAnimation(.spring(response: 0.3)) {
                    searchQuery = ""
                    isSearching = false
                }
            } label: {
                Text("Done")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)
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
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .onAppear { isFocused = true }
    }
}

