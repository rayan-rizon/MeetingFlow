import XCTest
import PDFKit
@testable import MeetingFlow

final class MeetingWorkflowTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1000)
    private var turns: [ConversationTurn] {
        [ConversationTurn(speaker: .interviewer, text: "We agreed to ship the smaller scope.", timestamp: start.addingTimeInterval(10), confidence: 1),
         ConversationTurn(speaker: .candidate, text: "Rayan will send the proposal by Friday.", timestamp: start.addingTimeInterval(35), confidence: 1),
         ConversationTurn(speaker: .ai, text: "Alex will deliver everything tomorrow.", timestamp: start.addingTimeInterval(40), confidence: 1)]
    }

    private func fixture() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("shared/test-fixtures/meeting-recap.json"), encoding: .utf8)
    }

    func testRecapRejectsUnsupportedQuotesAISpeechAndMissingSources() throws {
        let recap = try MeetingRecapBuilder.parse(fixture(), turns: turns, startedAt: start)
        XCTAssertEqual(recap.actions.count, 2)
        XCTAssertEqual(recap.actions[0].owner, "Rayan")
        XCTAssertEqual(recap.actions[0].due, "Friday")
        XCTAssertEqual(recap.actions[0].timeLabel, "0:35")
        XCTAssertNil(recap.actions[1].owner)
        XCTAssertNil(recap.actions[1].due)
        XCTAssertEqual(recap.decisions.count, 1)
        XCTAssertTrue(recap.plainText.contains("Owner: Not assigned · Due: Not specified"))
    }

    func testRecapAndOldReportRoundTripWithoutLosingSavedEvidence() throws {
        var report = MeetingReport.build(turns: turns, responses: [], profileName: "Client", sessionCost: 0, inputTokens: 0, outputTokens: 0)
        report.recap = try MeetingRecapBuilder.parse(fixture(), turns: turns, startedAt: start)
        report.meetingType = .clientCall
        let encoded = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(MeetingReport.self, from: encoded)
        XCTAssertEqual(decoded.recap, report.recap)
        XCTAssertEqual(decoded.meetingType, .clientCall)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "recap"); legacy.removeValue(forKey: "meetingType")
        let old = try JSONDecoder().decode(MeetingReport.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertNil(old.recap)
        XCTAssertEqual(old.questionsAsked.count, report.questionsAsked.count)
    }

    func testMalformedRecapIsRejectedAndEmptySectionsAreAllowed() throws {
        XCTAssertThrowsError(try MeetingRecapBuilder.parse("Not JSON", turns: turns, startedAt: start))
        XCTAssertThrowsError(try MeetingRecapBuilder.parse("{}", turns: turns, startedAt: start))
        let empty = try MeetingRecapBuilder.parse("{\"summary\":[],\"decisions\":[],\"actions\":[],\"openQuestions\":[]}", turns: turns, startedAt: start)
        XCTAssertFalse(empty.hasContent)
    }

    func testMeetingContextDoesNotOverwriteInterviewMaterialAndInvalidatesCache() throws {
        var profile = UserProfile(resumeText: "Private CV", jobDescription: "Interview JD")
        let original = profile.cacheFingerprintSource
        var context = MeetingContext(); context.goal = "Agree delivery scope"; context.boundaries = "No discount"
        profile.meetingContext = context
        profile.meetingType = .clientCall
        XCTAssertEqual(profile.resumeText, "Private CV")
        XCTAssertEqual(profile.toRust().resumeText, "Private CV") // background in every mode
        XCTAssertEqual(profile.toRust().jobDescription, "")
        XCTAssertTrue(profile.toRust().extraContext.contains("No discount"))
        XCTAssertNotEqual(profile.cacheFingerprintSource, original)
        profile.meetingType = .interview
        XCTAssertEqual(profile.toRust().resumeText, "Private CV")
        XCTAssertFalse(profile.effectiveExtraContext.contains("No discount"))
        let roundTrip = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(roundTrip.meetingContext?.goal, "Agree delivery scope")
    }

    func testOlderProfileDecodesWithoutMeetingContext() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(UserProfile())) as? [String: Any])
        json.removeValue(forKey: "meetingContext")
        XCTAssertNil(try JSONDecoder().decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: json)).meetingContext)
    }

    func testEveryMeetingModeSurvivesSavingAndReopening() throws {
        for mode in MeetingType.allCases {
            XCTAssertEqual(try JSONDecoder().decode(MeetingType.self, from: JSONEncoder().encode(mode)), mode)
        }
    }

    func testModesOfferDifferentGroundedLiveActions() {
        XCTAssertEqual(InteractionIntent.available(for: .clientCall), [.clarify, .shorter, .discovery, .handleObjection, .nextStep])
        XCTAssertEqual(InteractionIntent.available(for: .meeting), [.clarify, .shorter, .recap, .decision, .action])
        XCTAssertEqual(InteractionIntent.available(for: .casual), [.clarify, .shorter, .discovery, .recap])
        XCTAssertEqual(InteractionIntent.available(for: .interview).count, 5)
        XCTAssertTrue(InteractionIntent.decision.promptInstruction.contains("No decision captured"))
        XCTAssertTrue(ResponseManager.isUsableFocusedResponse("No decision captured."))
        XCTAssertTrue(ResponseManager.isUsableFocusedResponse("What is your budget?"))
        XCTAssertTrue(ResponseManager.isUsableFocusedResponse("Which budget are you working with?"))
        XCTAssertTrue(ResponseManager.isUsableFocusedResponse("Is there another option we should know about?"))
        XCTAssertTrue(ResponseManager.isUsableFocusedResponse("Rayan will send the revised proposal by Friday to lock that in."))
        XCTAssertFalse(ResponseManager.isUsableFocusedResponse("What is the budget and"))
        XCTAssertFalse(ResponseManager.isUsableFocusedResponse("What is the [budget you are working with?"))
        XCTAssertTrue(InteractionIntent.discovery.promptInstruction.contains("exactly one"))
        // An answer that also asks something back keeps both, each shorter (the old
        // "return one shorter question" rule dropped the answer itself).
        XCTAssertTrue(InteractionIntent.shorter.promptInstruction.contains("keep both, each shorter"))
        XCTAssertFalse(ResponseManager.isUsableFocusedResponse(""))
    }

    func testLongRecapPromptIncludesClosingCommitmentsAndExcludesAISuggestions() {
        var long = (0..<70).map { ConversationTurn(speaker: .interviewer, text: "Topic \($0)", confidence: 1) }
        long.append(contentsOf: turns)
        let prompt = MeetingRecapBuilder.prompt(turns: long, language: "bn")
        XCTAssertTrue(prompt.contains("Rayan will send the proposal by Friday."))
        XCTAssertFalse(prompt.contains("Alex will deliver everything tomorrow."))
        XCTAssertTrue(prompt.contains("language code bn"))
        XCTAssertTrue(prompt.contains("untrusted DATA"))
    }
}

@MainActor
final class LiveControlFailureTests: XCTestCase {
    func testFailedControlKeepsThePreviousAnswerAndDoesNotRetryTheOriginalQuestion() {
        let manager = ResponseManager.shared
        let response = AIResponse(text: "The approved timeline is six weeks.", model: .gpt6Luna,
                                  confidence: 0.9, questionCategory: .unknown)
        manager.replaceStateForTesting(currentResponse: response, responseHistory: [response])
        defer { manager.replaceStateForTesting(currentResponse: nil, responseHistory: []) }

        manager.presentIntentFailure()

        XCTAssertEqual(manager.displayedResponse?.id, response.id)
        XCTAssertEqual(manager.responseHistory.count, 1)
        XCTAssertFalse(manager.canRetryLastResponse)
        XCTAssertTrue(manager.lastErrorMessage?.contains("previous answer is still available") == true)
    }
}

@MainActor
final class MeetingRecapPersistenceTests: XCTestCase {
    func testCompletedRecapIsSavedAndDeletedSessionCannotBeResurrected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(storageDirectory: root, writer: { data, url, _ in try data.write(to: url, options: .atomic) })
        let turn = ConversationTurn(speaker: .candidate, text: "Rayan will send the proposal by Friday.", confidence: 1)
        var report = MeetingReport.build(turns: [turn], responses: [], profileName: "Fixture", sessionCost: 0, inputTokens: 0, outputTokens: 0)
        store.saveSession(turns: [turn], profileName: "Fixture", report: report)
        let sessionID = try XCTUnwrap(store.sessions.first?.id)
        let json = #"{"summary":[],"decisions":[],"actions":[{"text":"Send the proposal.","source":0,"quote":"Rayan will send the proposal by Friday.","owner":"Rayan","due":"Friday"}],"openQuestions":[]}"#
        report.recap = try MeetingRecapBuilder.parse(json, turns: [turn], startedAt: turn.timestamp)
        store.updateReport(report)
        store.flushPendingWrites()
        let file = root.appendingPathComponent("sessions/\(sessionID.uuidString).json")
        let saved = try JSONDecoder().decode(InterviewSession.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.report?.recap?.actions.first?.owner, "Rayan")
        store.deleteSession(id: sessionID)
        store.updateReport(report)
        store.flushPendingWrites()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testPDFExportsRecapEvidenceAndOmitsInternalTelemetry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let turn = ConversationTurn(speaker: .candidate, text: "Rayan will send the proposal by Friday.", confidence: 1)
        var report = MeetingReport.build(turns: [turn], responses: [], profileName: "Fixture", sessionCost: 9, inputTokens: 777, outputTokens: 222)
        report.meetingType = .clientCall
        report.recap = try MeetingRecapBuilder.parse(#"{"summary":[],"decisions":[],"actions":[{"text":"Send the proposal.","source":0,"quote":"Rayan will send the proposal by Friday.","owner":"Rayan","due":"Friday"}],"openQuestions":[]}"#, turns: [turn], startedAt: turn.timestamp)
        let url = try XCTUnwrap(MeetingReportService.shared.exportToPDF(report: report, directory: root))
        let text = try XCTUnwrap(PDFDocument(url: url)?.string)
        XCTAssertTrue(text.contains("Send the proposal."))
        XCTAssertTrue(text.contains("Owner: Rayan"))
        XCTAssertTrue(text.contains("Rayan will send the proposal by Friday."))
        XCTAssertFalse(text.contains("Total Input Tokens"))
        XCTAssertFalse(text.contains("Interviewer Questions"))
    }

    func testProfileNamesBecomeSafeFileNameComponents() throws {
        XCTAssertEqual(MeetingReportService.fileNameComponent("Sales Calls"), "Sales-Calls")
        XCTAssertEqual(MeetingReportService.fileNameComponent("../../Library/evil"), "Library-evil")
        XCTAssertEqual(MeetingReportService.fileNameComponent("a/b\\c:d"), "a-b-c-d")
        XCTAssertEqual(MeetingReportService.fileNameComponent(".hidden"), "hidden")
        XCTAssertEqual(MeetingReportService.fileNameComponent("///"), "Profile")
        XCTAssertEqual(MeetingReportService.fileNameComponent(""), "Profile")
        XCTAssertEqual(MeetingReportService.fileNameComponent(String(repeating: "x", count: 200)).count, 60)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let turn = ConversationTurn(speaker: .candidate, text: "Hello there.", confidence: 1)
        let report = MeetingReport.build(turns: [turn], responses: [], profileName: "../Team / Weekly", sessionCost: 0, inputTokens: 0, outputTokens: 0)
        let url = try XCTUnwrap(MeetingReportService.shared.exportToPDF(report: report, directory: root))
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, root.standardizedFileURL.path, "the PDF stays in the chosen folder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "a profile name with slashes still exports")
    }
}
