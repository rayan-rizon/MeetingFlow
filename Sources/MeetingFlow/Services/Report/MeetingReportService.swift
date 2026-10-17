import Foundation
import AppKit
import CoreText

// MARK: - MeetingReportService

/// Service that generates post-meeting reports from in-memory session data.
/// Stats and saving are local. Creating or finalizing notes is an explicit,
/// server-metered action gated by the meeting-insights entitlement.
@MainActor
public final class MeetingReportService: ObservableObject {
    public static let shared = MeetingReportService()
    private let generate: @MainActor (String) async throws -> String
    private let allowed: @MainActor () -> Bool
    private let accountID: @MainActor () -> String?
    private let beginUsage: @MainActor () -> UUID
    private let finishUsage: @MainActor (UUID) -> Void
    private let persist: @MainActor (MeetingReport) -> Void

    init(
        generate: @escaping @MainActor (String) async throws -> String = { prompt in
            try await GeminiAPIClient.shared.generateResponse(prompt: prompt, model: AppConfig.primaryGeminiModel,
                temperature: 0.1, maxOutputTokens: 2048, capability: "meeting_insights")
        },
        allowed: @escaping @MainActor () -> Bool = { SubscriptionService.shared.canUseAIInsights && SubscriptionService.shared.canStartBillableRequest },
        accountID: @escaping @MainActor () -> String? = { SupabaseService.shared.currentUser?.id },
        beginUsage: @escaping @MainActor () -> UUID = { SubscriptionService.shared.beginMeteredAIRequest() },
        finishUsage: @escaping @MainActor (UUID) -> Void = { SubscriptionService.shared.finishMeteredAIRequest($0) },
        persist: @escaping @MainActor (MeetingReport) -> Void = { SessionStore.shared.updateReport($0) }
    ) {
        self.generate = generate; self.allowed = allowed; self.accountID = accountID
        self.beginUsage = beginUsage; self.finishUsage = finishUsage; self.persist = persist
    }

    // MARK: - Published State

    /// The current report (set after meeting stops, cleared on new session).
    @Published public private(set) var currentReport: MeetingReport?

    /// Whether AI insights are currently loading.
    @Published public private(set) var isLoadingInsights = false

    /// Error message if AI insights generation fails.
    @Published public var insightsError: String?
    @Published public private(set) var notesReportID: UUID?

    private var insightsTask: Task<Void, Never>?
    private var operationID = UUID()
    private var capturedTurns: [ConversationTurn] = []
    private var capturedReportID: UUID?

    public func turns(for report: MeetingReport) -> [ConversationTurn] {
        if let saved = SessionStore.shared.sessions.first(where: { $0.report?.id == report.id }) { return saved.turns }
        return capturedReportID == report.id ? capturedTurns : []
    }

    func awaitNotes() async { await insightsTask?.value }

    private func latestReport(_ report: MeetingReport) -> MeetingReport {
        SessionStore.shared.sessions.first(where: { $0.report?.id == report.id })?.report
            ?? (currentReport?.id == report.id ? currentReport : nil) ?? report
    }

    public func updateRecap(_ recap: MeetingRecap, for report: MeetingReport) {
        var updated = report
        updated.recap = recap
        if currentReport?.id == report.id { currentReport = updated }
        persist(updated)
    }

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
        insightsTask?.cancel()
        operationID = UUID()
        isLoadingInsights = false
        insightsError = nil
        notesReportID = nil

        var report = MeetingReport.build(
            turns: turns,
            responses: responses,
            profileName: profileName,
            sessionCost: sessionCost,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            sessionStartedAt: sessionStartedAt,
            captures: captures
        )

        report.recap = LiveMeetingNotesService.shared.recap
        report.meetingType = ProfileManager.shared.activeProfile.meetingType
        report.answerLanguage = ProfileManager.shared.activeProfile.interviewLanguage
        capturedTurns = turns
        capturedReportID = report.id
        currentReport = report
        EventBus.shared.publish(.meetingReportReady(report))
        AppLogger.app.info("MeetingReportService: report generated — \(report.interviewerQuestions) questions, \(report.formattedDuration)")

        // Stopping saves locally. Create/finalize is an explicit, metered action.
    }

    // MARK: - AI recap (server-metered provider usage)

    /// Generate AI-powered insights from the session transcript.
    /// Uses the primary answer model (GPT-6 Luna).
    public func finalizeNotes(for report: MeetingReport, turns: [ConversationTurn]) {
        let report = latestReport(report)
        guard !isLoadingInsights, allowed(), let account = accountID(),
              turns.contains(where: { $0.speaker != .ai && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              report.recap?.needsUpdate(for: turns) != false else { return }
        let key = UUID()
        operationID = key
        notesReportID = report.id
        isLoadingInsights = true
        insightsError = nil
        let prompt = MeetingRecapBuilder.prompt(turns: turns, language: report.answerLanguage ?? ProfileManager.shared.activeProfile.interviewLanguage)
        let startedAt = report.date.addingTimeInterval(-report.durationSeconds)
        let meteredRequest = beginUsage()
        insightsTask = Task {
            defer {
                finishUsage(meteredRequest)
                if operationID == key { isLoadingInsights = false }
            }
            do {
                let text = try await generate(prompt)
                guard !Task.isCancelled, operationID == key, accountID() == account else { return }
                let latest = latestReport(report)
                var updated = latest
                updated.recap = try MeetingRecapBuilder.parse(text, turns: turns, startedAt: startedAt)
                    .preservingReviews(from: latest.recap)
                if currentReport?.id == report.id { currentReport = updated }
                persist(updated)
            } catch is CancellationError {
                // A new meeting or account replaced this request.
            } catch {
                guard operationID == key, accountID() == account else { return }
                insightsError = "Couldn't update notes. Your previous notes and transcript are still saved. Try again."
            }
        }
    }

    #if DEBUG
    public func showSampleMeetingRecap(live: Bool = false) {
        let start = Date().addingTimeInterval(-120)
        let turns = [
            ConversationTurn(speaker: .interviewer, text: "We agreed to ship the smaller scope.", timestamp: start.addingTimeInterval(10), confidence: 1),
            ConversationTurn(speaker: .candidate, text: "Rayan will send the proposal by Friday.", timestamp: start.addingTimeInterval(35), confidence: 1),
            ConversationTurn(speaker: .interviewer, text: "Who will review the final design?", timestamp: start.addingTimeInterval(60), confidence: 1)
        ]
        insightsTask?.cancel()
        isLoadingInsights = false
        insightsError = nil
        var report = MeetingReport.build(turns: turns, responses: [], profileName: "Sample client call", sessionCost: 0, inputTokens: 0, outputTokens: 0, sessionStartedAt: start)
        report.meetingType = .clientCall
        if !live {
            let json = #"{"summary":[{"text":"The team agreed on a smaller scope.","source":0,"quote":"We agreed to ship the smaller scope."}],"decisions":[{"text":"Ship the smaller scope.","source":0,"quote":"We agreed to ship the smaller scope."}],"actions":[{"text":"Send the proposal.","source":1,"quote":"Rayan will send the proposal by Friday.","owner":"Rayan","due":"Friday"}],"openQuestions":[{"text":"Who will review the final design?","source":2,"quote":"Who will review the final design?"}]}"#
            report.recap = try? MeetingRecapBuilder.parse(json, turns: turns, startedAt: start)
        }
        currentReport = report
        if live && SubscriptionService.shared.canUseAIInsights {
            finalizeNotes(for: report, turns: turns)
        }
    }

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

    static let sampleProfileName = "Debug sample"

    /// Saves three sample meetings to history (`meetingflow://debug/seed-history`)
    /// for checking the Meetings page; `/clear-samples` removes them. Debug only.
    public func seedSampleHistory() {
        func build(_ lines: [(SpeakerLabel, String, TimeInterval, QuestionCategory)], endingDaysAgo days: Double,
                   type: MeetingType, recapJSON: String?, insights: String? = nil) {
            var clock = Date().addingTimeInterval(-days * 86_400 - lines.map(\.2).reduce(0, +))
            let start = clock
            let turns = lines.map { speaker, text, gap, category -> ConversationTurn in
                clock = clock.addingTimeInterval(gap)
                return ConversationTurn(speaker: speaker, text: text, timestamp: clock, confidence: 0.95, questionCategory: category)
            }
            var report = MeetingReport.build(turns: turns, responses: [], profileName: Self.sampleProfileName,
                                             sessionCost: 0, inputTokens: 0, outputTokens: 0, sessionStartedAt: nil)
            report.meetingType = type
            report.aiInsights = insights
            if let recapJSON { report.recap = try? MeetingRecapBuilder.parse(recapJSON, turns: turns, startedAt: start) }
            SessionStore.shared.saveSession(turns: turns, profileName: Self.sampleProfileName, report: report)
        }
        let answer = "I owned the rollout end to end. We shipped behind a flag, watched error rates for a week and cut crash reports by forty percent."
        build([
            (.interviewer, "Thanks for joining. Tell me about yourself and what you're working on right now.", 15, .behavioral),
            (.candidate, "I'm an iOS engineer at a payments startup. " + answer, 9, .unknown),
            (.ai, "**Lead with impact:** I own the checkout experience end to end and recently cut crashes by 40%.", 2, .unknown),
            (.interviewer, "Walk me through a time you handled a production outage.", 80, .behavioral),
            (.candidate, "Last spring our sync service failed at peak. I rolled back within ten minutes, then wrote the postmortem and added a canary.", 8, .unknown),
            (.interviewer, "How would you design a rate limiter for a public API?", 120, .systemDesign),
            (.candidate, "I'd start with a token bucket per API key, stored in Redis, and return retry-after headers.", 10, .unknown),
            (.interviewer, "Great. We'll send you the take-home by Friday and the panel will follow next week.", 140, .unknown),
            (.candidate, "Sounds good. I will send my availability for the panel tonight.", 6, .unknown),
        ], endingDaysAgo: 0, type: .interview, recapJSON: #"{"title":"Senior iOS engineer first round","summary":[{"text":"Walked through current iOS work and a 40% crash reduction.","source":1,"quote":"I'm an iOS engineer at a payments startup."},{"text":"Discussed a production outage: rollback in ten minutes, postmortem, canary.","source":4,"quote":"I rolled back within ten minutes"},{"text":"Designed a per-key token bucket rate limiter backed by Redis.","source":6,"quote":"token bucket per API key, stored in Redis"}],"decisions":[],"actions":[{"text":"Send the take-home assignment.","source":7,"quote":"We'll send you the take-home by Friday","owner":null,"due":"Friday"},{"text":"Send availability for the panel.","source":8,"quote":"I will send my availability for the panel tonight.","owner":null,"due":"tonight"}],"openQuestions":[]}"#,
              insights: "• Your outage story was concrete: signal, rollback, follow-up. Lead with that structure every time.\n• The rate limiter answer jumped to implementation. State requirements and limits first.")
        build([
            (.interviewer, "Let's go over the renewal. Budget is approved for twelve months, but legal wants the data processing addendum first.", 20, .unknown),
            (.candidate, "Understood. Alex will send the signed addendum by Wednesday.", 30, .unknown),
            (.interviewer, "We agreed to keep the current seat count and revisit in Q2.", 60, .unknown),
            (.interviewer, "Who owns the SSO migration on your side? That's still unclear.", 90, .unknown),
        ], endingDaysAgo: 1, type: .clientCall, recapJSON: #"{"title":"Acme renewal and addendum","summary":[{"text":"Twelve-month budget is approved; legal needs the data processing addendum.","source":0,"quote":"Budget is approved for twelve months"}],"decisions":[{"text":"Keep the current seat count and revisit in Q2.","source":2,"quote":"We agreed to keep the current seat count and revisit in Q2."}],"actions":[{"text":"Send the signed addendum.","source":1,"quote":"Alex will send the signed addendum by Wednesday.","owner":"Alex","due":"Wednesday"}],"openQuestions":[{"text":"Who owns the SSO migration?","source":3,"quote":"Who owns the SSO migration on your side?"}]}"#)
        build([
            (.interviewer, "Quick sync on the launch checklist. Design is done, QA starts Monday.", 10, .unknown),
            (.candidate, "I still need the final copy for the onboarding screens.", 25, .unknown),
        ], endingDaysAgo: 12, type: .meeting, recapJSON: nil)
    }

    public func clearSampleHistory() {
        for summary in SessionStore.shared.summaries where summary.profileName == Self.sampleProfileName {
            SessionStore.shared.deleteSession(id: summary.id)
        }
    }
    #endif

    // MARK: - Dismiss

    /// Clear the current report (called on new session).
    public func dismissReport() {
        operationID = UUID()
        insightsTask?.cancel()
        insightsTask = nil
        currentReport = nil
        isLoadingInsights = false
        insightsError = nil
        notesReportID = nil
        capturedTurns = []
        capturedReportID = nil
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
    public func exportToPDF(report: MeetingReport, directory: URL? = nil) -> URL? {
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

        if let recap = report.recap {
            drawText("MEETING RECAP · Review before sharing", x: margin, fontSize: 14, bold: true)
            for line in recap.plainText.components(separatedBy: "\n") {
                drawText(line, x: margin, fontSize: 11)
            }
            currentY -= 16
        }

        // Stats
        drawText("SESSION STATISTICS", x: margin, fontSize: 14, bold: true, color: NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0))
        currentY -= 4

        drawText("Duration: \(report.formattedDuration)", x: margin + 10, fontSize: 12)
        let interview = report.meetingType == nil || report.meetingType == .interview
        drawText("\(interview ? "Questions" : "Speaker turns"): \(report.interviewerQuestions)", x: margin + 10, fontSize: 12)
        drawText("\(interview ? "Your responses" : "Your turns"): \(report.candidateResponses)", x: margin + 10, fontSize: 12)
        if interview && report.avgCandidateWordCount > 0 {
            drawText("Avg Words per Answer: ~\(report.avgCandidateWordCount)", x: margin + 10, fontSize: 12)
        }
        drawText("AI Assists: \(report.aiResponsesGenerated)", x: margin + 10, fontSize: 12)
        currentY -= 16

        // Category Breakdown
        if interview && !report.categoryBreakdown.isEmpty {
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

        // Footer
        currentY -= 30
        drawText("Generated by Meeting Flow • \(dateFormatter.string(from: Date()))", x: margin, fontSize: 9, color: .gray)

        pdfContext.endPage()
        pdfContext.closePDF()

        // Save to Downloads
        let downloadsURL = directory ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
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
