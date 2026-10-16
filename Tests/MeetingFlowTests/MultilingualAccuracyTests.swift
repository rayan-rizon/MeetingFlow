import Foundation
import XCTest
@testable import MeetingFlow

final class MultilingualAccuracyTests: XCTestCase {
    struct Sample: Decodable {
        let code: String
        let question: String
        let followUp: String
    }

    static func corpus() throws -> [Sample] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode([Sample].self, from: Data(contentsOf:
            root.appendingPathComponent("shared/test-fixtures/languages.json")))
    }

    func testNonLatinWhisperPreferenceLoadsAMultilingualCheckpoint() {
        XCTAssertEqual(WhisperModelSize.distilLargeV3.whisperKitVariant, "openai_whisper-large-v3-v20240930")
        XCTAssertEqual(WhisperModelSize.small.whisperKitVariant, "small")
        XCTAssertEqual(WhisperModelSize.base.whisperKitVariant, "base")
    }

    func testExactCheckpointFolderCountsAsCached() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(WhisperModelSize.distilLargeV3.whisperKitVariant)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(OfflineModelResources.cachedFolders(in: root,
            variant: WhisperModelSize.distilLargeV3.whisperKitVariant).map(\.lastPathComponent), [folder.lastPathComponent])
    }

    func testEveryListedLanguageIsDetectedAcrossLanguageSwitches() throws {
        let samples = try Self.corpus()
        XCTAssertEqual(Set(samples.map(\.code)), Set(SupportedLanguage.all.map(\.code)))
        for sample in samples {
            for text in [sample.question, sample.followUp] {
                for fallback in ["auto", "en", "de", "bn"] {
                    XCTAssertEqual(SpokenLanguageDetector.detect(text, fallback: fallback), sample.code,
                                   "\(sample.code), fallback=\(fallback): \(text)")
                }
            }
        }
    }

    func testShortQuestionsInDistinctScriptsKeepTheirSpokenLanguage() {
        for (text, code) in [("কি করতে হবে?", "bn"), ("कैसे करें?", "hi"),
                             ("كيف حالك؟", "ar"), ("어떻게 해요?", "ko"),
                             ("Как дела?", "ru"), ("何ですか？", "ja"), ("怎么做？", "zh")] {
            XCTAssertEqual(SpokenLanguageDetector.detect(text, fallback: "en"), code, text)
        }
        XCTAssertEqual(SpokenLanguageDetector.detect("Use API", fallback: "de"), "de")
    }

    func testNorwegianAnswerPassesFinalAndStreamingLanguageChecks() {
        let response = "Jeg tror vi bør begynne med å finne ut hvilke feil kundene faktisk merker, og prioritere tiltak ut fra hvor ofte de skjer og hvor alvorlige konsekvensene er. Bedre overvåking, tydelige varsler og grundige tester før utrulling kan hjelpe oss å oppdage problemer tidligere."
        XCTAssertEqual(ResponseQualityValidator.detectDominantLanguageForMismatch(response, expectedLanguage: "no"), "no")
        XCTAssertNotEqual(ResponseQualityValidator.streamCheckpoint(response,
            question: "Hvordan kan vi gjøre programvaren vår mer pålitelig for kundene våre?", expectedLanguage: "no"), .degenerate)
        XCTAssertNotEqual(ResponseQualityValidator.streamCheckpointNative(response,
            question: "Hvordan kan vi gjøre programvaren vår mer pålitelig for kundene våre?", expectedLanguage: "no"), .degenerate)
    }

    func testWrongAnswerLanguageIsRejectedIncludingEnglishOutput() {
        let spanish = "Podemos mejorar la fiabilidad del software con pruebas automáticas, supervisión de los servicios y cambios pequeños que podamos revertir rápidamente si encontramos problemas."
        let english = "We can improve software reliability by testing critical customer journeys, monitoring production failures, and releasing small changes that are easy to roll back safely."
        for (text, expected) in [(spanish, "en"), (spanish, "fr"), (english, "es")] {
            XCTAssertEqual(ResponseQualityValidator.streamCheckpoint(text, question: "How can we improve reliability?",
                expectedLanguage: expected), .degenerate)
            XCTAssertEqual(ResponseQualityValidator.streamCheckpointNative(text, question: "How can we improve reliability?",
                expectedLanguage: expected), .degenerate)
        }
        XCTAssertNotEqual(ResponseQualityValidator.streamCheckpoint(english, question: "How can we improve software reliability?",
            expectedLanguage: "en"), .degenerate)
    }

    func testEveryListedLanguageReachesRoutingAndNamesTheAnswerLanguage() throws {
        for sample in try Self.corpus() {
            let detected = SpokenLanguageDetector.detect(sample.question, fallback: "auto")
            let analysis = QuestionClassifier.shared.analyze(sample.question)
            XCTAssertNotEqual(LiveTurnRoutingPolicy.localDecision(
                text: sample.question, phase: .final, analysis: analysis)?.route, .ignore, sample.code)
            for output in SupportedLanguage.all {
                let directive = ConversationContextManager.languageDirective(
                    turnLanguage: detected, outputLanguage: output.code)
                if sample.code == output.code {
                    XCTAssertNil(directive)
                } else {
                    let spoken = SupportedLanguage.all.first { $0.code == sample.code }!
                    XCTAssertEqual(directive,
                        "The question above is in \(spoken.displayName). Answer in \(spoken.displayName), not \(output.displayName).")
                }
            }
        }
    }
}
