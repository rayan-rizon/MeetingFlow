import XCTest
@testable import MeetingFlow

/// The meeting top-up strip warns before the reserve, then escalates through
/// it, and a hidden stage never silences a more urgent one.
@MainActor
final class MeetingCreditStageTests: XCTestCase {

    private func stage(out: Bool = false, minutes: Double?, reserveCredits: Double = 30, reserveMinutes: Double? = 10) -> MeetingCreditStage {
        MeetingCreditStage.current(isOutOfCredits: out, minutesLeft: minutes,
                                   reserveCreditsLeft: reserveCredits, reserveMinutesLeft: reserveMinutes)
    }

    func testWarnsBeforeTheReserveTakesOver() {
        XCTAssertEqual(stage(minutes: 40), .low)
        XCTAssertEqual(stage(minutes: 9.5), .endingSoon)
        // An on-device engine has no minute estimate: stays calm until it is out.
        XCTAssertEqual(stage(minutes: nil), .low)
    }

    func testReserveEscalatesAndAnEmptyReserveIsTheEnd() {
        XCTAssertEqual(stage(out: true, minutes: 0, reserveMinutes: 12), .onReserve)
        XCTAssertEqual(stage(out: true, minutes: 0, reserveMinutes: 2), .reserveEnding)
        XCTAssertEqual(stage(out: true, minutes: 0, reserveCredits: 0, reserveMinutes: 0), .reserveEnding)
        // No estimate for the reserve, but it is spent: still the end.
        XCTAssertEqual(stage(out: true, minutes: nil, reserveCredits: 0, reserveMinutes: nil), .reserveEnding)
    }

    func testHidingOneStageDoesNotSilenceTheNext() {
        XCTAssertLessThan(MeetingCreditStage.low, .endingSoon)
        XCTAssertLessThan(MeetingCreditStage.endingSoon, .onReserve)
        XCTAssertLessThan(MeetingCreditStage.onReserve, .reserveEnding)
        XCTAssertFalse(MeetingCreditStage.endingSoon.isCritical)
        XCTAssertTrue(MeetingCreditStage.onReserve.isCritical)
    }

    func testCreditStopIsNotBlamedOnTheModel() {
        let warning = STTService.creditsStoppedWarning
        XCTAssertFalse(warning.localizedCaseInsensitiveContains("model"))
        XCTAssertFalse(STTService.warningOpensSettings(warning))
        XCTAssertFalse(STTService.warningOpensSettings(STTService.offlineWarning))
        XCTAssertTrue(STTService.warningOpensSettings(STTService.streamingUnavailableWarning))
    }
}
