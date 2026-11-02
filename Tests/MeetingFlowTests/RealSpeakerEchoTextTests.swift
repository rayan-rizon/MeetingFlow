import XCTest
@testable import MeetingFlow

/// 2026-11-02 laptop-speaker test: Google Translate read a question through the
/// MacBook speakers while the user said their name over it.
final class RealSpeakerEchoTextTests: XCTestCase {
    private let speaker = [
        "Hi, what's your name? What are you doing right now? I think you should quit now. You need to think before answer. OMG. Do you really think like that?",
    ]

    /// Nova-3: the long echo sentences were cut and "Hi. OMG." was saved as You.
    func testOneWordEchoSentencesGoWithTheRestOfTheEcho() {
        let mic = "Hi. What's your name? What are you doing right now? I think you should quit now. OMG."
        XCTAssertTrue(STTService.isWhollySpeakerBleed(mic, speakerTexts: speaker))
    }

    func testTheUsersShortSentenceInAnEchoLineIsKept() {
        let mic = "Hi. What's your name? What are you doing right now? Rayan here."
        XCTAssertEqual(STTService.textWithoutSpeakerBleed(mic, speakerTexts: speaker), "Rayan here.")
    }

    /// A short reply with no echo in the line is not judged against the speaker's words.
    func testAShortLineWithoutEchoIsNotTouched() {
        XCTAssertNil(STTService.textWithoutSpeakerBleed("Okay. Sure.", speakerTexts: ["Okay, tell me more. Sure?"]))
    }

    /// AssemblyAI and Soniox: one sentence, word for word part of the speaker's line.
    func testAVerbatimStretchOfTheSpeakersLineIsEcho() {
        XCTAssertTrue(STTService.isVerbatimSpeakerStretch("You need to think before answer.", speakerTexts: speaker))
        XCTAssertTrue(STTService.isVerbatimSpeakerStretch("Do you really think like that?", speakerTexts: speaker))
        XCTAssertFalse(STTService.isVerbatimSpeakerStretch("I really think like that.", speakerTexts: speaker))
        XCTAssertFalse(STTService.isVerbatimSpeakerStretch("OMG.", speakerTexts: speaker), "too short to say")
    }

    /// Local Whisper: the user's own words said over the speaker are not theirs.
    func testTheUsersSentenceSharesFewOfTheSpeakersWords() {
        let heard = ["Hi, what's your name? What are you doing right now?"]
        XCTAssertTrue(STTService.sharesFewSpeakerWords("My name is Mark.", speakerTexts: heard))
        // A mishearing of the echo keeps most of the speaker's words.
        XCTAssertFalse(STTService.sharesFewSpeakerWords(
            "Distribute it systems and Kafka",
            speakerTexts: ["Tell me about your experience with distributed systems and Kafka."]
        ))
        XCTAssertFalse(STTService.sharesFewSpeakerWords("My name is Mark.", speakerTexts: []), "nothing to compare with")
    }
}

extension RealSpeakerEchoTextTests {
    /// Smart Saver: Whisper's "thing like that." for the speaker's "think like that".
    func testAThreeWordEchoWithOneMisheardWordIsEcho() {
        XCTAssertTrue(STTService.isSpeakerEchoFragment("thing like that.", speakerTexts: speaker))
        XCTAssertFalse(STTService.isSpeakerEchoFragment("nothing like that.", speakerTexts: speaker))
        XCTAssertFalse(STTService.isSpeakerEchoFragment("I like that.", speakerTexts: speaker))
    }

    /// Flux: "OMG" written as "o m g" left the echo sentence too little the speaker's.
    func testASentenceOfSpeakerRunsAndLettersIsEcho() {
        let mic = "My name is Maria. I think you should quit now. You need to think before answer, o m g. Do you really think like that?"
        XCTAssertEqual(STTService.textWithoutSpeakerBleed(mic, speakerTexts: speaker), "My name is Maria.")
    }

    /// An answer that repeats the question's words keeps every word.
    func testAnAnswerRepeatingTheQuestionKeepsItsWords() {
        let question = ["Can you walk me through how you designed the cache for the payments service?"]
        let mic = "Can you walk me through how you designed the cache for the payments service? I designed the cache for the payments service using Redis."
        XCTAssertEqual(STTService.textWithoutSpeakerBleed(mic, speakerTexts: question),
                       "I designed the cache for the payments service using Redis.")
    }
}

extension RealSpeakerEchoTextTests {
    /// AssemblyAI English: the echo "Hi." was committed as You before the speaker's lane said it.
    func testAOneWordEchoCommittedAsYouIsTakenBack() {
        XCTAssertEqual(STTService.echoReclaim("Hi.", speakerTexts: speaker), .remove)
        XCTAssertEqual(STTService.echoReclaim("Hi.", speakerTexts: speaker, userSpokeInIt: true), .remove,
                       "they were saying their name over it, not the speaker's word")
        XCTAssertEqual(STTService.echoReclaim("Sounds good.", speakerTexts: speaker, userSpokeInIt: true), .keep)
    }
}
