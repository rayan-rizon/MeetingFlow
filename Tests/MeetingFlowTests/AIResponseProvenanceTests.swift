import XCTest
@testable import MeetingFlow

final class AIResponseProvenanceTests: XCTestCase {
    func testRecordsServedModelAndStopReasonInsteadOfAssumingTheRequestedModel() throws {
        let data = Data(#"{"model":"served-model","provider":"endpoint","choices":[{"finish_reason":"length"}]}"#.utf8)
        let result = AIResponseProvenance.parse(data, usedClientFallback: true)
        XCTAssertEqual(result.model, "served-model")
        XCTAssertEqual(result.provider, "endpoint")
        XCTAssertEqual(result.finishReason, "length")
        XCTAssertTrue(result.usedClientFallback)
    }
    func testMissingProvenanceRemainsUnknown() {
        let result = AIResponseProvenance.parse(Data(#"{"choices":[{"message":{"content":"An answer."}}]}"#.utf8), usedClientFallback: false)
        XCTAssertNil(result.model)
        XCTAssertNil(result.finishReason)
    }
    func testNormalizedProxyMetadataAndNativeGeminiModelVersionAreRead() {
        let normalized = AIResponseProvenance.parse(Data(#"{"model":"actual","finishReason":"length","candidates":[]}"#.utf8), usedClientFallback: false)
        XCTAssertEqual(normalized.model, "actual")
        XCTAssertEqual(normalized.finishReason, "length")
        let native = AIResponseProvenance.parse(Data(#"{"modelVersion":"gemini-served","candidates":[{"finishReason":"STOP"}]}"#.utf8), usedClientFallback: false)
        XCTAssertEqual(native.model, "gemini-served")
        XCTAssertEqual(native.finishReason, "STOP")
    }

}
