import SwiftUI

// MARK: - Undo bar

/// Shown for a few seconds after a delete, at the foot of the meetings list.
struct HistoryUndoBar: View {
    let title: String
    let onUndo: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.settingsSecondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("Meeting deleted")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button("Undo", action: onUndo)
                .buttonStyle(.pill)
                .keyboardShortcut("z", modifiers: .command)
                .accessibilityLabel("Undo delete")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(PillChrome.stroke(colorScheme), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Sidebar entry

/// "Recently Deleted · 3" at the bottom of the meetings list, like the
/// folder of the same name in Notes and Photos.
struct RecentlyDeletedRow: View {
    let count: Int
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.brandOrange : .secondary)
                    .frame(width: 30)
                Text("Recently Deleted")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.settingsSecondary)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected
                          ? Color.brandOrange.opacity(0.12)
                          : (isHovering ? Color.primary.opacity(0.05) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel("Recently Deleted, \(count) meeting\(count == 1 ? "" : "s")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Recently Deleted page

struct RecentlyDeletedView: View {
    let onRestore: (UUID) -> Void
    @ObservedObject private var store = SessionStore.shared
    @State private var confirmsEraseAll = false
    @State private var pendingErase: DeletedSession?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recently Deleted")
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text("Meetings stay here for \(SessionStore.recentlyDeletedDays) days, then they’re erased from this Mac.")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.settingsSecondary)
                }
                Spacer(minLength: 12)
                Button("Erase All…") { confirmsEraseAll = true }
                    .buttonStyle(.pill)
                    .disabled(store.recentlyDeleted.isEmpty)
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 16)

            Divider().opacity(0.6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(store.recentlyDeleted) { entry in
                        DeletedMeetingRow(entry: entry,
                                          onRestore: { onRestore(entry.id) },
                                          onErase: { pendingErase = entry })
                            .transition(.opacity)
                    }
                }
                // Erasing a row fades it out while the rows below slide up into
                // its place on the shared surface curve, instead of snapping.
                .animation(reduceMotion ? .easeOut(duration: OverlayMotion.quick) : OverlayMotion.surface(),
                           value: store.recentlyDeleted.map(\.id))
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
        .confirmationDialog(
            "Erase all deleted meetings?",
            isPresented: $confirmsEraseAll,
            titleVisibility: .visible
        ) {
            Button("Erase \(store.recentlyDeleted.count) Meeting\(store.recentlyDeleted.count == 1 ? "" : "s")", role: .destructive) {
                store.emptyRecentlyDeleted()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their transcripts, notes and insights are removed from this Mac. This can’t be undone.")
        }
        .confirmationDialog(
            "Erase this meeting now?",
            isPresented: Binding(get: { pendingErase != nil }, set: { if !$0 { pendingErase = nil } }),
            titleVisibility: .visible,
            presenting: pendingErase
        ) { entry in
            Button("Erase Meeting", role: .destructive) { store.eraseDeleted(id: entry.id) }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("“\(entry.summary.displayTitle)” is removed from this Mac. This can’t be undone.")
        }
    }
}

private struct DeletedMeetingRow: View {
    let entry: DeletedSession
    let onRestore: () -> Void
    let onErase: () -> Void
    @State private var isHovering = false

    private var kind: MeetingKindStyle { MeetingKindStyle(entry.summary.meetingType) }

    private var meta: String {
        let days = entry.daysLeft()
        let left = days == 0 ? "erased today" : "\(days) day\(days == 1 ? "" : "s") left"
        return "\(entry.summary.date.formatted(date: .abbreviated, time: .shortened)) · \(left)"
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(kind.tint.opacity(0.10))
                Image(systemName: kind.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(kind.tint.opacity(0.7))
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.summary.displayTitle)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(entry.daysLeft() <= 3 ? Color.statusWarning : .secondary)
            }

            Spacer(minLength: 8)

            Button("Restore", action: onRestore)
                .buttonStyle(.pill)
                .accessibilityLabel("Restore \(entry.summary.displayTitle)")
            Menu {
                Button("Erase Now…", role: .destructive, action: onErase)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .padding(PillChrome.verticalPadding)
                    .modifier(PillSurface(circle: true))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More actions")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHovering ? Color.primary.opacity(0.04) : Color.clear)
        )
        .onHover { isHovering = $0 }
    }
}
