import XCTest
import func MeetingFlowCore.isCompleteShortAnswer
@testable import MeetingFlow

final class ConciseResponseConsistencyTests: XCTestCase {
    private func policy(_ text: String, category: QuestionCategory = .unknown) -> AdaptiveResponsePolicy {
        AdaptiveResponsePolicy.resolve(for: ConversationTurn(
            speaker: .interviewer, text: text, confidence: 0.95,
            questionCategory: category, utteranceIntent: .question
        ), profile: UserProfile(experienceLevel: "Junior", length: .concise))
    }

    func testCompleteShortAnswerDoesNotTriggerTheOld55WordFloor() {
        let short = policy("What motivates you in your work?")
        let answer = "I enjoy solving practical problems and seeing the result help people. Working with a team that values clear feedback keeps me engaged and improving."
        XCTAssertEqual(short.band, .standard)
        XCTAssertFalse(ResponseManager.needsMoreResponseDepth(answer, policy: short))
    }

    func testSubstantiveAnswerFragmentNeedsDepthButCheckInDoesNot() {
        let substantive = policy("Design a reliable distributed notification system.", category: .systemDesign)
        XCTAssertTrue(ResponseManager.needsMoreResponseDepth("I would use a queue.", policy: substantive))
        let checkIn = AdaptiveResponsePolicy.resolve(for: ConversationTurn(
            speaker: .interviewer, text: "Can you hear me?", confidence: 0.95,
            questionCategory: .smallTalk, utteranceIntent: .checkIn
        ), profile: UserProfile(length: .concise))
        XCTAssertFalse(ResponseManager.needsMoreResponseDepth("Yes, clearly.", policy: checkIn))
    }

    func testPartialAnswerCannotBeReusedWhenFinalQuestionNeedsMoreDepth() {
        let partial = policy("What motivates you?")
        let final = policy("Design a reliable distributed notification system.", category: .systemDesign)
        let answer = "I enjoy solving practical problems and seeing the result help people. Working with a team that values clear feedback keeps me engaged and improving."
        XCTAssertFalse(ResponseManager.canReuseSpeculativeResponse(answer,
            generatedPolicyKey: partial.cacheVariantKey, finalPolicy: final))
        XCTAssertTrue(ResponseManager.canReuseSpeculativeResponse(answer,
            generatedPolicyKey: partial.cacheVariantKey, finalPolicy: partial))
        XCTAssertFalse(ResponseManager.canReuseSpeculativeResponse("I would use a queue.",
            generatedPolicyKey: final.cacheVariantKey, finalPolicy: final))
    }

    /// A short Bangla reply ends its sentences with "।". Read as unfinished, it
    /// failed the short-answer exception and was withheld ("No answer was
    /// generated") where the same reply in English was shown.
    func testCompleteShortBanglaAnswerIsNotWithheld() {
        let question = "আমি আজকে বাজারে যাব তুমি কি আমার সাথে আসবে?"
        let reply = "হ্যাঁ, অবশ্যই আসব। কখন বের হবে বলো, আমি সময়মতো তৈরি থাকব।"
        let policy = AdaptiveResponsePolicy.resolve(for: ConversationTurn(
            speaker: .interviewer, text: question, confidence: 0.95, detectedLanguage: "bn",
            questionCategory: .unknown, utteranceIntent: .question
        ), profile: UserProfile())
        XCTAssertTrue(ResponseManager.needsMoreResponseDepth(reply, policy: policy))
        XCTAssertTrue(MeetingFlowCore.isCompleteShortAnswer(text: reply))
        XCTAssertTrue(MeetingFlowCore.isCompleteShortAnswer(text: "Yes, of course I will come."))
        XCTAssertFalse(MeetingFlowCore.isCompleteShortAnswer(text: "হ্যাঁ, অবশ্যই আসব কারণ"))
    }

    func testPlaceholderInOneBanglaSentenceKeepsTheRestOfTheAnswer() {
        XCTAssertEqual(
            ResponseOutputSanitizer.sanitize("হ্যাঁ, আমি আসব। আমি [Company] এ কাজ করি। কখন বের হবে বলো।"),
            "হ্যাঁ, আমি আসব। কখন বের হবে বলো।"
        )
    }

    /// Every picker language: a complete short reply ends a sentence the way that
    /// language does and is never withheld as "unfinished".
    func testCompleteShortAnswerInEveryPickerLanguage() {
        let replies: [String: String] = [
            "en": "Yes, of course. When do you want to leave?",
            "es": "Sí, claro. ¿Cuándo quieres salir?",
            "fr": "Oui, bien sûr. Quand veux-tu partir ?",
            "de": "Ja, natürlich. Wann möchtest du los?",
            "ja": "はい、もちろんです。いつ出発しますか？",
            "zh": "好的，当然可以。你想什么时候出发？",
            "hi": "हाँ, ज़रूर आऊँगा। कब निकलना है?",
            "pt": "Sim, claro. Quando você quer sair?",
            "ar": "نعم، بالتأكيد. متى تريد أن نخرج؟",
            "ko": "네, 물론이죠. 언제 출발할까요?",
            "it": "Sì, certo. Quando vuoi partire?",
            "nl": "Ja, natuurlijk. Wanneer wil je vertrekken?",
            "ru": "Да, конечно. Когда ты хочешь выйти?",
            "tr": "Evet, tabii ki. Ne zaman çıkmak istersin?",
            "pl": "Tak, oczywiście. Kiedy chcesz wyjść?",
            "sv": "Ja, självklart. När vill du gå?",
            "da": "Ja, selvfølgelig. Hvornår vil du gå?",
            "no": "Ja, selvfølgelig. Når vil du dra?",
            "fi": "Kyllä, tietenkin. Milloin haluat lähteä?",
            "bn": "হ্যাঁ, অবশ্যই আসব। কখন বের হবে বলো।",
        ]
        XCTAssertEqual(Set(replies.keys), Set(SupportedLanguage.all.map(\.code)))
        for (code, reply) in replies {
            XCTAssertTrue(MeetingFlowCore.isCompleteShortAnswer(text: reply), code)
            XCTAssertFalse(ResponseQualityValidator.isLikelyCutOff(reply, minimumWordsForSignal: 4), code)
            XCTAssertFalse(ResponseTextProcessor.isInvalidGeneratedOutput(ResponseText(reply)), code)
        }
    }
}
