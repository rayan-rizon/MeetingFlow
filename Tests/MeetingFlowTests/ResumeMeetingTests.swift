import SwiftUI
import XCTest
@testable import MeetingFlow

/// Resume / "start again" from a saved meeting. The saved notes become one
/// "Last meeting:" line in the meeting-context Reference facts, which already
/// reaches every prompt. The C# twin is MeetingResumeTests.cs.
final class ResumeMeetingTests: XCTestCase {
    private func date(_ month: Int, _ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    func testNoteNamesTheDayTheTitleAndTheSummary() {
        let note = MeetingResume.note(date: date(11, 6), title: "Scope review", summary: ["Pricing agreed.", "Ana sends the contract."])
        XCTAssertEqual(note, "Nov 6: Scope review. Pricing agreed. Ana sends the contract.")
    }

    func testNoteWithoutNotesIsNil() {
        XCTAssertNil(MeetingResume.note(date: date(11, 6), title: nil, summary: []))
        XCTAssertNil(MeetingResume.note(date: date(11, 6), title: "  ", summary: [" "]))
    }

    func testALongSummaryIsCutAtAWordInsideTheBudget() {
        let long = Array(repeating: "A decision about the launch plan.", count: 20)
        let note = MeetingResume.note(date: date(11, 6), title: "Launch", summary: long)!
        XCTAssertLessThanOrEqual(note.count, MeetingResume.noteLimit)
        XCTAssertTrue(note.hasSuffix("…"))
        XCTAssertFalse(note.dropLast().hasSuffix(" "))
    }

    func testSetLastMeetingKeepsCompanyAndUserLinesAndReplacesTheOldOne() {
        var context = MeetingContext()
        context.reference = "Budget is 50k"
        context.setOtherPartyCompany("Acme")
        context.setLastMeeting("Nov 6: Scope review.")
        XCTAssertEqual(context.reference, "Other party's company: Acme\nLast meeting: Nov 6: Scope review.\nBudget is 50k")

        context.setLastMeeting("Nov 9: Pricing.")
        XCTAssertEqual(context.lastMeeting, "Nov 9: Pricing.")
        XCTAssertEqual(context.otherPartyCompany, "Acme")
        XCTAssertTrue(context.reference.hasSuffix("Budget is 50k"))

        context.setLastMeeting(nil)
        XCTAssertNil(context.lastMeeting)
        XCTAssertEqual(context.reference, "Other party's company: Acme\nBudget is 50k")
    }

    func testTheCompanyStillSurvivesTheFieldLimitWithALastMeeting() {
        var context = MeetingContext()
        context.setOtherPartyCompany("Acme")
        context.setLastMeeting(String(repeating: "x", count: 600))
        XCTAssertLessThanOrEqual(context.reference.count, 400)
        XCTAssertEqual(context.otherPartyCompany, "Acme")
    }

    func testResumingAClientCallFillsTheContextAndSwitchesTheType() {
        let profile = UserProfile(meetingType: .interview, companyName: "Keep Me")
        let updated = MeetingResume.profile(meetingType: .clientCall, note: "Nov 6: Scope review.", applying: profile)
        XCTAssertEqual(updated.meetingType, .clientCall)
        XCTAssertEqual(updated.meetingContext?.lastMeeting, "Nov 6: Scope review.")
        XCTAssertEqual(updated.companyName, "Keep Me", "the interview's company is not touched")
    }

    func testResumingAnInterviewKeepsTheProfileAsItIs() {
        var profile = UserProfile(meetingType: .interview, companyName: "Acme")
        profile.resumeText = "my résumé"
        let updated = MeetingResume.profile(meetingType: .interview, note: "Nov 6: Round one.", applying: profile)
        XCTAssertEqual(updated, profile, "an interview has no meeting-context block to fill")
    }

    func testResumingWithoutNotesClearsAnOlderLastMeeting() {
        var profile = UserProfile(meetingType: .clientCall)
        var context = MeetingContext()
        context.setLastMeeting("Nov 1: Old.")
        profile.meetingContext = context
        let updated = MeetingResume.profile(meetingType: .clientCall, note: nil, applying: profile)
        XCTAssertNil(updated.meetingContext?.lastMeeting)
    }
}

/// Resuming carries the old transcript into the new meeting and saves it back as the same meeting.
final class ResumeTranscriptTests: XCTestCase {
    private func turn(_ speaker: SpeakerLabel, _ text: String, at seconds: TimeInterval) -> ConversationTurn {
        ConversationTurn(speaker: speaker, text: text, timestamp: Date(timeIntervalSince1970: 1_700_000_000 + seconds), confidence: 1)
    }

    func testCarryOverKeepsTheLastHumanTurnsAndSetsAnswersAside() {
        let turns = (0..<10).map { turn($0.isMultiple(of: 2) ? .interviewer : .candidate, "line \($0)", at: Double($0)) }
            + [turn(.ai, "suggested answer", at: 3.5)]
        let carried = MeetingResume.carryOver(from: turns, humanLimit: 4)
        XCTAssertEqual(carried.human.map(\.text), ["line 6", "line 7", "line 8", "line 9"])
        XCTAssertEqual(carried.answers.map(\.text), ["suggested answer"])
    }

    @MainActor
    func testResumedMeetingShowsTheOldTranscriptAndSavesAsTheSameMeeting() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(storageDirectory: root, writer: { data, url, _ in try data.write(to: url, options: .atomic) })
        let context = ConversationContextManager.shared
        context.clear()
        defer { context.clear(); store.flushPendingWrites() }

        let question = turn(.interviewer, "What is the launch date?", at: 0)
        let answer = turn(.ai, "The launch date is Friday.", at: 1)
        store.saveSession(turns: [question, answer], profileName: "Client")
        let old = try XCTUnwrap(store.sessions.first)

        let manager = ResponseManager()
        manager.queueResume(of: old)
        manager.prepareForMeetingStart()
        XCTAssertEqual(context.history.map(\.text), ["What is the launch date?"], "the old transcript is on screen again")

        context.addTurn(turn(.interviewer, "And who signs off?", at: 3_600))
        manager.saveCurrentSession(to: store)

        XCTAssertEqual(store.sessions.count, 1, "one meeting, not a second copy")
        let saved = try XCTUnwrap(store.sessions.first)
        XCTAssertEqual(saved.id, old.id)
        XCTAssertEqual(saved.turns.map(\.text), ["What is the launch date?", "The launch date is Friday.", "And who signs off?"])
        XCTAssertEqual(store.summaries.count, 1)
    }

    @MainActor
    func testStartingAgainAfterAnAbandonedResumeDoesNotBringTheOldTranscriptBack() {
        let context = ConversationContextManager.shared
        context.clear()
        defer { context.clear() }
        let old = InterviewSession(profileName: "Client", turns: [turn(.interviewer, "Old question?", at: 0)])
        let manager = ResponseManager()
        manager.queueResume(of: old)
        manager.cancelPendingResume()
        manager.prepareForMeetingStart()
        XCTAssertTrue(context.history.isEmpty)
    }

    @MainActor
    func testAStaleResumeRequestIsIgnored() throws {
        let context = ConversationContextManager.shared
        context.clear()
        defer { context.clear() }
        let old = InterviewSession(profileName: "Client", turns: [turn(.interviewer, "Old question?", at: 0)])
        let manager = ResponseManager()
        manager.queueResume(of: old, now: Date().addingTimeInterval(-3_600))
        manager.prepareForMeetingStart()
        XCTAssertTrue(context.history.isEmpty, "an hour-old Resume that was never started must not leak into the next meeting")
    }
}

/// The post-meeting report's title and date sit straight on the overlay, which is see-through by default:
/// dark text over a dark page behind it could not be read.
final class ReportBackdropTests: XCTestCase {
    func testTheReportBackdropIsNearSolidAtEverySliderPositionInBothAppearances() {
        for scheme in [ColorScheme.light, .dark] {
            for opacity in stride(from: OverlaySurface.opacityRange.lowerBound, through: OverlaySurface.opacityRange.upperBound, by: 0.1) {
                XCTAssertGreaterThanOrEqual(OverlaySurface.reportBackdropAlpha(opacity, colorScheme: scheme), 0.88, "\(scheme) at \(opacity)")
                XCTAssertLessThanOrEqual(OverlaySurface.reportBackdropAlpha(opacity, colorScheme: scheme), 1)
            }
        }
    }
}

/// "Start again with this client": a new meeting (new transcript) with the same type and company, and
/// the last meeting's notes as context. The C# twin is MeetingResumeTests.cs.
final class StartAgainTests: XCTestCase {
    func testAClientCallStartsAgainWithTheSameCompanyAndTheLastNotes() {
        var profile = UserProfile(meetingType: .interview, companyName: "Keep Me")
        var context = MeetingContext()
        context.reference = "Budget is 50k"
        profile.meetingContext = context
        let updated = MeetingResume.profile(startingAgainWith: .clientCall, company: "Acme", note: "Nov 6: Scope review.", applying: profile)
        XCTAssertEqual(updated.meetingType, .clientCall)
        XCTAssertEqual(updated.meetingContext?.otherPartyCompany, "Acme")
        XCTAssertEqual(updated.meetingContext?.lastMeeting, "Nov 6: Scope review.")
        XCTAssertTrue(updated.meetingContext?.reference.hasSuffix("Budget is 50k") == true, "the user's own notes stay")
        XCTAssertEqual(updated.companyName, "Keep Me", "an interview's company field is not touched by a client call")
    }

    func testAnInterviewStartsAgainWithTheTargetCompanyAndKeepsTheResume() {
        var profile = UserProfile(meetingType: .clientCall, companyName: "Old Co")
        profile.resumeText = "my résumé"
        profile.jobDescription = "the job"
        let updated = MeetingResume.profile(startingAgainWith: .interview, company: "Northwind", note: "Nov 6: Round one.", applying: profile)
        XCTAssertEqual(updated.meetingType, .interview)
        XCTAssertEqual(updated.companyName, "Northwind")
        XCTAssertEqual(updated.resumeText, "my résumé")
        XCTAssertEqual(updated.jobDescription, "the job")
    }

    func testAnUnknownCompanyClearsTheLastOneInsteadOfCarryingItIntoAnotherMeeting() {
        var profile = UserProfile(meetingType: .clientCall)
        var context = MeetingContext()
        context.setOtherPartyCompany("Globex")
        profile.meetingContext = context
        let updated = MeetingResume.profile(startingAgainWith: .clientCall, company: nil, note: nil, applying: profile)
        XCTAssertNil(updated.meetingContext?.otherPartyCompany)
    }

    func testTheMenuItemNamesTheCompany() {
        XCTAssertEqual(MeetingResume.startAgainTitle(company: "Acme"), "Start Again with Acme")
        XCTAssertEqual(MeetingResume.startAgainTitle(company: "  "), "Start Again")
        XCTAssertEqual(MeetingResume.startAgainTitle(company: nil), "Start Again")
    }
}
