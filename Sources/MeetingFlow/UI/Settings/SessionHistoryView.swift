import SwiftUI

// MARK: - SessionHistoryView

struct SessionHistoryView: View {
    @ObservedObject private var store = SessionStore.shared
    @State private var selectedSession: InterviewSession?

    /// The selection the user most recently made. Loading is asynchronous now,
    /// so a slow read for an earlier click must not overwrite a later one.
    @State private var pendingSelectionID: UUID?
    @State private var searchQuery = ""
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
            let matchesQuery = query.isEmpty || summary.profileName.localizedCaseInsensitiveContains(query)
            return matchesFilter && matchesQuery
        }
    }

    private var reportCount: Int {
        store.summaries.filter(\.hasReport).count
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
                HistoryEmptyState(
                    icon: "line.3.horizontal.decrease.circle",
                    title: "No sessions match",
                    message: "Try a different profile name or clear the current filter."
                )
            } else {
                HStack(spacing: 0) {
                    sessionList

                    Divider()

                    if let session = selectedSession {
                        SessionDetailView(session: session) { id in
                            store.deleteSession(id: id)
                            if selectedSession?.id == id {
                                selectedSession = nil
                            }
                        }
                    } else {
                        HistoryEmptyState(
                            icon: "text.bubble",
                            title: "Choose a meeting",
                            message: "Select a session to open its transcript and report."
                        )
                    }
                }
            }
        }
        .background(Color.settingsInset)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.settingsStroke.opacity(0.8), lineWidth: 0.8)
        }
        .task {
            store.loadSessions()
            selectFirstSessionIfNeeded()
        }
        .onChange(of: store.summaries) {
            selectFirstSessionIfNeeded()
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

                Text("\(store.summaries.count) sessions · \(reportCount) reports ready")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Search profiles", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .frame(width: 126)
                        .accessibilityLabel("Search meeting profiles")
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
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(filter == .all ? .secondary : Color.brandOrange)
                        .frame(width: 30, height: 30)
                }
                .menuStyle(.borderlessButton)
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
        .frame(width: 270)
        .frame(maxHeight: .infinity)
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

    var body: some View {
        VStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.brandOrange.opacity(0.78))
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            Text(message)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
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
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.date, format: .dateTime.month(.abbreviated).day())
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(summary.date, format: .dateTime.hour().minute())
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(isSelected ? .secondary : .tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 58, alignment: .leading)

            VStack(alignment: .leading, spacing: 5) {
                Text(summary.profileName)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .lineLimit(1)

                HStack(spacing: 7) {
                    Label("\(summary.questionCount) Q", systemImage: "questionmark.bubble")
                    Label(summary.turnCount == 0 ? "No transcript" : "\(summary.turnCount) turns", systemImage: "text.bubble")
                }
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(isSelected ? .secondary : .tertiary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 5) {
                if summary.hasReport {
                    Image(systemName: "chart.bar.doc.horizontal.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.brandOrangeSoft : Color.statusInfo)
                        .help("Report available")
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isSelected ? .secondary : .quaternary)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected
                      ? Color.statusInfo.opacity(colorScheme == .dark ? 0.18 : 0.12)
                      : (isHovering ? Color.primary.opacity(0.06) : Color.clear))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(isSelected ? Color.statusInfo : Color.clear)
                        .frame(width: 3)
                        .padding(.vertical, 9)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.statusInfo.opacity(0.28) : Color.clear, lineWidth: 0.8)
                }
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeInOut(duration: 0.16), value: isSelected)
        .onHover { isHovering = $0 }
    }
}

private struct SessionDetailView: View {
    let session: InterviewSession
    let onDelete: (UUID) -> Void
    @Environment(\.colorScheme) var colorScheme
    @State private var selectedTab: DetailTab = .transcript
    @State private var pdfExported = false

    enum DetailTab: String, CaseIterable {
        case transcript = "Transcript"
        case report = "Report"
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
                    Text(session.profileName)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(session.date.formatted(date: .abbreviated, time: .omitted))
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

                        ForEach(Array(session.turns.enumerated()), id: \.element.id) { index, turn in
                    let isInterviewer = turn.speaker == .interviewer
                    let isAI = turn.speaker == .ai
                    let isUnattributed = turn.transcriptSource == .microphoneOnly
                    let isLeft = isInterviewer || isAI || isUnattributed
                    let roleLabel = isAI ? "AI ASSISTANT" : (isInterviewer ? "INTERVIEWER" : (isUnattributed ? "MIC · UNATTRIBUTED" : "YOU"))
                    let roleColor = isAI ? Color.brandOrangeSoft : (isInterviewer ? Color.statusInfo : (isUnattributed ? Color.brandOrange : Color.statusSuccess))
                    let previousTurn = index > 0 ? session.turns[index - 1] : nil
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
    }

    private var transcriptLegend: some View {
        HStack(spacing: 12) {
            transcriptLegendItem("You", color: .statusSuccess)
            transcriptLegendItem("Interviewer", color: .statusInfo)
            transcriptLegendItem("AI assist", color: .brandOrangeSoft)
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
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Stats
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                        historyStatCard(value: report.formattedDuration, label: "Duration", color: .statusInfo)
                        historyStatCard(value: "\(report.interviewerQuestions)", label: "Questions", color: .brandOrange)
                        historyStatCard(
                            value: report.candidateWordTotal + report.speakerWordTotal > 0
                                ? "\(Int((report.candidateTalkRatio * 100).rounded()))%"
                                : "—",
                            label: "You spoke",
                            color: .statusSuccess
                        )
                        historyStatCard(
                            value: report.candidateWordsPerMinute > 0 ? "\(report.candidateWordsPerMinute)" : "—",
                            label: report.paceAssessment.map { "\($0.label) pace" } ?? "Words/min",
                            color: report.paceAssessment?.isIdeal == true ? .statusSuccess : .brandOrange
                        )
                    }

                    if !report.questionsAsked.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("QUESTIONS AND ANSWER COVERAGE")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .tracking(1.0)

                            ForEach(Array(report.questionsAsked.enumerated()), id: \.element.id) { index, question in
                                let answerWords = question.answerWordCount ?? 0
                                let aiAnswerWords = question.aiAnswerWordCount ?? 0
                                let answerCoverage = answerWords > 0
                                    ? "\(answerWords)-word answer captured"
                                    : (aiAnswerWords > 0
                                        ? "\(aiAnswerWords)-word AI assist captured"
                                        : "No answer captured")
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(index + 1)")
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18, alignment: .trailing)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(question.text)
                                            .font(.system(size: 12, weight: .medium, design: .rounded))
                                            .textSelection(.enabled)
                                        Text(answerCoverage)
                                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                                            .foregroundStyle(answerWords > 0
                                                ? Color.secondary
                                                : (aiAnswerWords > 0 ? Color.statusInfo : Color.brandOrange))
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025))
                                )
                            }
                        }
                    }

                    // Categories
                    if !report.categoryBreakdown.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("QUESTION BREAKDOWN")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .tracking(1.0)

                            ForEach(report.sortedCategories, id: \.rawValue) { entry in
                                HStack(spacing: 8) {
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(Color.primary.opacity(0.05))
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(Color.statusInfo.opacity(0.5))
                                                .frame(width: geo.size.width * report.categoryFraction(count: entry.count))
                                        }
                                    }
                                    .frame(height: 8)

                                    Text("\(entry.displayName) (\(entry.count))")
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 140, alignment: .trailing)
                                }
                            }
                        }
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
                        )
                    }

                    // AI Insights
                    if let insights = report.aiInsights, !insights.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "brain.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.brandOrangeSoft)
                                Text("AI INSIGHTS")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .tracking(1.0)
                            }

                            let bullets = insights.components(separatedBy: "\n")
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty }

                            ForEach(Array(bullets.enumerated()), id: \.offset) { _, bullet in
                                let cleanBullet = stripMarkdown(
                                    bullet.hasPrefix("•") ? String(bullet.dropFirst()).trimmingCharacters(in: .whitespaces) : bullet
                                )
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(Color.brandOrangeSoft.opacity(0.6))
                                        .frame(width: 5, height: 5)
                                        .padding(.top, 5)
                                    Text(verbatim: cleanBullet)
                                        .font(.system(size: 12, weight: .regular, design: .rounded))
                                        .foregroundStyle(.primary.opacity(0.85))
                                        .lineSpacing(3)
                                }
                            }
                        }
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.brandOrangeSoft.opacity(colorScheme == .dark ? 0.06 : 0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(Color.brandOrangeSoft.opacity(0.12), lineWidth: 0.5)
                        )
                    }

                    // Performance
                    VStack(alignment: .leading, spacing: 8) {
                        Text("SYSTEM USAGE")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .tracking(1.0)

                        HStack(spacing: 20) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(report.avgResponseLatencyMs)ms")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                Text("Avg AI response")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(report.totalInputTokens + report.totalOutputTokens)")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                Text("Tokens")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("$\(String(format: "%.4f", report.estimatedCost))")
                                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                Text("Provider cost")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
                    )

                    // Export
                    HStack {
                        Spacer()
                        Button {
                            if let url = MeetingReportService.shared.exportToPDF(report: report) {
                                NSWorkspace.shared.selectFile(
                                    url.path,
                                    inFileViewerRootedAtPath: url.deletingLastPathComponent().path
                                )
                                withAnimation(.easeInOut(duration: 0.2)) { pdfExported = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                                    withAnimation { pdfExported = false }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: pdfExported ? "checkmark.circle.fill" : "arrow.up.doc.fill")
                                    .font(.system(size: 11))
                                Text(pdfExported ? "Saved to Downloads" : "Export PDF")
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Capsule().fill(pdfExported ? Color.statusSuccess : Color.statusInfo)
                            )
                            .foregroundColor(.white)
                        }
                        .buttonStyle(.plain)
                        .animation(.easeInOut(duration: 0.2), value: pdfExported)
                    }
                }
                .padding(20)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 36))
                    .foregroundStyle(.tertiary)
                Text("No report available for this session.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func historyStatCard(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .tracking(0.6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(color.opacity(colorScheme == .dark ? 0.08 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(color.opacity(0.15), lineWidth: 0.5)
        )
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
