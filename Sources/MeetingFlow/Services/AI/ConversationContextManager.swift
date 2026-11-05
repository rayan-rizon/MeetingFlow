import Foundation
import MeetingFlowCore   // Shared Rust core (UniFFI) — prompt assembly

// MARK: - ConversationContextManager

/// Maintains and manages the rolling conversation history passed to the model.
/// Enforces a token budget, auto-summarizes when the history grows too long,
/// and builds the complete prompt for each API call.
@MainActor
public final class ConversationContextManager: ObservableObject {
    // MARK: - Published State

    @Published public private(set) var history: [ConversationTurn] = []
    @Published public private(set) var detectedLanguage: String = "en"
    @Published public private(set) var estimatedTokensUsed: Int = 0
    /// IDs of user-pinned transcript turns. Pinned text is injected into prompts.
    @Published public var pinnedTurnIDs: Set<UUID> = []
    /// Screen context from captured screenshots — injected into system instruction.
    @Published public var screenContext: String = ""

    // MARK: - Singleton

    public static let shared = ConversationContextManager()
    private init() {}

    /// Shared Rust core that owns the byte-exact prompt assembly. The Swift
    /// class keeps @Published history/dedup/UI state; prompt strings come from here.
    private let rustContext = MeetingFlowCore.ContextManager()

    // MARK: - Configuration

    private let maxTokens  = AppConfig.maxContextTokens
    private let maxTurns   = AppConfig.maxHistoryTurns

    // B13: Prompt cache — rebuilt only when history changes
    private var cachedHistorySection: String?
    private var cachedHistoryHash: Int = 0

    // P0: System instruction cache — rebuilt only when profile changes
    private var cachedSystemPrompt: String?
    private var cachedProfileHash: Int = 0
    private var historicalSummary: String?

    /// Hash of the most recently included screen context, for deduplication.

    /// How long after a commit the transcript keeps drawing new speech inside
    /// the committed turn's bubble. Admission policy (repeats, continuation,
    /// mic bleed) lives in the shared core's `turn_admission`.
    nonisolated static let continuationWindow: TimeInterval = MeetingFlowCore.turnContinuationWindowS()
    /// Keeps one long monologue from becoming a single unreadable bubble.
    nonisolated static let continuationWordLimit = Int(MeetingFlowCore.turnContinuationWordLimit())
    /// The human turn added last and when. Not `history.last`: history is in
    /// spoken order, so the answer to a fragment sorts after a continuation
    /// that began before that answer arrived.
    ///
    /// Kept per speaker: the candidate's long line, begun before the speaker's
    /// question and committed between its two halves, made the second half
    /// look like a new turn and it was answered on its own.
    private var lastHumanTurn: [SpeakerLabel: (id: UUID, addedAt: Date)] = [:]

    // MARK: - Public API

    /// Add a new turn to the conversation history.
    private var voiceNumbers: [String: Int] = [:]

    /// Returns the turn as stored: the incoming one, or the earlier turn it
    /// continued, which is what the AI should answer. A dropped duplicate
    /// comes back as passed in and is not in `history`.
    @discardableResult
    public func addTurn(_ incoming: ConversationTurn, now: Date = Date()) -> ConversationTurn {
        var turn = incoming
        let last = lastHumanTurn[turn.speaker]
        let decision = MeetingFlowCore.admitTurn(
            history: history.map { $0.toAdmission() },
            incoming: turn.toAdmission(),
            lastSameSpeaker: last.map {
                LastHumanTurn(id: $0.id.uuidString, addedAtS: $0.addedAt.timeIntervalSinceReferenceDate)
            },
            nowS: now.timeIntervalSinceReferenceDate
        )
        if case .dropRepeat = decision {
            AppLogger.ai.info("Context: dropped a repeat of the speaker's last line")
            return turn
        }
        assignVoiceNumber(to: &turn)
        if case .continue(let index, let text, let confidence) = decision {
            let continued = Self.continuation(of: history[Int(index)], by: turn, text: text, confidence: confidence)
            history[Int(index)] = continued
            rustContext.observeTurn(turn: continued.toRust())
            lastHumanTurn[turn.speaker] = (continued.id, now)
            recalculateTokenEstimate()
            invalidatePromptCache()
            AppLogger.ai.info("Context: continued previous turn (+\(SpokenWordCount.count(turn.text), privacy: .public) words)")
            return continued
        }
        #if DEBUG
        if let last, turn.speaker == .interviewer,
           let previous = history.first(where: { $0.id == last.id }), previous.speaker == .interviewer {
            AppLogger.ai.info("Context: new turn, not a continuation — voice \(previous.speakerIdentityID == turn.speakerIdentityID ? "same" : "changed", privacy: .public) source \(previous.transcriptSource == turn.transcriptSource ? "same" : "changed", privacy: .public) pause=\(turn.pauseBefore.map { String(format: "%.2f", $0) } ?? "-", privacy: .public) sinceCommit=\(String(format: "%.2f", now.timeIntervalSince(last.addedAt)), privacy: .public)")
        }
        #endif
        let stored: ConversationTurn
        switch decision {
        case .replace(let index, let text, let timeS, let confidence):
            let existing = history.remove(at: Int(index))
            var replacement = ConversationTurn(
                id: existing.id,
                speaker: .interviewer,
                text: text,
                timestamp: Date(timeIntervalSinceReferenceDate: timeS),
                confidence: confidence,
                detectedLanguage: turn.detectedLanguage,
                questionCategory: turn.questionCategory,
                utteranceIntent: turn.utteranceIntent,
                transcriptSource: turn.transcriptSource,
                speakerIdentityID: turn.speakerIdentityID,
                speakerName: turn.speakerName
            )
            replacement.voiceNumber = turn.voiceNumber
            replacement.speakerNameAppliesToVoice = turn.speakerNameAppliesToVoice
            insertChronologically(replacement)
            stored = replacement
        case .dropBleed:
            AppLogger.ai.info("Context: dropped cross-speaker duplicate turn")
            return turn
        case .append, .dropRepeat, .continue:
            insertChronologically(turn)
            stored = turn
        }
        recordHumanTurn(stored, now: now)

        // Update detected language if a new one is seen with confidence
        if turn.confidence > 0.7 {
            detectedLanguage = turn.detectedLanguage
        }

        inheritSpeakerName(for: turn)
        pruneHistoryIfNeeded()
        recalculateTokenEstimate()
        invalidatePromptCache()

        AppLogger.ai.debug("Context: \(self.history.count, privacy: .public) turns, ~\(self.estimatedTokensUsed, privacy: .public) tokens")
        return stored
    }

    private func assignVoiceNumber(to turn: inout ConversationTurn) {
        if let voice = turn.speakerIdentityID {
            if voiceNumbers[voice] == nil { voiceNumbers[voice] = (voiceNumbers.values.max() ?? 0) + 1 }
            turn.voiceNumber = voiceNumbers[voice]
        }
    }

    private func recordHumanTurn(_ turn: ConversationTurn, now: Date) {
        guard turn.speaker == .candidate || turn.speaker == .interviewer else { return }
        rustContext.observeTurn(turn: turn.toRust())
        lastHumanTurn[turn.speaker] = (turn.id, now)
    }

    private func inheritSpeakerName(for turn: ConversationTurn) {
        // A named provider voice keeps its label for subsequent turns in the same stream.
        if let voice = turn.speakerIdentityID,
           let name = history.last(where: { $0.speakerIdentityID == voice && $0.speakerNameAppliesToVoice == true && $0.speakerName != nil })?.speakerName,
           let index = history.firstIndex(where: { $0.id == turn.id }) {
            history[index].speakerName = name
            history[index].speakerNameAppliesToVoice = true
        }
    }

    /// User-supplied names are labels, not evidence that identifies a person by voice.
    public func nameSpeaker(turnID: UUID, name: String, allMatchingVoice: Bool) {
        guard let selected = history.first(where: { $0.id == turnID }), selected.speaker != .ai else { return }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        for i in history.indices where history[i].id == turnID ||
            shouldNameMatchingVoice(history[i], selected: selected, allMatchingVoice: allMatchingVoice) {
            history[i].speakerName = clean.isEmpty ? nil : clean
            history[i].speakerNameAppliesToVoice = allMatchingVoice
        }
        invalidatePromptCache()
    }

    private func shouldNameMatchingVoice(_ turn: ConversationTurn, selected: ConversationTurn, allMatchingVoice: Bool) -> Bool {
        guard allMatchingVoice, let identity = selected.speakerIdentityID else { return false }
        return turn.speakerIdentityID == identity
    }

    /// The user corrected words the transcription misheard. The saved transcript,
    /// notes and later answers all read the corrected text.
    public func correctTurnText(turnID: UUID, text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = history.firstIndex(where: { $0.id == turnID }),
              history[index].speaker != .ai, history[index].text != clean else { return }
        history[index] = history[index].replacingText(clean)
        rustContext.observeTurn(turn: history[index].toRust())
        recalculateTokenEstimate()
        invalidatePromptCache()
    }

    /// Clear all conversation history (new session).
    public func clear() {
        voiceNumbers.removeAll()
        lastHumanTurn.removeAll()
        LiveMeetingNotesService.shared.reset()
        history.removeAll()
        pinnedTurnIDs.removeAll()
        historicalSummary = nil
        rustContext.clearHistory()
        estimatedTokensUsed = 0
        invalidatePromptCache()
        invalidateSystemPromptCache()
        SpeechConfidenceAnalyzer.shared.reset()
        AppLogger.ai.info("Conversation context cleared for new session")
    }

    /// Restore conversation history from a snapshot (undo support).
    public func restoreHistory(_ turns: [ConversationTurn]) {
        rustContext.clearHistory()
        for turn in turns { rustContext.observeTurn(turn: turn.toRust()) }
        history = turns
        lastHumanTurn.removeAll()
        voiceNumbers.removeAll()
        for turn in turns {
            if let voice = turn.speakerIdentityID {
                voiceNumbers[voice] = turn.voiceNumber ?? (voiceNumbers.count + 1)
            }
        }
        recalculateTokenEstimate()
        invalidatePromptCache()
        AppLogger.ai.info("Conversation context restored (\(turns.count) turns)")
    }

    /// Toggle pin state for a transcript turn.
    public func togglePin(_ turnID: UUID) {
        if pinnedTurnIDs.contains(turnID) {
            pinnedTurnIDs.remove(turnID)
        } else {
            pinnedTurnIDs.insert(turnID)
        }
    }

    /// Turns the user has pinned (for display / prompt injection).
    public var pinnedTurns: [ConversationTurn] {
        history.filter { pinnedTurnIDs.contains($0.id) }
    }

    /// Everything the model was shown that counts as something a person said —
    /// transcript, rolled-up summary and shared screen. Used to check that
    /// figures in an answer were actually mentioned; deliberately excludes the
    /// prompt scaffolding, whose own numbers are instructions, not meeting facts.
    public var groundingContext: String { groundingText(from: history) }

    /// What people said and showed, without our own answers: a figure an answer
    /// got wrong must not vouch for itself in the next one.
    public var humanGroundingContext: String {
        groundingText(from: history.filter { $0.speaker != .ai })
    }

    private func groundingText(from turns: [ConversationTurn]) -> String {
        var parts: [String] = []
        if let historicalSummary, !historicalSummary.isEmpty { parts.append(historicalSummary) }
        parts.append(contentsOf: turns.map(\.text))
        if !screenContext.isEmpty { parts.append(screenContext) }
        // Figures quoted from the user's reference documents are grounded too.
        parts.append(contentsOf: ReferenceDocumentStore.shared.documents.map(\.text))
        return parts.joined(separator: "\n")
    }


    // MARK: - Prompt Building

    func answerSnapshot(for turn: ConversationTurn) -> MeetingFlowCore.ConversationSnapshot {
        rustContext.conversationSnapshot(turn: turn.toRust(), budget: 4_000)
    }

    func isCurrent(_ snapshot: MeetingFlowCore.ConversationSnapshot, for turn: ConversationTurn) -> Bool {
        rustContext.snapshotIsCurrent(turn: turn.toRust(), snapshot: snapshot)
    }

    func evidenceKey(excludingQuestion text: String) -> String {
        let current = history.last(where: { $0.speaker == .interviewer })
        return rustContext.evidenceKey(excludingId: current?.text == text ? current?.id.uuidString ?? "" : "")
    }

    func completeRequest(_ turn: ConversationTurn) {
        rustContext.completeRequest(turn: turn.toRust())
    }

    func routingEvidence(before turnID: UUID?) -> (text: String, hasPendingRequest: Bool) {
        let request = history.first(where: { $0.id == turnID }) ?? ConversationTurn(
            speaker: .interviewer, text: "", timestamp: Date(), confidence: 1)
        let snapshot = rustContext.conversationSnapshot(turn: request.toRust(), budget: 1_200)
        let lines = snapshot.turns.map {
            let role = $0.id == snapshot.pendingRequestId ? "Earlier request (use only if current speech continues it)" : ($0.speaker == .candidate ? "Listener" : "Other speaker")
            return "\(role): \($0.text)"
        }
        let warning = snapshot.incomplete ? "Earlier context is incomplete.\n" : ""
        return (String((warning + lines.joined(separator: "\n")).prefix(6_000)), snapshot.pendingRequestId != nil)
    }

    /// P0: Build the system instruction separately from the user prompt.
    /// Cached until the active profile changes — avoids resending identical system prompt.
    /// Screen context is NOT included here (moved to user prompt) to keep
    /// the system instruction stable.
    public func buildSystemInstruction() -> String {
        let profile = ProfileManager.shared.activeProfile
        let profileHash = profile.hashValue
        if let cached = cachedSystemPrompt, profileHash == cachedProfileHash {
            return cached
        }

        let prompt = rustContext.buildSystemInstruction(profile: profile.toRust())
        cachedSystemPrompt = prompt
        cachedProfileHash = profileHash
        return prompt
    }

    /// The text `turn` searches the reference documents with, or nil when the
    /// profile has no indexed documents (nothing to embed it for).
    private func referenceQuery(for turn: ConversationTurn) -> String? {
        guard ReferenceDocumentStore.shared.isSemanticallyIndexed else { return nil }
        rustContext.setHistorySnapshot(history: history.map { $0.toRust() }, summary: historicalSummary)
        return rustContext.referenceQueryForProfile(turn: turn.toRust(), profile: ProfileManager.shared.activeProfile.toRust())
    }

    /// Starts embedding `turn`'s reference query, to run beside the Jev decision.
    public func prefetchReferenceVector(for turn: ConversationTurn) {
        guard let query = referenceQuery(for: turn) else { return }
        ReferenceQueryEmbedder.shared.prefetch(query)
    }

    /// Waits a bounded time for `turn`'s reference-query vector, so the prompt
    /// built next can rank passages by meaning as well as words.
    public func awaitReferenceVector(for turn: ConversationTurn) async {
        guard let query = referenceQuery(for: turn) else { return }
        _ = await ReferenceQueryEmbedder.shared.vector(for: query)
    }

    /// The user prompt for `turn`, assembled by the shared Rust core from the platform's
    /// already-deduped and pruned history and its summary (no re-dedup, so no timing
    /// dependence). The core resolves the response policy itself.
    public func buildPrompt(for turn: ConversationTurn) -> String {
        rustContext.setHistorySnapshot(
            history: history.map { $0.toRust() },
            summary: historicalSummary
        )
        let references = ReferenceDocumentStore.shared.library
        let queryVector = references == nil ? nil : ReferenceQueryEmbedder.shared.cachedVector(
            for: rustContext.referenceQueryForProfile(turn: turn.toRust(), profile: ProfileManager.shared.activeProfile.toRust()))
        if references != nil {
            AppLogger.ai.info("RETRIEVAL rank=\(queryVector == nil ? "words" : "hybrid", privacy: .public)")
        }
        let prompt = rustContext.buildPromptForTurnWithReferences(
            turn: turn.toRust(),
            profile: ProfileManager.shared.activeProfile.toRust(),
            pinnedTurns: pinnedTurns.map { $0.toRust() },
            screenContext: screenContext,
            references: references,
            referenceQueryVector: queryVector
        )
        // The Rust prompt ends with its own per-question language line, which
        // always follows the question. The platform decides whether the
        // question or the Answer Language wins, so it writes that line.
        return Self.replacingTrailingLanguageLine(in: prompt, with: buildLanguageDirective(for: turn))
            + buildLiveRecoverySection(for: turn)
    }

    struct FocusedControl {
        let task: String
        var note: String = ""
        var hasImage: Bool = false
    }

    func buildFocusedAnswer(control: FocusedControl, turn: ConversationTurn, previousResponse: String) -> MeetingFlowCore.FocusedAnswerPlan {
        rustContext.setHistorySnapshot(history: history.map { $0.toRust() }, summary: historicalSummary)
        let profile = ProfileManager.shared.activeProfile
        let references = ReferenceDocumentStore.shared.library
        let vector = references == nil ? nil : ReferenceQueryEmbedder.shared.cachedVector(
            for: rustContext.referenceQueryForProfile(turn: turn.toRust(), profile: profile.toRust()))
        let language = Self.answerLanguage(.init(turnLanguage: turn.detectedLanguage,
            outputLanguage: profile.interviewLanguage,
            followsQuestion: WhisperModelResolver.currentLanguageCode() == WhisperModelResolver.automaticLanguageCode))
        return rustContext.buildFocusedAnswer(input: .init(task: control.task, turn: turn.toRust(), profile: ProfileManager.shared.activeProfile.toRust(),
            previousResponse: previousResponse, note: control.note,
            noteLanguage: ResponseManager.steeringNoteLanguage(note: control.note, answerLanguage: language,
                followsQuestion: WhisperModelResolver.currentLanguageCode() == WhisperModelResolver.automaticLanguageCode),
            answerLanguage: language),
            context: .init(pinnedTurns: pinnedTurns.map { $0.toRust() }, screenContext: screenContext,
            references: references, referenceQueryVector: vector, hasImage: control.hasImage))
    }

    /// Adds deterministic follow-up handling to the shared-core prompt.
    private func buildLiveRecoverySection(for turn: ConversationTurn) -> String {
        let guidanceHistory = history.last?.id == turn.id ? history : history + [turn]
        guard let recovery = LiveInterviewGuidanceEngine.snapshot(for: guidanceHistory).recovery else {
            return ""
        }
        return """


        FOLLOW-UP RECOVERY:
        \(recovery.promptInstruction)
        """
    }

    /// Build the user prompt to send to the model.
    /// Contains conversation history, pinned context, and the new question.
    public func buildPrompt(for question: String) -> String {
        buildPrompt(
            for: ConversationTurn(
                speaker: .interviewer,
                text: question,
                confidence: 1.0,
                questionCategory: .unknown,
                utteranceIntent: .question
            )
        )
    }


    // MARK: - Private Helpers

    /// Recognition finishes asynchronously per source. Insert by audio time so
    /// a slow system-audio final cannot reorder an earlier candidate sentence.
    /// `previous` continued by `incoming`, or nil when `incoming` is a turn of
    /// its own. Only the streamed lanes qualify: a `.microphone` turn may still
    /// be reclaimed wholesale as speaker bleed, which would carry anything
    /// merged into it off with it.
    /// The turn a new line from `speaker` would continue, and when it was
    /// added, or nil when someone else has spoken since. The transcript draws
    /// the continuing words inside that turn's bubble while they are spoken.
    public func continuableTurn(for speaker: SpeakerLabel) -> (id: UUID, addedAt: Date)? {
        guard let last = lastHumanTurn[speaker],
              let turn = history.last(where: { $0.id == last.id }),
              !Self.someoneElseSpokeSince(turn, in: history) else { return nil }
        return last
    }

    /// Take a turn out of the conversation: the mic's copy of the speaker's
    /// words, recognised only once their own lane caught up.
    public func removeTurn(id: UUID) {
        guard let index = history.firstIndex(where: { $0.id == id && $0.speaker != .ai }) else { return }
        let removed = history.remove(at: index)
        rustContext.removeEvidence(id: id.uuidString)
        if lastHumanTurn[removed.speaker]?.id == id { lastHumanTurn[removed.speaker] = nil }
        pinnedTurnIDs.remove(id)
        recalculateTokenEstimate()
        invalidatePromptCache()
    }

    /// Remove an answer the AI gave to half a question, once the whole
    /// question has been answered.
    public func removeAnswer(id: UUID) {
        guard let index = history.firstIndex(where: { $0.id == id && $0.speaker == .ai }) else { return }
        history.remove(at: index)
        recalculateTokenEstimate()
        invalidatePromptCache()
    }

    /// Another person began speaking after `turn` began: what follows it
    /// answers them, not it.
    nonisolated static func someoneElseSpokeSince(_ turn: ConversationTurn, in history: [ConversationTurn]) -> Bool {
        MeetingFlowCore.someoneElseSpokeSinceTurn(turn: turn.toAdmission(), history: history.map { $0.toAdmission() })
    }

    /// `previous` continued by `incoming`, or nil when `incoming` is a turn of
    /// its own.
    nonisolated static func continuedTurn(
        previous: ConversationTurn,
        incoming: ConversationTurn,
        previousAddedAt: Date?,
        now: Date
    ) -> ConversationTurn? {
        MeetingFlowCore.continueTurn(
            previous: previous.toAdmission(),
            incoming: incoming.toAdmission(),
            previousAddedAtS: previousAddedAt?.timeIntervalSinceReferenceDate,
            nowS: now.timeIntervalSinceReferenceDate
        ).map { continuation(of: previous, by: incoming, text: $0.text, confidence: $0.confidence) }
    }

    /// `previous` with the joined text. It keeps its id, speaker, time and
    /// voice, takes the newer language, and is classified again: the whole
    /// may be a question its first fragment was not.
    private nonisolated static func continuation(
        of previous: ConversationTurn,
        by incoming: ConversationTurn,
        text: String,
        confidence: Float
    ) -> ConversationTurn {
        let analysis = QuestionClassifier.shared.analyze(text)
        var continued = ConversationTurn(
            id: previous.id,
            speaker: previous.speaker,
            text: text,
            timestamp: previous.timestamp,
            confidence: confidence,
            detectedLanguage: incoming.detectedLanguage,
            questionCategory: analysis.category,
            utteranceIntent: analysis.intent,
            transcriptSource: previous.transcriptSource,
            speakerIdentityID: previous.speakerIdentityID,
            speakerName: previous.speakerName
        )
        continued.voiceNumber = previous.voiceNumber
        continued.speakerNameAppliesToVoice = previous.speakerNameAppliesToVoice
        continued.latestFragment = incoming.text.trimmingCharacters(in: .whitespacesAndNewlines)
        continued.latestFragmentAt = incoming.timestamp
        return continued
    }

    /// `earlier` + `addition`, without words repeated across the seam.
    nonisolated static func joinedContinuation(_ earlier: String, _ addition: String) -> String {
        MeetingFlowCore.joinedContinuation(earlier: earlier, addition: addition)
    }

    private func insertChronologically(_ turn: ConversationTurn) {
        let insertionIndex = history.firstIndex { $0.timestamp > turn.timestamp } ?? history.endIndex
        history.insert(turn, at: insertionIndex)
    }

    /// A new line that is, in order, almost wholly inside an earlier one: the
    /// same audio transcribed twice, not a new sentence.
    static func isRepeatedCapture(_ existing: String, _ incoming: String) -> Bool {
        MeetingFlowCore.isRepeatedCapture(existing: existing, incoming: incoming)
    }

    /// Per-turn instruction naming the language to answer *this* question in, or
    /// nil when the question is already in the Output Language (or not known to
    /// be anything else).
    ///
    /// With a specific Meeting Audio Language the Answer Language is always the
    /// answer's language, so an English question in a meeting set to Spanish
    /// still gets the Bengali answer that was chosen. Only Auto-detect, where
    /// speakers may change languages, follows the question.
    nonisolated static func languageDirective(turnLanguage: String, outputLanguage: String, followsQuestion: Bool = true) -> String? {
        MeetingFlowCore.answerLanguageDirective(settings: .init(
            turnLanguage: turnLanguage, outputLanguage: outputLanguage, followsQuestion: followsQuestion))
    }

    /// The language an answer to this question should be in: the question's own
    /// only when speakers may switch (Auto-detect), else the Answer Language.
    nonisolated static func answerLanguage(_ settings: MeetingFlowCore.AnswerLanguageSettings) -> String {
        MeetingFlowCore.effectiveAnswerLanguage(settings: settings)
    }

    /// `prompt` with the shared core's trailing `LANGUAGE:` line swapped for `directive`.
    nonisolated static func replacingTrailingLanguageLine(in prompt: String, with directive: String) -> String {
        guard let marker = prompt.range(of: "\n\nLANGUAGE: The question above is in ", options: .backwards) else {
            return prompt + directive
        }
        return String(prompt[..<marker.lowerBound]) + directive
    }

    private func buildLanguageDirective(for turn: ConversationTurn) -> String {
        guard let directive = Self.languageDirective(
            turnLanguage: turn.detectedLanguage,
            outputLanguage: ProfileManager.shared.activeProfile.interviewLanguage,
            followsQuestion: WhisperModelResolver.currentLanguageCode() == WhisperModelResolver.automaticLanguageCode
        ) else { return "" }
        return "\n\nLANGUAGE: \(directive)"
    }


    // MARK: - History and Summary

    private func invalidatePromptCache() {
        cachedHistorySection = nil
        cachedHistoryHash = 0
    }

    /// Invalidate the system instruction cache (called when profile changes).
    public func invalidateSystemPromptCache() {
        cachedSystemPrompt = nil
        cachedProfileHash = 0
    }

    private func pruneHistoryIfNeeded() {
        if history.count > maxTurns {
            let droppedCount = history.count - maxTurns
            let droppedTurns = Array(history.prefix(droppedCount))
            historicalSummary = mergeHistorySummary(existing: historicalSummary, droppedTurns: droppedTurns)
            history = Array(history.suffix(maxTurns))
        }
    }

    private func recalculateTokenEstimate() {
        let summaryTokens = historicalSummary.map { Self.estimateTokens(in: $0, languageCode: detectedLanguage) } ?? 0
        estimatedTokensUsed = history.reduce(summaryTokens) { $0 + $1.estimatedTokens }
    }

    /// Prefix of the summary's first line, which carries the recall-worthy items
    /// pulled out of turns that have scrolled out of verbatim history.
    static let summaryFactsPrefix = "Key facts mentioned earlier: "
    /// Prefix of each verbatim fact-bearing sentence carried in the summary.
    static let summaryStatementPrefix = "Said earlier — "

    /// Fold newly dropped turns into the rolled-up summary.
    ///
    /// Two bounded parts, so the summary costs the same at turn 1,000 as at
    /// turn 30:
    ///
    /// 1. one `Key facts mentioned earlier:` line — figures, dates and names
    ///    extracted verbatim from the dropped turns and carried forward, capped
    ///    at `historySummaryMaxFacts`. These are what recall questions ask about
    ///    once the sentence containing them is gone.
    /// 2. at most `historySummaryMaxStatements` `Said earlier —` lines: the
    ///    sentence each fact came from, with its speaker. Without them the facts
    ///    line is a bag of tokens and a careful model will not say which date was
    ///    the renewal date (qa-eval `cm-03`).
    /// 3. at most `historySummaryMaxItems` narrative lines, newest kept.
    ///
    /// The previous version passed the whole accumulated summary back in as a
    /// single segment, so the item cap never applied to it: the summary gained a
    /// line per dropped turn and, because its tokens are deducted from the
    /// history budget, eventually pushed the live conversation out of the prompt
    /// altogether. Splitting it back into lines here is what makes the cap real.
    private func mergeHistorySummary(existing: String?, droppedTurns: [ConversationTurn]) -> String? {
        let droppedTurns = droppedTurns.filter { $0.speaker != .ai }
        let (existingFacts, existingStatements, existingLines) = Self.splitSummary(existing)

        let facts = Self.capFacts(
            Self.mergeUnique(existingFacts, Self.factsFromTurns(droppedTurns)),
            max: AppConfig.historySummaryMaxFacts
        )
        let statements = Self.capFacts(
            Self.mergeUnique(existingStatements, Self.statementsFromTurns(droppedTurns)),
            max: AppConfig.historySummaryMaxStatements
        )

        var lines = existingLines
        lines.append(contentsOf: summarizeTurns(droppedTurns)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })

        let capped = Array(Self.dedupeLines(lines).suffix(AppConfig.historySummaryMaxItems))
        return Self.renderSummary(facts: facts, statements: statements, lines: capped)
    }

    /// Split a stored summary back into (facts, statements, narrative lines).
    private static func splitSummary(_ existing: String?) -> ([String], [String], [String]) {
        guard let existing else { return ([], [], []) }
        var facts: [String] = []
        var statements: [String] = []
        var lines: [String] = []
        for rawLine in existing.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if line.hasPrefix(summaryFactsPrefix) {
                facts.append(contentsOf: line.dropFirst(summaryFactsPrefix.count)
                    .components(separatedBy: ", ")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty })
            } else if line.hasPrefix(summaryStatementPrefix) {
                statements.append(String(line.dropFirst(summaryStatementPrefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                lines.append(line)
            }
        }
        return (facts, statements, lines)
    }

    private static func renderSummary(facts: [String], statements: [String], lines: [String]) -> String? {
        var out: [String] = []
        if !facts.isEmpty { out.append(summaryFactsPrefix + facts.joined(separator: ", ")) }
        out.append(contentsOf: statements.map { summaryStatementPrefix + $0 })
        out.append(contentsOf: lines)
        return out.isEmpty ? nil : out.joined(separator: "\n")
    }

    /// Extractive and instant — the same regex pass the live-facts strip uses,
    /// so a long meeting costs no extra model call to stay recallable.
    private static func factsFromTurns(_ turns: [ConversationTurn]) -> [String] {
        return turns.flatMap { turn in
            MeetingFlowCore.extractLiveFacts(
                text: turn.text,
                maxFacts: UInt32(AppConfig.historySummaryMaxFacts)
            ).map(\.text)
        }
    }

    private static func statementsFromTurns(_ turns: [ConversationTurn]) -> [String] {
        return turns.flatMap { turn in
            MeetingFlowCore.extractFactStatements(
                text: turn.text,
                speaker: summarySpeaker(turn.speaker),
                maxStatements: UInt32(AppConfig.historySummaryMaxStatements)
            )
        }
    }

    /// Must match `summary_speaker` in the Rust core's context_history.rs.
    private static func summarySpeaker(_ speaker: SpeakerLabel) -> String {
        switch speaker {
        case .interviewer: return "Other speaker"
        case .candidate, .ai: return "You"
        case .unknown: return "Unknown speaker"
        }
    }

    private static func mergeUnique(_ existing: [String], _ incoming: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for value in existing + incoming {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    /// Keep both ends of the meeting. The opening — a contract value, a deadline
    /// — is the most likely thing to be asked about and the least likely to
    /// still be in verbatim history, but the most recent facts matter too, so a
    /// full list is trimmed from the middle rather than from either end.
    private static func capFacts(_ facts: [String], max: Int) -> [String] {
        guard facts.count > max else { return facts }
        let head = max / 2
        return Array(facts.prefix(head)) + Array(facts.suffix(max - head))
    }

    /// Every prune re-emits the same "Earlier topics:" line, and a repeated line
    /// buys nothing but tokens.
    private static func dedupeLines(_ lines: [String]) -> [String] {
        var seen = Set<String>()
        return lines.filter { seen.insert($0.lowercased()).inserted }
    }

    private func summarizeTurns(_ turns: [ConversationTurn]) -> String {
        guard !turns.isEmpty else { return "" }

        let categories = turns
            .filter { $0.speaker == .interviewer }
            .map(\.questionCategory.rawValue)
            .filter { $0 != QuestionCategory.unknown.rawValue }

        var segments: [String] = []
        if !categories.isEmpty {
            let topicText = Array(NSOrderedSet(array: categories).array as? [String] ?? categories)
                .prefix(3)
                .joined(separator: ", ")
            segments.append("Earlier topics: \(topicText).")
        }

        let qaSegments = summarizeQuestionAnswerPairs(turns)
        if !qaSegments.isEmpty {
            segments.append(contentsOf: qaSegments)
            return summarizeSummarySegments(segments)
        }

        let interviewerTurns = turns.filter { $0.speaker == .interviewer }.suffix(3)
        let candidateTurns = turns.filter { $0.speaker == .candidate }.suffix(3)

        if !interviewerTurns.isEmpty {
            segments.append(contentsOf: interviewerTurns.map { turn in
                "Q: \(Self.clampSummaryText(turn.text))"
            })
        }

        if !candidateTurns.isEmpty {
            segments.append(contentsOf: candidateTurns.map { turn in
                "-> A: \(Self.clampSummaryText(turn.text))"
            })
        }

        return summarizeSummarySegments(segments)
    }

    private func summarizeQuestionAnswerPairs(_ turns: [ConversationTurn]) -> [String] {
        var pendingQuestion: String?
        var pairs: [String] = []

        for turn in turns {
            switch turn.speaker {
            case .interviewer:
                pendingQuestion = Self.clampSummaryText(turn.text)
            case .candidate, .ai:
                guard let question = pendingQuestion else { continue }
                let answer = Self.clampSummaryText(turn.text)
                pairs.append("Q: \(question)\n-> A: \(answer)")
                pendingQuestion = nil
            case .unknown:
                continue
            }
        }

        return Array(pairs.suffix(3))
    }

    private func summarizeSummarySegments(_ segments: [String]) -> String {
        segments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .suffix(AppConfig.historySummaryMaxItems)
            .joined(separator: "\n")
    }

    private static func clampSummaryText(_ text: String) -> String {
        clampProfileText(text, limit: 140)
    }

    private static func clampProfileText(_ text: String, limit: Int) -> String {
        let flattened = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard flattened.count > limit else { return flattened }
        let index = flattened.index(flattened.startIndex, offsetBy: limit)
        return flattened[..<index].trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    /// Language-aware token estimation. CJK and dense scripts produce more tokens per character.
    private static func estimateTokens(in text: String, languageCode: String? = nil) -> Int {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return 0 }

        let normalized = (languageCode ?? "en").lowercased()
        let cjk: Set<String> = ["zh", "ja", "ko", "zh-hans", "zh-hant"]
        let dense: Set<String> = ["ar", "bn", "hi", "ru", "th", "he", "fa", "ur", "ka", "my"]

        let divisor: Double
        if cjk.contains(normalized) {
            divisor = 1.5
        } else if dense.contains(normalized) {
            divisor = 2.2
        } else {
            divisor = 4.0
        }

        return max(1, Int(ceil(Double(text.count) / divisor)))
    }
}


extension ConversationTurn {
    /// What the answer validators should expect this turn's answer to be written in.
    nonisolated func expectedAnswerLanguage(outputLanguage: String) -> String {
        ConversationContextManager.answerLanguage(.init(
            turnLanguage: detectedLanguage,
            outputLanguage: outputLanguage,
            followsQuestion: WhisperModelResolver.currentLanguageCode() == WhisperModelResolver.automaticLanguageCode))
    }

    @MainActor var expectedAnswerLanguage: String {
        expectedAnswerLanguage(outputLanguage: ProfileManager.shared.activeProfile.interviewLanguage)
    }
}
