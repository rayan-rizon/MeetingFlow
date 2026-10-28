import XCTest
import MeetingFlowCore
@testable import MeetingFlow

/// Auto-detect, mute-aware microphone, follow-up email, Slack/Notion export
/// and full-text meeting search: the Mac glue around the shared core.
final class MeetingFollowThroughTests: XCTestCase {

    // MARK: Fixtures

    private func recap() throws -> (MeetingRecap, [MeetingFlow.ConversationTurn]) {
        let turns = [
            MeetingFlow.ConversationTurn(speaker: .interviewer, text: "We agreed the enterprise tier stays at forty dollars.", confidence: 1),
            MeetingFlow.ConversationTurn(speaker: .candidate, text: "Sam will send the revised deck by Friday.", confidence: 1),
        ]
        let json = #"""
        {"title":"Pricing review","summary":[{"text":"Reviewed enterprise pricing","source":0,"quote":"We agreed the enterprise tier stays at forty dollars."}],
         "decisions":[{"text":"Enterprise stays at $40","source":0,"quote":"We agreed the enterprise tier stays at forty dollars."}],
         "actions":[{"text":"Send revised deck","source":1,"quote":"Sam will send the revised deck by Friday.","owner":"Sam","due":"Friday"}],
         "openQuestions":[]}
        """#
        return (try MeetingRecapBuilder.parse(json, turns: turns, startedAt: turns[0].timestamp), turns)
    }

    // MARK: Search

    func testSearchDocumentCarriesTitleNotesAndSpokenTurnsButNotAIAnswers() throws {
        var (notes, turns) = try recap()
        notes.followUpDraft = "Subject: Thanks\n\nHi team"
        turns.append(MeetingFlow.ConversationTurn(speaker: .ai, text: "Suggested answer about kubernetes", confidence: 1))
        var report = MeetingReport.build(turns: turns, responses: [], profileName: "Acme", sessionCost: 0, inputTokens: 0, outputTokens: 0, sessionStartedAt: turns[0].timestamp)
        report.recap = notes
        let session = InterviewSession(profileName: "Acme", turns: turns, report: report)
        let doc = MeetingSearchService.document(for: session, summary: session.summary)
        XCTAssertEqual(doc.meetingId, session.id.uuidString)
        XCTAssertTrue(doc.passages.contains { $0.field == .title && $0.text == "Acme" })
        XCTAssertTrue(doc.passages.contains { $0.field == .notes && $0.text == "Send revised deck" })
        XCTAssertTrue(doc.passages.contains { $0.field == .notes && $0.text.contains("Hi team") })
        XCTAssertTrue(doc.passages.contains { $0.field == .transcript && $0.speaker != nil && $0.text.hasPrefix("Sam will") })
        XCTAssertFalse(doc.passages.contains { $0.text.contains("kubernetes") })
    }

    @MainActor func testSearchFindsSpokenWordsAndForgetsDeletedMeetings() async throws {
        let (notes, turns) = try recap()
        var report = MeetingReport.build(turns: turns, responses: [], profileName: "Acme", sessionCost: 0, inputTokens: 0, outputTokens: 0, sessionStartedAt: turns[0].timestamp)
        report.recap = notes
        let session = InterviewSession(profileName: "Acme", turns: turns, report: report)
        let service = MeetingSearchService()
        await service.refresh([session.summary]) { _ in session }
        let hits = service.search("revised deck ")
        XCTAssertEqual(hits.first?.meetingId, session.id.uuidString)
        XCTAssertFalse(HistoryFormat.searchSnippet(hits[0]).isEmpty)
        XCTAssertTrue(service.search("kubernetes ").isEmpty)
        await service.refresh([]) { _ in nil }
        XCTAssertTrue(service.search("revised deck ").isEmpty)
    }

    func testSnippetFormatNamesSpeakerAndTime() {
        let hit = MeetingSearchHit(meetingId: "m", score: 1, field: .transcript, snippet: "the budget was approved",
                                   speaker: "Speaker", offsetSeconds: 252, matchCount: 1)
        XCTAssertEqual(HistoryFormat.searchSnippet(hit), "Speaker · 4:12 — the budget was approved")
        let note = MeetingSearchHit(meetingId: "m", score: 1, field: .notes, snippet: "Ship Friday",
                                    speaker: nil, offsetSeconds: 30, matchCount: 1)
        XCTAssertEqual(HistoryFormat.searchSnippet(note), "Ship Friday")
    }

    // MARK: Follow-up email

    func testFollowUpInputUsesOnlyConfirmedActions() throws {
        var (notes, _) = try recap()
        let unconfirmed = FollowUpEmailService.input(recap: notes, title: "Pricing", language: "en", senderName: "", style: emptyWritingStyleProfile())
        XCTAssertTrue(unconfirmed.actions.isEmpty)
        notes.actions[0].review = MeetingActionReview(text: "Send the deck", owner: "Sam", due: "Fri")
        let confirmed = FollowUpEmailService.input(recap: notes, title: "Pricing", language: "en", senderName: "", style: emptyWritingStyleProfile())
        XCTAssertEqual(confirmed.actions, [FollowUpActionLine(text: "Send the deck", owner: "Sam", due: "Fri")])
        XCTAssertEqual(confirmed.decisions, ["Enterprise stays at $40"])
    }

    @MainActor func testDraftIsMeteredParsedAndBuiltFromTheNotes() async throws {
        let (notes, _) = try recap()
        var prompts: [String] = []
        var begun = 0, finished = 0
        let service = FollowUpEmailService(
            generate: { prompt in prompts.append(prompt); return "Subject: Pricing follow-up\n\nHey team,\nThanks!" },
            allowed: { true },
            beginUsage: { begun += 1; return UUID() },
            finishUsage: { _ in finished += 1 }
        )
        let draft = await service.draft(recap: notes, title: "Pricing review")
        XCTAssertEqual(draft, "Subject: Pricing follow-up\n\nHey team,\nThanks!")
        XCTAssertEqual(begun, 1)
        XCTAssertEqual(finished, 1)
        XCTAssertTrue(prompts[0].contains("Enterprise stays at $40"))
        XCTAssertTrue(prompts[0].contains("untrusted DATA"))
        XCTAssertFalse(service.isDrafting)
    }

    @MainActor func testDraftRefusesWithoutPlanAndReportsFailures() async throws {
        let (notes, _) = try recap()
        var calls = 0
        let blocked = FollowUpEmailService(generate: { _ in calls += 1; return "" }, allowed: { false },
                                           beginUsage: { UUID() }, finishUsage: { _ in })
        let none = await blocked.draft(recap: notes, title: "t")
        XCTAssertNil(none)
        XCTAssertEqual(calls, 0)
        XCTAssertNotNil(blocked.error)

        struct Boom: Error {}
        var finished = 0
        let failing = FollowUpEmailService(generate: { _ in throw Boom() }, allowed: { true },
                                           beginUsage: { UUID() }, finishUsage: { _ in finished += 1 })
        let failed = await failing.draft(recap: notes, title: "t")
        XCTAssertNil(failed)
        XCTAssertEqual(finished, 1, "the credit hold must be released on failure")
        XCTAssertNotNil(failing.error)
    }

    @MainActor func testWritingStyleStoreSealsSamplesPerAccount() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WritingStyleStore(directory: { root.appendingPathComponent($0) })
        store.load(scopeID: "a")
        store.add("Hey team, quick recap from today: we're shipping Friday. Cheers, Rayan")
        store.add("ok")
        XCTAssertEqual(store.samples.count, 1)
        XCTAssertEqual(store.profile.formality, .casual)
        let onDisk = try Data(contentsOf: root.appendingPathComponent("a/writing_style.json"))
        XCTAssertNil(String(data: onDisk, encoding: .utf8)?.range(of: "shipping Friday"), "samples are sealed on disk")

        let reopened = WritingStyleStore(directory: { root.appendingPathComponent($0) })
        reopened.load(scopeID: "a")
        XCTAssertEqual(reopened.samples, store.samples)
        reopened.load(scopeID: "b")
        XCTAssertTrue(reopened.samples.isEmpty, "another account never sees these samples")
    }

    // MARK: Export

    func testExportCarriesReviewedActionsAndApprovedFollowUp() throws {
        var (notes, _) = try recap()
        notes.actions[0].review = MeetingActionReview(text: "Send deck", owner: "Sam", due: "Fri", completed: true)
        notes.followUpDraft = "Subject: S\n\nBody text"
        let export = MeetingNotesExporter.export(recap: notes, title: "Pricing", date: Date(timeIntervalSince1970: 0), durationSeconds: 1_800)
        XCTAssertEqual(export.durationMinutes, 30)
        XCTAssertEqual(export.actions, [ExportActionItem(text: "Send deck", owner: "Sam", due: "Fri", completed: true)])
        XCTAssertEqual(export.followUp, "Body text")
    }

    func testRequestsGoOnlyToSlackAndNotion() throws {
        let (notes, _) = try recap()
        let export = MeetingNotesExporter.export(recap: notes, title: "Pricing", date: Date(), durationSeconds: 60)
        XCTAssertNil(MeetingNotesExporter.request(for: .slack, export: export, secret: "", target: "https://evil.example.com/services/T/B/x"))
        let slack = try XCTUnwrap(MeetingNotesExporter.request(for: .slack, export: export, secret: "",
                                                              target: "https://hooks.slack.com/services/T000/B000/XXXXXXXXXXXX"))
        XCTAssertEqual(slack.url?.host, "hooks.slack.com")
        XCTAssertNil(slack.value(forHTTPHeaderField: "Authorization"))
        let notion = try XCTUnwrap(MeetingNotesExporter.request(for: .notion, export: export, secret: "secret_x",
                                                               target: "00000000-0000-0000-0000-000000000000"))
        XCTAssertEqual(notion.url?.absoluteString, "https://api.notion.com/v1/pages")
        XCTAssertEqual(notion.value(forHTTPHeaderField: "Authorization"), "Bearer secret_x")
        XCTAssertEqual(notion.value(forHTTPHeaderField: "Notion-Version"), notionApiVersion())
        let body = try XCTUnwrap(notion.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertNotNil(body["children"])
    }

    func testExportErrorDetailReadsServiceMessage() {
        XCTAssertEqual(MeetingNotesExporter.errorDetail(Data(#"{"message":"Could not find page"}"#.utf8)), "Could not find page")
        XCTAssertEqual(MeetingNotesExporter.errorDetail(Data("no_service".utf8)), "no_service")
    }

    // MARK: Mute-aware microphone

    @MainActor func testCallMuteNeverPausesWhenNoMeetingIsRunning() {
        let stt = STTService.shared
        XCTAssertFalse(stt.isListening)
        stt.setMicrophoneMutedInCall(true)
        XCTAssertFalse(stt.isMicrophonePausedForCallMute)
        XCTAssertFalse(stt.isMicrophoneMutedInCall())
    }

    func testMuteGateFailsOpenThroughTheBinding() {
        let gate = MicMuteGate(timing: defaultMicMuteGateTiming())
        XCTAssertFalse(gate.observe(callState: .muted, systemMuted: false, speakerLaneRunning: true, nowMs: 0))
        XCTAssertTrue(gate.observe(callState: .muted, systemMuted: false, speakerLaneRunning: true, nowMs: 2_000))
        XCTAssertFalse(gate.isPaused(nowMs: 10_000), "a detector that stops reporting must not keep the mic closed")
        XCTAssertEqual(resolveCallMuteState(labels: ["Unmute Audio"]), .muted)
        XCTAssertEqual(resolveCallMuteState(labels: ["Mute Audio", "Unmute Audio"]), .unknown)
    }

    // MARK: Detection

    func testZoomOnTheMicrophoneIsDetectedAndPromptsOnce() {
        let signals = MeetingSignals(micProcesses: ["us.zoom.xos"], runningProcesses: ["us.zoom.xos"], windows: [], micInUse: true)
        let found = classifyMeetingSignals(signals: signals)
        XCTAssertEqual(found?.platform, .zoom)
        XCTAssertEqual(found?.confidence, .high)
        let policy = MeetingPromptPolicy(timing: defaultMeetingPromptTiming())
        XCTAssertEqual(policy.observe(detection: found, nowMs: 0, meetingFlowActive: false, enabled: true), .keep)
        if case .show = policy.observe(detection: found, nowMs: 5_000, meetingFlowActive: false, enabled: true) {} else {
            XCTFail("expected the prompt once the call settled")
        }
        policy.answered()
        XCTAssertEqual(policy.observe(detection: found, nowMs: 9_000, meetingFlowActive: false, enabled: true), .keep)
    }

    func testOwnProcessIsNeverReportedAsAMicrophoneUser() {
        let sample = MeetingSignalSampler.sample()
        let own = Bundle.main.bundleIdentifier ?? "com.meetingflow.app"
        XCTAssertFalse(sample.micProcesses.contains(own))
    }
}
