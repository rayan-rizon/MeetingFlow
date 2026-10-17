import SwiftUI
import AppKit

// MARK: - Report palette

/// Chart colours for the report. Validated as a pair (lightness band, chroma,
/// colour-blind separation, contrast) against both the dark and light
/// surfaces. Brand orange itself (#ff5500) sits just outside the dark-mode
/// lightness band, so the marks use a half-step deeper orange. Colour only ever
/// marks identity: every value next to a mark is set in text ink.
private enum ReportPalette {
    /// The candidate — "you".
    static let you = Color(red: 0xF2 / 255, green: 0x50 / 255, blue: 0x00 / 255)
    /// The other side of the call. Matches the blue the transcript uses.
    static let speaker = Color(red: 0x5B / 255, green: 0x8D / 255, blue: 0xEF / 255)
}

// MARK: - MeetingReportView

/// Post-meeting report displayed inline in the transcript overlay.
///
/// The report is intentionally evidence-first: locally measured conversation
/// facts lead the page, literal questions remain reviewable, and optional AI
/// feedback is shown only when it was actually generated. Nothing here is a
/// made-up score — every visual is a direct read of a measured value.
/// Product/runtime telemetry stays out of the learner-facing report.
@MainActor
struct MeetingReportView: View {
    enum Presentation {
        case overlay
        case embedded
    }

    private let initialReport: MeetingReport
    private var report: MeetingReport {
        store.sessions.first(where: { $0.report?.id == initialReport.id })?.report
            ?? (reportService.currentReport?.id == initialReport.id ? reportService.currentReport : nil) ?? initialReport
    }
    let presentation: Presentation

    @ObservedObject private var reportService = MeetingReportService.shared
    @ObservedObject private var store = SessionStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Drives the one-time entrance: sections rise in, the ring and bars draw,
    /// the numbers count up. A report is opened rarely, after a stressful
    /// call — this is the one place in the app that earns a small flourish.
    @State private var appeared = false
    @State private var showAllQuestions = false
    @State private var copiedToClipboard = false
    @State private var exportedPDF = false
    @State private var showExportError = false

    init(report: MeetingReport, presentation: Presentation = .overlay) {
        self.initialReport = report
        self.presentation = presentation
    }

    private var totalWords: Int {
        report.candidateWordTotal + report.speakerWordTotal
    }

    private var isInterviewReport: Bool { report.meetingType == nil || report.meetingType == .interview }

    private var answeredQuestionCount: Int {
        report.questionsAsked.filter { ($0.answerWordCount ?? 0) > 0 }.count
    }

    private var aiAnsweredQuestionCount: Int {
        report.questionsAsked.filter { ($0.aiAnswerWordCount ?? 0) > 0 }.count
    }

    /// Collapsing is only worth a click when it hides more than one row.
    private var questionsCollapse: Bool {
        report.questionsAsked.count > questionPreviewLimit + 1
    }

    private var visibleQuestions: ArraySlice<ReportQuestion> {
        showAllQuestions || !questionsCollapse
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

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 12) {
                        ReportMeetingNotesView(report: report).id("recap")
                        heroSection.reportEntrance(appeared, step: 0, reduceMotion: reduceMotion)
                            .id("hero")
                        statTiles.reportEntrance(appeared, step: 1, reduceMotion: reduceMotion)
                        if report.meetingType == nil || report.meetingType == .interview {
                            deliverySection.reportEntrance(appeared, step: 2, reduceMotion: reduceMotion)
                                .id("delivery")
                            questionMixSection.reportEntrance(appeared, step: 3, reduceMotion: reduceMotion)
                                .id("mix")
                            if report.meetingType == nil {
                                personalizedFeedbackSection.reportEntrance(appeared, step: 4, reduceMotion: reduceMotion)
                                    .id("feedback")
                            }
                        }
                        questionsSection.reportEntrance(appeared, step: 5, reduceMotion: reduceMotion)
                            .id("questions")
                        capturesSection.reportEntrance(appeared, step: 6, reduceMotion: reduceMotion)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
                #if DEBUG
                // `meetingflow://debug/report-scroll?to=<section>` — lets a script
                // inspect sections below the fold without driving the pointer.
                .onReceive(NotificationCenter.default.publisher(for: .debugReportScroll)) { note in
                    guard let section = note.object as? String else { return }
                    proxy.scrollTo(section, anchor: .top)
                }
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if presentation == .overlay {
                reportBackground
            }
        }
        .onAppear {
            appeared = true
        }
    }

    // MARK: - Header

    private var embeddedActions: some View {
        HStack(spacing: 8) {
            Text("Report details")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer()

            copyButton
            exportButton
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.brandOrange.opacity(0.28), Color.brandOrange.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 34, height: 34)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.brandOrange.opacity(0.30), lineWidth: 0.6)
                    )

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
                copyButton
                exportButton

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

    private var copyButton: some View {
        ReportActionButton(
            icon: copiedToClipboard ? "checkmark" : "doc.on.doc",
            color: copiedToClipboard ? .statusSuccess : .secondary,
            tooltip: "Copy report to clipboard",
            action: copyToClipboard
        )
    }

    private var exportButton: some View {
        ReportActionButton(
            icon: showExportError
                ? "exclamationmark.triangle.fill"
                : (exportedPDF ? "checkmark.circle.fill" : "arrow.up.doc"),
            color: showExportError ? .brandOrange : (exportedPDF ? .statusSuccess : .secondary),
            tooltip: showExportError ? "PDF export failed" : "Export as PDF",
            action: exportPDF
        )
    }

    // MARK: - Hero

    private var heroSection: some View {
        reportSurface(accent: true) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    reportEyebrow("SESSION WRAP-UP", color: .brandOrangeSoft)

                    Text(overviewDescription)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(overviewSubheadline)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !heroPills.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(heroPills, id: \.title) { pill in
                                reportPill(pill.title, icon: pill.icon, color: pill.color)
                            }
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 0)

                if totalWords > 0 {
                    TalkShareRing(
                        youShare: report.candidateTalkRatio,
                        drawn: appeared,
                        reduceMotion: reduceMotion
                    )
                }
            }
        }
    }

    private var heroPills: [(title: String, icon: String, color: Color)] {
        guard report.meetingType == nil || report.meetingType == .interview else { return [] }
        var pills: [(title: String, icon: String, color: Color)] = []
        let total = report.questionsAsked.count
        if answeredQuestionCount > 0 {
            pills.append(("\(answeredQuestionCount) of \(total) answered", "checkmark.circle.fill", .statusSuccess))
        }
        if aiAnsweredQuestionCount > 0 {
            pills.append(("\(aiAnsweredQuestionCount) AI assist\(aiAnsweredQuestionCount == 1 ? "" : "s")", "sparkles", .statusInfo))
        }
        if let pace = report.paceAssessment {
            pills.append((
                "\(pace.label) pace",
                pace.isIdeal ? "gauge.with.dots.needle.50percent" : "gauge.with.dots.needle.67percent",
                pace.isIdeal ? .statusSuccess : .brandOrange
            ))
        }
        return pills
    }

    private var overviewDescription: String {
        if let mode = report.meetingType, mode != .interview {
            return "\(report.interviewerQuestions + report.candidateResponses) conversation turns captured"
        }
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

    // MARK: - Stat tiles

    /// One row of equal tiles that fills the width; wraps into a grid only
    /// when the report is shown somewhere too narrow for a single row.
    private var statTiles: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { statTileContent }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 112), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) { statTileContent }
        }
    }

    @ViewBuilder
    private var statTileContent: some View {
        Group {
            StatTile(icon: "clock", label: "Duration") {
                Text(report.formattedDuration)
            }

            if report.interviewerQuestions > 0 {
                StatTile(icon: "questionmark.bubble", label: report.meetingType == nil || report.meetingType == .interview ? "Questions" : "Speaker turns") {
                    CountUpText(value: report.interviewerQuestions, running: appeared, reduceMotion: reduceMotion)
                }
            }

            if report.candidateResponses > 0 {
                StatTile(icon: "person.wave.2", label: report.meetingType == nil || report.meetingType == .interview ? "Your answers" : "Your turns") {
                    CountUpText(value: report.candidateResponses, running: appeared, reduceMotion: reduceMotion)
                }
            }

            if (report.meetingType == nil || report.meetingType == .interview) && report.candidateWordsPerMinute > 0 && report.paceAssessment != nil {
                StatTile(icon: "metronome", label: "Words / min") {
                    CountUpText(value: report.candidateWordsPerMinute, running: appeared, reduceMotion: reduceMotion)
                }
            }

            if isInterviewReport && report.avgCandidateWordCount > 0 {
                StatTile(icon: "text.alignleft", label: "Words / answer") {
                    CountUpText(value: report.avgCandidateWordCount, running: appeared, reduceMotion: reduceMotion)
                }
            }
        }
    }

    // MARK: - Delivery

    @ViewBuilder
    private var deliverySection: some View {
        if let pace = report.paceAssessment {
            reportSurface {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        sectionTitle("Delivery", icon: "waveform.path", color: .brandOrangeSoft)
                        Spacer()
                        Label(
                            "\(pace.label) · \(report.candidateWordsPerMinute) wpm",
                            systemImage: pace.isIdeal ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                        )
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(pace.isIdeal ? Color.statusSuccess : Color.brandOrange)
                    }

                    PaceGauge(
                        wordsPerMinute: report.candidateWordsPerMinute,
                        drawn: appeared,
                        reduceMotion: reduceMotion
                    )

                    Text(paceAdvice(pace))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if report.candidateResponses > 1 && report.longestAnswerWords > 0 {
                        HStack(spacing: 14) {
                            compactFact("\(report.shortestAnswerWords)–\(report.longestAnswerWords)", label: "words, shortest to longest answer")
                        }
                    }
                }
            }
        }
    }

    private func paceAdvice(_ pace: (label: String, isIdeal: Bool)) -> String {
        if pace.isIdeal {
            return "Comfortable conversational speed — easy to follow without sounding rushed."
        }
        if report.candidateWordsPerMinute < 110 {
            return "A little slow. Leading with the point first, then the detail, usually lifts the pace naturally."
        }
        return "Faster than most listeners follow comfortably. A short pause after each key point helps."
    }

    // MARK: - Question mix

    @ViewBuilder
    private var questionMixSection: some View {
        let categories = report.sortedCategories
        if categories.count > 1 {
            reportSurface {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle("Question mix", icon: "square.stack.3d.up", color: .brandOrangeSoft)

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(categories.enumerated()), id: \.element.rawValue) { index, category in
                            CategoryBar(
                                name: category.displayName,
                                count: category.count,
                                fraction: report.categoryFraction(count: category.count),
                                drawn: appeared,
                                delay: Double(index) * 0.05,
                                reduceMotion: reduceMotion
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
            reportSurface(accent: true) {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle("Personalized feedback", icon: "sparkles", color: .brandOrangeSoft)

                    if reportService.isLoadingInsights {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Reviewing the captured conversation…")
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                            ShimmerLine(width: 260)
                            ShimmerLine(width: 220)
                            ShimmerLine(width: 180)
                        }
                    } else if let insights = report.aiInsights, !insights.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(insightBullets(from: insights).enumerated()), id: \.element) { index, bullet in
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(index + 1)")
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                        .foregroundStyle(Color.brandOrangeSoft)
                                        .frame(width: 18, height: 18)
                                        .background(Circle().fill(Color.brandOrange.opacity(0.14)))

                                    Text(bullet)
                                        .font(.system(size: 11.5, weight: .regular, design: .rounded))
                                        .foregroundStyle(.primary.opacity(0.88))
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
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
                        sectionTitle(report.meetingType == nil || report.meetingType == .interview ? "Questions" : "Captured discussion", icon: "text.bubble", color: .brandOrangeSoft)

                        Text("\(report.questionsAsked.count)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)

                        Spacer()

                        if questionsCollapse {
                            Button(showAllQuestions ? "Show less" : "Show all \(report.questionsAsked.count)") {
                                withAnimation(OverlayMotion.surface(OverlayMotion.medium)) {
                                    showAllQuestions.toggle()
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.brandOrangeSoft)
                        }
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visibleQuestions.enumerated()), id: \.element.id) { index, question in
                            questionRow(
                                question: question,
                                isLast: index == visibleQuestions.count - 1
                            )
                            .transition(.revealRise)
                        }
                    }
                }
            }
        }
    }

    private enum AnswerStatus {
        case answered(Int)
        case assisted(Int)
        case missing

        var icon: String {
            switch self {
            case .answered: return "checkmark"
            case .assisted: return "sparkles"
            case .missing: return "minus"
            }
        }

        var color: Color {
            switch self {
            case .answered: return .statusSuccess
            case .assisted: return .statusInfo
            case .missing: return .secondary
            }
        }

        var label: String {
            switch self {
            case .answered(let words): return "You answered · \(words) words"
            case .assisted(let words): return "AI assist · \(words) words"
            case .missing: return "No answer captured"
            }
        }
    }

    private func status(of question: ReportQuestion) -> AnswerStatus {
        if let words = question.answerWordCount, words > 0 { return .answered(words) }
        if let words = question.aiAnswerWordCount, words > 0 { return .assisted(words) }
        return .missing
    }

    /// Time into the session the question was asked, as `m:ss`.
    private func sessionOffset(of question: ReportQuestion) -> String? {
        guard report.durationSeconds > 0 else { return nil }
        let start = report.date.addingTimeInterval(-report.durationSeconds)
        let offset = Int(max(0, question.askedAt.timeIntervalSince(start)))
        guard Double(offset) <= report.durationSeconds + 1 else { return nil }
        return String(format: "%d:%02d", offset / 60, offset % 60)
    }

    private func questionRow(question: ReportQuestion, isLast: Bool) -> some View {
        let status = status(of: question)
        return HStack(alignment: .top, spacing: 12) {
            // Timeline rail: a node per question, joined by a hairline.
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(status.color.opacity(0.16))
                    Circle()
                        .strokeBorder(status.color.opacity(0.45), lineWidth: 0.8)
                    Image(systemName: status.icon)
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(status.color)
                }
                .frame(width: 20, height: 20)

                if !isLast {
                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 20)

            VStack(alignment: .leading, spacing: 6) {
                Text(question.text)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
                    .textSelection(.enabled)

                HStack(spacing: 8) {
                    if let offset = sessionOffset(of: question) {
                        Text(offset)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }

                    if isInterviewReport {
                    Text(categoryDisplayName(question.category))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))

                    Label(status.label, systemImage: status.icon)
                        .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
            }
            .padding(.bottom, isLast ? 0 : 14)
        }
    }

    // MARK: - Screen captures

    @ViewBuilder
    private var capturesSection: some View {
        let captures = report.captures ?? []
        if !captures.isEmpty {
            reportSurface {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        sectionTitle("Screen captures", icon: "camera.viewfinder", color: .brandOrangeSoft)
                        Text("\(captures.count)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .monospacedDigit()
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
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
    }

    // MARK: - Style helpers

    /// A section card. `accent` adds a faint brand wash from the top-leading
    /// corner — reserved for the hero and the AI feedback, so the eye lands
    /// on the summary first and the coaching second.
    private func reportSurface<Content: View>(
        accent: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(presentation == .embedded ? Color.settingsSurface : Color.adaptiveBackground)

                    if accent {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                RadialGradient(
                                    colors: [Color.brandOrange.opacity(colorScheme == .dark ? 0.13 : 0.08), .clear],
                                    center: .topLeading,
                                    startRadius: 0,
                                    endRadius: 340
                                )
                            )
                    }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        accent
                            ? AnyShapeStyle(LinearGradient(
                                colors: [Color.brandOrange.opacity(0.34), Color.primary.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                            : AnyShapeStyle(presentation == .embedded
                                ? Color.settingsStroke.opacity(0.45)
                                : Color.adaptiveStroke),
                        lineWidth: presentation == .embedded ? 0.5 : 0.7
                    )
            )
    }

    private func reportEyebrow(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(color)
            .tracking(0.8)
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
            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.12)))
            .overlay(Capsule().strokeBorder(color.opacity(0.22), lineWidth: 0.5))
    }

    private func compactFact(_ value: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.86))
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
    }

    private var reportBackground: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.14 : 0.03)

            LinearGradient(
                colors: [Color.brandOrange.opacity(0.035), .clear, Color.statusInfo.opacity(0.02)],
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

        if let recap = report.recap {
            lines.append("\nMeeting recap · Review before sharing\n" + recap.plainText)
        }

        if totalWords > 0 {
            lines.append("You spoke: \(talkRatioValue) of captured words")
            lines.append("Speaker spoke: \(speakerTalkRatioValue) of captured words")
        }

        if isInterviewReport, let pace = report.paceAssessment {
            lines.append("Pace: \(report.candidateWordsPerMinute) words/min (\(pace.label))")
        }

        if !report.questionsAsked.isEmpty {
            lines.append("")
            lines.append(isInterviewReport ? "Questions" : "Captured discussion")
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
                if isInterviewReport { lines.append("   \(categoryDisplayName(question.category)) · \(answer)") }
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

#if DEBUG
extension Notification.Name {
    static let debugReportScroll = Notification.Name("MeetingFlow.debugReportScroll")
}
#endif

private extension View {
    /// One-time entrance for a report section: rises a short distance out of a
    /// slight blur, staggered by `step`. Reduce Motion keeps a plain fade.
    func reportEntrance(_ appeared: Bool, step: Int, reduceMotion: Bool) -> some View {
        self
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared || reduceMotion ? 0 : 10)
            .blur(radius: appeared || reduceMotion ? 0 : OverlayMotion.swapBlur)
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.2)
                    : OverlayMotion.surface(0.5).delay(Double(step) * 0.05),
                value: appeared
            )
    }
}

/// Share of captured words: you against the other side of the call.
///
/// Two arcs with a small surface gap between them, drawn once on open. The
/// headline percentage is set in text ink; the arc colours carry identity and
/// the legend repeats both values, so nothing relies on colour alone.
private struct TalkShareRing: View {
    let youShare: Double
    let drawn: Bool
    let reduceMotion: Bool

    @State private var progress: Double = 0

    private let diameter: CGFloat = 92
    private let lineWidth: CGFloat = 10
    /// Gap between the two arcs, as a fraction of the circle (~3pt).
    private let gap: Double = 0.012

    private var you: Double { min(max(youShare, 0), 1) }
    private var hasBoth: Bool { you > 0.001 && you < 0.999 }
    private var youPercent: Int { Int((you * 100).rounded()) }
    private var youEnd: Double { hasBoth ? you - gap / 2 : you }
    private var speakerStart: Double { hasBoth ? you + gap / 2 : you }
    private var speakerEnd: Double { hasBoth ? 1 - gap / 2 : 1 }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                // Arcs start at 12 o'clock; only the arcs rotate, never the label.
                ZStack {
                    Circle()
                        .stroke(Color.primary.opacity(0.07), lineWidth: lineWidth)

                    Circle()
                        .trim(from: hasBoth ? gap / 2 : 0, to: max(0, youEnd) * progress)
                        .stroke(ReportPalette.you, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))

                    Circle()
                        .trim(
                            from: speakerStart,
                            to: speakerStart + max(0, speakerEnd - speakerStart) * progress
                        )
                        .stroke(ReportPalette.speaker, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                }
                .rotationEffect(.degrees(-90))

                VStack(spacing: 0) {
                    Text("\(youPercent)%")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                    Text("you spoke")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: diameter, height: diameter)

            HStack(spacing: 10) {
                legendItem(color: ReportPalette.you, label: "You", value: youPercent)
                legendItem(color: ReportPalette.speaker, label: "Speaker", value: 100 - youPercent)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Talk share")
        .accessibilityValue("You \(youPercent) percent, speaker \(100 - youPercent) percent of captured words")
        .help("Share of captured words — you \(youPercent)%, speaker \(100 - youPercent)%")
        .onAppear { if drawn { start() } }
        .onChange(of: drawn) { _, isDrawn in if isDrawn { start() } }
    }

    private func legendItem(color: Color, label: String, value: Int) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .foregroundStyle(.secondary)
            Text("\(value)%")
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.86))
        }
        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
    }

    private func start() {
        guard progress < 1 else { return }
        if reduceMotion {
            progress = 1
        } else {
            withAnimation(OverlayMotion.surface(0.9).delay(0.12)) { progress = 1 }
        }
    }
}

/// A headline number in a small tile.
private struct StatTile<Value: View>: View {
    let icon: String
    let label: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(label)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)

            value()
                .font(.system(size: 20, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
        )
        .accessibilityElement(children: .combine)
    }
}

/// An integer that rolls up from zero the first time it is shown.
private struct CountUpText: View {
    let value: Int
    let running: Bool
    let reduceMotion: Bool

    @State private var shown = 0

    var body: some View {
        Text("\(shown)")
            .contentTransition(.numericText(value: Double(shown)))
            .onAppear { if running { start() } }
            .onChange(of: running) { _, isRunning in if isRunning { start() } }
            .accessibilityLabel("\(value)")
    }

    private func start() {
        guard shown != value else { return }
        if reduceMotion {
            shown = value
        } else {
            withAnimation(OverlayMotion.surface(0.7).delay(0.15)) { shown = value }
        }
    }
}

/// Speaking pace on a 60–220 wpm track, with the natural 110–170 range marked.
private struct PaceGauge: View {
    let wordsPerMinute: Int
    let drawn: Bool
    let reduceMotion: Bool

    @State private var progress: Double = 0

    private let lower = 60.0
    private let upper = 220.0
    private let idealLow = 110.0
    private let idealHigh = 170.0
    private let trackHeight: CGFloat = 8
    private let marker: CGFloat = 14

    private func fraction(_ wpm: Double) -> Double {
        (min(max(wpm, lower), upper) - lower) / (upper - lower)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width
                let target = fraction(Double(wordsPerMinute))
                let x = width * target * progress

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.07))
                        .frame(height: trackHeight)

                    // The natural range.
                    Capsule()
                        .fill(Color.statusSuccess.opacity(0.22))
                        .frame(width: width * (fraction(idealHigh) - fraction(idealLow)), height: trackHeight)
                        .offset(x: width * fraction(idealLow))

                    Circle()
                        .fill(ReportPalette.you)
                        .overlay(Circle().strokeBorder(Color.adaptiveBackground, lineWidth: 2))
                        .frame(width: marker, height: marker)
                        .offset(x: min(max(0, x - marker / 2), width - marker))
                }
                .frame(height: marker)
            }
            .frame(height: marker)

            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .topLeading) {
                    Text("Slow")
                    Text("Natural · 110–170")
                        .fixedSize()
                        .frame(width: width * (fraction(idealHigh) - fraction(idealLow)))
                        .offset(x: width * fraction(idealLow))
                    Text("Rushed")
                        .frame(width: width, alignment: .trailing)
                }
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            }
            .frame(height: 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speaking pace")
        .accessibilityValue("\(wordsPerMinute) words per minute; natural range is 110 to 170")
        .help("\(wordsPerMinute) words per minute — natural conversation is about 110–170")
        .onAppear { if drawn { start() } }
        .onChange(of: drawn) { _, isDrawn in if isDrawn { start() } }
    }

    private func start() {
        guard progress < 1 else { return }
        if reduceMotion {
            progress = 1
        } else {
            withAnimation(OverlayMotion.surface(0.8).delay(0.2)) { progress = 1 }
        }
    }
}

/// One row of the question mix: category, a single-hue bar, and the count.
private struct CategoryBar: View {
    let name: String
    let count: Int
    let fraction: Double
    let drawn: Bool
    let delay: Double
    let reduceMotion: Bool

    @State private var progress: Double = 0

    var body: some View {
        HStack(spacing: 10) {
            Text(name)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 92, alignment: .leading)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.05))
                    Capsule()
                        .fill(ReportPalette.you)
                        .frame(width: max(8, geometry.size.width * fraction * progress))
                }
            }
            .frame(height: 8)

            Text("\(count)")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary.opacity(0.86))
                .frame(width: 22, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .help("\(count) \(name.lowercased()) question\(count == 1 ? "" : "s")")
        .onAppear { if drawn { start() } }
        .onChange(of: drawn) { _, isDrawn in if isDrawn { start() } }
    }

    private func start() {
        guard progress < 1 else { return }
        if reduceMotion {
            progress = 1
        } else {
            withAnimation(OverlayMotion.surface(0.7).delay(0.25 + delay)) { progress = 1 }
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
                    .fill(isHovering ? color.opacity(0.14) : Color.primary.opacity(0.0001))
                    .frame(width: 30, height: 30)

                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isHovering ? color : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(Circle())
        }
        .buttonStyle(ReportPressStyle())
        .animation(OverlayMotion.hover, value: isHovering)
        .onHover { isHovering = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

private struct ReportPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(OverlayMotion.press, value: configuration.isPressed)
    }
}
