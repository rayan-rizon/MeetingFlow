import XCTest
@testable import MeetingFlow

final class WhatsNewPolicyTests: XCTestCase {
    private func notes(_ v: String) -> ReleaseNotes {
        ReleaseNotes(version: v, title: "t", summary: "s", changes: [])
    }

    func testFreshInstallRecordsWithoutShowing() {
        let d = WhatsNewPolicy.decide(lastSeen: nil, current: "1.1.0", notes: [notes("1.1.0")])
        XCTAssertNil(d.show); XCTAssertTrue(d.record)
    }

    func testExistingInstallWithoutStoredVersionSeesNotes() {
        let d = WhatsNewPolicy.decide(lastSeen: nil, current: "1.1.0", notes: [notes("1.1.0")], existingInstall: true)
        XCTAssertEqual(d.show?.version, "1.1.0"); XCTAssertTrue(d.record)
    }

    func testUpdateShowsNotesOnce() {
        let d = WhatsNewPolicy.decide(lastSeen: "1.0.0", current: "1.1.0", notes: [notes("1.1.0")])
        XCTAssertEqual(d.show?.version, "1.1.0"); XCTAssertTrue(d.record)
    }

    func testSameVersionAndDowngradeStaySilent() {
        XCTAssertNil(WhatsNewPolicy.decide(lastSeen: "1.1.0", current: "1.1.0", notes: [notes("1.1.0")]).show)
        let d = WhatsNewPolicy.decide(lastSeen: "1.2.0", current: "1.1.0", notes: [notes("1.1.0")])
        XCTAssertNil(d.show); XCTAssertFalse(d.record)
    }

    func testNumericVersionOrderAndMissingNotes() {
        XCTAssertNotNil(WhatsNewPolicy.decide(lastSeen: "1.9.0", current: "1.10.0", notes: [notes("1.10.0")]).show)
        let d = WhatsNewPolicy.decide(lastSeen: "1.0.0", current: "1.1.0", notes: [])
        XCTAssertNil(d.show); XCTAssertTrue(d.record)
    }

    func testBundledNotesDecode() {
        XCTAssertFalse(ReleaseNotes.load(from: Bundle.module).isEmpty)
    }
}
