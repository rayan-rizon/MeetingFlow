import XCTest
import MeetingFlowCore
@testable import MeetingFlow

/// Answer style went from eight controls to five: Natural tone is Tone = Natural,
/// bullets follow the Format, missing details are always fill-in cues, and Quick
/// facts supply the details beforehand.
final class AnswerStyleSimplificationTests: XCTestCase {
    func testNaturalToneIsTheCasualToneWithConversationalDelivery() {
        var profile = MeetingFlow.UserProfile()
        profile.tone = .casual
        XCTAssertEqual(profile.toRust().answerPreferences?.delivery, "Conversational")
        for tone in [MeetingFlow.ResponseTone.balanced, .formal, .technical, .executive] {
            profile.tone = tone
            profile.answerDelivery = "Conversational" // a stale value from the retired switch
            XCTAssertEqual(profile.toRust().answerPreferences?.delivery, "Follow tone", "\(tone)")
        }
        XCTAssertEqual(MeetingFlow.ResponseTone.pickerOrder.first, .casual)
        XCTAssertEqual(MeetingFlow.ResponseTone.casual.displayName, "Natural")
        XCTAssertEqual(MeetingFlow.ResponseLength.allCases.map(\.displayName), ["Short", "Medium", "Long"])
    }

    func testMissingDetailsAreAlwaysFillInCuesAndBulletsFollowTheFormat() {
        var profile = MeetingFlow.UserProfile()
        profile.answerMissingDetails = "Ask me first"
        profile.useBulletPoints = false
        let core = profile.toRust()
        XCTAssertEqual(core.answerPreferences?.missingDetails, "Editable cues")
        XCTAssertTrue(core.useBulletPoints)
        XCTAssertFalse(MeetingFlowCore.ContextManager().buildSystemInstruction(profile: core).contains("Your input needed"))
    }

    func testLoadedProfilesFoldTheRetiredSwitchesIntoTheRemainingControls() {
        var natural = MeetingFlow.UserProfile()
        natural.answerDelivery = "Conversational"
        natural.answerMissingDetails = "Ask me first"
        let folded = natural.retiringAnswerSwitches
        XCTAssertEqual(folded.tone, .casual)
        XCTAssertEqual(folded.answerDelivery, "Follow tone")
        XCTAssertEqual(folded.answerMissingDetails, "Editable cues")
        var technical = MeetingFlow.UserProfile(tone: .technical)
        technical.answerDelivery = "Conversational"
        XCTAssertEqual(technical.retiringAnswerSwitches.tone, .technical, "a chosen tone is never overwritten")
        XCTAssertNil(MeetingFlow.UserProfile().retiringAnswerSwitches.answerPreferences, "untouched legacy profiles stay untouched")
    }

    func testRememberConversationStaysAPerProfileChoice() {
        var profile = MeetingFlow.UserProfile()
        profile.answerContextScope = "Current question"
        XCTAssertEqual(profile.toRust().answerPreferences?.contextScope, "Current question")
    }

    func testQuickFactsReachEveryModeAheadOfExtraInstructionsAndStayOutOfSyncUntilFilled() throws {
        var profile = MeetingFlow.UserProfile(meetingType: .clientCall)
        XCTAssertNil(try BasicSyncProfileWire.payload(for: profile)["quickFacts"])
        var facts = QuickFacts()
        facts.name = "Amina Rahman"
        facts.noticePeriod = "30 days"
        profile.quickFacts = facts
        profile.extraContext = "Keep it brief."
        for type in MeetingFlow.MeetingType.allCases {
            profile.meetingType = type
            let context = profile.toRust().extraContext
            XCTAssertTrue(context.contains("Name: Amina Rahman"), "\(type)")
            XCTAssertTrue(context.contains("Notice period: 30 days"), "\(type)")
            let factsAt = try XCTUnwrap(context.range(of: "QUICK FACTS ABOUT YOU"))
            let extraAt = try XCTUnwrap(context.range(of: "Keep it brief."))
            XCTAssertLessThan(factsAt.lowerBound, extraAt.lowerBound, "\(type)")
        }
        XCTAssertNotNil(try BasicSyncProfileWire.payload(for: profile)["quickFacts"])
        let decoded = try JSONDecoder().decode(MeetingFlow.UserProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded.quickFacts, facts)
        XCTAssertEqual(QuickFacts().promptText, "")
    }

    func testFillInCuesAreCollectedForTheReport() {
        XCTAssertEqual(MeetingFlowCore.fillInCues(texts: ["I'm «your name».", "Notice is «your notice period»; I'm «your name»."]),
                       ["your name", "your notice period"])
    }
}
