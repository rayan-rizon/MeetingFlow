import SwiftUI

// MARK: - SessionHistoryView

struct SessionHistoryView: View {
    @ObservedObject private var store = SessionStore.shared
    @State private var selectedSession: InterviewSession?

    var body: some View {
        Group {
            // Use summaries (always populated from the index) for the empty check and list.
            // Full session data is loaded on demand when a row is tapped.
            if store.summaries.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "clock.badge.xmark")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("No session history yet.")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Completed meetings will appear here.")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    // Left list
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(store.summaries) { summary in
                                Button {
                                    // Load full session data (turns + report) on demand
                                    selectedSession = store.loadFullSession(id: summary.id)
                                } label: {
                                    SessionRow(
                                        summary: summary,
                                        isSelected: selectedSession?.id == summary.id
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(summary.profileName), \(summary.questionCount) questions, \(summary.date.formatted(date: .abbreviated, time: .shortened))")
                                .accessibilityAddTraits(selectedSession?.id == summary.id ? .isSelected : [])
                            }
                        }
                        .padding(16)
                    }
                    .frame(minWidth: 240, idealWidth: 280, maxWidth: 320)
                    .background(Color(NSColor.windowBackgroundColor).opacity(0.5))

                    Divider()

                    // Right detail
                    if let session = selectedSession {
                        SessionDetailView(session: session) { id in
                            store.deleteSession(id: id)
                            if selectedSession?.id == id {
                                selectedSession = nil
                            }
                        }
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "text.bubble")
                                .font(.system(size: 32))
                                .foregroundStyle(.tertiary)
                            Text("Select a session")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text("Pick a session from the list to view its transcript and report.")
                                .font(.system(size: 12))
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 200)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .task {
            store.loadSessions()
        }
    }
}

private struct SessionRow: View {
    let summary: SessionSummary
    let isSelected: Bool

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(summary.date, style: .date)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))

            HStack {
                Text(summary.profileName)
                Spacer()
                Text("\(summary.questionCount) Qs")
            }
            .font(.system(size: 11))
            .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.secondary))

            Text(summary.date, style: .time)
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.7)) : AnyShapeStyle(.tertiary))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.statusInfo : (isHovering ? Color.primary.opacity(0.05) : Color.clear))
        )
        .animation(.default, value: isSelected)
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
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.profileName)
                        .font(.system(size: 18, weight: .bold))
                    Text("\(session.date.formatted(date: .abbreviated, time: .shortened)) • \(session.totalQuestions) Questions")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                DeleteButton {
                    onDelete(session.id)
                }
            }
            .padding(20)
            .background(Color(NSColor.controlBackgroundColor))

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
                                Text(tab.rawValue)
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
            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))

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
        ScrollView {
            VStack(spacing: 12) {
                ForEach(session.turns) { turn in
                    let isInterviewer = turn.speaker == .interviewer
                    let isAI = turn.speaker == .ai
                    let isLeft = isInterviewer || isAI

                    HStack(alignment: .top, spacing: 10) {
                        if !isLeft { Spacer(minLength: 40) }

                        VStack(alignment: isLeft ? .leading : .trailing, spacing: 4) {
                            HStack(spacing: 4) {
                                if isAI {
                                    Image(systemName: "brain.fill")
                                        .font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(.brandOrangeSoft)
                                } else if isInterviewer {
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(.statusInfo)
                                } else {
                                    Image(systemName: "waveform")
                                        .font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(.statusSuccess)
                                }
                                Text(isAI ? "AI ASSISTANT" : (isInterviewer ? "INTERVIEWER" : "YOU"))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(isAI ? .brandOrangeSoft : (isInterviewer ? .statusInfo : .statusSuccess))
                            }

                            let bubbleFill: Color = isAI ? Color.brandOrangeSoft.opacity(0.08) : (isInterviewer ? Color.statusInfo.opacity(0.08) : Color.statusSuccess.opacity(0.08))
                            let bubbleStroke: Color = isAI ? Color.brandOrangeSoft.opacity(0.15) : (isInterviewer ? Color.statusInfo.opacity(0.15) : Color.statusSuccess.opacity(0.15))
                            let displayText: String = isAI ? stripMarkdown(turn.text) : turn.text
                            Text(verbatim: displayText)
                                .font(.system(size: 13))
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

                            Text(turn.timestamp, style: .time)
                                .font(.system(size: 9))
                                .foregroundStyle(.quaternary)
                        }
                        .frame(maxWidth: 500, alignment: isLeft ? .leading : .trailing)

                        if isLeft { Spacer(minLength: 40) }
                    }
                }
            }
            .padding(20)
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
