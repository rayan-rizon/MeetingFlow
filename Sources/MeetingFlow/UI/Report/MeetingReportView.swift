import SwiftUI
import AppKit

// MARK: - MeetingReportView

/// Post-meeting summary panel displayed inline in the OverlayView.
/// Shows session stats, question category breakdown, optional AI insights,
/// and export/dismiss controls. Follows the app's glass-morphic design language.
@MainActor
struct MeetingReportView: View {
    let report: MeetingReport
    @ObservedObject private var reportService = MeetingReportService.shared
    @Environment(\.colorScheme) var colorScheme

    @State private var appeared = false
    @State private var showAllQuestions = false
    @State private var showSessionDetails = false
    @State private var copiedToClipboard = false
    @State private var exportedPDF = false
    @State private var showExportError = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection

            Divider()
                .opacity(0.12)
                .padding(.horizontal, 20)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 20) {
                    statsGrid
                    conversationBalanceSection
                    questionsAskedSection
                    capturesSection
                    categorySection
                    aiInsightsSection
                    performanceSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.visible)
            .contentMargins(.trailing, 8, for: .scrollIndicators)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(reportBackground)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.1)) {
                appeared = true
            }
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            Image(systemName: "chart.bar.doc.horizontal.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(
                    LinearGradient(colors: [.blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("Session report")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.9))

                Text("\(report.date.formatted(date: .abbreviated, time: .shortened))  ·  \(report.profileName)")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            // Copy to clipboard
            ReportActionButton(
                icon: copiedToClipboard ? "checkmark" : "doc.on.doc",
                color: copiedToClipboard ? .green : .secondary,
                tooltip: "Copy report to clipboard"
            ) {
                copyToClipboard()
            }

            // Export PDF
            ReportActionButton(
                icon: showExportError ? "exclamationmark.triangle.fill" : (exportedPDF ? "checkmark.circle.fill" : "arrow.up.doc.fill"),
                color: showExportError ? .orange : (exportedPDF ? .green : .blue),
                tooltip: showExportError ? "PDF export failed" : "Export as PDF"
            ) {
                exportPDF()
            }

            // Dismiss
            ReportActionButton(
                icon: "xmark",
                color: .secondary,
                tooltip: "Dismiss report"
            ) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    reportService.dismissReport()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Stats Grid

    private var statsGrid: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                statCards
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2),
                spacing: 10
            ) {
                statCards
            }
        }
    }

    @ViewBuilder
    private var statCards: some View {
        ForEach(Array(statItems.enumerated()), id: \.element.label) { index, item in
            StatCard(
                value: item.value,
                label: item.label,
                icon: item.icon,
                color: item.color,
                appeared: appeared,
                delay: Double(index) * 0.05
            )
            .frame(minWidth: 116)
        }
    }

    /// Headline stats are about the *conversation*, not the machine. Tokens, cost
    /// and model latency moved to the collapsible session-details row: they matter
    /// when something looks wrong, not when reviewing how an interview went.
    private var statItems: [ReportStatItem] {
        [
            .init(value: report.formattedDuration, label: "Duration", icon: "clock.fill", color: .blue),
            .init(value: "\(report.interviewerQuestions)", label: "Questions", icon: "questionmark.circle.fill", color: .orange),
            .init(
                value: talkRatioValue,
                label: "You Spoke",
                icon: "waveform",
                color: talkRatioColor
            ),
            .init(
                value: report.candidateWordsPerMinute > 0 ? "\(report.candidateWordsPerMinute)" : "—",
                label: paceLabel,
                icon: "speedometer",
                color: paceColor
            ),
        ]
    }

    private var talkRatioValue: String {
        guard report.candidateWordTotal + report.speakerWordTotal > 0 else { return "—" }
        return "\(Int((report.candidateTalkRatio * 100).rounded()))%"
    }

    /// In an interview the candidate is expected to carry most of the talking;
    /// well under half usually means answers were too thin.
    private var talkRatioColor: Color {
        guard report.candidateWordTotal + report.speakerWordTotal > 0 else { return .secondary }
        let ratio = report.candidateTalkRatio
        if ratio >= 0.55 && ratio <= 0.85 { return .green }
        if ratio > 0.85 || ratio >= 0.40 { return .brandOrange }
        return .red
    }

    private var paceLabel: String {
        guard let pace = report.paceAssessment else { return "Words/Min" }
        return "\(pace.label) pace"
    }

    private var paceColor: Color {
        guard let pace = report.paceAssessment else { return .secondary }
        return pace.isIdeal ? .green : .brandOrange
    }

    // MARK: - Conversation Balance

    @ViewBuilder
    private var conversationBalanceSection: some View {
        // Measured in words, not turns. A turn-count split showed a near-even bar
        // for a session where the candidate did 80% of the talking, because one
        // short question counted the same as a two-minute answer.
        let totalWords = report.candidateWordTotal + report.speakerWordTotal
        if totalWords > 0 {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "TALK BALANCE", icon: "arrow.left.arrow.right", color: .indigo)

                VStack(alignment: .leading, spacing: 8) {
                    // Split bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            // Background
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.green.opacity(colorScheme == .dark ? 0.18 : 0.12))
                                .frame(height: 10)

                            // Interviewer fill
                            let fraction = Double(report.speakerWordTotal) / Double(totalWords)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue.opacity(0.8), Color.indigo.opacity(0.9)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: appeared ? geo.size.width * fraction : 0, height: 10)
                                .animation(.spring(response: 0.7, dampingFraction: 0.7).delay(0.15), value: appeared)
                        }
                    }
                    .frame(height: 10)

                    // Labels below bar
                    HStack {
                        Label {
                            Text("Speaker")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                        } icon: {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(Color.blue.opacity(0.8))

                        Spacer()

                        Label {
                            Text("You")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                        } icon: {
                            Image(systemName: "waveform")
                                .font(.system(size: 9))
                        }
                        .foregroundStyle(Color.green.opacity(0.8))
                    }

                    // Summary line
                    HStack(spacing: 6) {
                        Text("\(report.speakerWordTotal) words")
                            .foregroundStyle(Color.blue.opacity(0.75))
                        Text("·")
                            .foregroundStyle(.secondary.opacity(0.4))
                        Text("\(report.candidateWordTotal) words")
                            .foregroundStyle(Color.green.opacity(0.75))
                        if report.avgCandidateWordCount > 0 {
                            Text("·")
                                .foregroundStyle(.secondary.opacity(0.4))
                            Text("~\(report.avgCandidateWordCount) per answer")
                                .foregroundStyle(.secondary.opacity(0.7))
                        }
                    }
                    .font(.system(size: 10, weight: .medium, design: .rounded))

                    // Answer-length spread. A 3-word shortest answer next to a
                    // 300-word longest is the most actionable signal here.
                    if report.longestAnswerWords > 0 && report.candidateResponses > 1 {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.and.down.text.horizontal")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary.opacity(0.6))
                            Text("Answers ranged \(report.shortestAnswerWords)–\(report.longestAnswerWords) words")
                                .foregroundStyle(.secondary.opacity(0.75))
                        }
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                    }
                }
            }
            .opacity(appeared ? 1 : 0)
            .animation(.easeOut(duration: 0.35).delay(0.18), value: appeared)
        }
    }

    // MARK: - Questions Asked

    /// The literal questions from the session. Previously the report could tell
    /// you that six behavioural questions were asked but not *what* they were,
    /// which is the thing worth re-reading afterwards.
    // MARK: - Captures

    /// Screen captures and the solutions they produced.
    ///
    /// These used to be discarded when the meeting ended — and a session with
    /// captures but no speech produced no report at all, throwing away work that
    /// never depended on speech. They are usually the most reusable thing a
    /// session produces, so they belong in the artefact you keep.
    @ViewBuilder
    private var capturesSection: some View {
        let captures = report.captures ?? []
        if !captures.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(
                    title: "SCREEN CAPTURES",
                    icon: "camera.viewfinder",
                    color: .cyan
                )

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(captures) { capture in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                Text(capture.problemType.uppercased())
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .foregroundStyle(.cyan)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.cyan.opacity(0.12)))

                                if !capture.language.isEmpty {
                                    Text(capture.language.capitalized)
                                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                                        .foregroundStyle(Color.brandOrange)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.brandOrange.opacity(0.12)))
                                }

                                Spacer()

                                Text(capture.capturedAt, style: .time)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }

                            Text(capture.problemText)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.primary.opacity(0.88))
                                .fixedSize(horizontal: false, vertical: true)
                                .lineSpacing(2)
                                .textSelection(.enabled)

                            if let approach = capture.solutionApproach, !approach.isEmpty {
                                Text(approach)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }

                            if let code = capture.solutionCode, !code.isEmpty {
                                Text(code)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(Color.primary.opacity(0.05))
                                    )
                            } else if capture.containsCode {
                                Text("No solution was generated for this capture.")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.primary.opacity(0.035))
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var questionsAskedSection: some View {
        if !report.questionsAsked.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    sectionHeader(title: "QUESTIONS ASKED", icon: "text.bubble.fill", color: .blue)
                    Spacer()
                    if report.questionsAsked.count > questionPreviewLimit {
                        Button(showAllQuestions ? "Show less" : "Show all \(report.questionsAsked.count)") {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                                showAllQuestions.toggle()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.blue)
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(visibleQuestions.enumerated()), id: \.element.id) { index, question in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(index + 1)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, alignment: .trailing)
                                .padding(.top, 2)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(question.text)
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .foregroundStyle(.primary.opacity(0.88))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .lineSpacing(2)
                                    .textSelection(.enabled)

                                HStack(spacing: 6) {
                                    Text(categoryDisplayName(question.category).uppercased())
                                        .font(.system(size: 8, weight: .bold, design: .rounded))
                                        .foregroundStyle(categoryColor(for: question.category))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule().fill(categoryColor(for: question.category).opacity(0.12))
                                        )

                                    // Flagging unanswered questions is the point of
                                    // showing this at all.
                                    if let words = question.answerWordCount, words > 0 {
                                        Text("\(words)-word answer")
                                            .font(.system(size: 8, weight: .medium, design: .rounded))
                                            .foregroundStyle(.secondary.opacity(0.7))
                                    } else {
                                        Text("no answer captured")
                                            .font(.system(size: 8, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.orange.opacity(0.85))
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 5)
                        .padding(.horizontal, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.03))
                        )
                    }
                }
            }
            .opacity(appeared ? 1 : 0)
            .animation(.easeOut(duration: 0.35).delay(0.22), value: appeared)
        }
    }

    private var visibleQuestions: [ReportQuestion] {
        showAllQuestions
            ? report.questionsAsked
            : Array(report.questionsAsked.prefix(questionPreviewLimit))
    }

    private var questionPreviewLimit: Int { 5 }

    private func categoryDisplayName(_ rawValue: String) -> String {
        switch rawValue {
        case "behavioral":    return "Behavioral"
        case "technical":     return "Technical"
        case "situational":   return "Situational"
        case "competency":    return "Competency"
        case "roleplay":      return "Role-play"
        case "small_talk":    return "Small Talk"
        case "case_study":    return "Case Study"
        case "system_design": return "System Design"
        case "culture_fit":   return "Culture Fit"
        default:              return "General"
        }
    }

    // MARK: - Category Breakdown

    @ViewBuilder
    private var categorySection: some View {
        if !report.categoryBreakdown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "QUESTION BREAKDOWN", icon: "chart.bar.fill", color: .blue)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(report.sortedCategories.enumerated()), id: \.element.rawValue) { index, entry in
                        CategoryBar(
                            name: entry.displayName,
                            count: entry.count,
                            fraction: report.categoryFraction(count: entry.count),
                            color: categoryColor(for: entry.rawValue),
                            appeared: appeared,
                            delay: 0.2 + Double(index) * 0.05
                        )
                    }
                }
            }
        }
    }

    // MARK: - AI Insights

    private var aiInsightsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader(title: "AI INSIGHTS", icon: "brain.fill", color: .purple)
                Spacer()

                if SubscriptionService.shared.planId == "free" {
                    Button {
                        EventBus.shared.publish(.settingsOpenRequested(tab: "Subscription"))
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8))
                            Text("Upgrade")
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(Color.purple.opacity(0.12))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            if SubscriptionService.shared.planId == "free" {
                // Blurred placeholder for free users
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 12)
                            .frame(maxWidth: .infinity)
                    }
                }
                .blur(radius: 3)
                .overlay(
                    Text("Available on paid plans")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                )
            } else if reportService.isLoadingInsights {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.purple)
                    Text("Analyzing your session…")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if let insights = report.aiInsights, !insights.isEmpty {
                let bullets = insights.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(bullets.enumerated()), id: \.offset) { index, bullet in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(Color.purple.opacity(0.6))
                                .frame(width: 5, height: 5)
                                .padding(.top, 5)

                            Text(bullet.hasPrefix("•") ? String(bullet.dropFirst()).trimmingCharacters(in: .whitespaces) : bullet)
                                .font(.system(size: 12, weight: .regular, design: .rounded))
                                .foregroundStyle(.primary.opacity(0.85))
                                .lineSpacing(3)
                        }
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 8)
                        .animation(
                            .spring(response: 0.5, dampingFraction: 0.8).delay(0.3 + Double(index) * 0.05),
                            value: appeared
                        )
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.purple.opacity(colorScheme == .dark ? 0.08 : 0.05))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.purple.opacity(0.15), lineWidth: 0.5)
                )
            } else if let error = reportService.insightsError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Performance

    /// Machine-side numbers, collapsed by default. These answer "is the product
    /// working and what did it cost me", which is a different question from "how
    /// did my interview go" — mixing them made the report read like a dashboard.
    private var performanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    showSessionDetails.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    sectionHeader(title: "SESSION DETAILS", icon: "gauge.with.dots.needle.33percent", color: .secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showSessionDetails ? 90 : 0))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Session details")
            .accessibilityHint(showSessionDetails ? "Collapses technical session details" : "Expands technical session details")

            if showSessionDetails {
                HStack(spacing: 0) {
                    // Response latency with speed label
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(report.avgResponseLatencyMs)ms")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.primary.opacity(0.8))
                            Text(latencyLabel)
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                                .foregroundStyle(latencyColor)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(latencyColor.opacity(0.12)))
                        }
                        Text("AI response time")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    miniStat(label: "AI Assists", value: "\(report.aiResponsesGenerated)")
                    Spacer()
                    miniStat(label: "Tokens", value: "\(report.totalInputTokens + report.totalOutputTokens)")
                    Spacer()
                    miniStat(label: "Est. Cost", value: "$\(String(format: "%.4f", report.estimatedCost))")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .opacity(appeared ? 1 : 0)
        .animation(.easeOut(duration: 0.4).delay(0.4), value: appeared)
    }

    private var latencyLabel: String {
        if report.avgResponseLatencyMs < 500 { return "Fast" }
        if report.avgResponseLatencyMs < 1000 { return "Good" }
        return "Slow"
    }

    private var latencyColor: Color {
        if report.avgResponseLatencyMs < 500 { return .green }
        if report.avgResponseLatencyMs < 1000 { return .brandOrange }
        return .orange
    }

    // MARK: - Helpers

    private func sectionHeader(title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(color)
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary.opacity(0.9))
        }
    }

    private func miniStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.8))
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }

    private func categoryColor(for rawValue: String) -> Color {
        switch rawValue {
        case "technical":    return .blue
        case "behavioral":   return .orange
        case "situational":  return .green
        case "competency":   return .teal
        case "system_design": return .indigo
        case "case_study":   return .cyan
        case "culture_fit":  return .pink
        case "roleplay":     return .mint
        case "small_talk":   return .secondary
        default:             return .gray
        }
    }

    private var reportBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(colorScheme == .dark ? Color.black.opacity(0.25) : Color.white.opacity(0.4))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.ultraThinMaterial)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    // MARK: - Actions

    private func copyToClipboard() {
        let text = buildPlainText()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)

        withAnimation(.easeInOut(duration: 0.2)) { copiedToClipboard = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation { copiedToClipboard = false }
        }
    }

    private func exportPDF() {
        if let url = reportService.exportToPDF(report: report) {
            NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: url.deletingLastPathComponent().path)
            withAnimation(.easeInOut(duration: 0.2)) { exportedPDF = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                withAnimation { exportedPDF = false }
            }
        } else {
            showExportError = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                showExportError = false
            }
        }
    }

    private func buildPlainText() -> String {
        var lines: [String] = []
        lines.append("═══ Meeting Flow — Session Report ═══")
        lines.append("")
        lines.append("Date: \(report.date.formatted(date: .abbreviated, time: .shortened))")
        lines.append("Profile: \(report.profileName)")
        lines.append("Duration: \(report.formattedDuration)")
        lines.append("")
        lines.append("── How it went ──")
        lines.append("Questions: \(report.interviewerQuestions)")
        lines.append("Candidate Responses: \(report.candidateResponses)")
        if report.candidateWordTotal + report.speakerWordTotal > 0 {
            lines.append("You spoke: \(Int((report.candidateTalkRatio * 100).rounded()))% of words "
                         + "(\(report.candidateWordTotal) of \(report.candidateWordTotal + report.speakerWordTotal))")
        }
        if report.avgCandidateWordCount > 0 {
            lines.append("Avg Words/Answer: ~\(report.avgCandidateWordCount)")
        }
        if report.candidateResponses > 1 && report.longestAnswerWords > 0 {
            lines.append("Answer range: \(report.shortestAnswerWords)–\(report.longestAnswerWords) words")
        }
        if let pace = report.paceAssessment {
            lines.append("Pace: \(report.candidateWordsPerMinute) words/min (\(pace.label))")
        }
        lines.append("")

        if !report.questionsAsked.isEmpty {
            lines.append("── Questions asked ──")
            for (index, question) in report.questionsAsked.enumerated() {
                lines.append("\(index + 1). \(question.text)")
                let answer = question.answerWordCount.map { $0 > 0 ? "\($0)-word answer" : "no answer captured" }
                    ?? "no answer captured"
                lines.append("   [\(categoryDisplayName(question.category))] \(answer)")
            }
            lines.append("")
        }

        if !report.categoryBreakdown.isEmpty {
            lines.append("── Question Breakdown ──")
            for entry in report.sortedCategories {
                lines.append("  \(entry.displayName): \(entry.count)")
            }
            lines.append("")
        }

        if let insights = report.aiInsights, !insights.isEmpty {
            lines.append("── AI Insights ──")
            lines.append(insights)
            lines.append("")
        }

        lines.append("── Session details ──")
        lines.append("AI Assists: \(report.aiResponsesGenerated)")
        lines.append("Avg AI Response Time: \(report.avgResponseLatencyMs)ms")
        lines.append("Tokens Used: \(report.totalInputTokens + report.totalOutputTokens)")
        lines.append("Estimated Cost: $\(String(format: "%.4f", report.estimatedCost))")

        return lines.joined(separator: "\n")
    }
}

// MARK: - ReportStatItem

private struct ReportStatItem {
    let value: String
    let label: String
    let icon: String
    let color: Color
}

// MARK: - StatCard

private struct StatCard: View {
    let value: String
    let label: String
    let icon: String
    let color: Color
    let appeared: Bool
    let delay: Double

    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)

            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(0.3) : Color.white.opacity(0.5))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(colorScheme == .dark ? 0.06 : 0.04))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(color.opacity(0.2), lineWidth: 0.5)
        )
        .scaleEffect(appeared ? 1.0 : 0.85)
        .opacity(appeared ? 1 : 0)
        .animation(
            .spring(response: 0.5, dampingFraction: 0.75).delay(delay),
            value: appeared
        )
    }
}

// MARK: - CategoryBar

private struct CategoryBar: View {
    let name: String
    let count: Int
    let fraction: Double
    let color: Color
    let appeared: Bool
    let delay: Double

    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            // Category name (fixed left, truncated on very narrow overlays)
            Text(name)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.7))
                .frame(width: 82, alignment: .leading)
                .lineLimit(1)
                .truncationMode(.tail)

            // Bar (fills remaining space)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.primary.opacity(0.05))
                        .frame(height: 7)

                    RoundedRectangle(cornerRadius: 4)
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.65), color],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: appeared ? geo.size.width * fraction : 0, height: 7)
                        .animation(
                            .spring(response: 0.7, dampingFraction: 0.7).delay(delay),
                            value: appeared
                        )
                }
            }
            .frame(height: 7)

            // Count (fixed right)
            Text("\(count)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(color.opacity(0.85))
                .frame(width: 22, alignment: .trailing)
        }
        .opacity(appeared ? 1 : 0)
        .animation(.easeOut(duration: 0.3).delay(delay), value: appeared)
    }
}

// MARK: - ReportActionButton

private struct ReportActionButton: View {
    let icon: String
    let color: Color
    let tooltip: String
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isHovering ? color.opacity(0.15) : Color.clear)
                    .frame(width: 26, height: 26)

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovering ? color : .secondary)
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}
