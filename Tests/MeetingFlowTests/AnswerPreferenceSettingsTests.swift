import XCTest
import MeetingFlowCore
@testable import MeetingFlow

final class AnswerPreferenceSettingsTests: XCTestCase {
    func testLegacyProfileDecodesWithExistingBehavior() throws {
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(UserProfile())) as? [String: Any])
        data.removeValue(forKey: "answerPreferences")
        let profile = try JSONDecoder().decode(UserProfile.self, from: JSONSerialization.data(withJSONObject: data))
        XCTAssertEqual(profile.answerFormat, "Full answer")
        XCTAssertEqual(profile.answerDelivery, "Follow tone")
        XCTAssertEqual(profile.answerContextScope, "Conversation")
        XCTAssertEqual(profile.answerMissingDetails, "Editable cues")
    }

    func testSharedPreviewKeepsOneSampleAcrossLengthAndTone() {
        var profile = UserProfile(useBulletPoints: false)
        let preview = MeetingFlowCore.answerPreferencePreview(profile: profile.toRust())
        XCTAssertEqual(preview.answer, "The launch checklist is done. Testing is next. I will share an update after testing. The update will cover the test results.")
        profile.length = .concise
        XCTAssertLessThan(MeetingFlowCore.answerPreferencePreview(profile: profile.toRust()).answer.count, preview.answer.count)
    }

    func testPreferencesPersistMapToCoreAndInvalidateCachedAnswers() throws {
        let baseline = UserProfile()
        var profile = baseline
        profile.answerFormat = "Talking points"
        profile.answerDelivery = "Polished"
        profile.answerContextScope = "Current question"
        profile.answerMissingDetails = "Ask me first"
        let restored = try JSONDecoder().decode(UserProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(restored, profile)
        let wire = try BasicSyncProfileWire.payload(for: restored)
        XCTAssertEqual(wire["answerPreferences"], .object(["format": .string("Talking points"), "delivery": .string("Polished"), "contextScope": .string("Current question"), "missingDetails": .string("Ask me first")]))
        XCTAssertNotEqual(restored.cacheFingerprintSource, baseline.cacheFingerprintSource)
        let core = try XCTUnwrap(restored.toRust().answerPreferences)
        XCTAssertEqual(core.format, "Talking points")
        // Retired choices persist untouched but reach the core as the remaining behavior:
        // delivery follows the tone, missing details are fill-in cues.
        XCTAssertEqual(core.delivery, "Follow tone")
        XCTAssertEqual(core.contextScope, "Current question")
        XCTAssertEqual(core.missingDetails, "Editable cues")
        let sample = MeetingFlowCore.answerPreferencePreview(profile: restored.toRust())
        XCTAssertTrue(sample.answer.hasPrefix("• "))
        XCTAssertTrue(sample.details.contains("Earlier conversation and pinned turns excluded"))
        XCTAssertTrue(sample.missingExample.hasPrefix("Missing past example:"))
    }
}

extension AnswerPreferenceSettingsTests {
    @MainActor
    func testRapidPreferenceEditsAreVisibleBeforeTheNextEditReadsTheProfile() {
        let manager = ProfileManager.shared
        let original = manager.activeProfile
        defer { manager.flushPendingSave(); manager.saveProfile(original) }
        var first = original
        first.answerFormat = "Talking points"
        manager.debouncedSaveProfile(first)
        XCTAssertEqual(manager.activeProfile.answerFormat, "Talking points")
        var second = manager.activeProfile
        second.answerDelivery = "Conversational"
        manager.debouncedSaveProfile(second)
        XCTAssertEqual(manager.activeProfile.answerFormat, "Talking points")
        XCTAssertEqual(manager.activeProfile.answerDelivery, "Conversational")
    }
}
