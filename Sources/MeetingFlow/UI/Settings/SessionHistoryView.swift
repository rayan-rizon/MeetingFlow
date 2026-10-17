import SwiftUI

// MARK: - SessionHistoryView

struct SessionHistoryView: View {
    @ObservedObject private var store = SessionStore.shared
    @State private var selectedSession: InterviewSession?

    /// The selection the user most recently made. Loading is asynchronous now,
    /// so a slow read for an earlier click must not overwrite a later one.
    @State private var pendingSelectionID: UUID?
    @State private var searchQuery = ""
    @State private var isCompact = false
    @State private var filter: HistoryFilter = .all
    @Environment(\.colorScheme) private var colorScheme

    private enum HistoryFilter: String, CaseIterable, Identifiable {
        case all = "All sessions"
        case withReports = "With reports"
        case transcripts = "With transcripts"

        var id: String { rawValue }
    }

    private var filteredSummaries: [SessionSummary] {
        store.summaries.filter { summary in
            let matchesFilter: Bool
            switch filter {
            case .all:
                matchesFilter = true
            case .withReports:
                matchesFilter = summary.hasReport
            case .transcripts:
                matchesFilter = summary.turnCount > 0
            }

            let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesQuery = query.isEmpty
                || summary.displayTitle.localizedCaseInsensitiveContains(query)
                || summary.profileName.localizedCaseInsensitiveContains(query)
            return matchesFilter && matchesQuery
        }
    }

    private var reportCount: Int {
        store.summaries.filter(\.hasReport).count
    }

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var noMatchTitle: String {
        trimmedQuery.isEmpty ? "No meetings in this view" : "No meetings match “\(trimmedQuery)”"
    }

    private var noMatchMessage: String {
        if trimmedQuery.isEmpty { return "Nothing is \(filter.rawValue.lowercased())." }
        return filter == .all
            ? "Search looks at each meeting's first question and profile name."
            : "Search looks in \(filter.rawValue.lowercased()) only."
    }

    private var historyCountLine: String {
        let meetings = store.summaries.count
        let meetingWord = meetings == 1 ? "meeting" : "meetings"
        let reportWord = reportCount == 1 ? "report" : "reports"
        return "\(meetings) \(meetingWord) · \(reportCount) \(reportWord) ready"
    }

    var body: some View {
        VStack(spacing: 0) {
            historyToolbar

            if store.summaries.isEmpty {
                HistoryEmptyState(
                    icon: "clock.badge.xmark",
                    title: "No meetings saved yet",
                    message: "Completed meetings will appear here with their transcript and report."
                )
            } else if filteredSummaries.isEmpty {
                // Says what was searched and offers the way back, instead of a
                // filter glyph that read as a second filter control.
                HistoryEmptyState(
                    icon: "magnifyingglass",
                    title: noMatchTitle,
                    message: noMatchMessage,
                    actionTitle: "Show all meetings",
                    action: {
                        withAnimation(.easeOut(duration: 0.18)) {
                            searchQuery = ""
                            filter = .all
                        }
                    }
                )
                .transition(.opacity)
            } else {
                let layout = isCompact
                    ? AnyLayout(VStackLayout(spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 0))
                layout {
                    sessionList
                    Divider()
                    selectedSessionDetail
                }
            }
        }
        .background(Color.settingsInset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onGeometryChange(for: Bool.self) { $0.size.width < 700 } action: { isCompact = $0 }
        .task {
            store.loadSessions()
            selectFirstSessionIfNeeded()
        }
        .onChange(of: store.summaries) {
            selectFirstSessionIfNeeded()
        }
    }

    @ViewBuilder
    private var selectedSessionDetail: some View {
        if let session = selectedSession {
            SessionDetailView(session: session) { id in
                store.deleteSession(id: id)
                if selectedSession?.id == id {
                    selectedSession = nil
                }
            }
            .id(session.id)
        } else {
            HistoryEmptyState(
                icon: "text.bubble",
                title: "Choose a meeting",
                message: "Select a session to open its transcript and report."
            )
        }
    }

    private var historyToolbar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.brandOrange)
                    Text("Meeting history")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                }

                Text(historyCountLine)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Search meetings", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .frame(width: 126)
                        .accessibilityLabel("Search meetings")
                    if !searchQuery.isEmpty {
                        Button { searchQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.settingsStroke.opacity(0.7), lineWidth: 0.6)
                }

                Menu {
                    ForEach(HistoryFilter.allCases) { option in
                        Button {
                            filter = option
                        } label: {
                            Label(option.rawValue, systemImage: filter == option ? "checkmark" : "")
                        }
                    }
                } label: {
                    // One control: the glyph plus the active filter name. The
                    // borderless menu's own chevron used to sit apart at the
                    // far edge and read as a second, separate filter.
                    HStack(spacing: 5) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 11, weight: .semibold))
                        Text(filter == .all ? "All" : (filter == .withReports ? "Reports" : "Transcripts"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(filter == .all ? Color.secondary : Color.brandOrange)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.settingsStroke.opacity(0.7), lineWidth: 0.6)
                    }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .fixedSize()
                .help("Filter meeting history")
                .accessibilityLabel("Filter meeting history")
                .accessibilityValue(filter.rawValue)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Color.settingsSurface.opacity(0.72))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var sessionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("RECENT SESSIONS")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .tracking(1.0)
                Spacer()
                Text("\(filteredSummaries.count)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(filteredSummaries) { summary in
                        Button {
                            select(summary)
                        } label: {
                            SessionRow(
                                summary: summary,
                                isSelected: selectedSession?.id == summary.id
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(sessionAccessibilityLabel(summary))
                        .accessibilityAddTraits(selectedSession?.id == summary.id ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 9)
                .padding(.bottom, 12)
            }
        }
        // Keep the archive rail intentionally compact. The transcript is the
        // primary reading surface and should take the majority of the split
        // view at both the default and enlarged settings-window sizes.
        .frame(width: isCompact ? nil : 210)
        .frame(maxWidth: isCompact ? .infinity : nil)
        .frame(height: isCompact ? 160 : nil)
        .frame(maxHeight: isCompact ? nil : .infinity)
        .layoutPriority(-1)
        .background(Color.settingsSurface.opacity(0.44))
    }

    private func select(_ summary: SessionSummary) {
        // Reading the session is off-main now, so this hands back on a later
        // tick. Guard against a slower load for an earlier click overwriting a
        // later selection the user has already made.
        pendingSelectionID = summary.id
        Task {
            let loaded = await store.loadFullSession(id: summary.id)
            guard pendingSelectionID == summary.id else { return }
            selectedSession = loaded
        }
    }

    private func selectFirstSessionIfNeeded() {
        guard selectedSession == nil, let first = filteredSummaries.first else { return }
        select(first)
    }

    private func sessionAccessibilityLabel(_ summary: SessionSummary) -> String {
        let transcript = summary.turnCount == 0 ? "no transcript" : "\(summary.turnCount) turns"
        let report = summary.hasReport ? "report ready" : "no report"
        return "\(summary.profileName), \(summary.date.formatted(date: .abbreviated, time: .shortened)), \(summary.questionCount) questions, \(transcript), \(report)"
    }
}

private struct HistoryEmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            Text(message)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.pill)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}

private struct SessionRow: View {
    let summary: SessionSummary
    let isSelected: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(summary.displayTitle)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(2)
                    .help(summary.displayTitle)

                Spacer(minLength: 4)

                if summary.hasReport {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.brandOrangeSoft : Color.statusInfo)
                        .help("Report available")
                }
            }

            HStack(spacing: 7) {
                Text(rowSubtitle)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                Label("\(summary.questionCount)", systemImage: "questionmark.bubble")
                Label("\(summary.turnCount)", systemImage: "text.bubble")
            }
            .font(.system(size: 9, weight: .medium, design: .rounded))
            .foregroundStyle(isSelected ? .secondary : .tertiary)
            .lineLimit(1)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected
                      ? Color.statusInfo.opacity(colorScheme == .dark ? 0.18 : 0.12)
                      : (isHovering ? Color.primary.opacity(0.06) : Color.clear))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(isSelected ? Color.statusInfo : Color.clear)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                }
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeInOut(duration: 0.16), value: isSelected)
        .onHover { isHovering = $0 }
    }

    /// Date, then the profile when it says something ("Acme SWE" yes,
    /// "Default Profile" no).
    private var rowSubtitle: String {
        let date = summary.date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        let profile = summary.profileName.trimmingCharacters(in: .whitespaces)
        guard !profile.isEmpty, profile != "Default Profile" else { return date }
        return "\(date) · \(profile)"
    }
}

private struct SessionDetailView: View {
    let session: InterviewSession
    let onDelete: (UUID) -> Void
    @State private var selectedTab: DetailTab = .transcript
    @State private var editedTurns: [ConversationTurn]?
    @State private var editingSpeaker: ConversationTurn?

    enum DetailTab: String, CaseIterable {
        case transcript = "Transcript"
        case report = "Report"
    }

    private var detailSubtitle: String {
        let date = session.date.formatted(date: .abbreviated, time: .shortened)
        let profile = session.profileName.trimmingCharacters(in: .whitespaces)
        guard !profile.isEmpty, profile != "Default Profile" else { return date }
        return "\(date) · \(profile)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.brandOrange.opacity(0.12))
                    Image(systemName: "text.bubble.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.brandOrange)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 4) {
                    Text(session.summary.displayTitle)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .help(session.summary.displayTitle)
                    Text(detailSubtitle)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                DeleteButton {
                    onDelete(session.id)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 13)
            .background(Color.settingsSurface.opacity(0.75))

            HStack(spacing: 0) {
                detailMetric(value: session.date.formatted(date: .omitted, time: .shortened), label: "Started", icon: "clock")
                detailMetric(value: "\(session.turns.count)", label: "Turns", icon: "text.bubble")
                detailMetric(value: "\(session.totalQuestions)", label: "Questions", icon: "questionmark.bubble")
                detailMetric(value: session.report == nil ? "Not ready" : "Ready", label: "Report", icon: session.report == nil ? "doc" : "doc.text.fill")
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 15)
            .background(Color.settingsSurface.opacity(0.75))

            // Tabs
            HStack(spacing: 0) {
                ForEach(DetailTab.allCases, id: \.self) { tab in
                    let isDisabled = tab == .report && session.report == nil
                    Button {
                        if !isDisabled {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                selectedTab = tab
                            }
                        }
                    } label: {
                        VStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: tab == .transcript ? "text.bubble" : "chart.bar.doc.horizontal.fill")
                                    .font(.system(size: 11, weight: .medium))
                                Text(tab == .transcript ? "Transcript" : "Report")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selectedTab == tab ? .primary : (isDisabled ? .quaternary : .secondary))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)

                            Rectangle()
                                .fill(selectedTab == tab ? Color.statusInfo : Color.clear)
                                .frame(height: 2)
                        }
                        // The whole tab is the target, not just its glyphs: a
                        // plain button only hit-tests what it draws, so the
                        // empty half of each tab ignored clicks.
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isDisabled)
                    .accessibilityLabel(tab.rawValue)
                    .accessibilityValue(selectedTab == tab ? "Selected" : (isDisabled ? "Unavailable" : "Available"))
                    .accessibilityHint(isDisabled ? "No report is available for this session" : "Shows the session \(tab.rawValue.lowercased())")
                    .help(isDisabled ? "No report available for this session" : "")
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .background(Color.settingsSurface.opacity(0.55))

            Divider()

            // Content
            Group {
                switch selectedTab {
                case .transcript:
                    transcriptContent
                case .report:
                    reportContent
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(NSColor.textBackgroundColor))
    }

    // MARK: - Markdown Stripping

    private func stripMarkdown(_ text: String) -> String {
        var t = text
        // Remove heading markers (## Title -> Title)
        t = t.replacingOccurrences(of: #"(?m)^#{1,6} +"#, with: "", options: .regularExpression)
        // Remove bold/italic markers (**word** -> word, *word* -> word)
        t = t.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\*(.+?)\*"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"__(.+?)__"#, with: "$1", options: .regularExpression)
        t = t.replacingOccurrences(of: #"_(.+?)_"#, with: "$1", options: .regularExpression)
        // Remove inline code
        t = t.replacingOccurrences(of: #"`(.+?)`"#, with: "$1", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Transcript Tab

    private var transcriptContent: some View {
        Group {
            if session.turns.isEmpty {
                HistoryEmptyState(
                    icon: "text.bubble",
                    title: "No transcript captured",
                    message: "This meeting did not contain a saved spoken exchange."
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        transcriptLegend

                        ForEach(Array(visibleTurns.enumerated()), id: \.element.id) { index, turn in
                    let isInterviewer = turn.speaker == .interviewer
                    let isAI = turn.speaker == .ai
                    let isUnattributed = turn.transcriptSource == .microphoneOnly
                    let isLeft = isInterviewer || isAI || isUnattributed
                    // Same names as the live overlay: "Speaker", "You", "AI answer".
                    let roleLabel = isAI ? "AI ANSWER" : (turn.speakerIdentityID != nil || turn.speakerName != nil ? turn.displaySpeaker : (isInterviewer ? "SPEAKER" : (isUnattributed ? "MIC · UNATTRIBUTED" : "YOU")))
                    let roleColor = isAI ? Color.brandOrangeSoft : (isInterviewer ? Color.statusInfo : (isUnattributed ? Color.brandOrange : Color.statusSuccess))
                    let previousTurn = index > 0 ? visibleTurns[index - 1] : nil
                    let shouldShowTimestamp = previousTurn.map {
                        !Calendar.current.isDate(turn.timestamp, equalTo: $0.timestamp, toGranularity: .minute)
                    } ?? true

                    HStack(alignment: .top, spacing: 10) {
                        if !isLeft { Spacer(minLength: 40) }

                        VStack(alignment: isLeft ? .leading : .trailing, spacing: 4) {
                            HStack(spacing: 4) {
                                Image(systemName: isAI ? "brain.fill" : (isInterviewer ? "person.fill" : "waveform"))
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(roleColor)
                                Text(roleLabel)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(roleColor)

                                if !isAI {
                                    Button { editingSpeaker = turn } label: { Image(systemName: "person.crop.circle.badge.pencil") }
                                        .buttonStyle(.plain).help("Name or correct this speaker")
                                        .accessibilityLabel("Name or correct \(turn.displaySpeaker)")
                                }
                                if isInterviewer && turn.questionCategory != .unknown {
                                    CategoryBadge(category: turn.questionCategory)
                                }
                            }

                            let bubbleFill: Color = roleColor.opacity(0.08)
                            let bubbleStroke: Color = roleColor.opacity(0.18)
                            let displayText: String = isAI ? stripMarkdown(turn.text) : turn.text
                            Text(verbatim: displayText)
                                .font(.system(size: 13, weight: .regular, design: .rounded))
                                .foregroundStyle(.primary)
                                .lineSpacing(2)
                                .textSelection(.enabled)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 12)
                                        .fill(bubbleFill)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .strokeBorder(bubbleStroke, lineWidth: 0.5)
                                        )
                                )

                            if shouldShowTimestamp {
                                Text(turn.timestamp, style: .time)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.quaternary)
                            }
                        }
                        .frame(maxWidth: 500, alignment: isLeft ? .leading : .trailing)

                        if isLeft { Spacer(minLength: 40) }
                    }
                        }
                    }
                    .padding(18)
                }
            }
        }
        .sheet(item: $editingSpeaker) { turn in
            SavedSpeakerEditor(turn: turn) { name, allVoice in
                editedTurns = SessionStore.shared.nameSpeaker(sessionID: session.id, turnID: turn.id, name: name, allMatchingVoice: allVoice)
                editingSpeaker = nil
            }
        }
        .onChange(of: session.id) { _, _ in editedTurns = nil; editingSpeaker = nil }
    }

    /// The saved turns without back-to-back repeats: an answer that was
    /// recorded twice (a retry, a regenerated copy) showed as two identical
    /// bubbles.
    private var visibleTurns: [ConversationTurn] {
        var result: [ConversationTurn] = []
        for turn in editedTurns ?? session.turns {
            if let last = result.last, last.speaker == turn.speaker,
               last.speakerIdentityID == turn.speakerIdentityID, last.speakerName == turn.speakerName,
               last.text.trimmingCharacters(in: .whitespacesAndNewlines)
                   == turn.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                continue
            }
            result.append(turn)
        }
        return result
    }

    private var transcriptLegend: some View {
        HStack(spacing: 12) {
            transcriptLegendItem("You", color: .statusSuccess)
            transcriptLegendItem("Speaker", color: .statusInfo)
            transcriptLegendItem("AI answer", color: .brandOrangeSoft)
            Spacer(minLength: 0)
            Text("Select text to copy")
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 3)
    }

    private func transcriptLegendItem(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }

    private func detailMetric(value: String, label: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.brandOrange.opacity(0.8))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(label)
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Report Tab

    @ViewBuilder
    private var reportContent: some View {
        if let report = session.report {
            MeetingReportView(report: report, presentation: .embedded)
        } else {
            HistoryEmptyState(
                icon: "doc.text.magnifyingglass",
                title: "No report available",
                message: "A report will appear here after the meeting is processed."
            )
        }
    }
}

// MARK: - DeleteButton

private struct DeleteButton: View {
    let action: () -> Void
    @State private var isHovering = false
    @State private var showConfirmation = false
    
    var body: some View {
        Button {
            showConfirmation = true
        } label: {
            ZStack {
                Circle()
                    .fill(isHovering ? Color.statusDanger.opacity(0.15) : Color.clear)
                    .frame(width: 34, height: 34)
                
                Image(systemName: isHovering ? "trash.fill" : "trash")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isHovering ? .statusDanger : .secondary)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Delete Session")
        .confirmationDialog(
            "Delete this session?",
            isPresented: $showConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                action()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently remove the transcript and summary for this interview.")
        }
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
                .font(.caption).foregroundStyle(.secondary)
            HStack { Button("Cancel") { dismiss() }; Spacer(); Button("Save label") { save(name, allVoice) } }
        }.padding(20).frame(width: 380)
    }
}
