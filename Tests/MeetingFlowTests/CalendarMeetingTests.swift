import XCTest
@testable import MeetingFlow

/// Reading a calendar event: what kind of meeting it is, who the other side
/// is, and what Start puts on the profile.
final class CalendarMeetingTests: XCTestCase {
    private func meeting(
        _ title: String,
        attendees: [CalendarMeeting.Attendee] = [],
        notes: String = "",
        location: String = ""
    ) -> CalendarMeeting {
        CalendarMeeting(
            id: UUID().uuidString, title: title,
            start: Date(), end: Date().addingTimeInterval(1_800),
            attendees: attendees, notes: notes, location: location
        )
    }

    private let me = CalendarMeeting.Attendee(name: "Me", email: "me@mycorp.com", isCurrentUser: true)
    private func guest(_ name: String, _ email: String) -> CalendarMeeting.Attendee {
        .init(name: name, email: email)
    }

    // MARK: Type

    func testTitleKeywordsPickTheType() {
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: meeting("Technical Interview — Acme")), .interview)
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: meeting("Quarterly all-hands")), .presentation)
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: meeting("Brainstorm: Q3 ideas")), .brainstorming)
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: meeting("Customer discovery call")), .clientCall)
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: meeting("Weekly sync")), .meeting)
    }

    func testInterviewBeatsOtherKeywords() {
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: meeting("Client interview with the hiring manager")), .interview)
    }

    func testUntitledEventWithNobodyInvitedSaysNothing() {
        XCTAssertNil(CalendarMeetingHeuristics.meetingType(for: meeting("Lunch")))
        XCTAssertNil(CalendarMeetingHeuristics.meetingType(for: meeting("Focus", attendees: [me])))
    }

    func testInviteesDecideWhenTheTitleDoesNot() {
        let colleagues = meeting("Lunch", attendees: [me, guest("Sam", "sam@mycorp.com")])
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: colleagues), .meeting)
        let outsiders = meeting("Lunch", attendees: [me, guest("Ana", "ana@acme.com")])
        XCTAssertEqual(CalendarMeetingHeuristics.meetingType(for: outsiders), .clientCall)
    }

    // MARK: Company

    func testCompanyComesFromTheOtherSidesDomain() {
        let m = meeting("Call", attendees: [me, guest("Sam", "sam@mycorp.com"), guest("Ana", "ana@acme-corp.com")])
        XCTAssertEqual(CalendarMeetingHeuristics.companyName(for: m), "Acme Corp")
    }

    func testPersonalMailAndOwnDomainAreNeverACompany() {
        let m = meeting("Call", attendees: [me, guest("Sam", "sam@mycorp.com"), guest("Lee", "lee@gmail.com"), guest("Kim", "kim@icloud.com")])
        XCTAssertNil(CalendarMeetingHeuristics.companyName(for: m))
    }

    func testMostCommonDomainWinsAndTiesAreStable() {
        let m = meeting("Call", attendees: [guest("A", "a@zeta.io"), guest("B", "b@alpha.io")])
        XCTAssertEqual(CalendarMeetingHeuristics.companyName(for: m), "Alpha")
        let crowd = meeting("Call", attendees: [guest("A", "a@zeta.io"), guest("B", "b@zeta.io"), guest("C", "c@alpha.io")])
        XCTAssertEqual(CalendarMeetingHeuristics.companyName(for: crowd), "Zeta")
    }

    func testCountryDomainsAndSubdomains() {
        XCTAssertEqual(CalendarMeetingHeuristics.displayName(forDomain: "acme.co.uk"), "Acme")
        XCTAssertEqual(CalendarMeetingHeuristics.displayName(forDomain: "mail.acme-corp.com"), "Acme Corp")
        XCTAssertNil(CalendarMeetingHeuristics.displayName(forDomain: "localhost"))
    }

    func testMailtoPrefixAndBadAddresses() {
        XCTAssertEqual(CalendarMeetingHeuristics.domain(of: "mailto:Ana@Acme.com"), "acme.com")
        XCTAssertNil(CalendarMeetingHeuristics.domain(of: "not-an-email"))
        XCTAssertNil(CalendarMeetingHeuristics.domain(of: "x@localhost"))
    }

    func testCalendarGroupAddressesAreNotACompany() {
        let m = meeting("Call", attendees: [guest("Room", "abc@resource.calendar.google.com")])
        XCTAssertNil(CalendarMeetingHeuristics.companyName(for: m))
    }

    // MARK: Conferencing

    func testConferencingLinkIsFoundInLocationOrNotes() {
        XCTAssertEqual(meeting("x", location: "https://acme.zoom.us/j/123").conferencing, .zoom)
        XCTAssertEqual(meeting("x", notes: "Join: https://meet.google.com/abc-defg-hij").conferencing, .googleMeet)
        XCTAssertEqual(meeting("x", notes: "https://teams.microsoft.com/l/meetup-join/x").conferencing, .teams)
        XCTAssertNil(meeting("x", location: "Room 4").conferencing)
    }

    // MARK: Prefill

    func testPrefillAgendaNamesTheTitleAndGuests() {
        let m = meeting("Scope review", attendees: [me, guest("Ana Ruiz", "ana@acme.com"), guest("", "bo@acme.com")])
        let prefill = CalendarMeetingHeuristics.prefill(for: m)
        XCTAssertEqual(prefill.agenda, "Scope review — with Ana Ruiz, bo@acme.com")
        XCTAssertEqual(prefill.companyName, "Acme")
    }

    @MainActor
    func testStartKeepsAnInterviewersResumeAndJobPost() {
        var profile = UserProfile(meetingType: .meeting, companyName: "Old Co")
        profile.resumeText = "my résumé"
        profile.jobDescription = "the job"
        let prefill = CalendarMeetingPrefill(meetingType: .interview, companyName: "Acme", agenda: "Technical interview")
        let updated = CalendarMeetingStarter.profile(applying: prefill, to: profile)
        XCTAssertEqual(updated.meetingType, .interview)
        XCTAssertEqual(updated.companyName, "Acme")
        XCTAssertEqual(updated.resumeText, "my résumé")
        XCTAssertEqual(updated.jobDescription, "the job")
        XCTAssertNil(updated.meetingContext, "an interview has no meeting-context block to fill")
    }

    @MainActor
    func testStartFillsTheAgendaForNonInterviewsAndLeavesUnknownsAlone() {
        var profile = UserProfile(meetingType: .interview, companyName: "Keep Me")
        var context = MeetingContext()
        context.goal = "Close the deal"
        profile.meetingContext = context
        let prefill = CalendarMeetingPrefill(meetingType: .clientCall, companyName: nil, agenda: "Renewal — with Ana")
        let updated = CalendarMeetingStarter.profile(applying: prefill, to: profile)
        XCTAssertEqual(updated.meetingType, .clientCall)
        XCTAssertEqual(updated.companyName, "Keep Me")
        XCTAssertEqual(updated.meetingContext?.agenda, "Renewal — with Ana")
        XCTAssertEqual(updated.meetingContext?.goal, "Close the deal")
    }

    @MainActor
    func testEmptyPrefillChangesNothing() {
        let profile = UserProfile()
        let updated = CalendarMeetingStarter.profile(applying: CalendarMeetingPrefill(), to: profile)
        XCTAssertEqual(updated, profile)
    }
}
