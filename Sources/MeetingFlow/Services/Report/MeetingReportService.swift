import Foundation
import AppKit
import CoreText

// MARK: - MeetingReportService

/// Service that generates post-meeting reports from in-memory session data.
/// Core stats are computed locally (zero cost). AI Insights uses a single
/// flash-lite call (~1 credit) and is gated behind paid subscriptions.
@MainActor
public final class MeetingReportService: ObservableObject {
    public static let shared = MeetingReportService()
    private init() {}

    // MARK: - Published State

    /// The current report (set after meeting stops, cleared on new session).
    @Published public private(set) var currentReport: MeetingReport?

    /// Whether AI insights are currently loading.
    @Published public private(set) var isLoadingInsights = false

    /// Error message if AI insights generation fails.
    @Published public var insightsError: String?

    private var insightsTask: Task<Void, Never>?

    // MARK: - Generate Report (Local — Free)

    /// Build and publish a report from in-memory session data.
    /// Call this before stopping the audio pipeline so data is still available.
    public func generateReport(
        turns: [ConversationTurn],
        responses: [AIResponse],
        profileName: String,
        sessionCost: Double,
        inputTokens: Int,
        outputTokens: Int,
        sessionStartedAt: Date? = nil,
        captures: [ReportCapture] = []
    ) {
        // A session with captures but no speech is still a session — the
        // extracted problems and generated solutions never depended on audio.
        guard !turns.isEmpty || !captures.isEmpty else { return }

        let report = MeetingReport.build(
            turns: turns,
            responses: responses,
            profileName: profileName,
            sessionCost: sessionCost,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            sessionStartedAt: sessionStartedAt,
            captures: captures
        )

        currentReport = report
        EventBus.shared.publish(.meetingReportReady(report))
        AppLogger.app.info("MeetingReportService: report generated — \(report.interviewerQuestions) questions, \(report.formattedDuration)")

        // Auto-generate AI insights for paid users. Needs a transcript to say
        // anything useful — a capture-only session has nothing to reflect on.
        if SubscriptionService.shared.canUseAIInsights && !turns.isEmpty {
            generateAIInsights(for: report, turns: turns, responses: responses)
        }
    }

    // MARK: - AI Insights (Paid — 1 Credit)

    /// Generate AI-powered insights from the session transcript.
    /// Uses the primary answer model (GPT-6 Luna).
    private func generateAIInsights(
        for report: MeetingReport,
        turns: [ConversationTurn],
        responses: [AIResponse]
    ) {
        insightsTask?.cancel()
        isLoadingInsights = true
        insightsError = nil

        // Build a compact transcript summary (not the full text — saves tokens)
        let transcriptSummary = Self.buildCompactSummary(turns: turns, responses: responses)

        // Feed the locally-measured facts in explicitly. Without them the model
        // invented plausible-sounding but unfounded observations about pacing and
        // balance; with them it can only restate and interpret what was measured.
        var measured: [String] = [
            "Duration: \(report.formattedDuration)",
            "Questions asked: \(report.interviewerQuestions)",
            "Top question category: \(report.topCategory)",
        ]
        if report.candidateWordTotal + report.speakerWordTotal > 0 {
            measured.append("Share of words spoken by the candidate: \(Int((report.candidateTalkRatio * 100).rounded()))%")
        }
        if report.avgCandidateWordCount > 0 {
            measured.append("Average answer length: \(report.avgCandidateWordCount) words")
        }
        if report.candidateResponses > 1 && report.longestAnswerWords > 0 {
            measured.append("Answer length range: \(report.shortestAnswerWords)–\(report.longestAnswerWords) words")
        }
        if let pace = report.paceAssessment {
            measured.append("Speaking pace: \(report.candidateWordsPerMinute) words/min (\(pace.label))")
        }
        let unanswered = report.questionsAsked.filter {
            ($0.answerWordCount ?? 0) == 0 && ($0.aiAnswerWordCount ?? 0) == 0
        }
        if !unanswered.isEmpty {
            measured.append("Questions with no captured candidate answer or AI assist: \(unanswered.count)")
        }

        let prompt = """
        You are an expert interview and meeting coach. Write feedback for the candidate about the session below.

        Profile: \(report.profileName)

        Measured facts (these are accurate — do not contradict them):
        \(measured.map { "- \($0)" }.joined(separator: "\n"))

        Transcript Summary:
        \(transcriptSummary)

        Write exactly 4-5 bullet points, each a single concise sentence starting with "•":
        1. What the candidate handled well, quoting or naming a specific moment.
        2. The weakest answer or clearest missed opportunity, named specifically.
        3. One observation about communication patterns, grounded in the measured facts above.
        4. One concrete, actionable change for next time.

        Rules:
        - Address the candidate as "you".
        - Refer to actual content from the transcript. Never invent details, numbers, employers, or moments that are not present above.
        - If the transcript is too short to judge something, say so plainly instead of guessing.
        - No headers, no numbering, no preamble.
        """

        insightsTask = Task { [weak self] in
            do {
                let text = try await GeminiAPIClient.shared.generateResponse(
                    prompt: prompt,
                    model: AppConfig.primaryGeminiModel,
                    temperature: 0.4,
                    maxOutputTokens: 512,
                    capability: "meeting_insights"
                )

                guard !Task.isCancelled else { return }

                await MainActor.run { [weak self] in
                    guard let self, var report = self.currentReport else { return }
                    report.aiInsights = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.currentReport = report
                    self.isLoadingInsights = false
                    AppLogger.app.info("MeetingReportService: AI insights generated")
                }
            } catch is CancellationError {
                // Normal cancellation
            } catch {
                await MainActor.run { [weak self] in
                    self?.isLoadingInsights = false
                    self?.insightsError = "Couldn't generate insights right now."
                    AppLogger.app.warning("MeetingReportService: AI insights failed — \(error.localizedDescription)")
                }
            }
        }
    }

    #if DEBUG
    /// Shows a realistic sample report without a meeting, for checking the
    /// report UI (`meetingflow://debug/report`). Not saved, no AI call.
    public func showSampleReport() {
        let start = Date().addingTimeInterval(-14 * 60 - 32)
        var clock = start
        func turn(_ speaker: SpeakerLabel, _ text: String, after seconds: TimeInterval,
                  _ category: QuestionCategory = .unknown) -> ConversationTurn {
            clock = clock.addingTimeInterval(seconds)
            return ConversationTurn(speaker: speaker, text: text, timestamp: clock,
                                    confidence: 0.95, questionCategory: category)
        }
        let answer = String(repeating: "I owned the rollout end to end and measured the result carefully. ", count: 9)
        let turns = [
            turn(.interviewer, "Tell me about yourself and what you are working on right now.", after: 20, .behavioral),
            turn(.candidate, answer, after: 8),
            turn(.interviewer, "Walk me through a time you handled a production outage.", after: 95, .behavioral),
            turn(.candidate, answer + answer, after: 6),
            turn(.interviewer, "How would you design a rate limiter for a public API?", after: 140, .systemDesign),
            turn(.candidate, answer, after: 10),
            turn(.interviewer, "What is the difference between a process and a thread?", after: 120, .technical),
            turn(.interviewer, "How do you handle disagreement with a senior engineer?", after: 90, .behavioral),
            turn(.candidate, answer, after: 7),
            turn(.interviewer, "Why do you want to join this team?", after: 150, .cultureFit),
            turn(.candidate, String(answer.prefix(240)), after: 5),
        ]
        var report = MeetingReport.build(
            turns: turns, responses: [], profileName: "Senior iOS Engineer",
            sessionCost: 0, inputTokens: 0, outputTokens: 0, sessionStartedAt: start
        )
        report.aiInsights = """
        • Your outage story was concrete: you named the signal, the rollback and the follow-up test. Lead with that structure every time.
        • The system design answer jumped to implementation. State requirements and limits first, then the design.
        • You skipped the process vs thread question. A one-line answer beats silence — buy time by restating it.
        """
        insightsTask?.cancel()
        isLoadingInsights = false
        insightsError = nil
        currentReport = report
    }
    #endif

    // MARK: - Dismiss

    /// Clear the current report (called on new session).
    public func dismissReport() {
        insightsTask?.cancel()
        insightsTask = nil
        currentReport = nil
        isLoadingInsights = false
        insightsError = nil
    }

    // MARK: - Compact Summary Builder

    /// Builds a token-efficient summary of the session for the AI prompt.
    /// Extracts key Q&A pairs rather than sending the full transcript.
    static func buildCompactSummary(turns: [ConversationTurn], responses: [AIResponse]) -> String {
        var summary: [String] = []

        for turn in turns.filter({ $0.speaker != .ai }).prefix(20) {
            let label = turn.speaker == .interviewer ? "Speaker" : "You"
            var entry = "\(label) [\(turn.questionCategory.rawValue)]: \(turn.text.prefix(220))"

            if turn.speaker == .interviewer,
               let response = responses.first(where: { $0.questionText == turn.text }) {
                entry += "\nAI assist: \(response.text.prefix(160))"
            }

            summary.append(entry)
        }

        return summary.isEmpty ? "No transcribed speech was captured." : summary.joined(separator: "\n\n")
    }

    // MARK: - PDF Export

    /// Generate a PDF document from the report data.
    /// Returns the file URL of the saved PDF, or nil on failure.
    public func exportToPDF(report: MeetingReport) -> URL? {
        let pdfData = NSMutableData()
        let pageWidth: CGFloat = 612  // US Letter
        let pageHeight: CGFloat = 792
        let margin: CGFloat = 50

        var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return nil
        }

        // AppKit's NSAttributedString.draw(at:) requires an active NSGraphicsContext.
        // Without this, short text lines silently fail to render in the PDF.
        let nsGraphicsContext = NSGraphicsContext(cgContext: pdfContext, flipped: false)
        NSGraphicsContext.current = nsGraphicsContext
        defer { NSGraphicsContext.current = nil }

        var currentY: CGFloat = pageHeight - margin
        let contentWidth = pageWidth - margin * 2

        func startNewPage() {
            pdfContext.beginPage(mediaBox: &mediaBox)
            currentY = pageHeight - margin
        }

        func checkPageBreak(needed: CGFloat) {
            if currentY - needed < margin {
                pdfContext.endPage()
                startNewPage()
            }
        }

        func drawText(_ text: String, x: CGFloat, fontSize: CGFloat, bold: Bool = false, color: NSColor = .black) {
            let font: NSFont = bold
                ? NSFont.boldSystemFont(ofSize: fontSize)
                : NSFont.systemFont(ofSize: fontSize)

            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color
            ]

            let attributedString = NSAttributedString(string: text, attributes: attributes)
            let textSize = attributedString.size()

            // Wrap long text
            let maxWidth = contentWidth - (x - margin)
            if textSize.width > maxWidth {
                let framesetter = CTFramesetterCreateWithAttributedString(attributedString)
                let fitRange = CFRangeMake(0, 0)
                let suggestedSize = CTFramesetterSuggestFrameSizeWithConstraints(
                    framesetter,
                    fitRange,
                    nil,
                    CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                    nil
                )

                checkPageBreak(needed: suggestedSize.height + 4)

                let framePath = CGPath(rect: CGRect(x: x, y: currentY - suggestedSize.height, width: maxWidth, height: suggestedSize.height), transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, attributedString.length), framePath, nil)
                CTFrameDraw(frame, pdfContext)
                currentY -= suggestedSize.height + 4
            } else {
                checkPageBreak(needed: textSize.height + 4)
                attributedString.draw(at: NSPoint(x: x, y: currentY - textSize.height))
                currentY -= textSize.height + 4
            }
        }

        // Page 1
        startNewPage()

        // Title
        drawText("Meeting Flow — Session Report", x: margin, fontSize: 22, bold: true)
        currentY -= 8

        // Date & Profile
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .long
        dateFormatter.timeStyle = .short
        drawText(dateFormatter.string(from: report.date), x: margin, fontSize: 12, color: .darkGray)
        drawText("Profile: \(report.profileName)", x: margin, fontSize: 12, color: .darkGray)
        currentY -= 16

        // Separator
        pdfContext.setStrokeColor(NSColor.separatorColor.cgColor)
        pdfContext.setLineWidth(0.5)
        pdfContext.move(to: CGPoint(x: margin, y: currentY))
        pdfContext.addLine(to: CGPoint(x: pageWidth - margin, y: currentY))
        pdfContext.strokePath()
        currentY -= 20

        // Stats
        drawText("SESSION STATISTICS", x: margin, fontSize: 14, bold: true, color: NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0))
        currentY -= 4

        drawText("Duration: \(report.formattedDuration)", x: margin + 10, fontSize: 12)
        drawText("Interviewer Questions: \(report.interviewerQuestions)", x: margin + 10, fontSize: 12)
        drawText("Your Responses: \(report.candidateResponses)", x: margin + 10, fontSize: 12)
        if report.avgCandidateWordCount > 0 {
            drawText("Avg Words per Answer: ~\(report.avgCandidateWordCount)", x: margin + 10, fontSize: 12)
        }
        drawText("AI Assists: \(report.aiResponsesGenerated)", x: margin + 10, fontSize: 12)
        drawText("Avg Confidence: \(String(format: "%.0f%%", report.avgConfidence * 100))", x: margin + 10, fontSize: 12)
        drawText("Avg Response Time: \(report.avgResponseLatencyMs)ms", x: margin + 10, fontSize: 12)
        currentY -= 16

        // Category Breakdown
        if !report.categoryBreakdown.isEmpty {
            drawText("QUESTION BREAKDOWN", x: margin, fontSize: 14, bold: true, color: NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0))
            currentY -= 4

            for entry in report.sortedCategories {
                drawText("\(entry.displayName): \(entry.count)", x: margin + 10, fontSize: 12)
            }
            currentY -= 16
        }

        // AI Insights
        if let insights = report.aiInsights, !insights.isEmpty {
            drawText("AI INSIGHTS", x: margin, fontSize: 14, bold: true, color: NSColor(red: 0.5, green: 0.2, blue: 0.8, alpha: 1.0))
            currentY -= 4

            let lines = insights.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            for line in lines {
                drawText(line, x: margin + 10, fontSize: 12)
            }
            currentY -= 16
        }

        // Performance
        drawText("PERFORMANCE", x: margin, fontSize: 14, bold: true, color: NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0))
        currentY -= 4

        drawText("Total Input Tokens: \(report.totalInputTokens)", x: margin + 10, fontSize: 11, color: .darkGray)
        drawText("Total Output Tokens: \(report.totalOutputTokens)", x: margin + 10, fontSize: 11, color: .darkGray)
        drawText("Estimated Cost: $\(String(format: "%.4f", report.estimatedCost))", x: margin + 10, fontSize: 11, color: .darkGray)

        // Footer
        currentY -= 30
        drawText("Generated by Meeting Flow • \(dateFormatter.string(from: Date()))", x: margin, fontSize: 9, color: .gray)

        pdfContext.endPage()
        pdfContext.closePDF()

        // Save to Downloads
        let downloadsURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
        let safeProfileName = report.profileName.replacingOccurrences(of: " ", with: "-")
        let dateString = DateFormatter.localizedString(from: report.date, dateStyle: .short, timeStyle: .none)
            .replacingOccurrences(of: "/", with: "-")
        let fileName = "MeetingFlow-Report-\(safeProfileName)-\(dateString).pdf"
        let fileURL = downloadsURL.appendingPathComponent(fileName)

        do {
            try pdfData.write(to: fileURL, options: .atomic)
            AppLogger.app.info("MeetingReportService: PDF exported to \(fileURL.path)")
            return fileURL
        } catch {
            AppLogger.app.error("MeetingReportService: PDF export failed — \(error.localizedDescription)")
            return nil
        }
    }
}
