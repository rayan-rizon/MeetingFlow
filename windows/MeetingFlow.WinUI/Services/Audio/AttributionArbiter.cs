using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What the speaker's lane did and when, and the recent finals of both lanes, so
/// a microphone segment is judged by when its audio ran rather than when its
/// transcript arrived. Mirrors the parts of macOS <c>AttributionArbiter</c> that
/// the pipeline does not keep itself. Audio and final threads both call in, so
/// every member takes the lock.
/// </summary>
internal sealed class AttributionArbiter
{
    /// <summary>Sound on the speaker's lane this far apart is one stretch: a word pause.</summary>
    public const double SpeakerSoundGap = 0.6;
    /// <summary>
    /// Mic audio must run alongside the speaker's sound this long, or for half
    /// its length if shorter, to be their echo. A reply's first chunk can catch
    /// the end of the speaker's last word.
    /// </summary>
    public const double MicEchoOverlap = 0.6;
    /// <summary>How long a speaker final stays available to be compared with mic
    /// audio from around its time. Whisper queues finals for 10s or more.</summary>
    public const double SpeakerFinalRetention = 30.0;
    /// <summary>A mic line and a speaker line this far apart are not the same audio.</summary>
    public const double DeduplicationWindow = 8.0;
    public const double DuplicateSimilarity = 0.50;
    /// <summary>A lane behind by more than this has lost its place; a burst this
    /// old was noise no turn came from.</summary>
    public const double SpeakerBurstClaimWindow = 25.0;
    public const int SpeakerSoundSpanLimit = 64;
    public const int RecentSpeakerFinalLimit = 12;
    public const int UnclaimedSpeakerBurstLimit = 16;

    internal enum MicFinalVerdict
    {
        /// <summary>The user's own line: remembered, in case the speaker's copy follows.</summary>
        Kept,
        /// <summary>The speaker's line split into sentences on their lane, heard whole.</summary>
        SpansSpeakerFinals,
        /// <summary>A speaker line from around this audio, again.</summary>
        RepeatsSpeakerFinal,
    }

    internal readonly record struct MicFinal(string Text, DateTime At, bool CouldBeBleed, bool IsBleedResidual);

    private readonly object _gate = new();
    private readonly List<(DateTime Start, DateTime End)> _speakerSoundSpans = [];
    private readonly List<DateTime> _unclaimedSpeakerBursts = [];
    private readonly List<(string Text, DateTime At)> _recentSpeakerFinals = [];
    private (string Text, DateTime At)? _lastSpeakerFinal;
    private MicFinal? _lastMicFinal;

    public MicFinal? LastMicFinal
    {
        get { lock (_gate) return _lastMicFinal; }
    }

    /// <summary>A chunk of sound on the speaker's lane.</summary>
    public void HearSpeakerSound(DateTime now)
    {
        lock (_gate)
        {
            if (_speakerSoundSpans.Count > 0 &&
                (now - _speakerSoundSpans[^1].End).TotalSeconds <= SpeakerSoundGap)
            {
                _speakerSoundSpans[^1] = (_speakerSoundSpans[^1].Start, now);
                return;
            }
            _speakerSoundSpans.Add((now.AddSeconds(-AppConfig.AudioChunkDuration), now));
            TrimFront(_speakerSoundSpans, SpeakerSoundSpanLimit);
        }
    }

    /// <summary>A new burst of the speaker's speech: no streamed turn has claimed it yet.</summary>
    public void HearSpeakerBurst(DateTime now)
    {
        lock (_gate)
        {
            _unclaimedSpeakerBursts.Add(now);
            TrimFront(_unclaimedSpeakerBursts, UnclaimedSpeakerBurstLimit);
        }
    }

    /// <summary>
    /// Whether this stretch of mic audio ran alongside the speaker's sound. Echo
    /// keeps the mic's voice detector open across the speaker's pauses, so one mic
    /// turn can hold their echo and then a reply said in silence. Only the audio
    /// itself tells those apart.
    /// </summary>
    public bool MicAudioOverlapsSpeaker(DateTime start, DateTime end)
    {
        double overlap;
        lock (_gate)
        {
            overlap = _speakerSoundSpans.Sum(span =>
                Math.Max(0, ((end < span.End ? end : span.End) - (start > span.Start ? start : span.Start)).TotalSeconds));
        }
        double length = (end - start).TotalSeconds;
        return overlap > 0 && overlap >= Math.Min(MicEchoOverlap, length / 2);
    }

    /// <summary>
    /// The burst a lagging speaker lane's next turn belongs to, if it is a whole
    /// sentence behind: stamped with the newest, the first question was filed
    /// after the reply to it.
    /// </summary>
    public DateTime? OldestUnclaimedBurst(DateTime now, DateTime currentBurst)
    {
        lock (_gate)
        {
            foreach (var burst in _unclaimedSpeakerBursts)
            {
                if ((now - burst).TotalSeconds >= SpeakerBurstClaimWindow) continue;
                return burst < currentBurst ? burst : null;
            }
            return null;
        }
    }

    /// <summary>A streamed speaker turn was stamped with this onset: that burst,
    /// and any before it, are spoken for.</summary>
    public void ClaimSpeakerBursts(DateTime onset)
    {
        lock (_gate) _unclaimedSpeakerBursts.RemoveAll(burst => burst <= onset);
    }

    /// <summary>
    /// A final from the speaker's lane. Returns the mic final it repeats, if the
    /// mic heard this line first and it is still open to roll back.
    /// </summary>
    public string? RecordSpeakerFinal(string text, DateTime capturedAt)
    {
        lock (_gate)
        {
            _recentSpeakerFinals.RemoveAll(final => Gap(final.At, capturedAt) > SpeakerFinalRetention);
            _recentSpeakerFinals.Add((text, capturedAt));
            TrimFront(_recentSpeakerFinals, RecentSpeakerFinalLimit);
            _lastSpeakerFinal = (text, capturedAt);

            if (_lastMicFinal is { CouldBeBleed: true } lastMic &&
                Gap(lastMic.At, capturedAt) < DeduplicationWindow &&
                SpeakerAttributionPolicy.IsCopy(lastMic.Text, text))
            {
                _lastMicFinal = null;
                return lastMic.Text;
            }
            return null;
        }
    }

    /// <summary>
    /// A final from the mic lane. <paramref name="isBleedResidual"/> is what remains
    /// after the speaker's sentences were cut from the line: those known so far, so
    /// it is judged again only against their next final, and only on a close match.
    /// </summary>
    public MicFinalVerdict RecordMicFinal(string text, DateTime capturedAt, bool couldBeBleed, bool isBleedResidual = false)
    {
        lock (_gate)
        {
            var nearby = FinalsAround(capturedAt);
            if (couldBeBleed && !isBleedResidual)
            {
                if (TranscriptSegmentReconciliation.MatchesCombined(text, nearby)) return MicFinalVerdict.SpansSpeakerFinals;
                if (nearby.Any(final => SpeakerAttributionPolicy.IsCopy(text, final))) return MicFinalVerdict.RepeatsSpeakerFinal;
            }
            _lastMicFinal = new MicFinal(text, capturedAt, couldBeBleed, isBleedResidual);
            return MicFinalVerdict.Kept;
        }
    }

    /// <summary>The remembered mic final was rolled back or no longer matters.</summary>
    public void ForgetMicFinal()
    {
        lock (_gate) _lastMicFinal = null;
    }

    /// <summary>The speaker's finals of the few seconds around this moment.</summary>
    public List<string> SpeakerFinalsAround(DateTime time)
    {
        lock (_gate) return FinalsAround(time);
    }

    /// <summary>
    /// Everything the speaker has said that mic text could be a copy of: the live
    /// line, the open turn, and their finals of the few seconds around
    /// <paramref name="at"/>, which for a final is when its audio ran, not when it arrived.
    /// </summary>
    public List<string> SpeakerTexts(string livePartial, string openTurn, DateTime at)
    {
        lock (_gate)
        {
            var texts = new List<string> { livePartial, openTurn };
            if (_lastSpeakerFinal is { } last) texts.Add(last.Text);
            texts.AddRange(FinalsAround(at));
            return texts.Where(text => !string.IsNullOrWhiteSpace(text)).ToList();
        }
    }

    /// <summary>What the speaker has certainly said: no live hypothesis.</summary>
    public List<string> ProvenSpeakerTexts(string openTurn)
    {
        lock (_gate)
        {
            var texts = new List<string> { openTurn };
            if (_lastSpeakerFinal is { } last) texts.Add(last.Text);
            return texts.Where(text => !string.IsNullOrWhiteSpace(text)).ToList();
        }
    }

    public void Reset()
    {
        lock (_gate)
        {
            _speakerSoundSpans.Clear();
            _unclaimedSpeakerBursts.Clear();
            _recentSpeakerFinals.Clear();
            _lastSpeakerFinal = null;
            _lastMicFinal = null;
        }
    }

    private List<string> FinalsAround(DateTime time) =>
        _recentSpeakerFinals.Where(final => Gap(final.At, time) < DeduplicationWindow).Select(final => final.Text).ToList();

    private static double Gap(DateTime first, DateTime second) => Math.Abs((first - second).TotalSeconds);

    private static void TrimFront<T>(List<T> list, int limit)
    {
        if (list.Count > limit) list.RemoveRange(0, list.Count - limit);
    }
}
