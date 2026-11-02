import Foundation
import MeetingFlowCore

extension STTService {
    /// A remote sentence may arrive as several stable provider segments while
    /// microphone bleed arrives as one. Match only exact ordered long spans;
    /// short acknowledgements or a new reply must remain separate speech.
    nonisolated static func matchesCombinedSystemSegments(_ text: String, segments: [String]) -> Bool {
        let candidate = normalizedComparisonText(.init(value: text))
        guard candidate.split(separator: " ").count >= 6 else { return false }
        let parts = segments.suffix(6).map { normalizedComparisonText(.init(value: $0)) }.filter { !$0.isEmpty }
        guard parts.count >= 2 else { return false }
        for start in 0..<(parts.count - 1) {
            for end in (start + 2)...parts.count {
                if parts[start..<end].joined(separator: " ") == candidate { return true }
            }
        }
        return false
    }
    struct TranscriptText {
        let value: String
    }

    struct AudioSampleBuffer {
        let samples: [Float]
    }

    struct AudioLevels {
        let micLevel: Float
        let systemAudioLevel: Float
    }

    struct TextPair {
        let lhs: String
        let rhs: String
    }

    struct CommitDelayContext {
        let engine: TranscriptionEngine
        let hasConfirmedText: Bool
    }

    struct TurnCommitContext {
        let isSpeechActive: Bool
        let pendingFinalCount: Int
        let hasConfirmedText: Bool
        let isDeferred: Bool
    }

    struct CandidateAttributionDeferralContext {
        let systemAudioEnabled: Bool
        let hasSpeakerOverride: Bool
        let micClearlyDominant: Bool
        let systemSpeechActive: Bool
        let systemFinalPending: Bool
        let systemTranscribing: Bool
        let recentSystemActivity: Bool
        let elapsed: TimeInterval
        let startedDuringSystemAudioActivity: Bool
        /// The microphone's words share nothing with what the other side has said.
        let textDistinctFromSpeaker: Bool
        /// The speaker's current burst began before the candidate stopped talking.
        /// Speech that starts after the candidate finished cannot be their bleed.
        let systemSpeechOverlapsTurn: Bool
        /// The speaker's turn is mid-sentence: it has live words but no final yet.
        let hasCurrentSpeakerText: Bool
        /// The mic heard speech while the speaker talked, and the speaker's lane
        /// has not transcribed that speech yet: nothing exists to compare with.
        let echoAwaitsSpeakerText: Bool

        init(
            systemAudioEnabled: Bool,
            hasSpeakerOverride: Bool,
            micClearlyDominant: Bool,
            systemSpeechActive: Bool,
            systemFinalPending: Bool,
            systemTranscribing: Bool,
            recentSystemActivity: Bool,
            elapsed: TimeInterval,
            startedDuringSystemAudioActivity: Bool = false,
            textDistinctFromSpeaker: Bool = false,
            systemSpeechOverlapsTurn: Bool = true,
            hasCurrentSpeakerText: Bool = false,
            echoAwaitsSpeakerText: Bool = false
        ) {
            self.systemAudioEnabled = systemAudioEnabled
            self.hasSpeakerOverride = hasSpeakerOverride
            self.micClearlyDominant = micClearlyDominant
            self.systemSpeechActive = systemSpeechActive
            self.systemFinalPending = systemFinalPending
            self.systemTranscribing = systemTranscribing
            self.recentSystemActivity = recentSystemActivity
            self.elapsed = elapsed
            self.startedDuringSystemAudioActivity = startedDuringSystemAudioActivity
            self.textDistinctFromSpeaker = textDistinctFromSpeaker
            self.systemSpeechOverlapsTurn = systemSpeechOverlapsTurn
            self.hasCurrentSpeakerText = hasCurrentSpeakerText
            self.echoAwaitsSpeakerText = echoAwaitsSpeakerText
        }
    }

    struct CloudTranscriptionCounts {
        let micCount: Int
        let systemCount: Int
    }

    struct TranscriptionDuration {
        let seconds: Double
    }

    struct CloudAudioGate {
        let durationSeconds: Double
        let rms: Float
        let isFinal: Bool
    }

    /// Returns the ratio of Latin/ASCII alphabetic characters to total alphabetic characters.
    /// Used to detect when Whisper outputs romanized text for a non-Latin language.
    nonisolated static func latinCharacterRatio(_ text: TranscriptText) -> Double {
        let alphabetic = text.value.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !alphabetic.isEmpty else { return 0 }
        let latin = alphabetic.filter { $0.value < 0x0250 } // Basic Latin + Latin Extended
        return Double(latin.count) / Double(alphabetic.count)
    }

    /// Compute RMS energy of an audio buffer.
    nonisolated static func computeRMS(_ buffer: AudioSampleBuffer) -> Float {
        guard !buffer.samples.isEmpty else { return 0 }
        let sumOfSquares = buffer.samples.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrt(sumOfSquares / Float(buffer.samples.count))
    }

    nonisolated static func isMicDominantForSpeakerPriority(_ levels: AudioLevels) -> Bool {
        let micHasAbsoluteSpeech = levels.micLevel > AppConfig.vadThreshold * 2.0
        let micIsDominant = levels.micLevel > levels.systemAudioLevel * 1.2
        return micHasAbsoluteSpeech || micIsDominant
    }

    /// Jaccard word-overlap similarity between two texts (0.0-1.0).
    nonisolated static func textSimilarity(_ pair: TextPair) -> Double {
        let wordsA = Set(ComparisonTokens.tokens(pair.lhs))
        let wordsB = Set(ComparisonTokens.tokens(pair.rhs))
        guard !wordsA.isEmpty || !wordsB.isEmpty else { return 0.0 }
        let intersection = wordsA.intersection(wordsB).count
        let union = wordsA.union(wordsB).count
        return Double(intersection) / Double(union)
    }

    struct RelabelContext {
        let systemAudioEnabled: Bool
        let recentSystemActivity: Bool
        let textSimilarity: Double
        let micRMS: Float
        let systemAudioLevel: Float
        let confidence: Float
    }

    struct SpeakerTextMatch {
        let candidateText: String
        let speakerTexts: [String]
    }

    struct TranscriptSuppressionContext {
        let match: SpeakerTextMatch
        let systemAudioEnabled: Bool
        let speakerActivityConfirmed: Bool
    }

    private struct ShortContainedEnglishFragmentContext {
        let normalizedMic: String
        let normalizedSystem: String
        let micWordCount: Int
        let isNonEnglish: Bool
    }

    private struct OneSidedSpeakerContainmentContext {
        let micWords: [String]
        let micWordCount: Int
        let normalizedSystem: String
        let isNonEnglish: Bool
    }

    nonisolated static func shouldRelabelMicAsInterviewer(context: RelabelContext) -> Bool {
        guard context.systemAudioEnabled else { return false }
        guard context.recentSystemActivity else { return false }

        let isNonEnglish = WhisperModelResolver.currentLanguageCode() != "en"
        let similarityThreshold: Double = isNonEnglish ? 0.92 : 0.72

        if context.textSimilarity >= similarityThreshold {
            return true
        }

        // A quiet, unsure microphone is only bleed when it is also hearing the
        // speaker's words. Loudness alone cannot tell the two apart: the system
        // lane is a digital feed that routinely out-measures a real voice into a
        // laptop mic, so a candidate who answered while the speaker was talking
        // ("Okay, thank you.") was filed under "Speaker". Bleed whose words the
        // system lane has not transcribed yet is repaired when they land, by
        // ConversationContextManager's cross-speaker dedup.
        if !isNonEnglish,
           context.textSimilarity >= AppConfig.micBleedPartialOverlapThreshold,
           context.micRMS <= max(context.systemAudioLevel * 0.8, AppConfig.systemAudioEnergyThreshold),
           context.confidence < 0.50 {
            return true
        }

        return false
    }

    nonisolated private static func normalizedComparisonText(_ text: TranscriptText) -> String {
        ComparisonTokens.tokens(text.value).joined(separator: " ")
    }

    /// A recognizer's live draft and confirmed final commonly differ only in
    /// punctuation or casing. Once that final is in history, keep the draft only
    /// if it contains genuinely newer words from the next utterance.
    /// A turn ended with nothing to commit. Its live line is stale unless the
    /// person is still saying the words on it, or a final for it is on its way.
    nonisolated static func shouldClearStaleLiveText(
        liveText: String,
        currentHypothesis: String,
        isSpeechActive: Bool,
        transcriptionsInFlight: Int
    ) -> Bool {
        guard !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              transcriptionsInFlight == 0 else { return false }
        let stillSaying = isSpeechActive
            && !currentHypothesis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !stillSaying
    }

    nonisolated static func shouldClearLiveTextAfterCommit(
        liveText: String,
        committedText: String,
        isSpeechDetected: Bool
    ) -> Bool {
        guard !isSpeechDetected else { return false }
        let live = normalizedComparisonText(.init(value: liveText))
        return !live.isEmpty && live == normalizedComparisonText(.init(value: committedText))
    }

    /// Mic text that reuses the speaker's words but adds meaning of its own
    /// ("…delay the launch too", "I don't think…", a new figure) is the user
    /// answering, never a copy, however many words it shares.
    nonisolated static func isDistinctReply(_ micText: String, to speakerText: String) -> Bool {
        MeetingFlowCore.addsOwnMeaning(existing: speakerText, incoming: micText)
    }

    nonisolated static func candidateTextMatchesSpeakerText(_ match: SpeakerTextMatch) -> Bool {
        let normalizedMic = normalizedComparisonText(.init(value: match.candidateText))
        guard !normalizedMic.isEmpty else { return false }

        let micWordCount = normalizedMic.split(separator: " ").count
        let isNonEnglish = !isEnglishText(match.candidateText)
        let suppressThreshold: Double = isNonEnglish ? 0.92 : 0.65
        let micWords = normalizedMic.split(separator: " ").map(String.init)

        for speakerText in match.speakerTexts {
            let normalizedSystem = normalizedComparisonText(.init(value: speakerText))
            guard !normalizedSystem.isEmpty,
                  !isDistinctReply(match.candidateText, to: speakerText) else { continue }

            if textSimilarity(.init(lhs: normalizedMic, rhs: normalizedSystem)) >= suppressThreshold {
                return true
            }

            if isShortContainedEnglishFragment(.init(
                normalizedMic: normalizedMic,
                normalizedSystem: normalizedSystem,
                micWordCount: micWordCount,
                isNonEnglish: isNonEnglish
            )) {
                return true
            }

            if hasOneSidedSpeakerContainment(.init(
                micWords: micWords,
                micWordCount: micWordCount,
                normalizedSystem: normalizedSystem,
                isNonEnglish: isNonEnglish
            )) {
                return true
            }
        }

        return false
    }

    /// Whether `text` is English, whatever language the meeting is set to.
    ///
    /// The bleed rules are stricter for other languages because Whisper's wording
    /// of the same speech varies more there. They used to key on the *meeting*
    /// language, so English bleed in a meeting set to Spanish was held to the
    /// strict rules and the interviewer's words were committed as the candidate's.
    /// Text too short to identify keeps the meeting's language.
    nonisolated static func isEnglishText(_ text: String) -> Bool {
        let configured = WhisperModelResolver.currentLanguageCode()
        if configured == "en" { return true }
        return SpokenLanguageDetector.detect(text, fallback: configured) == "en"
    }

    /// The candidate's own words from a microphone line that also carries the
    /// other person's speech picked up through the speakers.
    ///
    /// A whole-line match misses a line that is mostly bleed with the candidate
    /// speaking at its end ("…pull down to refresh. What are you doing right
    /// now?"), so it all stayed under "You". Sentences of three or more words
    /// that sit almost entirely inside a speaker transcript are bleed and are
    /// dropped. Returns nil when nothing is bleed, when everything is (the
    /// whole-line checks own that case), or when too little is left to be speech.
    ///
    /// A dash ends a sentence here too: a user who talks over the speaker cuts
    /// the echo off mid-sentence, and the lane writes "I think you should—
    /// Okay, thank you." as one line.
    nonisolated static func textWithoutSpeakerBleed(_ text: String, speakerTexts: [String]) -> String? {
        guard let split = speakerBleedSplit(text, speakerTexts: speakerTexts), split.droppedAny,
              ComparisonTokens.tokens(split.residual).count >= 2 else { return nil }
        return split.residual
    }

    /// Every sentence of a multi-sentence microphone line is the other
    /// person's. The whole-line checks compare against one speaker text at a
    /// time, and a live lane files "What's your name? And where are you
    /// from?" as two, so the mic's one copy of both matched neither and was
    /// taken for the candidate's own words.
    nonisolated static func isWhollySpeakerBleed(_ text: String, speakerTexts: [String]) -> Bool {
        guard let split = speakerBleedSplit(text, speakerTexts: speakerTexts) else { return false }
        return split.droppedAny && ComparisonTokens.tokens(split.residual).count < 2
    }

    /// The line without the speaker's words it opens with, when at least
    /// `leadingSpeakerRunMinimumWords` of them run on unbroken in one speaker
    /// line and at least two words of the user's are left. The user talked over
    /// a question with no sentence break between the echo and their words:
    /// "What happened when the primary database and third, can I add one thing
    /// first?" (2026-11-02 replay), which the sentence split cannot cut.
    nonisolated static func textWithoutLeadingSpeakerRun(_ text: String, speakerTexts: [String]) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let keys = words.map { normalizedComparisonText(.init(value: $0)) }
        let speakers = speakerTexts.map { " " + normalizedComparisonText(.init(value: $0)) + " " }
        var run = 0
        while run < keys.count, !keys[run].isEmpty {
            let prefix = " " + keys[...run].joined(separator: " ") + " "
            guard speakers.contains(where: { $0.contains(prefix) }) else { break }
            run += 1
        }
        guard run >= leadingSpeakerRunMinimumWords else { return nil }
        let rest = words[run...].joined(separator: " ")
        return ComparisonTokens.tokens(rest).count >= 2 ? rest : nil
    }

    nonisolated static let leadingSpeakerRunMinimumWords = 4

    /// Most of the line's words are not in anything the speaker said around it.
    /// A recognizer's mishearing of the echo keeps most of the speaker's words
    /// ("Distribute it systems and Kafka"); the user's own sentence said over
    /// them does not ("My name is Rayan" under "Hi, what's your name?").
    nonisolated static func sharesFewSpeakerWords(_ text: String, speakerTexts: [String]) -> Bool {
        let tokens = ComparisonTokens.tokens(text)
        let spoken = Set(speakerTexts.flatMap(ComparisonTokens.tokens))
        guard tokens.count >= 3, !spoken.isEmpty else { return false }
        return Double(tokens.filter(spoken.contains).count) / Double(tokens.count) < 0.5
    }

    /// The whole line is a stretch of one speaker line, word for word: "You
    /// need to think before answer." inside "You need to think before answer.
    /// OMG, do you really think like that?". One sentence is not split, so the
    /// sentence checks never saw it, and the whole-line match wants most of the
    /// speaker's line (2026-11-02 laptop-speaker test, AssemblyAI and Soniox).
    nonisolated static func isVerbatimSpeakerStretch(_ text: String, speakerTexts: [String]) -> Bool {
        let line = normalizedComparisonText(.init(value: text))
        guard line.split(separator: " ").count >= 3 else { return false }
        return speakerTexts.contains { speaker in
            (" " + normalizedComparisonText(.init(value: speaker)) + " ").contains(" " + line + " ")
        }
    }

    /// A word or three that the speaker just said, in the same order. A mic
    /// that hears room noise is cut into short segments, and the echo of "…And
    /// where are you from?" lost its tail to one: "from." was too short for the
    /// sentence checks and was committed as "You".
    nonisolated static func isSpeakerEchoFragment(_ text: String, speakerTexts: [String]) -> Bool {
        let fragment = normalizedComparisonText(.init(value: text))
        let count = fragment.split(separator: " ").count
        guard (1...3).contains(count) else { return false }
        return speakerTexts.contains { speaker in
            (" " + normalizedComparisonText(.init(value: speaker)) + " ").contains(" " + fragment + " ")
                || (count == 3 && isMisheardStretch(fragment.split(separator: " ").map(String.init),
                                                    of: normalizedComparisonText(.init(value: speaker)).split(separator: " ").map(String.init)))
        }
    }

    /// Three words in order of which one was misheard by a letter or two:
    /// "thing like that." for the speaker's "think like that" was saved as
    /// the user's (2026-11-02 laptop-speaker test, Smart Saver). The misheard
    /// word keeps its first four letters.
    private nonisolated static func isMisheardStretch(_ fragment: [String], of speaker: [String]) -> Bool {
        guard speaker.count >= fragment.count else { return false }
        return (0...(speaker.count - fragment.count)).contains { start in
            var misheard = 0
            for (offset, word) in fragment.enumerated() where word != speaker[start + offset] {
                let said = speaker[start + offset]
                guard word.count >= 4, said.count >= 4, word.prefix(4) == said.prefix(4) else { return false }
                misheard += 1
            }
            return misheard <= 1
        }
    }

    /// The speaker's echo is the first thing in the line, so whatever is left
    /// of it was said after the echo.
    nonisolated static func speakerBleedOpensLine(_ text: String, speakerTexts: [String]) -> Bool {
        speakerBleedSplit(text, speakerTexts: speakerTexts)?.opensWithBleed ?? false
    }

    private nonisolated static func speakerBleedSplit(
        _ text: String,
        speakerTexts: [String]
    ) -> (residual: String, droppedAny: Bool, opensWithBleed: Bool)? {
        let speakers = speakerTexts.map { (text: $0, tokens: Set(ComparisonTokens.tokens($0)), sequence: ComparisonTokens.tokens($0)) }
            .filter { !$0.tokens.isEmpty }
        guard !speakers.isEmpty,
              let splitter = try? NSRegularExpression(pattern: "[^.?!。？！—]+[.?!。？！—]?") else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        let sentences = splitter.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
        guard sentences.count >= 2 else { return nil }

        var kept: [(index: Int, text: String)] = []
        var droppedAny = false
        var opensWithBleed = false
        for (index, sentence) in sentences.enumerated() {
            let tokens = ComparisonTokens.tokens(sentence)
            let isBleed = tokens.count >= 3 && speakers.contains { speaker in
                (Double(tokens.filter { speaker.tokens.contains($0) }.count) / Double(tokens.count) >= sentenceBleedContainment
                    || isGarbledEcho(tokens, of: speaker.sequence))
                    && !isDistinctReply(sentence, to: speaker.text)
            }
            if isBleed {
                droppedAny = true
                if index == 0 { opensWithBleed = true }
            } else if isSpeakerRunsAndLetters(sentence, tokens: tokens, speakerTexts: speakerTexts) {
                droppedAny = true
                if index == 0 { opensWithBleed = true }
            } else {
                kept.append((index, sentence.trimmingCharacters(in: .whitespaces)))
            }
        }
        // In a line already shown to carry the speaker's echo, their one- to
        // three-word sentences are echo too: "Hi." and "OMG." outlived the
        // sentences around them and were saved as the user's "Hi. OMG."
        // (2026-11-02 laptop-speaker test, Nova-3).
        if droppedAny {
            kept.removeAll { isSpeakerEchoFragment($0.text, speakerTexts: speakerTexts) }
            if kept.first?.index != 0 { opensWithBleed = true }
        }
        return (kept.map(\.text).joined(separator: " "), droppedAny, opensWithBleed)
    }

    nonisolated static let sentenceBleedContainment = 0.8

    /// A sentence mostly of the speaker's words that is nothing but unbroken
    /// runs of at least `leadingSpeakerRunMinimumWords` of theirs and letters. Flux
    /// wrote the speaker's "OMG" as "o m g", and "You need to think before
    /// answer, o m g." was too little theirs for the sentence check
    /// (2026-11-02 laptop-speaker test).
    private nonisolated static func isSpeakerRunsAndLetters(
        _ sentence: String, tokens: [String], speakerTexts: [String]
    ) -> Bool {
        guard tokens.count >= leadingSpeakerRunMinimumWords else { return false }
        let spoken = Set(speakerTexts.flatMap(ComparisonTokens.tokens))
        guard Double(tokens.filter(spoken.contains).count) / Double(tokens.count) >= 0.6 else { return false }
        let words = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
        let keys = words.map { normalizedComparisonText(.init(value: $0)) }
        let speakers = speakerTexts.map { " " + normalizedComparisonText(.init(value: $0)) + " " }
        var keptWords: [String] = []
        var cutAny = false
        var start = 0
        while start < words.count {
            var end = start
            while end < words.count, !keys[end].isEmpty,
                  speakers.contains(where: { $0.contains(" " + keys[start...end].joined(separator: " ") + " ") }) {
                end += 1
            }
            if end - start >= leadingSpeakerRunMinimumWords {
                cutAny = true
                start = end
            } else {
                keptWords.append(words[start])
                start += 1
            }
        }
        // Only a sentence with nothing of the user's left goes: an answer that
        // repeats the question ("I designed the cache for the payments service
        // using Redis") keeps every word.
        return cutAny && !ComparisonTokens.tokens(keptWords.joined(separator: " ")).contains { $0.count > 1 }
    }

    /// A short sentence that is, word for word and in order, most of a stretch
    /// of the speaker's line: a recognizer's mishearing of the echo ("Do you
    /// need to." for "You need to think before you answer.") shares too few
    /// distinct words to pass the containment test above.
    nonisolated private static func isGarbledEcho(_ tokens: [String], of speaker: [String]) -> Bool {
        guard (3...12).contains(tokens.count), !speaker.isEmpty else { return false }
        var previous = [Int](repeating: 0, count: speaker.count + 1)
        var current = previous
        for token in tokens {
            for column in 1...speaker.count {
                current[column] = token == speaker[column - 1]
                    ? previous[column - 1] + 1
                    : max(previous[column], current[column - 1])
            }
            swap(&previous, &current)
        }
        return Double(previous[speaker.count]) / Double(tokens.count) >= 0.75
    }

    nonisolated private static func isShortContainedEnglishFragment(_ context: ShortContainedEnglishFragmentContext) -> Bool {
        !context.isNonEnglish &&
            context.micWordCount <= 10 &&
            context.normalizedMic.count >= 6 &&
            (context.normalizedSystem.contains(context.normalizedMic) ||
                context.normalizedMic.contains(context.normalizedSystem))
    }

    nonisolated private static func hasOneSidedSpeakerContainment(_ context: OneSidedSpeakerContainmentContext) -> Bool {
        guard !context.isNonEnglish, context.micWordCount >= 3 else { return false }
        let systemWordSet = Set(context.normalizedSystem.split(separator: " ").map(String.init))
        let overlap = context.micWords.filter { systemWordSet.contains($0) }.count
        return Double(overlap) / Double(context.micWordCount) >= AppConfig.oneSidedContainmentThreshold
    }

    nonisolated static func shouldSuppressCandidateLiveTranscript(context: TranscriptSuppressionContext) -> Bool {
        shouldSuppressSpeakerOverlap(context: context)
    }

    nonisolated static func shouldRollbackCandidateConfirmedTranscript(context: TranscriptSuppressionContext) -> Bool {
        guard context.systemAudioEnabled else { return false }
        return candidateTextMatchesSpeakerText(context.match)
    }

    nonisolated static func shouldSuppressMicDuplicateInterviewer(context: TranscriptSuppressionContext) -> Bool {
        shouldSuppressSpeakerOverlap(context: context)
    }

    nonisolated private static func shouldSuppressSpeakerOverlap(context: TranscriptSuppressionContext) -> Bool {
        guard context.systemAudioEnabled else { return false }
        guard context.speakerActivityConfirmed else { return false }
        return candidateTextMatchesSpeakerText(context.match)
    }

    nonisolated static func commitDelay(_ context: CommitDelayContext) -> TimeInterval {
        if context.hasConfirmedText {
            return AppConfig.postTranscriptionCommitDelay
        }

        return context.engine == .nova3
            ? AppConfig.cloudTurnCommitDelay
            : AppConfig.turnCommitDelay
    }

    struct FinalCommitDelayContext: Equatable, Sendable {
        /// Only the interviewer lane is latency-critical: their question is what
        /// the assistant has to answer. Committing the candidate's own speech
        /// early buys nothing and risks chopping their answer into fragments.
        let isInterviewerTurn: Bool
        let text: String
        let intent: UtteranceIntent
    }

    /// How long to keep a finalized turn open for a possible continuation.
    ///
    /// `postTranscriptionCommitDelay` (1.2s) is sized for the ambiguous case —
    /// "I have… five years of experience" — where committing early splits one
    /// thought in two. A question that has already landed its question mark is
    /// not ambiguous, and in a live meeting that 1.2s is charged directly to how
    /// long the user waits for an answer.
    nonisolated static func postFinalCommitDelay(_ context: FinalCommitDelayContext) -> TimeInterval {
        guard context.isInterviewerTurn else { return AppConfig.postTranscriptionCommitDelay }
        guard isCompletedQuestion(text: context.text, intent: context.intent) else {
            return AppConfig.postTranscriptionCommitDelay
        }
        return AppConfig.completedQuestionCommitDelay
    }

    /// A question is "complete" when the recognizer punctuated it as one *and*
    /// the classifier agrees it is a question. Punctuation alone is not enough:
    /// engines vary in whether they emit it at all, and a stray "?" mid-thought
    /// would start an answer to half a sentence.
    nonisolated static func isCompletedQuestion(text: String, intent: UtteranceIntent) -> Bool {
        guard intent == .question else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("?") else { return false }
        // Two words is the floor for a real question ("why not?"); below that it
        // is far more likely to be a fragment the speaker is still building on.
        return trimmed.split(whereSeparator: { $0.isWhitespace }).count >= 2
    }

    enum SpeechEndAction: Equatable {
        /// Audio is buffered: transcribe it and schedule the commit.
        case finishSegment
        /// The segment was open but every chunk of it was already cut off for
        /// transcription. There is no audio left to transcribe, yet the speech
        /// still has to end the turn.
        case finishFullyCutSegment
        /// No segment was open.
        case stayIdle
    }

    /// What a silent chunk means for the batch path's segment in progress.
    nonisolated static func speechEndAction(isSpeechDetected: Bool, hasBufferedSpeech: Bool) -> SpeechEndAction {
        if hasBufferedSpeech { return .finishSegment }
        return isSpeechDetected ? .finishFullyCutSegment : .stayIdle
    }

    nonisolated static func shouldDeferTurnCommit(_ context: TurnCommitContext) -> Bool {
        context.isSpeechActive || context.pendingFinalCount > 0
    }

    nonisolated static func shouldCommitDeferredTurn(_ context: TurnCommitContext) -> Bool {
        context.isDeferred &&
            !shouldDeferTurnCommit(context) &&
            context.hasConfirmedText
    }

    nonisolated static func shouldDeferCandidateAttribution(
        _ context: CandidateAttributionDeferralContext
    ) -> Bool {
        guard context.systemAudioEnabled, !context.hasSpeakerOverride else { return false }

        // Independent recognized words belong to the microphone, regardless
        // of how much louder the remote playback is. Keep waiting only while
        // the speaker lane has not supplied a reference to compare against.
        if context.textDistinctFromSpeaker, context.hasCurrentSpeakerText,
           !context.echoAwaitsSpeakerText { return false }
        let unresolvedSystemFinal = context.systemSpeechActive ||
            context.systemFinalPending ||
            context.systemTranscribing
        // A live speaker lane can be seconds behind the local mic. Its words
        // decide whether the mic heard them, so a mic line that overlapped the
        // speaker waits for them rather than being filed as "You" and pulled
        // back when they land.
        // Loudness does not exempt it: a loudspeaker's echo can read louder on
        // the mic than the meeting's own audio does on the tap, and it was
        // committed as "You" while the speaker's lane was still resuming.
        if context.echoAwaitsSpeakerText {
            return context.elapsed < AppConfig.speakerAttributionOverlapWindow
        }
        if context.textDistinctFromSpeaker {
            // Words the speaker never said are the candidate's, so there is
            // nothing to wait for unless the speaker was talking over them and
            // their turn is still open: a partial is not yet the speaker's
            // words, so it cannot prove the mic heard something else. Holding
            // in every other case blanked the candidate's live line, and a
            // reply like "Yes." waited out the speaker's *next* question and
            // was merged into the candidate's following answer, out of order.
            // A clearly louder local voice is the candidate either way.
            let speakerTurnOpen = unresolvedSystemFinal || context.hasCurrentSpeakerText
            guard context.systemSpeechOverlapsTurn,
                  speakerTurnOpen,
                  !context.micClearlyDominant else { return false }
            return context.elapsed < AppConfig.speakerAttributionOverlapWindow
        }
        if unresolvedSystemFinal || context.startedDuringSystemAudioActivity {
            let window = unresolvedSystemFinal
                ? AppConfig.speakerAttributionPendingFinalWindow
                : AppConfig.speakerAttributionResolutionWindow
            return context.elapsed < window
        }

        return !context.micClearlyDominant &&
            context.recentSystemActivity &&
            context.elapsed < AppConfig.speakerAttributionResolutionWindow
    }

    /// Resolve an attribution wait that reached its bound. The words decide
    /// first; loudness only breaks the tie when the mic text matches the speaker.
    nonisolated static func shouldResolveCandidateAsInterviewerAfterDeferral(
        _ context: CandidateAttributionDeferralContext
    ) -> Bool {
        guard context.systemAudioEnabled, !context.hasSpeakerOverride else { return false }
        // Bleed is the microphone hearing the speaker, and the system lane hears
        // those same words. Words the speaker never said are the candidate's,
        // however loud the other side was at the time: talking over the speaker
        // used to move the candidate's sentence into the "Speaker" column. If
        // the system lane transcribes matching words later, the cross-speaker
        // dedup in ConversationContextManager still reclaims the turn.
        if context.textDistinctFromSpeaker { return false }
        if context.startedDuringSystemAudioActivity { return true }
        let unresolvedSystemFinal = context.systemSpeechActive ||
            context.systemFinalPending ||
            context.systemTranscribing
        if unresolvedSystemFinal {
            return true
        }

        return !context.micClearlyDominant && context.recentSystemActivity
    }

    /// A local voice must be both speech-level and materially louder than the
    /// concurrent system channel. An absolute mic threshold alone also matches
    /// loudspeaker bleed and was not safe as an attribution bypass.
    nonisolated static func isMicClearlyDominantForAttribution(_ levels: AudioLevels) -> Bool {
        levels.micLevel > AppConfig.vadThreshold * 2.0 &&
            levels.micLevel > max(levels.systemAudioLevel * 1.35, AppConfig.systemAudioEnergyThreshold)
    }

    nonisolated static func isAnyCloudTranscriptionInFlight(_ counts: CloudTranscriptionCounts) -> Bool {
        counts.micCount + counts.systemCount > 0
    }

    nonisolated static func shouldAttemptTranscription(_ duration: TranscriptionDuration) -> Bool {
        duration.seconds + 0.001 >= AppConfig.minPartialAudioSeconds
    }

    nonisolated static func shouldRequestCloudTranscription(_ gate: CloudAudioGate) -> Bool {
        let minimumDuration = gate.isFinal
            ? AppConfig.cloudMinFinalAudioDurationSeconds
            : AppConfig.cloudMinAudioDurationSeconds
        return gate.durationSeconds + 0.001 >= minimumDuration &&
            gate.rms >= AppConfig.cloudMinRMSThreshold
    }

    nonisolated static func executionEngine(
        selectedEngine: TranscriptionEngine,
        isFinal: Bool,
        isLocalDraftLaneAvailable: Bool = false
    ) -> TranscriptionEngine {
        // Every Nova call is a billed HTTP round-trip, so live captions were
        // capped at two per speech segment — which is why the caption appeared
        // seconds late in two lumps and then froze until the speaker stopped.
        // Drafts now come from the on-device recognizer: free, sub-second, and
        // revised word by word. The text that gets *committed* is still Nova-3,
        // so accuracy is unchanged; only the in-progress hypothesis is local.
        //
        // Whisper was tried here before and rejected: it is far too slow to draft
        // with, so its text landed only after the final and visibly disagreed.
        if selectedEngine == .nova3, !isFinal, isLocalDraftLaneAvailable {
            return .appleDictation
        }

        return selectedEngine
    }

    struct StreamingPartialPolicy: Equatable, Sendable {
        let minimumAudioSeconds: Double
        let intervalSeconds: Double
        let windowSeconds: Double
        /// `nil` means the engine retains the normal local cadence.
        let maximumRequestsPerSegment: Int?
    }

    nonisolated static func streamingPartialPolicy(
        for engine: TranscriptionEngine
    ) -> StreamingPartialPolicy {
        if engine == .nova3 {
            return StreamingPartialPolicy(
                minimumAudioSeconds: AppConfig.onlineNovaPartialMinimumAudioSeconds,
                intervalSeconds: AppConfig.onlineNovaPartialIntervalSeconds,
                windowSeconds: AppConfig.onlineNovaPartialWindowSeconds,
                maximumRequestsPerSegment: AppConfig.onlineNovaMaximumPartialRequestsPerSegment
            )
        }

        return StreamingPartialPolicy(
            minimumAudioSeconds: AppConfig.minPartialAudioSeconds,
            intervalSeconds: AppConfig.streamingInterval,
            windowSeconds: AppConfig.maxPartialAudioSeconds,
            maximumRequestsPerSegment: nil
        )
    }

    /// Keep the opening words of a long utterance on the live line.
    ///
    /// Live captions re-transcribe only the last `maxPartialAudioSeconds` of a
    /// segment, so past that length each new caption started mid-sentence and
    /// the candidate watched their own first words disappear until the final
    /// restored them. A blind splice at the window edge produced mid-word
    /// garbage before, so this only rejoins at a three-word anchor: the new
    /// caption's first three words found in the previous one. With no anchor,
    /// or when the caption still starts where the previous one did, the new
    /// caption is used as is.
    nonisolated static func stitchWindowedPartial(previous: String, window: String) -> String {
        let anchorLength = 3
        let windowWords = window.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let previousWords = previous.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard windowWords.count >= anchorLength, previousWords.count > anchorLength else { return window }

        func key(_ word: String) -> String {
            word.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let anchor = windowWords.prefix(anchorLength).map(key)
        guard !anchor.contains(where: \.isEmpty) else { return window }
        let previousKeys = previousWords.map(key)
        guard previousKeys.prefix(anchorLength).elementsEqual(anchor) == false else { return window }

        guard let start = stride(from: previousKeys.count - anchorLength, through: 1, by: -1)
            .first(where: { previousKeys[$0..<($0 + anchorLength)].elementsEqual(anchor) }) else {
            return window
        }
        let head = previousWords[..<start].joined(separator: " ")
        var tail = window
        // "Hi, Thanks for…": the window's sentence-initial capital is not one.
        if let last = head.last, !".!?".contains(last),
           let first = windowWords.first, first != "I", !first.hasPrefix("I'"),
           first.first?.isUppercase == true, first.dropFirst().allSatisfy({ !$0.isUppercase }) {
            tail = first.prefix(1).lowercased() + tail.dropFirst()
        }
        return head + " " + tail
    }

    nonisolated static func inferredSpeaker(source: AudioSource, speakerOverride: SpeakerLabel?) -> SpeakerLabel {
        if let speakerOverride {
            return speakerOverride
        }

        return source == .systemAudio ? .interviewer : .candidate
    }
}
