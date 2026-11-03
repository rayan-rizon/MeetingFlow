import Foundation

/// Taking the speaker's echo back out of lines already committed as the user's.
///
/// A speaker lane that is seconds behind the mic delivers its words after the
/// mic's copy of them was committed as "You": the hold on a mic line is bounded,
/// and the cross-speaker check in turn admission only recognises a copy that is
/// most of the other line. Only lines the mic heard the speaker during are
/// reconsidered, because a fragment of a speaker's turn is just as often the
/// user repeating the question back.
extension STTService {
    enum EchoReclaim: Equatable {
        case keep
        case remove
        case trim(String)
    }

    nonisolated static func echoReclaim(_ text: String, speakerTexts: [String], userSpokeInIt: Bool = false) -> EchoReclaim {
        guard !speakerTexts.isEmpty else { return .keep }
        // The user spoke in this line: only the echo may go, never the line.
        if isWhollySpeakerBleed(text, speakerTexts: speakerTexts) { return userSpokeInIt ? .keep : .remove }
        // Before the whole-line match, which also reads a line that merely
        // contains a speaker sentence as a copy of it and would take the user's
        // own words with it.
        if let residual = textWithoutSpeakerBleed(text, speakerTexts: speakerTexts) {
            return .trim(residual)
        }
        // A word-for-word stretch of what the speaker said holds no words of
        // the user's, whatever the mic's level said about the line.
        if isVerbatimSpeakerStretch(text, speakerTexts: speakerTexts) { return .remove }
        // "Hi." and "Right now?" committed as You before the speaker's lane
        // had said them. The user's voice under the speaker does not make the
        // speaker's words theirs: they were saying their name at the time
        // (2026-11-02 laptop-speaker test, AssemblyAI English).
        if isSpeakerEchoFragment(text, speakerTexts: speakerTexts) { return .remove }
        let matches = candidateTextMatchesSpeakerText(.init(candidateText: text, speakerTexts: speakerTexts))
        return matches && !userSpokeInIt ? .remove : .keep
    }

    /// A line the mic heard the speaker's echo in began where the user's own
    /// voice did. The turn was stamped with the echo's start, or with a burst
    /// that began long before, and a line said over the speaker was filed above
    /// the speaker line it came in the middle of. The provider's start of turn
    /// lags the voice by up to a second, so a little before it is allowed.
    func alignMicTurnStartWithOwnVoice(_ turn: TurnFinalization) {
        guard isSystemAudioServiceRunning, let start = turn.startedAt else { return }
        let slack = AttributionArbiter.voiceOnsetLead
        let voice: Date?
        if let span = turn.providerAudioSpan {
            // The provider says where this turn's words lay: voice outside that
            // (a detector held open, an earlier remark) is not theirs.
            voice = attribution.firstOwnVoice(in: span.lowerBound.addingTimeInterval(-slack)...span.upperBound.addingTimeInterval(slack))
        } else {
            voice = attribution.firstOwnVoice(since: max(turn.evidenceStartedAt ?? start, turn.previousTurnEndedAt ?? .distantPast))
        }
        guard let voice else { return }
        let began = voice.addingTimeInterval(-AttributionArbiter.voiceOnsetLead)
        if began > start { turn.startedAt = began }
    }

    /// Called whenever the speaker's lane delivers words.
    func reclaimCommittedMicEcho() {
        guard !echoSuspectTurnIDs.isEmpty else { return }
        let manager = ConversationContextManager.shared
        let speakerTexts = attribution.speakerTexts(
            livePartial: speakerPartialTranscript,
            openTurn: confirmedSpeakerTranscript,
            at: Date()
        ) + attribution.recentSpeakerFinals.map(\.text)
        for id in echoSuspectTurnIDs {
            guard let turn = manager.history.first(where: { $0.id == id }),
                  Date().timeIntervalSince(turn.timestamp) <= AttributionArbiter.speakerFinalRetention else {
                echoSuspectTurnIDs.remove(id)
                continue
            }
            switch Self.echoReclaim(turn.text, speakerTexts: speakerTexts, userSpokeInIt: echoSuspectsWithOwnVoice.contains(id)) {
            case .keep:
                continue
            case .remove:
                AppLogger.stt.info("🔇 Took the speaker's echo back out of a line committed as You")
                manager.removeTurn(id: id)
                echoSuspectTurnIDs.remove(id)
            case .trim(let residual):
                AppLogger.stt.info("🔇 Cut the speaker's echo out of a line committed as You, kept the user's own words")
                manager.correctTurnText(turnID: id, text: residual)
            }
        }
    }
}
