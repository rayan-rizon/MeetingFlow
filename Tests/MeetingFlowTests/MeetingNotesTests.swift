import XCTest
@testable import MeetingFlow

@MainActor private final class NotesTestScenario {
    var time = Date(timeIntervalSince1970: 1000)
    var turns: [ConversationTurn] = []
    var shouldFail = false
    var started = 0
    var finished = 0
    var continuation: CheckedContinuation<String, Never>?
}

final class MeetingNotesTests: XCTestCase {
    @MainActor func testStoppingDoesNotMislabelCurrentLiveNotesAsExcerpted() throws {
        let turn = ConversationTurn(speaker: .interviewer, text: "We agreed to ship the smaller scope.", confidence: 1)
        let recap = try MeetingRecapBuilder.parse(#"{"summary":[],"decisions":[{"text":"Ship smaller scope","source":0,"quote":"We agreed to ship the smaller scope."}],"actions":[],"openQuestions":[]}"#, turns: [turn], startedAt: turn.timestamp)
        let live = LiveMeetingNotesService.shared
        let reports = MeetingReportService.shared
        defer { live.reset(); reports.dismissReport() }
        live.edit(recap)
        reports.generateReport(turns: [turn], responses: [], profileName: "Notes regression", sessionCost: 0, inputTokens: 0, outputTokens: 0)
        XCTAssertEqual(reports.currentReport?.recap?.isPartial, false, "Stopping must preserve actual transcript coverage; a current short recap is not excerpted")
    }
    func testCoverageIgnoresAIAndDetectsLateSpeechCorrectionsAndLegacyNotes() throws {
        let turn = ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal Friday.", confidence: 1)
        let json = #"{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal Friday."}],"openQuestions":[],"sourceFingerprint":"forged","generatedAt":0}"#
        let recap = try MeetingRecapBuilder.parse(json, turns: [turn], startedAt: turn.timestamp)
        XCTAssertFalse(recap.needsUpdate(for: [turn]))
        XCTAssertNotEqual(recap.sourceFingerprint, "forged")
        XCTAssertNotNil(recap.generatedAt)
        let ai = ConversationTurn(speaker: .ai, text: "Suggested answer", confidence: 1)
        XCTAssertFalse(recap.needsUpdate(for: [turn, ai]))
        let late = ConversationTurn(speaker: .candidate, text: "Mina will review the design Monday.", confidence: 1)
        XCTAssertTrue(recap.needsUpdate(for: [turn, late]))
        var corrected = turn; corrected.speakerName = "Mina"
        XCTAssertTrue(recap.needsUpdate(for: [corrected]))
        var legacy = recap; legacy.sourceFingerprint = nil
        XCTAssertTrue(legacy.needsUpdate(for: [turn]))
    }

    func testRegenerationPreservesReviewOnRewordedUniqueEvidenceAndSavedDraft() throws {
        let turn = ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal Friday.", confidence: 1)
        let json = #"{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal Friday."}],"openQuestions":[]}"#
        var old = try MeetingRecapBuilder.parse(json, turns: [turn], startedAt: turn.timestamp)
        old.actions[0].review = MeetingActionReview(text: "Send reviewed proposal", owner: "Rayan", due: "Friday", completed: true)
        old.followUpDraft = "My edited follow-up"
        let regenerated = try MeetingRecapBuilder.parse(json.replacingOccurrences(of: "Send proposal", with: "Prepare and send proposal"), turns: [turn], startedAt: turn.timestamp)
        let merged = regenerated.preservingReviews(from: old)
        XCTAssertEqual(merged.actions.count, 1)
        XCTAssertEqual(merged.actions[0].review, old.actions[0].review)
        XCTAssertEqual(merged.followUpDraft, old.followUpDraft)
        XCTAssertEqual(merged.actions[0].quote, turn.text)
        var ambiguous = regenerated; ambiguous.actions.append(old.actions[0])
        let safe = ambiguous.preservingReviews(from: old)
        XCTAssertEqual(safe.actions.filter { $0.review != nil }.count, 1)
    }

    @MainActor func testFinalizeIsExplicitDeduplicatedAndReconcilesCredits() async throws {
        let state = NotesTestScenario()
        let turn = ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal Friday.", confidence: 1)
        let json = #"{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal Friday."}],"openQuestions":[]}"#
        var persisted: MeetingReport?
        let service = MeetingReportService(generate: { _ in json }, allowed: { true }, accountID: { "test" },
            beginUsage: { state.started += 1; return UUID() }, finishUsage: { _ in state.finished += 1 }, persist: { persisted = $0 })
        LiveMeetingNotesService.shared.reset()
        service.generateReport(turns: [turn], responses: [], profileName: "Fixture", sessionCost: 0, inputTokens: 0, outputTokens: 0)
        let report = try XCTUnwrap(service.currentReport)
        XCTAssertEqual(state.started, 0, "Stopping must not silently start a paid notes request")
        service.finalizeNotes(for: report, turns: [turn]); service.finalizeNotes(for: report, turns: [turn])
        await service.awaitNotes()
        XCTAssertEqual(state.started, 1); XCTAssertEqual(state.finished, 1)
        XCTAssertFalse(try XCTUnwrap(persisted?.recap).needsUpdate(for: [turn]))
        service.finalizeNotes(for: report, turns: [turn]); await service.awaitNotes()
        XCTAssertEqual(state.started, 1, "Even an old view snapshot cannot bill again once current notes cover it")
    }

    @MainActor func testFinalizeFailureAndAccountSwitchCannotOverwriteReviewedNotes() async throws {
        let state = NotesTestScenario()
        var account = "first"
        var writes = 0
        let turn = ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal Friday.", confidence: 1)
        let json = #"{"summary":[],"decisions":[],"actions":[],"openQuestions":[]}"#
        let service = MeetingReportService(generate: { _ in
            if state.shouldFail { throw AppError.apiResponseMalformed }
            return await withCheckedContinuation { state.continuation = $0 }
        }, allowed: { true }, accountID: { account }, beginUsage: { state.started += 1; return UUID() },
            finishUsage: { _ in state.finished += 1 }, persist: { _ in writes += 1 })
        LiveMeetingNotesService.shared.reset()
        service.generateReport(turns: [turn], responses: [], profileName: "Fixture", sessionCost: 0, inputTokens: 0, outputTokens: 0)
        let report = try XCTUnwrap(service.currentReport)
        state.shouldFail = true
        service.finalizeNotes(for: report, turns: [turn]); await service.awaitNotes()
        XCTAssertNotNil(service.insightsError); XCTAssertFalse(service.isLoadingInsights)
        XCTAssertEqual(writes, 0); XCTAssertEqual(state.started, state.finished)
        state.shouldFail = false
        service.finalizeNotes(for: report, turns: [turn])
        while state.continuation == nil { await Task.yield() }
        account = "second"
        state.continuation?.resume(returning: json); await service.awaitNotes()
        XCTAssertEqual(writes, 0); XCTAssertNil(service.currentReport?.recap)
        XCTAssertEqual(state.started, 2); XCTAssertEqual(state.finished, 2)
    }

    func testExplicitReplyAcceptsCapturedMicrophoneQuestionWithoutRelabelingEvidence() throws {
        let turn = ConversationTurn(speaker: .candidate, text: "Can you explain a process and a thread?", confidence: 0.9, transcriptSource: .microphoneOnly, speakerIdentityID: "mic:1", speakerName: "Rayan")
        XCTAssertNil(ResponseManager.admittedAnswerTurn(turn, explicitlyRequested: false))
        let request = try XCTUnwrap(ResponseManager.admittedAnswerTurn(turn, explicitlyRequested: true))
        XCTAssertEqual(request.speaker, .interviewer)
        XCTAssertEqual(request.transcriptSource, .microphoneOnly)
        XCTAssertEqual(request.speakerName, "Rayan")
        XCTAssertEqual(turn.speaker, .candidate)
        XCTAssertNil(ResponseManager.admittedAnswerTurn(ConversationTurn(speaker: .ai, text: "Generated suggestion", confidence: 1), explicitlyRequested: true))
    }
    @MainActor func testStopStartSeparatesCompletedMeetingAndPersistsNextMeeting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(storageDirectory: root, writer: { data, url, _ in try data.write(to: url, options: .atomic) })
        let manager = ResponseManager()
        let context = ConversationContextManager.shared
        context.clear()
        defer { context.clear(); store.flushPendingWrites() }
        let first = ConversationTurn(speaker: .interviewer, text: "First meeting approved the scope.", confidence: 1)
        context.addTurn(first)
        manager.prepareForMeetingStart()
        XCTAssertEqual(context.history.map(\.id), [first.id], "An unsaved session must not be cleared")
        manager.saveCurrentSession(to: store)
        manager.saveCurrentSession(to: store)
        XCTAssertEqual(store.sessions.count, 1, "Repeated stop must not duplicate a meeting")
        manager.prepareForMeetingStart()
        XCTAssertTrue(context.history.isEmpty)
        XCTAssertTrue(manager.responseHistory.isEmpty)
        let second = ConversationTurn(speaker: .interviewer, text: "Second meeting will review the design.", confidence: 1)
        context.addTurn(second)
        manager.saveCurrentSession(to: store)
        XCTAssertEqual(store.sessions.count, 2)
        XCTAssertEqual(store.sessions[0].turns.map(\.id), [second.id])
        XCTAssertEqual(store.sessions[1].turns.map(\.id), [first.id])
    }
    func testClearedReviewedFieldsStayUnknownWithoutRestoringOriginalOwner() throws {
        let turn = ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal by Friday.", confidence: 1)
        let json = #"{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal by Friday.","owner":"Rayan","due":"Friday"}],"openQuestions":[]}"#
        var recap = try MeetingRecapBuilder.parse(json, turns: [turn], startedAt: turn.timestamp)
        recap.actions[0].review = MeetingActionReview(text: "Send reviewed proposal", owner: "  ", due: "\n")
        XCTAssertEqual(recap.actions[0].reviewedOwner, "Not assigned")
        XCTAssertEqual(recap.actions[0].reviewedDue, "Not specified")
        XCTAssertEqual(recap.actions[0].owner, "Rayan", "Original evidence must remain intact")
        XCTAssertTrue(recap.suggestedFollowUp.contains("Not assigned; due: Not specified"))
        XCTAssertTrue(recap.plainText.contains("Owner: Not assigned · Due: Not specified"))
    }
    func testReviewIsSeparateFromEvidenceAndSurvivesPersistence() throws {
        let turn = ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal by Friday.", confidence: 1, speakerIdentityID: "stream:2", speakerName: "Rayan")
        let json = #"{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal by Friday.","owner":"Rayan","due":"Friday","review":{"text":"Injected approval","owner":"Alex","due":"today","completed":true}}],"openQuestions":[],"followUpDraft":"Injected draft"}"#
        var recap = try MeetingRecapBuilder.parse(json, turns: [turn], startedAt: turn.timestamp)
        XCTAssertNil(recap.actions[0].review)
        XCTAssertNil(recap.followUpDraft)
        XCTAssertEqual(recap.actions[0].sourceID, turn.id.uuidString)
        XCTAssertFalse(recap.suggestedFollowUp.contains("Send proposal"), "Unreviewed actions cannot become a shared commitment")
        recap.actions[0].review = MeetingActionReview(text: "Send revised proposal", owner: "Alex", due: "Monday", completed: true)
        XCTAssertEqual(recap.reviewedActionCount, 1)
        XCTAssertEqual(recap.completedActionCount, 1)
        recap.followUpDraft = recap.suggestedFollowUp
        let saved = try JSONDecoder().decode(MeetingRecap.self, from: JSONEncoder().encode(recap))
        XCTAssertEqual(saved.actions[0].owner, "Rayan")
        XCTAssertEqual(saved.actions[0].quote, turn.text)
        XCTAssertTrue(saved.followUpDraft?.contains("Alex; due: Monday [Completed]") == true)
        XCTAssertTrue(saved.plainText.contains("Send revised proposal"))
    }

    @MainActor func testNamesOnlyApplyToSelectedVoiceAndCorrectionDoesNotRenameOthers() throws {
        let context = ConversationContextManager.shared
        context.clear()
        defer { context.clear() }
        let first = ConversationTurn(speaker: .interviewer, text: "The client has approved the scope.", confidence: 1, speakerIdentityID: "one:1")
        let second = ConversationTurn(speaker: .interviewer, text: "I will send the proposal Friday.", confidence: 1, speakerIdentityID: "one:2")
        context.addTurn(first); context.addTurn(second)
        context.nameSpeaker(turnID: first.id, name: "Mina", allMatchingVoice: true)
        XCTAssertEqual(context.history.first(where: { $0.id == first.id })?.displaySpeaker, "Mina")
        XCTAssertEqual(context.history.first(where: { $0.id == second.id })?.displaySpeaker, "Voice 2")
        let third = ConversationTurn(speaker: .interviewer, text: "Please keep the launch date unchanged.", confidence: 1, speakerIdentityID: "one:1")
        context.addTurn(third)
        XCTAssertEqual(context.history.last?.speakerName, "Mina")
        context.nameSpeaker(turnID: third.id, name: "Alex", allMatchingVoice: false)
        let fourth = ConversationTurn(speaker: .interviewer, text: "That is the final agreement for this call.", confidence: 1, speakerIdentityID: "one:1")
        context.addTurn(fourth)
        XCTAssertEqual(context.history.last?.speakerName, "Mina", "Correcting one turn must not change the voice mapping")
        let reopened = try JSONDecoder().decode(ConversationTurn.self, from: JSONEncoder().encode(context.history.last!))
        XCTAssertEqual(reopened.speakerIdentityID, "one:1")
        XCTAssertEqual(reopened.speakerName, "Mina")
    }

    func testProviderVoiceMetadataIsParsedWithoutAssumingAName() {
        let frame = #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"I will send the proposal.","speaker_id":"stream:2","confidence":0.9}"#
        guard case .turnEnded(let text, _, let identity, _)? = StreamingLaneEngine.parse(Data(frame.utf8)) else { return XCTFail("Final frame lost") }
        XCTAssertEqual(text, "I will send the proposal.")
        XCTAssertEqual(identity, "stream:2")
    }

    @MainActor func testMeteredTerminalAccountingIsIdempotentAndResetDropsOldTickets() {
        let subscription = SubscriptionService.shared
        let initial = subscription.pendingAIRequests
        let first = subscription.beginMeteredAIRequest()
        let second = subscription.beginMeteredAIRequest()
        XCTAssertEqual(subscription.pendingAIRequests, initial + 2)
        subscription.finishMeteredAIRequest(first)
        subscription.finishMeteredAIRequest(first)
        XCTAssertEqual(subscription.pendingAIRequests, initial + 1)
        subscription.finishMeteredAIRequest(second)
        XCTAssertEqual(subscription.pendingAIRequests, initial)
        subscription.reset() // Cancels delayed network refreshes in this isolated test process.
        subscription.finishMeteredAIRequest(second)
        XCTAssertEqual(subscription.pendingAIRequests, 0)
    }
    @MainActor func testLiveNotesNoDuplicateChargeAndFailureKeepsReviewedWork() async throws {
        let state = NotesTestScenario()
        state.turns = [ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal Friday.", confidence: 1)]
        let json = #"{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal Friday."}],"openQuestions":[]}"#
        let notes = LiveMeetingNotesService(generate: { _ in
            if state.shouldFail { throw AppError.apiResponseMalformed }
            return json
        }, allowed: { true }, accountID: { "test-account" }, snapshot: { state.turns }, now: { state.time },
            beginUsage: { state.started += 1; return UUID() }, finishUsage: { _ in state.finished += 1 })
        XCTAssertTrue(notes.hasChanges)
        XCTAssertEqual(notes.newTurnCount, 1)
        notes.update(); notes.update() // Busy and cooldown protection.
        await notes.awaitUpdate()
        XCTAssertFalse(notes.hasChanges)
        XCTAssertEqual(notes.newTurnCount, 0)
        XCTAssertEqual(state.started, 1); XCTAssertEqual(state.finished, 1)
        var reviewed = try XCTUnwrap(notes.recap)
        reviewed.actions[0].review = MeetingActionReview(text: "Send reviewed proposal", owner: "Rayan", due: "Friday")
        notes.edit(reviewed)
        state.time = state.time.addingTimeInterval(20)
        notes.update(); await notes.awaitUpdate()
        XCTAssertEqual(state.started, 1, "Unchanged transcript must not make another billable request")
        XCTAssertEqual(notes.error, "Notes are already up to date.")
        state.turns.append(ConversationTurn(speaker: .interviewer, text: "The client approved the scope.", confidence: 1))
        state.turns.append(ConversationTurn(speaker: .ai, text: "An AI suggestion is not captured speech.", confidence: 1))
        XCTAssertTrue(notes.hasChanges)
        XCTAssertEqual(notes.newTurnCount, 1)
        state.shouldFail = true
        notes.update(); await notes.awaitUpdate()
        XCTAssertEqual(state.started, 2); XCTAssertEqual(state.finished, 2, "Failure must reconcile credits too")
        XCTAssertEqual(notes.recap?.actions[0].review?.text, "Send reviewed proposal")
        XCTAssertNotNil(notes.error)
    }

    @MainActor func testCancelledNotesCannotWriteIntoNewSessionAndStillReconcileUsage() async {
        let state = NotesTestScenario()
        let notes = LiveMeetingNotesService(generate: { _ in await withCheckedContinuation { state.continuation = $0 } },
            allowed: { true }, accountID: { "test-account" },
            snapshot: { [ConversationTurn(speaker: .interviewer, text: "A real captured sentence.", confidence: 1)] },
            beginUsage: { UUID() }, finishUsage: { _ in state.finished += 1 })
        notes.update()
        while state.continuation == nil { await Task.yield() }
        notes.reset()
        state.continuation?.resume(returning: #"{"summary":[],"decisions":[],"actions":[],"openQuestions":[]}"#)
        while state.finished == 0 { await Task.yield() }
        XCTAssertNil(notes.recap)
        XCTAssertFalse(notes.isUpdating)
        XCTAssertEqual(state.finished, 1)
    }

    @MainActor func testSavedSpeakerCorrectionPersistsWithoutRewritingEvidenceOrDeletedHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(storageDirectory: root, writer: { data, url, _ in try data.write(to: url, options: .atomic) })
        let turn = ConversationTurn(speaker: .interviewer, text: "Rayan will send the proposal Friday.", confidence: 1, speakerIdentityID: "stream:1")
        var report = MeetingReport.build(turns: [turn], responses: [], profileName: "Fixture", sessionCost: 0, inputTokens: 0, outputTokens: 0)
        report.recap = try MeetingRecapBuilder.parse(#"{"summary":[],"decisions":[],"actions":[{"text":"Send proposal","source":0,"quote":"Rayan will send the proposal Friday.","owner":"Rayan"}],"openQuestions":[]}"#, turns: [turn], startedAt: turn.timestamp)
        store.saveSession(turns: [turn], profileName: "Fixture", report: report)
        let id = try XCTUnwrap(store.sessions.first?.id)
        XCTAssertNotNil(store.nameSpeaker(sessionID: id, turnID: turn.id, name: "Mina", allMatchingVoice: true))
        store.flushPendingWrites()
        let file = root.appendingPathComponent("sessions/\(id.uuidString).json")
        let saved = try JSONDecoder().decode(InterviewSession.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.turns.first?.speakerName, "Mina")
        XCTAssertEqual(saved.turns.first?.text, turn.text)
        XCTAssertEqual(saved.report?.recap?.actions.first?.owner, "Rayan")
        store.deleteSession(id: id)
        XCTAssertNil(store.nameSpeaker(sessionID: id, turnID: turn.id, name: "Alex", allMatchingVoice: true))
        store.flushPendingWrites()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

}
