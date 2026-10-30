import XCTest
@testable import MeetingFlow

/// Regression coverage for defects found in the authenticated DeepSeek release run.
final class DeepSeekResponseGuardTests: XCTestCase {
    func testUnmatchedQuoteIsRejectedAsTextIntegrityFailure() {
        let clientReply = "Absolutely — the key thing is keeping the outcome practical. \" That way I can pinpoint the bottleneck."

        XCTAssertTrue(ResponseQualityValidator.hasTextIntegrityIssues(clientReply))
    }

    func testProfilePercentageConflictIsRejectedWhenQuestionRequestsMetric() {
        let profile = UserProfile(
            extraContext: "A recent caching project reduced p95 latency by exactly 35%. Preserve that fact when relevant."
        )
        let response = "The result was a 59% improvement in p95 latency."

        XCTAssertTrue(ResponseQualityValidator.hasProfileFactConflict(
            responseText: response,
            question: "Tell me about a performance improvement and quantify the result.",
            profile: profile
        ))
    }

    func testMatchingProfilePercentageIsAccepted() {
        let profile = UserProfile(
            extraContext: "A recent caching project reduced p95 latency by exactly 35%. Preserve that fact when relevant."
        )
        let response = "The result was a 35% improvement in p95 latency."

        XCTAssertFalse(ResponseQualityValidator.hasProfileFactConflict(
            responseText: response,
            question: "Tell me about a performance improvement and quantify the result.",
            profile: profile
        ))
    }

    func testUnlistedMultiplierIsRejectedAsProfileFactConflict() {
        let profile = UserProfile(
            extraContext: "A recent caching project reduced p95 latency by exactly 35%. Preserve that fact when relevant."
        )
        let response = "The project improved latency by 35% and increased throughput by 2.4x."

        XCTAssertTrue(ResponseQualityValidator.hasProfileFactConflict(
            responseText: response,
            question: "Tell me about a performance improvement and quantify the result.",
            profile: profile
        ))
    }

    func testUnlistedNumericOutcomeIsRejectedForMetricQuestion() {
        let profile = UserProfile(
            extraContext: "A recent caching project reduced p95 latency by exactly 35%. Preserve that fact when relevant."
        )
        let response = "The project achieved a 35% latency improvement and made reports available two hours earlier."

        XCTAssertTrue(ResponseQualityValidator.hasProfileFactConflict(
            responseText: response,
            question: "Tell me about a performance improvement and quantify the result.",
            profile: profile
        ))
    }

    func testMatchingNumericOutcomeIsAcceptedWhenContextHasNoPercentage() {
        let profile = UserProfile(
            extraContext: "The reporting workflow made dashboards available two hours earlier."
        )
        let response = "The reporting workflow made dashboards available two hours earlier."

        XCTAssertFalse(ResponseQualityValidator.hasProfileFactConflict(
            responseText: response,
            question: "What was the measurable outcome of that workflow?",
            profile: profile
        ))
    }

    func testAFigureInAGeneralAnswerIsNotAProfileConflict() {
        let profile = UserProfile(
            extraContext: "A recent caching project reduced p95 latency by exactly 35%. Preserve that fact when relevant."
        )

        XCTAssertFalse(ResponseQualityValidator.hasProfileFactConflict(
            responseText: "10% is 234 and 7% is 163.8, so 17% of 2,340 is 397.8.",
            question: "What is 17% of 2,340?",
            profile: profile
        ))
        XCTAssertFalse(ResponseQualityValidator.hasProfileFactConflict(
            responseText: "A payment API should target 99.99% uptime.",
            question: "What uptime should a payment API target, as a percentage?",
            profile: profile
        ))
    }

    func testAClaimAboutTheUserIsStillCheckedOnAGeneralQuestion() {
        let profile = UserProfile(
            extraContext: "A recent caching project reduced p95 latency by exactly 35%. Preserve that fact when relevant."
        )

        XCTAssertTrue(ResponseQualityValidator.hasProfileFactConflict(
            responseText: "We reduced p95 latency by 59% with that cache.",
            question: "What is a good cache hit rate?",
            profile: profile
        ))
    }

    func testResumeMetricIsAlsoAuthoritativeForClaimChecking() {
        let profile = UserProfile(
            resumeText: "Migrated the API gateway and reduced p95 latency by 34%."
        )

        XCTAssertTrue(ResponseQualityValidator.hasProfileFactConflict(
            responseText: "That migration reduced p95 latency by 50%.",
            question: "What was the measurable result?",
            profile: profile
        ))
    }

}
