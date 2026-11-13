using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Telling the speaker's echo from the user by the audio, not the words, where each
/// live turn lay on the lane's own clock, and what to do with a live hypothesis the
/// provider never ends. Mirrors macOS STTService+EchoReclaim, StreamClock and
/// StreamedDraftWatchdog.
///
/// The speaker's lane may never deliver a sentence the mic transcribed, and the mic
/// punctuates the line differently, so no text rule can call it echo. A mic turn
/// that ran over the speaker's sound and carries no voice of the user's is echo
/// whatever it says; and a line the user spoke in is never removed whole.
/// </summary>
internal sealed partial class WindowsSpeechPipeline
{
    private readonly ConcurrentDictionary<SpeakerLabel, StreamClock> _streamClocks = new();
    // Where this turn's audio evidence begins. The turn's start moves when the
    // speaker's echo is cut from the front of the line; what the mic heard during
    // that echo (the user, over it) still belongs to the turn.
    private DateTime? _candidateEvidenceStartedAt;
    // When the lane's previous turn ended: nothing of this one came before.
    private DateTime? _candidatePreviousTurnEndedAt;
    // Where the provider says this turn's words lay, on the wall clock. A live lane
    // can report a turn seconds after it was spoken.
    private (DateTime Start, DateTime End)? _candidateProviderSpan;
    // When the last words of the previous turn were spoken, by the lane's own clock.
    // A lane that reports a turn's end late says nothing about when the next one may begin.
    private DateTime? _candidateWordsEndAt;
    private DateTime? _candidateLastTurnEndAt;
    // Mic turns committed as the user's that the mic heard the speaker during, so
    // their words may be echo; whether the user also spoke in them.
    private readonly Dictionary<Guid, (bool UserSpoke, DateTime At)> _echoSuspects = new();
    private readonly StreamedDraftWatchdog _candidateDraftWatchdog = new();
    private ForcedStreamEnd? _forcedCandidateEnd;
    private CancellationTokenSource? _staleDraftCts;

    /// <summary>How long after committing a stale hypothesis the provider's own end of that turn is still the same turn.</summary>
    private const double ForcedEndDuplicateWindow = 20.0;

    /// <summary>A chunk of this mic turn carried a voice that was not the speaker's echo. A turn with no start counts as theirs.</summary>
    private bool CandidateTurnHasOwnVoice()
    {
        const double slack = AttributionArbiter.VoiceOnsetLead;
        if (_candidateProviderSpan is { } span)
            return _attribution.MicHadOwnVoice(span.Start.AddSeconds(-slack), span.End.AddSeconds(slack));
        if ((_candidateEvidenceStartedAt ?? _candidateTurnStartedAt) is not { } start) return true;
        var floor = _candidatePreviousTurnEndedAt is { } previous && previous > start ? previous : start;
        return _attribution.MicHadOwnVoice(floor);
    }

    /// <summary>The mic turn is the speaker's echo and nothing else: it ran over their sound and no chunk of it carries the user's voice.</summary>
    private bool CandidateTurnLooksLikeEchoOnly()
    {
        if (!_systemAudioEnabled || CandidateTurnHasOwnVoice()) return false;
        // A lane reports a turn seconds after it was spoken: where its words lay
        // says more than when it arrived.
        if (_candidateProviderSpan is { } span) return _attribution.MicAudioOverlapsSpeaker(span.Start, span.End);
        if (_candidateTurnStartedAt is not { } start) return false;
        bool heardEcho = !_candidateHoldsSpeechClearOfSpeaker &&
            SpeakerAttributionPolicy.OverlapIsInTurn(_candidateTurnStartedAt, _micSpeakerOverlapAt);
        return heardEcho || _attribution.MicAudioOverlapsSpeaker(start, DateTime.UtcNow);
    }

    /// <summary>
    /// A live turn ended on the provider's clock. Observed so the lane's clock is
    /// known, which says where the turn's words lay and bounds a start stamped from a
    /// voice-detector burst held open since before the meeting (a turn stamped two
    /// minutes before the speaker line it answered).
    /// </summary>
    private void NoteStreamedCandidateTurnEnd(DeepgramFluxEvent ended)
    {
        var now = DateTime.UtcNow;
        _candidateLastTurnEndAt = now;
        if (ended.SpeechStart is not { } first || ended.SpeechEnd is not { } last || first > last) return;
        var clock = _streamClocks.GetOrAdd(SpeakerLabel.Candidate, _ => new StreamClock());
        clock.Observe(now, last);
        _candidateWordsEndAt = clock.WallTime(last);
        _candidateProviderSpan = clock.WallSpan(first, last);
        if (_candidateTurnStartedAt is not { } start) return;
        var earliest = clock.BestGuess(first) ?? AttributionArbiter.EarliestStreamedOnset(now, last - first);
        if (start < earliest) _candidateTurnStartedAt = earliest;
    }

    /// <summary>A line the mic heard echo in began where the user's own voice did, not when the echo did.</summary>
    private void AlignCandidateStartWithOwnVoice()
    {
        if (_candidateTurnStartedAt is not { } start) return;
        const double slack = AttributionArbiter.VoiceOnsetLead;
        DateTime? voice;
        if (_candidateProviderSpan is { } span)
        {
            // Voice outside what the provider says were this turn's words (a detector
            // held open, an earlier remark) is not theirs.
            voice = _attribution.FirstOwnVoice(span.Start.AddSeconds(-slack), span.End.AddSeconds(slack));
        }
        else
        {
            var floor = _candidateEvidenceStartedAt ?? start;
            if (_candidatePreviousTurnEndedAt is { } previous && previous > floor) floor = previous;
            voice = _attribution.FirstOwnVoice(floor);
        }
        if (voice is not { } found) return;
        var began = found.AddSeconds(-slack);
        if (began > start) _candidateTurnStartedAt = began;
    }

    /// <summary>The speaker's words reached their lane after the mic's copy was committed as the user's.</summary>
    private void ReclaimCommittedMicEcho()
    {
        if (_echoSuspects.Count == 0) return;
        var speakerTexts = _attribution.SpeakerTexts(_lastSpeakerPartial, _speakerTurn.ConfirmedText, DateTime.UtcNow)
            .Concat(_attribution.RecentSpeakerFinalTexts()).ToList();
        bool isEnglish = WhisperService.GetCurrentLanguageCode() == "en";
        foreach (var (id, suspect) in _echoSuspects.ToList())
        {
            if ((DateTime.UtcNow - suspect.At).TotalSeconds > AttributionArbiter.SpeakerFinalRetention ||
                ConversationContextManager.Shared.History.FirstOrDefault(t => t.Id == id) is not { } turn)
            {
                _echoSuspects.Remove(id);
                continue;
            }
            var decision = SpeakerAttributionPolicy.EchoReclaim(turn.Text, speakerTexts, suspect.UserSpoke, isEnglish);
            switch (decision.Kind)
            {
                case EchoReclaimKind.Remove:
                    AppLogger.STT.Info("Took the speaker's echo back out of a line committed as You");
                    ConversationContextManager.Shared.RemoveTurn(id);
                    _echoSuspects.Remove(id);
                    break;
                case EchoReclaimKind.Trim when decision.Residual is { } residual:
                    AppLogger.STT.Info("Cut the speaker's echo out of a line committed as You, kept the user's own words");
                    ConversationContextManager.Shared.ReplaceTurnText(id, residual);
                    break;
            }
        }
    }

    /// <summary>
    /// Ends the microphone's turn from its last hypothesis when the provider has not
    /// (see <see cref="StreamedDraftWatchdog"/>). The speaker lane is left to the
    /// provider: noise committed there would be answered as a question.
    /// </summary>
    private void CommitStaleCandidateDraftIfNeeded(DateTime now)
    {
        if (_candidateDraftWatchdog.StaleDraft(now) is not { } draft) return;
        var window = _candidateDraftWatchdog.Window;
        var heardAt = _candidateDraftWatchdog.HeardAt ?? now;
        _candidateDraftWatchdog.Clear();
        AppLogger.STT.Info($"Mic hypothesis unchanged for {StreamedDraftWatchdog.StaleAfter:F0}s and no end of turn — committing it");
        _forcedCandidateEnd = new ForcedStreamEnd(draft, now, window, heardAt);
        CommitFluxTurn(SpeakerLabel.Candidate, draft, 0.6f, null);
    }

    private void NoteCandidateDraft(string text, (double Start, double End)? window)
    {
        var now = DateTime.UtcNow;
        // The provider still revising a turn the watchdog already committed is not a new hypothesis.
        if (_forcedCandidateEnd is { } forced &&
            SpeakerAttributionPolicy.WordSimilarity(forced.Text, text) >= 0.8 &&
            forced.CoversSameAudio(window, null)) return;
        if (text.Length > 0) MarkFluxTurnOnset(SpeakerLabel.Candidate);
        // Armed when the hypothesis changes, for the moment it goes stale; an
        // unchanged repeat leaves the deadline where it is.
        if (!_candidateDraftWatchdog.Hear(text, now, window)) return;
        var due = _candidateDraftWatchdog.Deadline ?? now.AddSeconds(StreamedDraftWatchdog.StaleAfter);
        _staleDraftCts?.Cancel();
        _staleDraftCts?.Dispose();
        var cts = new CancellationTokenSource();
        _staleDraftCts = cts;
        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(Math.Max(0, (due - now).TotalSeconds) + 0.2), cts.Token).ConfigureAwait(false);
                CommitStaleCandidateDraftIfNeeded(DateTime.UtcNow);
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    /// <summary>
    /// The provider ended the turn itself. Returns true when it is the end of a turn
    /// already committed from its last hypothesis, which must not commit twice.
    /// </summary>
    private bool CandidateTurnEndIsAlreadyCommitted(DeepgramFluxEvent ended)
    {
        string text = ended.Text;
        _candidateDraftWatchdog.Clear();
        _staleDraftCts?.Cancel();
        if (_forcedCandidateEnd is not { } forced) return false;
        _forcedCandidateEnd = null;
        if ((DateTime.UtcNow - forced.At).TotalSeconds >= ForcedEndDuplicateWindow ||
            SpeakerAttributionPolicy.WordSimilarity(forced.Text, text) < 0.8) return false;
        (double Start, double End)? words = ended.SpeechStart is { } first && ended.SpeechEnd is { } last && first <= last
            ? (first, last)
            : null;
        DateTime? earliestWallStart = words is { } span && _streamClocks.TryGetValue(SpeakerLabel.Candidate, out var clock)
            ? clock.WallSpan(span.Start, span.End)?.Start
            : null;
        if (!forced.CoversSameAudio(words, earliestWallStart)) return false;
        AppLogger.STT.Info("Provider ended a turn already committed from its last hypothesis — ignored");
        return true;
    }

    /// <summary>Text in another script than the meeting's is the recognizer's mistake, not speech: the user's own voice is in the language they picked.</summary>
    private static bool IsOffScriptMicrophoneText(string text) =>
        CoreMethods.TranscriptScriptMismatch(WhisperService.GetCurrentLanguageCode(), text);

    private void ResetEchoEvidence()
    {
        _streamClocks.Clear();
        _candidateEvidenceStartedAt = null;
        _candidatePreviousTurnEndedAt = null;
        _candidateProviderSpan = null;
        _candidateWordsEndAt = null;
        _candidateLastTurnEndAt = null;
        _echoSuspects.Clear();
        _candidateDraftWatchdog.Clear();
        _forcedCandidateEnd = null;
        _staleDraftCts?.Cancel();
    }
}
