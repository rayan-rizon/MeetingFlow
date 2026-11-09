import AppKit
import SwiftUI
import MeetingFlowCore

// MARK: - SessionHistoryView

/// Meetings: a dated list on the left, the open meeting on the right.
///
/// The page used to be a fixed-height card inside a scrolling settings page,
/// with its own rail and detail squeezed inside it — three scroll areas, six
/// levels of headings before the first transcript line, and notes reachable
/// only through a "Report" tab that was disabled whenever no report existed.
struct SessionHistoryView: View {
    @ObservedObject private var store = SessionStore.shared
    @State private var selectedID: UUID?
    @State private var selectedSession: InterviewSession?
    @State private var isLoadingSelection = false
    @State private var searchQuery = ""
    /// Full-text hits for the current query (transcripts and notes).
    @State private var searchHits: [UUID: MeetingSearchHit] = [:]
    @ObservedObject private var search = MeetingSearchService.shared
    @State private var scope: HistoryScope = .all
    /// The meeting just deleted, while its Undo is on screen.
    @State private var undoable: SessionSummary?
    @State private var undoDismissal: Task<Void, Never>?
    @State private var showsRecentlyDeleted = false
    @FocusState private var listFocused: Bool

    enum HistoryScope: String, CaseIterable, Identifiable {
        case all = "All"
        case interviews = "Interviews"
        case meetings = "Meetings"
        var id: String { rawValue }

        func includes(_ summary: SessionSummary) -> Bool {
            switch self {
            case .all: true
            case .interviews: summary.isInterview
            case .meetings: !summary.isInterview
            }
        }
    }

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredSummaries: [SessionSummary] {
        store.summaries
            .filter { scope.includes($0) }
            .filter { summary in
                trimmedQuery.isEmpty
                    || summary.displayTitle.localizedCaseInsensitiveContains(trimmedQuery)
                    || summary.profileName.localizedCaseInsensitiveContains(trimmedQuery)
                    || searchHits[summary.id] != nil
            }
            .sorted { $0.date > $1.date }
    }

    private var groups: [HistoryDateGroup] {
        HistoryDateGroup.group(filteredSummaries)
    }

    /// Scope chips only earn their space once both kinds of meeting exist.
    private var showsScopes: Bool {
        store.summaries.contains(where: \.isInterview) && store.summaries.contains(where: { !$0.isInterview })
    }

    private var countLine: String {
        let meetings = store.summaries.count
        let notes = store.summaries.filter(\.hasNotes).count
        let base = "\(meetings) meeting\(meetings == 1 ? "" : "s")"
        return notes == 0 ? base : "\(base) · \(notes) with notes"
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 264)
                .background(Color.settingsSurface.opacity(0.5))
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor))
        }
        .task {
            store.loadSessions()
            selectFirstIfNeeded()
        }
        // Debounced: the index answers instantly, but the first query decrypts
        // every saved meeting once.
        .task(id: searchQuery) {
            let query = searchQuery
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                searchHits = [:]
                return
            }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            await search.refresh(store.summaries)
            guard !Task.isCancelled else { return }
            searchHits = Dictionary(
                search.search(query).compactMap { hit in UUID(uuidString: hit.meetingId).map { ($0, hit) } },
                uniquingKeysWith: { a, _ in a }
            )
        }
        .onChange(of: store.summaries) {
            if let id = selectedID, !store.summaries.contains(where: { $0.id == id }) {
                selectedID = nil
                selectedSession = nil
            }
            selectFirstIfNeeded()
        }
        #if DEBUG
        // `meetingflow://debug/history-select?index=<n>` — open the nth meeting
        // in list order, for scripted visual checks.
        .onReceive(NotificationCenter.default.publisher(for: .debugHistorySelect)) { note in
            let items = groups.flatMap(\.items)
            if let index = note.object as? Int, items.indices.contains(index) { select(items[index]) }
        }
        // `/debug/history-delete?index=<n>` deletes like the Delete key; `/history-trash` opens Recently Deleted.
        .onReceive(NotificationCenter.default.publisher(for: .debugHistoryDelete)) { note in
            let items = groups.flatMap(\.items)
            if let index = note.object as? Int, items.indices.contains(index) { delete(items[index].id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .debugHistoryTrash)) { _ in
            guard !store.recentlyDeleted.isEmpty else { return }
            showsRecentlyDeleted = true
            selectedID = nil
            selectedSession = nil
        }
        #endif
        .onChange(of: store.recentlyDeleted.isEmpty) { _, isEmpty in
            if isEmpty && showsRecentlyDeleted {
                showsRecentlyDeleted = false
                selectFirstIfNeeded()
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Meetings")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    Text(countLine)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.settingsSecondary)
                        .contentTransition(.numericText())
                }

                HistorySearchField(text: $searchQuery)

                if showsScopes {
                    HStack(spacing: 6) {
                        ForEach(HistoryScope.allCases) { option in
                            HistoryScopeChip(title: option.rawValue, isSelected: scope == option) {
                                withAnimation(.easeOut(duration: 0.16)) { scope = option }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider().opacity(0.6)

            if store.summaries.isEmpty {
                // The reading pane carries the welcome; one message is enough.
                Spacer()
            } else if filteredSummaries.isEmpty {
                HistoryEmptyState(
                    icon: "magnifyingglass",
                    title: trimmedQuery.isEmpty ? "Nothing in \(scope.rawValue.lowercased())" : "No match for “\(trimmedQuery)”",
                    message: search.isIndexing
                        ? "Still reading your meetings…"
                        : "Search looks at titles, notes and everything that was said.",
                    actionTitle: "Show all meetings",
                    action: {
                        withAnimation(.easeOut(duration: 0.18)) {
                            searchQuery = ""
                            scope = .all
                        }
                    }
                )
            } else {
                list
            }

            if let undoable {
                HistoryUndoBar(title: undoable.displayTitle) { restore(undoable.id) }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if !store.recentlyDeleted.isEmpty {
                Divider().opacity(0.6)
                RecentlyDeletedRow(count: store.recentlyDeleted.count, isSelected: showsRecentlyDeleted) {
                    withAnimation(.easeOut(duration: 0.15)) {
                        showsRecentlyDeleted = true
                        selectedID = nil
                        selectedSession = nil
                    }
                }
                .padding(8)
            }
        }
        .animation(.easeOut(duration: 0.2), value: undoable?.id)
        .animation(.easeOut(duration: 0.2), value: store.recentlyDeleted.isEmpty)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.items) { summary in
                                Button {
                                    listFocused = true
                                    select(summary)
                                } label: {
                                    HistoryRow(summary: summary, isSelected: selectedID == summary.id, hit: searchHits[summary.id])
                                }
                                .buttonStyle(.plain)
                                .id(summary.id)
                                .contextMenu {
                                    Button("Delete Meeting", role: .destructive) { delete(summary.id) }
                                }
                                .accessibilityLabel(accessibilityLabel(summary))
                                .accessibilityAddTraits(selectedID == summary.id ? .isSelected : [])
                            }
                        } header: {
                            HistorySectionHeader(title: group.title)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 14)
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                moveSelection(direction == .up ? -1 : (direction == .down ? 1 : 0), proxy: proxy)
            }
            .onDeleteCommand {
                if let id = selectedID { delete(id) }
            }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if showsRecentlyDeleted {
            RecentlyDeletedView(onRestore: restore)
                .transition(.opacity)
        } else if let session = selectedSession {
            // While the next meeting loads, the one on screen stays: blanking the
            // pane for the read (even a one-frame spinner) is what made switching
            // flash. `select` replaces it in one step when the next is ready, and
            // that swap is not animated: moving through meetings is a frequent,
            // often keyboard-driven action, and a fade would dip to empty between.
            MeetingDetailView(session: session) {
                delete(session.id)
            }
            .id(session.id)
            .transition(.opacity)
        } else if isLoadingSelection {
            DelayedProgress()
        } else if selectedID != nil {
            HistoryEmptyState(
                icon: "exclamationmark.triangle",
                title: "This meeting couldn’t be opened",
                message: "Its saved file is missing or unreadable on this Mac."
            )
        } else if !store.summaries.isEmpty {
            HistoryEmptyState(
                icon: "text.page",
                title: "Choose a meeting",
                message: "Its notes, transcript and insights open here."
            )
        } else {
            HistoryEmptyState(
                icon: "sparkles",
                title: "Your meetings will live here",
                message: "Start a meeting from the control bar. When it ends you get notes you can share, the full transcript and how the conversation went."
            )
        }
    }

    // MARK: Selection

    private func select(_ summary: SessionSummary) {
        showsRecentlyDeleted = false
        guard selectedID != summary.id || selectedSession == nil else { return }
        selectedID = summary.id
        // Already in memory: swap in this same frame. Going through the async
        // load below always costs at least one frame with nothing to show.
        if let cached = store.sessions.first(where: { $0.id == summary.id }) {
            selectedSession = cached
            isLoadingSelection = false
            return
        }
        isLoadingSelection = true
        // Reading the session is off-main, so a slower load for an earlier
        // click must not overwrite a later selection. The previous meeting
        // stays on screen until this one replaces it (see `detail`).
        Task {
            let loaded = await store.loadFullSession(id: summary.id)
            guard selectedID == summary.id else { return }
            selectedSession = loaded
            isLoadingSelection = false
        }
    }

    private func selectFirstIfNeeded() {
        guard selectedID == nil, !showsRecentlyDeleted, let first = filteredSummaries.first else { return }
        select(first)
    }

    private func moveSelection(_ offset: Int, proxy: ScrollViewProxy) {
        let items = groups.flatMap(\.items)
        guard offset != 0, !items.isEmpty else { return }
        let current = items.firstIndex(where: { $0.id == selectedID }) ?? -1
        let next = min(max(current + offset, 0), items.count - 1)
        guard next != current else { return }
        select(items[next])
        proxy.scrollTo(items[next].id)
    }

    /// Deleting is instant and undoable: the meeting goes to Recently Deleted
    /// for 30 days, so it no longer needs an "are you sure?" first.
    private func delete(_ id: UUID) {
        let items = groups.flatMap(\.items)
        let index = items.firstIndex(where: { $0.id == id })
        let summary = store.summaries.first(where: { $0.id == id })
        store.moveToRecentlyDeleted(id: id)
        undoable = summary
        undoDismissal?.cancel()
        undoDismissal = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            undoable = nil
        }
        guard selectedID == id else { return }
        selectedID = nil
        selectedSession = nil
        // Land on the neighbour, not back at the top of the list.
        let remaining = items.filter { $0.id != id }
        if let index, !remaining.isEmpty {
            select(remaining[min(index, remaining.count - 1)])
        }
    }

    private func restore(_ id: UUID) {
        undoDismissal?.cancel()
        undoable = nil
        store.restoreDeleted(id: id)
        if let summary = store.summaries.first(where: { $0.id == id }) {
            scope = .all
            selectedID = nil
            select(summary)
        }
    }

    private func accessibilityLabel(_ summary: SessionSummary) -> String {
        var parts = [summary.displayTitle, summary.date.formatted(date: .abbreviated, time: .shortened)]
        if let duration = HistoryFormat.duration(summary.durationSeconds) { parts.append(duration) }
        if summary.hasNotes { parts.append("notes ready") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Date grouping

struct HistoryDateGroup: Identifiable, Equatable {
    let id: String
    let title: String
    let items: [SessionSummary]

    /// Today, Yesterday, Previous 7 days, Previous 30 days, then by month.
    /// Expects `summaries` newest first.
    static func group(_ summaries: [SessionSummary], now: Date = Date(), calendar: Calendar = .current) -> [HistoryDateGroup] {
        let today = calendar.startOfDay(for: now)
        var order: [String] = []
        var titles: [String: String] = [:]
        var buckets: [String: [SessionSummary]] = [:]
        for summary in summaries {
            let day = calendar.startOfDay(for: summary.date)
            let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
            let key: String
            let title: String
            switch days {
            case ..<1: key = "today"; title = "Today"
            case 1: key = "yesterday"; title = "Yesterday"
            case 2..<7: key = "week"; title = "Previous 7 Days"
            case 7..<30: key = "month"; title = "Previous 30 Days"
            default:
                let parts = calendar.dateComponents([.year, .month], from: summary.date)
                key = "\(parts.year ?? 0)-\(parts.month ?? 0)"
                let sameYear = parts.year == calendar.component(.year, from: now)
                title = summary.date.formatted(sameYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
            }
            if buckets[key] == nil { order.append(key); titles[key] = title }
            buckets[key, default: []].append(summary)
        }
        return order.map { HistoryDateGroup(id: $0, title: titles[$0] ?? $0, items: buckets[$0] ?? []) }
    }
}

enum HistoryFormat {
    /// "Speaker · 4:12 — …the budget was approved…" for a transcript match,
    /// the bare snippet for a notes match.
    static func searchSnippet(_ hit: MeetingSearchHit) -> String {
        var prefix: [String] = []
        if let speaker = hit.speaker, !speaker.isEmpty { prefix.append(speaker) }
        if hit.field == .transcript, let offset = hit.offsetSeconds {
            let value = max(0, Int(offset))
            prefix.append(String(format: "%d:%02d", value / 60, value % 60))
        }
        return prefix.isEmpty ? hit.snippet : prefix.joined(separator: " · ") + " — " + hit.snippet
    }

    /// "14 min", "1 h 5 min", "Under 1 min"; nil when nothing was timed.
    static func duration(_ seconds: TimeInterval) -> String? {
        guard seconds > 0 else { return nil }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "Under 1 min" }
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    /// The profile only when it tells meetings apart ("Acme SWE" yes,
    /// "Default Profile" no).
    static func profile(_ name: String) -> String? {
        let clean = name.trimmingCharacters(in: .whitespaces)
        return clean.isEmpty || clean == "Default Profile" ? nil : clean
    }

    static func offset(_ date: Date, from start: Date?) -> String {
        let value = max(0, Int(date.timeIntervalSince(start ?? date)))
        return value >= 3600
            ? String(format: "%d:%02d:%02d", value / 3600, value % 3600 / 60, value % 60)
            : String(format: "%d:%02d", value / 60, value % 60)
    }
}

/// How each kind of meeting is drawn in the list and the detail header.
struct MeetingKindStyle {
    let label: String
    let icon: String
    let tint: Color

    /// One neutral tint for every kind: the icon and the label already say which
    /// it is, and an orange badge on an orange wash was hard to read.
    init(_ type: MeetingType?) {
        let quiet = Color.settingsSecondary
        label = (type ?? .interview).historyLabel
        switch type {
        case nil, .interview?: (icon, tint) = ("briefcase.fill", quiet)
        case .meeting?: (icon, tint) = ("person.3.fill", quiet)
        case .clientCall?: (icon, tint) = ("phone.fill", quiet)
        case .presentation?: (icon, tint) = ("person.wave.2.fill", quiet)
        case .casual?: (icon, tint) = ("bubble.left.and.bubble.right.fill", quiet)
        case .brainstorming?: (icon, tint) = ("lightbulb.fill", quiet)
        case .unknown?: (icon, tint) = ("waveform", quiet)
        }
    }
}

// MARK: - Sidebar pieces

private struct HistorySearchField: View {
    @Binding var text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.settingsSecondary)
            TextField("Search meetings", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .accessibilityLabel("Search meetings")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.settingsSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(PillChrome.fill(colorScheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(PillChrome.stroke(colorScheme), lineWidth: 0.6)
        }
    }
}

private struct HistoryScopeChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(isSelected ? Color.primary : .secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(isSelected ? Color.primary.opacity(0.14) : PillChrome.fill(colorScheme).opacity(0.6))
                )
                .overlay(
                    Capsule().strokeBorder(isSelected ? Color.primary.opacity(0.22) : Color.clear, lineWidth: 0.7)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct HistorySectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(Color.settingsSecondary)
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct HistoryRow: View {
    let summary: SessionSummary
    let isSelected: Bool
    /// Where the search matched, when it matched inside the meeting.
    var hit: MeetingSearchHit? = nil

    @State private var isHovering = false

    private var kind: MeetingKindStyle { MeetingKindStyle(summary.meetingType) }

    private var meta: String {
        // A topic title leaves the kind and company to this line; a title that is the kind
        // and company already says them.
        var parts = summary.hasTopicTitle ? [summary.contextLine] : []
        parts.append(summary.date.formatted(date: .omitted, time: .shortened))
        if let duration = HistoryFormat.duration(summary.durationSeconds) { parts.append(duration) }
        if let profile = HistoryFormat.profile(summary.profileName) { parts.append(profile) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(kind.tint.opacity(isSelected ? 0.22 : 0.12))
                Image(systemName: kind.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(kind.tint)
            }
            .frame(width: 30, height: 30)
            .help(kind.label)

            VStack(alignment: .leading, spacing: 4) {
                Text(summary.displayTitle)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(meta)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
                    .lineLimit(1)
                if let hit, hit.field != .title {
                    Text(HistoryFormat.searchSnippet(hit))
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .accessibilityLabel("Match: \(hit.snippet)")
                }
            }

            Spacer(minLength: 4)

            if summary.hasNotes {
                Image(systemName: "note.text")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.settingsSecondary)
                    .padding(.top, 2)
                    .help("Notes ready")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected
                      ? Color.primary.opacity(0.09)
                      : (isHovering ? Color.primary.opacity(0.05) : Color.clear))
        )
        .overlay(alignment: .leading) {
            Capsule()
                .fill(Color.brandOrange)
                .frame(width: 3)
                .padding(.vertical, 10)
                .opacity(isSelected ? 1 : 0)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(.easeOut(duration: 0.14), value: isSelected)
        .onHover { isHovering = $0 }
    }
}

struct HistoryEmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Color.settingsSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.pill)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
    }
}

// MARK: - Delayed spinner

/// A spinner for a wait with nothing else to show. It stays invisible for the
/// first moments, so a load that finishes quickly never flashes one.
private struct DelayedProgress: View {
    @State private var visible = false

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(350))
                withAnimation(.easeOut(duration: 0.2)) { visible = true }
            }
    }
}

// MARK: - MeetingDetailView

private struct MeetingDetailView: View {
    let session: InterviewSession
    let onDelete: () -> Void

    @ObservedObject private var store = SessionStore.shared
    @ObservedObject private var stt = STTService.shared
    @State private var tab: DetailTab
    @State private var copied: String?
    @State private var exportFailed = false
    @Namespace private var tabNamespace

    enum DetailTab: String, CaseIterable, Identifiable {
        case notes = "Notes"
        case transcript = "Transcript"
        case insights = "Insights"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .notes: "note.text"
            case .transcript: "text.alignleft"
            case .insights: "chart.bar.xaxis"
            }
        }
    }

    init(session: InterviewSession, onDelete: @escaping () -> Void) {
        self.session = session
        self.onDelete = onDelete
        // Notes first when they exist; they are what people come back for.
        let hasNotes = session.report?.recap?.hasContent == true
        _tab = State(initialValue: hasNotes || session.turns.isEmpty ? .notes : .transcript)
    }

    /// The store's copy, so notes created or speakers renamed here show at once.
    private var current: InterviewSession {
        store.sessions.first(where: { $0.id == session.id }) ?? session
    }

    private var kind: MeetingKindStyle { MeetingKindStyle(current.report?.meetingType) }

    private var tabs: [DetailTab] {
        current.report == nil ? [.notes, .transcript] : DetailTab.allCases
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            #if DEBUG
                // `meetingflow://debug/history-tab?to=notes|transcript|insights`
                .onReceive(NotificationCenter.default.publisher(for: .debugHistoryTab)) { note in
                    if let raw = note.object as? String, let next = DetailTab.allCases.first(where: { $0.rawValue.lowercased() == raw }) {
                        tab = next
                    }
                }
            #endif
            Divider().opacity(0.7)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Header

    /// Actions share the top line with the type and date, so the title and
    /// its facts get the full width of the pane.
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(kind.label, systemImage: kind.icon)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(kind.tint)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(kind.tint.opacity(0.12)))
                // The full date when the row has room, the short one when it does not:
                // a clipped "Sun, Nov 8 at 5:…" says nothing.
                ViewThatFits(in: .horizontal) {
                    dateText(current.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    dateText(current.date.formatted(.dateTime.month(.abbreviated).day()))
                    Color.clear.frame(width: 0, height: 0)
                }
                Spacer(minLength: 8)
                // Two ways back into a meeting, always with their words: when the pane is tight
                // it is the date that gives way, not the buttons.
                HStack(spacing: 8) { resumeButton(compact: false); startAgainButton(compact: false) }
            }

            Text(current.summary.displayTitle)
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            // The facts on the left, the quiet actions (copy, export, delete) as bare icons on
            // the right: they are used rarely and should not compete with Resume.
            HStack(alignment: .center, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { metaItems }
                    VStack(alignment: .leading, spacing: 4) { metaItems }
                }
                Spacer(minLength: 8)
                iconActions
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var metaItems: some View {
        if let duration = HistoryFormat.duration(current.summary.durationSeconds) {
            metaItem(duration, icon: "clock")
        }
        if current.summary.isInterview, current.totalQuestions > 0 {
            metaItem("\(current.totalQuestions) question\(current.totalQuestions == 1 ? "" : "s")", icon: "questionmark.bubble")
        }
        if let profile = HistoryFormat.profile(current.profileName) {
            metaItem(profile, icon: "person.text.rectangle")
        }
    }

    private func metaItem(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Color.settingsSecondary)
            .lineLimit(1)
            .fixedSize()
    }

    private func dateText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Color.settingsSecondary)
            .lineLimit(1)
            .fixedSize()
    }

    /// Continues this meeting: its transcript comes back and it is saved back into it. For a
    /// call that dropped.
    private func resumeButton(compact: Bool) -> some View {
        Button {
            MeetingResumeStarter.start(current)
        } label: {
            actionPill("Resume", icon: "play.fill", compact: compact)
        }
        .buttonStyle(HistoryPressStyle())
        .disabled(stt.isListening)
        .help(stt.isListening ? "A meeting is already running" : "Continue this meeting: its transcript comes back")
        .accessibilityLabel("Resume meeting")
    }

    /// A new meeting with the same kind and company and these notes as context: for the next
    /// call with the same client.
    private func startAgainButton(compact: Bool) -> some View {
        let title = MeetingResume.startAgainTitle(company: current.company)
        return Button {
            MeetingResumeStarter.startAgain(current)
        } label: {
            actionPill("Start Again", icon: "arrow.counterclockwise", compact: compact)
        }
        .buttonStyle(HistoryPressStyle())
        .disabled(stt.isListening)
        .help(stt.isListening ? "A meeting is already running" : "\(title): a new meeting with these notes as context")
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private func actionPill(_ title: String, icon: String, compact: Bool) -> some View {
        Group {
            if compact {
                Image(systemName: icon).frame(width: 18, height: 18)
            } else {
                Label(title, systemImage: icon).lineLimit(1).fixedSize()
            }
        }
        .font(PillChrome.buttonFont)
        .padding(.horizontal, compact ? PillChrome.verticalPadding : PillChrome.horizontalPadding)
        .padding(.vertical, PillChrome.verticalPadding)
        .modifier(PillSurface(circle: compact))
    }

    /// Copy, export and delete: icons only, on the facts line.
    private var iconActions: some View {
        HStack(spacing: 2) {
            Menu {
                Button("Copy Notes") { copy(current.report?.recap?.plainText, as: "Notes") }
                    .disabled(current.report?.recap?.hasContent != true)
                Button("Copy Transcript") { copy(transcriptText, as: "Transcript") }
                    .disabled(current.turns.isEmpty)
            } label: {
                Image(systemName: copied == nil ? "doc.on.doc" : "checkmark")
                    .modifier(HistoryIconSurface(tint: copied == nil ? nil : Color.statusSuccess))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(copied.map { "\($0) copied" } ?? "Copy notes or transcript")
            .accessibilityLabel("Copy")

            if let report = current.report {
                Button { export(report) } label: {
                    Image(systemName: exportFailed ? "exclamationmark.triangle" : "arrow.up.doc")
                        .modifier(HistoryIconSurface(tint: exportFailed ? Color.brandOrange : nil))
                }
                .buttonStyle(HistoryPressStyle())
                .help(exportFailed ? "PDF export failed" : "Export insights as PDF")
                .accessibilityLabel("Export insights as PDF")
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .modifier(HistoryIconSurface(destructive: true))
            }
            .buttonStyle(HistoryPressStyle())
            .help("Delete meeting (undo stays available for 30 days)")
            .accessibilityLabel("Delete meeting")
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 22) {
            ForEach(tabs) { option in
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = option }
                } label: {
                    VStack(spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: option.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(option.rawValue)
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                            if option == .notes, current.report?.recap?.hasContent == true {
                                Circle().fill(Color.brandOrange).frame(width: 5, height: 5)
                            }
                        }
                        .foregroundStyle(tab == option ? .primary : .secondary)
                        ZStack {
                            Capsule().fill(Color.clear).frame(height: 2)
                            if tab == option {
                                Capsule()
                                    .fill(Color.brandOrange)
                                    .frame(height: 2)
                                    .matchedGeometryEffect(id: "tab", in: tabNamespace)
                            }
                        }
                    }
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == option ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .notes:
            if let report = current.report {
                ScrollView {
                    ReportMeetingNotesView(report: report)
                        .frame(maxWidth: 760, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HistoryEmptyState(
                    icon: "note.text",
                    title: "No notes for this meeting",
                    message: "It was saved before notes existed. The full transcript is still here.",
                    actionTitle: current.turns.isEmpty ? nil : "Open transcript",
                    action: { tab = .transcript }
                )
            }
        case .transcript:
            SavedTranscriptView(session: current)
        case .insights:
            if let report = current.report {
                MeetingReportView(report: report, presentation: .embedded, showsNotes: false)
            }
        }
    }

    // MARK: Actions

    private var transcriptText: String {
        let start = current.turns.first?.timestamp
        return current.turns.map { turn in
            "[\(HistoryFormat.offset(turn.timestamp, from: start))] \(SavedTranscriptView.label(for: turn)): \(turn.text)"
        }.joined(separator: "\n")
    }

    private func copy(_ text: String?, as name: String) {
        guard let text, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation(.easeOut(duration: 0.15)) { copied = name }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation(.easeOut(duration: 0.15)) { copied = nil }
        }
    }

    private func export(_ report: MeetingReport) {
        if let url = MeetingReportService.shared.exportToPDF(report: report) {
            NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: url.deletingLastPathComponent().path)
        } else {
            exportFailed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exportFailed = false }
        }
    }
}

/// The neutral pill chrome for menu labels, which cannot take a ButtonStyle.
struct PillSurface: ViewModifier {
    var circle = false
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if circle {
            content
                .background(PillChrome.fill(colorScheme), in: Circle())
                .overlay { Circle().stroke(PillChrome.stroke(colorScheme), lineWidth: 0.8) }
                .contentShape(Circle())
        } else {
            content
                .background(PillChrome.fill(colorScheme), in: Capsule())
                .overlay { Capsule().stroke(PillChrome.stroke(colorScheme), lineWidth: 0.8) }
                .contentShape(Capsule())
        }
    }
}

// MARK: - SavedTranscriptView

/// The saved conversation as a readable document: a time gutter, the speaker
/// named once per run of turns, and AI answers set apart (or hidden) so what
/// was actually said reads first.
private struct SavedTranscriptView: View {
    let session: InterviewSession

    @AppStorage("history.transcript.showAIAnswers") private var showAIAnswers = true
    @State private var query = ""
    @State private var editingSpeaker: ConversationTurn?

    static func label(for turn: ConversationTurn) -> String {
        if turn.speaker == .ai { return "AI answer" }
        if turn.speakerIdentityID != nil || turn.speakerName != nil { return turn.displaySpeaker }
        if turn.speaker == .interviewer { return "Speaker" }
        return turn.transcriptSource == .microphoneOnly ? "Mic (unattributed)" : "You"
    }

    private static func color(for turn: ConversationTurn) -> Color {
        switch turn.speaker {
        case .ai: .brandOrangeSoft
        case .interviewer: .statusInfo
        default: turn.transcriptSource == .microphoneOnly ? .statusWarning : .statusSuccess
        }
    }

    private var start: Date? { session.turns.first?.timestamp }

    /// Without back-to-back repeats: an answer recorded twice (a retry, a
    /// regenerated copy) used to show as two identical blocks.
    private var turns: [ConversationTurn] {
        var result: [ConversationTurn] = []
        for turn in session.turns {
            if !showAIAnswers && turn.speaker == .ai { continue }
            if let last = result.last, last.speaker == turn.speaker,
               last.speakerIdentityID == turn.speakerIdentityID, last.speakerName == turn.speakerName,
               last.text.trimmingCharacters(in: .whitespacesAndNewlines) == turn.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                continue
            }
            result.append(turn)
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? result : result.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        if session.turns.isEmpty {
            HistoryEmptyState(
                icon: "text.bubble",
                title: "No transcript captured",
                message: "This meeting has no saved speech."
            )
        } else {
            VStack(spacing: 0) {
                toolbar
                Divider().opacity(0.5)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let visible = turns
                        if visible.isEmpty {
                            Text("No line contains “\(query)”.")
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(Color.settingsSecondary)
                                .padding(.top, 24)
                        }
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, turn in
                            let previous = index > 0 ? visible[index - 1] : nil
                            let newSpeaker = previous.map { Self.label(for: $0) != Self.label(for: turn) } ?? true
                            row(turn, showsSpeaker: newSpeaker)
                                .padding(.top, newSpeaker && index > 0 ? 16 : 6)
                        }
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .sheet(item: $editingSpeaker) { turn in
                SavedSpeakerEditor(turn: turn) { name, allVoice in
                    SessionStore.shared.nameSpeaker(sessionID: session.id, turnID: turn.id, name: name, allMatchingVoice: allVoice)
                    editingSpeaker = nil
                }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
                TextField("Find in transcript", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .frame(maxWidth: 220)
            }
            Spacer(minLength: 8)
            Toggle(isOn: $showAIAnswers) {
                Text("Show AI answers")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(Color.brandOrange)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 9)
    }

    private func row(_ turn: ConversationTurn, showsSpeaker: Bool) -> some View {
        let isAI = turn.speaker == .ai
        let color = Self.color(for: turn)
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(HistoryFormat.offset(turn.timestamp, from: start))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 44, alignment: .trailing)

            VStack(alignment: .leading, spacing: 4) {
                if showsSpeaker {
                    HStack(spacing: 6) {
                        Text(Self.label(for: turn))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(color)
                        if !isAI {
                            Button { editingSpeaker = turn } label: {
                                Image(systemName: "pencil")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .help("Name or correct this speaker")
                            .accessibilityLabel("Name or correct \(Self.label(for: turn))")
                        }
                        if turn.speaker == .interviewer && turn.questionCategory != .unknown {
                            CategoryBadge(category: turn.questionCategory)
                        }
                    }
                }
                Text(verbatim: isAI ? MarkdownText.strip(turn.text) : turn.text)
                    .font(.system(size: 13.5, weight: .regular, design: .rounded))
                    .foregroundStyle(isAI ? Color.secondary : Color.primary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, isAI ? 10 : 0)
                    .overlay(alignment: .leading) {
                        if isAI {
                            Capsule().fill(Color.brandOrange.opacity(0.45)).frame(width: 2)
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum MarkdownText {
    /// Headings, emphasis and inline code markers removed, for plain reading.
    static func strip(_ text: String) -> String {
        var t = text
        t = t.replacingOccurrences(of: #"(?m)^#{1,6} +"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*(.+?)\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"__(.+?)__"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<![\p{L}\p{N}])_(.+?)_(?![\p{L}\p{N}])"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"`(.+?)`"#, with: "$1", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct SavedSpeakerEditor: View {
    let turn: ConversationTurn
    let save: (String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var allVoice = true
    init(turn: ConversationTurn, save: @escaping (String, Bool) -> Void) {
        self.turn = turn; self.save = save; _name = State(initialValue: turn.speakerName ?? "")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Speaker label").font(.headline)
            TextField("Name (blank resets label)", text: $name).textFieldStyle(.roundedBorder)
            if turn.speakerIdentityID != nil { Toggle("Apply to this detected voice", isOn: $allVoice) }
            Text("Voice labels can be wrong. This corrects labels only; original words and action owners stay unchanged.")
                .font(.caption).foregroundStyle(Color.settingsSecondary)
            HStack { Button("Cancel") { dismiss() }; Spacer(); Button("Save label") { save(name, allVoice) }.keyboardShortcut(.defaultAction) }
        }.padding(20).frame(width: 380)
    }
}

#if DEBUG
extension Notification.Name {
    static let debugHistorySelect = Notification.Name("MeetingFlow.debugHistorySelect")
    static let debugHistoryTab = Notification.Name("MeetingFlow.debugHistoryTab")
    static let debugHistoryDelete = Notification.Name("MeetingFlow.debugHistoryDelete")
    static let debugHistoryTrash = Notification.Name("MeetingFlow.debugHistoryTrash")
}
#endif


/// Press feedback for the history header's controls: a small scale, quick on the way in and
/// out, so the button is felt to hear the click.
private struct HistoryPressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(isEnabled && configuration.isPressed ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A bare icon that shows its button on hover: no resting chrome, so three of them in a row
/// stay quiet, and the pointer still finds the target.
private struct HistoryIconSurface: ViewModifier {
    var destructive = false
    var tint: Color?
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(tint ?? (isHovered ? (destructive ? Color.statusDanger : Color.primary) : Color.settingsSecondary))
            .frame(width: 28, height: 28)
            .background(Circle().fill(Color.primary.opacity(isHovered ? (destructive ? 0.06 : 0.09) : 0)))
            .contentShape(Circle())
            .onHover { isHovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
    }
}
