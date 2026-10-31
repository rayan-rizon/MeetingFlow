using System;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Applying finals to their turn, and judging each microphone final by when its
/// audio ran. Mirrors macOS STTService+Finals and STTService+LiveCaptions.
///
/// Loudspeaker echo keeps the mic's voice detector open across the speaker's
/// pauses, so one mic turn can hold their echo and then a reply said in silence.
/// Judged per turn, the reply was deleted, relabelled, or merged with the next
/// reply and filed above the question.
/// </summary>
internal sealed partial class WindowsSpeechPipeline
{
    private readonly AttributionArbiter _attribution = new();
    // Finals complete concurrently. Each is judged, and may close the turn before
    // it, only after every earlier segment has been applied.
    private readonly object _finalApplyGate = new();
    // A segment of this turn was heard while the speaker's lane was quiet, so the
    // turn is the candidate's whatever words it shares with the speaker.
    private bool _candidateHoldsSpeechClearOfSpeaker;
    // A segment of this turn ran over the speaker's sound, so its words may still
    // prove to be theirs when their lane catches up.
    private bool _candidateHoldsPossibleEcho;
    private DateTime? _candidateLastSegmentAudioEnd;
    private DateTime? _lastMicFinalAudioEnd;

    /// <summary>Apply a finished final and everything now unblocked behind it, in capture order.</summary>
    private FinalCompletion ApplyFinal(SpeakerLabel speaker, long sequence, FinalTranscriptResult result)
    {
        lock (_finalApplyGate)
        {
            var turn = TurnFor(speaker);
            var applied = new List<string>();
            foreach (var final in turn.ReleaseFinal(sequence, result))
            {
                string? text = speaker == SpeakerLabel.Candidate ? ApplyCandidateFinal(final) : ApplySpeakerFinal(final);
                if (text is not null) applied.Add(text);
            }
            return turn.CurrentCompletion(string.Join(' ', applied));
        }
    }

    /// <summary>The text added to the candidate's turn, or null when all of it was the speaker's.</summary>
    private string? ApplyCandidateFinal(FinalTranscriptResult final)
    {
        var now = DateTime.UtcNow;
        bool couldBeBleed = MicSegmentCouldBeBleed(final, now);
        var speakerTexts = SpeakerTexts(final.AudioEnd ?? now);
        var judgement = SpeakerAttributionPolicy.JudgeMicFinal(
            final.Text, couldBeBleed, _systemAudioEnabled, speakerTexts);
        // Live lanes: a turn the mic only heard the speaker during is their echo
        // whatever it says; their lane may never deliver the sentence.
        bool echoOnly = final.AudioEnd is null && CandidateTurnLooksLikeEchoOnly();
        if (judgement.IsEcho || echoOnly)
        {
            AppLogger.STT.Info(echoOnly
                ? "Dropped a microphone line with no voice of the user's in it"
                : "Dropped a microphone line that is entirely the speaker's words");
            EndMicTurnAfterEcho(final.AudioEnd);
            return null;
        }
        // Live lanes give no segment times. The turn's start was the echo's; the
        // words left follow it.
        if (judgement.IsBleedResidual && final.AudioEnd is null &&
            SpeakerAttributionPolicy.SpeakerBleedOpensLine(final.Text, speakerTexts) &&
            _candidateTurnStartedAt is { } started)
        {
            _candidateTurnStartedAt = _attribution.OnsetAfterEcho(started);
        }

        if (final.AudioStart is { } audioStart && final.AudioEnd is { } audioEnd)
        {
            CloseMicTurnAcrossPause(audioStart);
            _candidateLastSegmentAudioEnd = audioEnd;
            if (!couldBeBleed)
            {
                // Echo may have held this turn open past when these words began.
                if (string.IsNullOrWhiteSpace(_candidateTurn.ConfirmedText) &&
                    (_candidateTurnStartedAt is not { } start || start > audioStart))
                {
                    _candidateTurnStartedAt = audioStart;
                }
                _candidateHoldsSpeechClearOfSpeaker = true;
            }
        }
        if (couldBeBleed) _candidateHoldsPossibleEcho = true;

        _candidateTurn.Confirm(final with { Text = judgement.Text });
        _lastMicFinalAudioEnd = final.AudioEnd;
        var verdict = _attribution.RecordMicFinal(
            judgement.Text, final.AudioEnd ?? now, couldBeBleed, judgement.IsBleedResidual);
        if (verdict == AttributionArbiter.MicFinalVerdict.Kept) return judgement.Text;

        AppLogger.STT.Info("Suppressing duplicate microphone line (matches the speaker's)");
        _candidateTurn.RemoveTrailing(judgement.Text);
        EndMicTurnAfterEcho(final.AudioEnd);
        return null;
    }

    private string ApplySpeakerFinal(FinalTranscriptResult final)
    {
        _speakerTurn.Confirm(final);
        var now = DateTime.UtcNow;
        _lastSpeakerTextAt = now;
        if (_attribution.RecordSpeakerFinal(final.Text, final.AudioEnd ?? now) is { } micCopy)
        {
            AppLogger.STT.Info("Replacing duplicate microphone line with the speaker's");
            RollBackMicLine(micCopy, [final.Text]);
        }
        RollBackConfirmedMicDuplicateIfNeeded();
        ReclaimCommittedMicEcho();
        return final.Text;
    }

    /// <summary>
    /// Whether a mic final could be the speaker's sound, judged by when its own
    /// audio ran where that is known. The turn cannot say: a commit in the middle
    /// of the speaker's line starts a new one that never saw them begin.
    /// </summary>
    private bool MicSegmentCouldBeBleed(FinalTranscriptResult final, DateTime now) =>
        final.AudioStart is { } start && final.AudioEnd is { } end
            ? _attribution.MicAudioOverlapsSpeaker(start, end)
            : CandidateCouldBeBleed(now - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450));

    private void EndMicTurnAfterEcho(DateTime? audioEnd)
    {
        if (audioEnd is { } end) CloseMicTurnAtEcho(end);
        else ReleaseEmptiedMicTurnStart();
        PublishCandidateLiveText();
        ScheduleCommit(SpeakerLabel.Candidate);
    }

    /// <summary>
    /// A mic segment that held only the speaker's echo ended whatever the candidate
    /// had said before it, even though the echo kept the voice detector open. Left
    /// open, the turn ran on through the speaker's whole next line, took the
    /// candidate's next reply too, and was filed above the line that reply answers.
    /// What follows starts a turn of its own.
    /// </summary>
    private void CloseMicTurnAtEcho(DateTime endedAt)
    {
        if (!string.IsNullOrWhiteSpace(_candidateTurn.ConfirmedText))
        {
            CommitPendingTurn(SpeakerLabel.Candidate, closedEarly: true);
        }
        _candidateTurnStartedAt = endedAt;
        _candidateStartedDuringSystemAudio = false;
        _candidateHoldsSpeechClearOfSpeaker = false;
        _candidateHoldsPossibleEcho = false;
    }

    /// <summary>
    /// A pause this long ends a turn when finals keep up. A slow transcriber
    /// returned the first of two replies only after the second had begun, so speech
    /// was active, the commit waited, and the two came out as one.
    /// </summary>
    private void CloseMicTurnAcrossPause(DateTime audioStart)
    {
        if (string.IsNullOrWhiteSpace(_candidateTurn.ConfirmedText)) return;
        if (!SpeakerAttributionPolicy.PauseEndsTurn(_candidateLastSegmentAudioEnd, audioStart)) return;
        CommitPendingTurn(SpeakerLabel.Candidate, closedEarly: true);
        _candidateTurnStartedAt = audioStart;
    }

    /// <summary>
    /// A mic turn whose only words were the speaker's echo no longer starts when
    /// that echo did. The candidate's reply, said into the same turn, kept the
    /// echo's start and was filed above the question it answered.
    /// </summary>
    private void ReleaseEmptiedMicTurnStart()
    {
        if (!string.IsNullOrWhiteSpace(_candidateTurn.ConfirmedText)) return;
        _candidateTurnStartedAt = _candidateTurn.IsSpeechActive ? DateTime.UtcNow : null;
        _candidateStartedDuringSystemAudio = false;
    }

    /// <summary>
    /// A mic line accepted before the speaker's words arrived turned out to repeat
    /// them. Takes back their sentences only: a line can hold their echo and then
    /// the candidate's own "Okay, thank you.", and removing it whole lost the reply
    /// whenever the speaker's lane was a few seconds behind. A line that has already
    /// left the open turn is the cross-speaker dedup's to settle.
    /// </summary>
    private void RollBackMicLine(string text, IReadOnlyList<string> speakerTexts)
    {
        if (!_candidateTurn.RemoveTrailing(text)) return;
        ReleaseEmptiedMicTurnStart();
        if (SpeakerAttributionPolicy.TextWithoutSpeakerBleed(text, speakerTexts) is { } ownWords)
        {
            _candidateTurn.Confirm(new FinalTranscriptResult(ownWords, 0.6f, WhisperService.GetCurrentLanguageCode()));
            PublishCandidateLiveText();
            ScheduleCommit(SpeakerLabel.Candidate);
            return;
        }
        if (_lastMicFinalAudioEnd is { } end) CloseMicTurnAtEcho(end);
        PublishCandidateLiveText();
        ScheduleCommit(SpeakerLabel.Candidate);
    }

    private void RollBackConfirmedMicDuplicateIfNeeded()
    {
        if (_attribution.LastMicFinal is not { CouldBeBleed: true, IsBleedResidual: false } last) return;
        // A line the user spoke in is never taken back whole.
        if (_attribution.MicHadOwnVoice(last.At.AddSeconds(-15))) return;
        var speakerTexts = _attribution.ProvenSpeakerTexts(_speakerTurn.ConfirmedText);
        if (!_systemAudioEnabled || !SpeakerAttributionPolicy.CandidateTextMatchesSpeaker(
            last.Text, speakerTexts, WhisperService.GetCurrentLanguageCode() == "en")) return;

        _attribution.ForgetMicFinal();
        AppLogger.STT.Info("Rolled back a confirmed microphone line after the speaker confirmed it");
        RollBackMicLine(last.Text, speakerTexts);
    }

    /// <summary>
    /// Everything the speaker has said that mic text could be a copy of.
    /// <paramref name="around"/> is when the mic audio ran: a slow transcriber
    /// returns it long after.
    /// </summary>
    private List<string> SpeakerTexts(DateTime around) =>
        _attribution.SpeakerTexts(_lastSpeakerPartial, _speakerTurn.ConfirmedText, around);

    private void PublishCandidateLiveText()
    {
        string text = LiveTextPrefix(SpeakerLabel.Candidate).Trim();
        _lastCandidatePartial = text;
        _candidateDraft.Reset();
        EventBus.Shared.PublishPartialTranscription(
            new PartialTranscriptionEvent(text, SpeakerLabel.Candidate, true));
    }

    /// <summary>
    /// The final found no words and nothing else is on its way, so the live line is
    /// a guess the recognizer took back: over the speaker's audio, usually at their
    /// quiet echo ("You're being okay." for "Can you hear me okay?"). Windows never
    /// promotes a live guess into a final, so all that is left of it is the row.
    /// </summary>
    private void ClearStaleLiveText(SpeakerLabel speaker, int pendingFinals)
    {
        var state = PartialStateFor(speaker);
        string hypothesis;
        lock (state.Gate) hypothesis = state.LastHypothesis;
        string liveText = speaker == SpeakerLabel.Candidate ? _lastCandidatePartial : _lastSpeakerPartial;
        if (!SpeakerAttributionPolicy.ShouldClearStaleLiveText(
            liveText, hypothesis, TurnFor(speaker).IsSpeechActive, pendingFinals)) return;

        if (speaker == SpeakerLabel.Candidate) _lastCandidatePartial = string.Empty;
        else _lastSpeakerPartial = string.Empty;
        DraftFor(speaker).Reset();
        EventBus.Shared.PublishPartialTranscription(new PartialTranscriptionEvent(string.Empty, speaker, true));
    }

    private void ResetEchoState()
    {
        _attribution.Reset();
        _candidateHoldsSpeechClearOfSpeaker = false;
        _candidateHoldsPossibleEcho = false;
        _candidateLastSegmentAudioEnd = null;
        _lastMicFinalAudioEnd = null;
        _micSegmentAudioEnd = null;
        _systemSegmentAudioEnd = null;
        ResetEchoEvidence();
    }
}
