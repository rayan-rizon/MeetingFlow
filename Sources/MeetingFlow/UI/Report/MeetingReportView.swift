import SwiftUI
import AppKit

// MARK: - MeetingReportView

/// Post-meeting report displayed inline in the transcript overlay.
///
/// The report is intentionally evidence-first: locally measured conversation
/// facts lead the page, literal questions remain reviewable, and optional AI
/// feedback is shown only when it was actually generated. Product/runtime
/// telemetry stays out of the learner-facing report.
@MainActor
struct MeetingReportView: View {
    enum Presentation {
        case overlay
        case embedded
    }

    let report: MeetingReport
    let presentation: Presentation

    @ObservedObject private var reportService = MeetingReportService.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var appeared = false
    @State private var showAllQuestions = false
    @State private var copiedToClipboard = false
    @State private var exportedPDF = false
    @State private var showExportError = false

    init(report: MeetingReport, presentation: Presentation = .overlay) {
        self.report = report
        self.presentation = presentation
    }

    private var totalWords: Int {
        report.candidateWordTotal + report.speakerWordTotal
    }

    private var answeredQuestionCount: Int {
        report.questionsAsked.filter { ($0.answerWordCount ?? 0) > 0 }.count
    }

    private var aiAnsweredQuestionCount: Int {
        report.questionsAsked.filter { ($0.aiAnswerWordCount ?? 0) > 0 }.count
    }

    private var visibleQuestions: ArraySlice<ReportQuestion> {
        showAllQuestions
            ? report.questionsAsked[...]
            : report.questionsAsked.prefix(questionPreviewLimit)
    }

    private var hasPersonalizedFeedback: Bool {
        report.aiInsights?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || reportService.isLoadingInsights
            || reportService.insightsError != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if presentation == .overlay {
                headerSection
            } else {
                embeddedActions
            }

            Divider()
                .opacity(0.14)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    overviewSection
                    conversationBalanceSection
                    personalizedFeedbackSection
                    questionsSection
                    capturesSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if presentation == .overlay {
                reportBackground
            }
        }
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.easeOut(duration: 0.32)) {
                    appeared = true
                }
            }
        }
    }

    // MARK: - Header

    private var embeddedActions: some View {
        HStack(spacing: 8) {
            Text("Report details")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer()

            ReportActionButton(
                icon: copiedToClipboard ? "checkmark" : "doc.on.doc",
                color: copiedToClipboard ? .statusSuccess : .secondary,
                tooltip: "Copy report to clipboard",
                action: copyToClipboard
            )

            ReportActionButton(
                icon: showExportError
                    ? "exclamationmark.triangle.fill"
                    : (exportedPDF ? "checkmark.circle.fill" : "arrow.up.doc"),
                color: showExportError ? .brandOrange : (exportedPDF ? .statusSuccess : .secondary),
                tooltip: showExportError ? "PDF export failed" : "Export as PDF",
                action: exportPDF
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.brandOrange.opacity(0.14))
                    .frame(width: 34, height: 34)

                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.brandOrange)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Session report")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)

                Text("\(report.date.formatted(date: .abbreviated, time: .shortened)) · \(report.profileName)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            HStack(spacing: 4) {
                ReportActionButton(
                    icon: copiedToClipboard ? "checkmark" : "doc.on.doc",
                    color: copiedToClipboard ? .statusSuccess : .secondary,
                    tooltip: "Copy report to clipboard",
                    action: copyToClipboard
                )

                ReportActionButton(
                    icon: showExportError
                        ? "exclamationmark.triangle.fill"
                        : (exportedPDF ? "checkmark.circle.fill" : "arrow.up.doc"),
                    color: showExportError ? .brandOrange : (exportedPDF ? .statusSuccess : .secondary),
                    tooltip: showExportError ? "PDF export failed" : "Export as PDF",
                    action: exportPDF
                )

                if presentation == .overlay {
                    ReportActionButton(
                        icon: "xmark",
                        color: .secondary,
                        tooltip: "Dismiss report",
                        action: dismissReport
                    )
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    // MARK: - Overview

    private var overviewSection: some View {
        reportSurface {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        reportEyebrow("CONVERSATION SNAPSHOT", color: .statusInfo)

                        Text(overviewDescription)
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(overviewSubheadline)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 6) {
                            if answeredQuestionCount > 0 {
                                reportPill(
                                    "\(answeredQuestionCount)/\(report.questionsAsked.count) candidate answers",
                                    icon: "checkmark.circle.fill",
                                    color: .statusSuccess
                                )
                            }

                            if aiAnsweredQuestionCount > 0 {
                                reportPill(
                                    "\(aiAnsweredQuestionCount)/\(report.questionsAsked.count) AI assists",
                                    icon: "sparkles",
                                    color: .statusInfo
                                )
                            }

                            if let pace = report.paceAssessment {
                                reportPill(
                                    "\(pace.label) pace",
                                    icon: "speedometer",
                                    color: pace.isIdeal ? .statusSuccess : .brandOrange
                                )
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if totalWords > 0 {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(talkRatioValue)
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.brandOrange)

                            Text("of captured words")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.trailing)
                    }
                }

                Divider()
                    .opacity(0.12)

                let metrics = overviewMetrics
                HStack(spacing: 0) {
                    ForEach(Array(metrics.enumerated()), id: \.element.label) { index, metric in
                        if index > 0 {
                            Divider()
                                .frame(height: 34)
                                .opacity(0.16)
                        }

                        ReportMetricView(metric: metric)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, index == 0 ? 0 : 12)
                    }
                }
            }
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 8)
    }

    private var overviewDescription: String {
        if report.interviewerQuestions > 0 && report.candidateResponses > 0 {
            let questions = report.interviewerQuestions == 1 ? "question" : "questions"
            let answers = report.candidateResponses == 1 ? "recorded answer" : "recorded answers"
            return "\(report.interviewerQuestions) \(questions), \(report.candidateResponses) \(answers)"
        }
        if report.interviewerQuestions > 0 {
            let questions = report.interviewerQuestions == 1 ? "question" : "questions"
            return "\(report.interviewerQuestions) \(questions) captured"
        }
        if report.candidateResponses > 0 {
            let answers = report.candidateResponses == 1 ? "answer" : "answers"
            return "\(report.candidateResponses) \(answers) captured"
        }
        if !(report.captures ?? []).isEmpty {
            return "Screen analysis from this session"
        }
        return "No spoken exchange captured"
    }

    private var overviewSubheadline: String {
        if totalWords > 0 {
            return "\(report.formattedDuration) of conversation · \(totalWords) words measured"
        }
        if !(report.captures ?? []).isEmpty {
            return "\(report.formattedDuration) · \((report.captures ?? []).count) screen capture\((report.captures ?? []).count == 1 ? "" : "s")"
        }
        return report.formattedDuration
    }

    private var overviewMetrics: [ReportMetricItem] {
        var metrics: [ReportMetricItem] = [
            .init(value: report.formattedDuration, label: "Duration", icon: "clock")
        ]

        if report.interviewerQuestions > 0 {
            metrics.append(.init(value: "\(report.interviewerQuestions)", label: "Questions", icon: "questionmark.circle"))
        }

        if report.candidateResponses > 0 {
            metrics.append(.init(value: "\(report.candidateResponses)", label: "Your answers", icon: "text.bubble"))
        }

        return metrics
    }

    // MARK: - Conversation Balance

    @ViewBuilder
    private var conversationBalanceSection: some View {
        if totalWords > 0 {
            reportSurface {
                VStack(alignment: .leading, spacing: 13) {
                    HStack(alignment: .firstTextBaseline) {
                        sectionTitle("Conversation balance", icon: "arrow.left.arrow.right", color: .indigo)

                        Spacer()

                        Text("Based on \(totalWords) captured words")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }

                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.statusInfo.opacity(0.18))

                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.brandOrange, Color.brandOrange.opacity(0.72)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: geometry.size.width * report.candidateTalkRatio)
                        }
                    }
                    .frame(height: 10)

                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.brandOrange)
                                .frame(width: 7, height: 7)
                            Text("You \(talkRatioValue)")
                        }
                        .foregroundStyle(.primary.opacity(0.86))

                        Spacer()

                        HStack(spacing: 6) {
                            Text("Speaker \(speakerTalkRatioValue)")
                            Circle()
                                .fill(Color.statusInfo)
                                .frame(width: 7, height: 7)
                        }
                        .foregroundStyle(.secondary)
                    }
                    .font(.system(size: 10, weight: .semibold, design: .rounded))

                    HStack(spacing: 14) {
                        if report.avgCandidateWordCount > 0 {
                            compactFact("~\(report.avgCandidateWordCount)", label: "words per answer")
                        }

                        if report.candidateResponses > 1 && report.longestAnswerWords > 0 {
                            compactFact(
                                "\(report.shortestAnswerWords)–\(report.longestAnswerWords)",
                                label: "answer range"
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Personalized Feedback

    @ViewBuilder
    private var personalizedFeedbackSection: some View {
        if hasPersonalizedFeedback && SubscriptionService.shared.planId != "free" {
            reportSurface {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle("Personalized feedback", icon: "sparkles", color: .brandOrangeSoft)

                    if reportService.isLoadingInsights {
                        HStack(spacing: 9) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.brandOrangeSoft)
                            Text("Reviewing the captured conversation…")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                        }
                    } else if let insights = report.aiInsights, !insights.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(insightBullets(from: insights), id: \.self) { bullet in
                                HStack(alignment: .top, spacing: 9) {
                                    Circle()
                                        .fill(Color.brandOrangeSoft.opacity(0.72))
                                        .frame(width: 5, height: 5)
                                        .padding(.top, 5)

                                    Text(bullet)
                                        .font(.system(size: 11, weight: .regular, design: .rounded))
                                        .foregroundStyle(.primary.opacity(0.86))
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    } else if let error = reportService.insightsError {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func insightBullets(from insights: String) -> [String] {
        var seen = Set<String>()
        return insights
            .components(separatedBy: .newlines)
            .map { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.hasPrefix("•")
                    ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                    : trimmed
            }
            .filter { !$0.isEmpty }
            .filter { seen.insert($0).inserted }
    }

    // MARK: - Questions

    @ViewBuilder
    private var questionsSection: some View {
        if !report.questionsAsked.isEmpty {
            reportSurface {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        sectionTitle("Questions", icon: "text.bubble", color: .statusInfo)

                        Text("\(report.questionsAsked.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)

                        Spacer()

                        if report.questionsAsked.count > questionPreviewLimit {
                            Button(showAllQuestions ? "Show less" : "Show all") {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    showAllQuestions.toggle()
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.statusInfo)
                        }
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visibleQuestions.enumerated()), id: \.element.id) { index, question in
                            questionRow(index: index, question: question)

                            if index < visibleQuestions.count - 1 {
                                Divider()
                                    .opacity(0.12)
                                    .padding(.leading, 32)
                            }
                        }
                    }
                }
            }
        }
    }

    private func questionRow(index: Int, question: ReportQuestion) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(0.06)))

            VStack(alignment: .leading, spacing: 6) {
                Text(question.text)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
                    .textSelection(.enabled)

                HStack(spacing: 7) {
                    reportPill(
                        categoryDisplayName(question.category),
                        icon: "tag",
                        color: categoryColor(for: question.category)
                    )

                    if let words = question.answerWordCount, words > 0 {
                        Label("\(words) words", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.statusSuccess)
                    } else if let words = question.aiAnswerWordCount, words > 0 {
                        Label("\(words) words · AI assist", systemImage: "sparkles")
                            .foregroundStyle(.statusInfo)
                    } else {
                        Label("No answer captured", systemImage: "circle.dashed")
                            .foregroundStyle(.brandOrange)
                    }
                }
                .font(.system(size: 9, weight: .medium, design: .rounded))
            }
        }
        .padding(.vertical, 7)
    }

    // MARK: - Screen captures

    @ViewBuilder
    private var capturesSection: some View {
        let captures = report.captures ?? []
        if !captures.isEmpty {
            reportSurface {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        sectionTitle("Screen captures", icon: "camera.viewfinder", color: .statusInfo)
                        Text("\(captures.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(captures) { capture in
                            captureRow(capture)
                        }
                    }
                }
            }
        }
    }

    private func captureRow(_ capture: ReportCapture) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                reportPill(capture.problemType, icon: "rectangle.dashed", color: .statusInfo)

                if !capture.language.isEmpty {
                    reportPill(capture.language.capitalized, icon: "chevron.left.forwardslash.chevron.right", color: .brandOrange)
                }

                Spacer()

                Text(capture.capturedAt, style: .time)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Text(capture.problemText)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .textSelection(.enabled)

            if let approach = capture.solutionApproach, !approach.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Approach")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(approach)
                        .font(.system(size: 10, weight: .regular, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(2)
                        .textSelection(.enabled)
                }
            }

            if let code = capture.solutionCode, !code.isEmpty {
                Text(code)
                    .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.84))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(colorScheme == .dark ? 0.24 : 0.06))
                    )
            } else if capture.containsCode {
                Text("No solution was generated for this capture.")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.statusInfo.opacity(colorScheme == .dark ? 0.045 : 0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.statusInfo.opacity(0.12), lineWidth: 0.6)
        )
    }

    // MARK: - Style helpers

    private func reportSurface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(presentation == .embedded ? Color.settingsSurface : Color.adaptiveBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        presentation == .embedded
                            ? Color.settingsStroke.opacity(0.45)
                            : Color.adaptiveStroke,
                        lineWidth: presentation == .embedded ? 0.5 : 0.7
                    )
            )
    }

    private func reportEyebrow(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(color)
            .tracking(0.7)
    }

    private func sectionTitle(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)

            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
        }
    }

    private func reportPill(_ title: String, icon: String, color: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 9, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.11)))
    }

    private func compactFact(_ value: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.84))
            Text(label)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }

    private var reportBackground: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.14 : 0.03)

            LinearGradient(
                colors: [Color.statusInfo.opacity(0.035), .clear, Color.brandOrange.opacity(0.02)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    // MARK: - Derived display values

    private var talkRatioValue: String {
        "\(Int((report.candidateTalkRatio * 100).rounded()))%"
    }

    private var speakerTalkRatioValue: String {
        "\(Int(((1 - report.candidateTalkRatio) * 100).rounded()))%"
    }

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
        default:               return "General"
        }
    }

    private func categoryColor(for rawValue: String) -> Color {
        switch rawValue {
        case "technical":     return .statusInfo
        case "behavioral":    return .brandOrange
        case "situational":   return .statusSuccess
        case "competency":    return .teal
        case "system_design": return .indigo
        case "case_study":    return .statusInfo
        case "culture_fit":   return .pink
        case "roleplay":      return .mint
        case "small_talk":    return .secondary
        default:               return .gray
        }
    }

    private let questionPreviewLimit = 5

    // MARK: - Actions

    private func dismissReport() {
        withAnimation(.easeOut(duration: 0.22)) {
            reportService.dismissReport()
        }
    }

    private func copyToClipboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(buildPlainText(), forType: .string)

        withAnimation(.easeInOut(duration: 0.2)) {
            copiedToClipboard = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(.easeInOut(duration: 0.2)) {
                copiedToClipboard = false
            }
        }
    }

    private func exportPDF() {
        if let url = reportService.exportToPDF(report: report) {
            NSWorkspace.shared.selectFile(
                url.path,
                inFileViewerRootedAtPath: url.deletingLastPathComponent().path
            )

            withAnimation(.easeInOut(duration: 0.2)) {
                exportedPDF = true
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    exportedPDF = false
                }
            }
        } else {
            showExportError = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                showExportError = false
            }
        }
    }

    private func buildPlainText() -> String {
        var lines = [
            "Meeting Flow — Session Report",
            report.date.formatted(date: .abbreviated, time: .shortened),
            "",
            "Conversation snapshot",
            overviewDescription,
            "Duration: \(report.formattedDuration)"
        ]

        if totalWords > 0 {
            lines.append("You spoke: \(talkRatioValue) of captured words")
            lines.append("Speaker spoke: \(speakerTalkRatioValue) of captured words")
        }

        if let pace = report.paceAssessment {
            lines.append("Pace: \(report.candidateWordsPerMinute) words/min (\(pace.label))")
        }

        if !report.questionsAsked.isEmpty {
            lines.append("")
            lines.append("Questions")
            for (index, question) in report.questionsAsked.enumerated() {
                let answer: String
                if let words = question.answerWordCount, words > 0 {
                    answer = "\(words) words"
                } else if let words = question.aiAnswerWordCount, words > 0 {
                    answer = "\(words) words · AI assist"
                } else {
                    answer = "no answer captured"
                }
                lines.append("\(index + 1). \(question.text)")
                lines.append("   \(categoryDisplayName(question.category)) · \(answer)")
            }
        }

        if let insights = report.aiInsights, !insights.isEmpty {
            lines.append("")
            lines.append("Personalized feedback")
            lines.append(insights)
        }

        return lines.joined(separator: "\n")
    }
}

// MARK: - Supporting views

private struct ReportMetricItem {
    let value: String
    let label: String
    let icon: String
}

private struct ReportMetricView: View {
    let metric: ReportMetricItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: metric.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            Text(metric.value)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(metric.label)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }
}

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
                    .fill(isHovering ? color.opacity(0.14) : Color.clear)
                    .frame(width: 30, height: 30)

                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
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
