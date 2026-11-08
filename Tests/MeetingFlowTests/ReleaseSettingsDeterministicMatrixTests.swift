import XCTest
@testable import MeetingFlow

/// Exhaustive, zero-credit coverage for the settings that shape every answer.
/// Live provider calls are intentionally kept in ReleaseSettingsAIEvaluationTests;
/// this matrix proves that every local combination reaches the prompt contract.
@MainActor
final class ReleaseSettingsDeterministicMatrixTests: XCTestCase {
    func testEveryMeetingToneAndLengthReachesPromptContract() {
        let profileManager = ProfileManager.shared
        let context = ConversationContextManager.shared
        let originalProfile = profileManager.activeProfile
        defer {
            profileManager.saveProfile(originalProfile)
            context.clear()
            context.invalidateSystemPromptCache()
        }

        var combinations = 0
        for meetingType in MeetingType.allCases {
            for tone in ResponseTone.allCases {
                for length in ResponseLength.allCases {
                    var profile = originalProfile
                    profile.profileName = "Deterministic Settings Matrix"
                    profile.meetingType = meetingType
                    // Isolate this legacy tone/length matrix from saved delivery overrides.
                    // New preference combinations are exercised by AnswerPreferenceSettingsTests
                    // and the shared Rust preference matrix.
                    profile.answerPreferences = nil
                    profile.tone = tone
                    profile.length = length
                    profile.useBulletPoints = combinations.isMultiple(of: 2)
                    profile.simpleLanguage = combinations.isMultiple(of: 3)
                    profile.companyName = "Matrix Labs"
                    profile.extraContext = "The exact launch metric is 35%; preserve it when relevant."
                    profileManager.saveProfile(profile)
                    context.clear()
                    context.invalidateSystemPromptCache()

                    let system = context.buildSystemInstruction()
                    XCTAssertTrue(system.contains(settingMarker(for: meetingType)), "Missing meeting type: \(meetingType)")
                    XCTAssertTrue(system.contains(toneMarker(for: tone)), "Missing tone guidance: \(tone)")
                    XCTAssertTrue(system.contains(lengthMarker(for: length)), "Missing length guidance: \(length)")
                    // The target company is interview material (the shared core and Windows
                    // agree): a company left on the profile never reaches another mode.
                    XCTAssertEqual(
                        system.contains("Matrix Labs"), meetingType == .interview,
                        "Company reached the wrong prompt: \(meetingType)"
                    )
                    XCTAssertTrue(system.contains("exact launch metric is 35%"))

                    let turn = ConversationTurn(
                        speaker: .interviewer,
                        text: "Explain the most important trade-off in planning a reliable release.",
                        confidence: 0.98,
                        questionCategory: .systemDesign,
                        utteranceIntent: .question
                    )
                    let policy = AdaptiveResponsePolicy.resolve(for: turn, profile: profile)
                    XCTAssertGreaterThan(policy.maxOutputTokens, 0)
                    XCTAssertGreaterThanOrEqual(policy.maxWords, policy.minWords)

                    let prompt = context.buildPrompt(for: turn)
                    XCTAssertTrue(prompt.contains("CURRENT RESPONSE MODE:"))
                    XCTAssertTrue(prompt.contains("reliable release"))
                    XCTAssertTrue(prompt.contains(policy.band.displayName))
                    combinations += 1
                }
            }
        }

        XCTAssertEqual(combinations, MeetingType.allCases.count * ResponseTone.allCases.count * ResponseLength.allCases.count)
    }

    func testEvaluationVariantPreservesModelInputFacts() {
        let profile = UserProfile(role: "Engineer", extraContext: "Latency fell by 35%.")
        let variant = profile.evaluationVariant(suiteName: "Tone", variantIndex: 1, totalVariants: 5)
        XCTAssertEqual(variant.extraContext, profile.extraContext)
        XCTAssertEqual(variant.resumeText, profile.resumeText)
        XCTAssertNotEqual(variant.id, profile.id)
    }

    func testLunaIsPrimaryAndDeepSeekIsTheFallbackWithCurrentSlugs() {
        XCTAssertEqual(AppConfig.primaryAIModel, .gpt6Luna)
        XCTAssertEqual(AppConfig.fallbackAIModel, .deepSeekV4Flash)
        XCTAssertEqual(AIModel.gpt6Luna.rawValue, "openai/gpt-6-luna")
        XCTAssertEqual(AIModel.deepSeekV4Flash.rawValue, "deepseek/deepseek-v4-flash-0731")
        XCTAssertEqual(Set(AIModel.allCases),
                       [.gpt6Luna, .deepSeekV4Flash, .claudeHaiku55, .deepSeekV41Flash, .glm53Flash, .claudeSonnet55])
        // Every plan must allow the fallback, or the proxy refuses the retry.
        XCTAssertEqual(AppConfig.planAnswerModels, [
            AIModel.gpt6Luna.rawValue, AIModel.claudeHaiku55.rawValue, AIModel.deepSeekV41Flash.rawValue,
            AIModel.glm53Flash.rawValue, AIModel.deepSeekV4Flash.rawValue,
        ])
    }

    /// The role line names the meeting in plain English, not by its picker label.
    private func settingMarker(for type: MeetingType) -> String {
        switch type {
        case .interview: "in a job interview."
        case .meeting: "in a business meeting."
        case .clientCall: "in a client or support call."
        case .presentation: "in a presentation or workshop."
        case .casual: "in a casual conversation."
        case .brainstorming: "in a brainstorming session."
        case .unknown: "in a conversation."
        }
    }

    private func toneMarker(for tone: ResponseTone) -> String {
        switch tone {
        case .formal: return "no contractions whatsoever"
        case .casual: return "use everyday words and contractions"
        case .technical: return "technical and precise"
        case .executive: return "business impact"
        case .balanced: return "You adapt naturally to the conversation"
        }
    }

    private func lengthMarker(for length: ResponseLength) -> String {
        switch length {
        case .concise: return "Your selected style is concise"
        case .detailed: return "Your selected style is detailed"
        case .comprehensive: return "Your selected style is comprehensive"
        }
    }
}
