import XCTest
@testable import MeetingFlow

final class QuickTopUpContractTests: XCTestCase {
    func testPendingIdentitySurvivesRestartUntilTheReceiptIsAcknowledged() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("account-a/pending-top-up.txt")
        let id = UUID()
        try PendingTopUpStore(fileURL: file).save(id)
        // A new store simulates a new process after a successful grant whose
        // HTTP response never reached the app. It must recover, not repurchase.
        let restarted = PendingTopUpStore(fileURL: file)
        XCTAssertEqual(try restarted.read(), id)
        try restarted.acknowledge(UUID())
        XCTAssertEqual(try restarted.read(), id)
        XCTAssertNil(try PendingTopUpStore(fileURL: directory.appendingPathComponent("account-b/pending-top-up.txt")).read())
        try restarted.acknowledge(id)
        XCTAssertNil(try restarted.read())
    }

    func testCorruptRecoveryRecordFailsClosed() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try PendingTopUpStore(fileURL: file).read())
    }
    func testReadyRequiresTheServerPurchaseIdentity() throws {
        let offer = #"{"status":"ready","pack_id":"boost","credits":660,"amount_cents":499,"card":{"brand":"visa","last4":"4242"}}"#
        let old = try JSONDecoder().decode(QuickTopUpPreview.self, from: Data(offer.utf8))
        XCTAssertFalse(old.isReady)
        let id = UUID()
        let current = offer.dropLast() + #", "request_id":"\#(id.uuidString)"}"#
        let preview = try JSONDecoder().decode(QuickTopUpPreview.self, from: Data(current.utf8))
        XCTAssertTrue(preview.isReady)
        XCTAssertEqual(preview.requestID, id)
        XCTAssertEqual(preview.cardLabel, "Visa •••• 4242")
    }

    func testRecoveryCarriesTheOriginalPurchaseAndDoesNotNeedACard() throws {
        let id = UUID()
        let json = #"{"status":"processing","request_id":"\#(id.uuidString)"}"#
        let preview = try JSONDecoder().decode(QuickTopUpPreview.self, from: Data(json.utf8))
        let result = try JSONDecoder().decode(QuickTopUpResult.self, from: Data(json.utf8))
        XCTAssertFalse(preview.isReady)
        XCTAssertEqual(preview.requestID, id)
        XCTAssertEqual(result.requestID, id)
        XCTAssertNil(result.credits)
    }

    func testLegacyCheckoutFallbackStillDecodes() throws {
        let json = #"{"status":"use_checkout","reason":"confirmation_required"}"#
        let result = try JSONDecoder().decode(QuickTopUpResult.self, from: Data(json.utf8))
        XCTAssertEqual(result.status, "use_checkout")
        XCTAssertNil(result.requestID)
    }
}
