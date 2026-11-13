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
    /// <summary>How long after its last word a provider may report a turn's end: its
    /// endpointing wait plus a relay that is slow to answer.</summary>
    public const double StreamedOnsetLagAllowance = 6.0;
    /// <summary>Echo reaches the mic this long after the speaker's last sound.</summary>
    public const double EchoTail = 0.8;
    /// <summary>The mic is the user's when it rides this far above the echo's usual share.</summary>
    public const double OwnVoiceMargin = 2.5;
    public const int EchoRatioSamplesNeeded = 5;
    /// <summary>
    /// macOS roomEchoSamples / roomEchoCorrelation: over 3s of the speaker
    /// sounding, a mic level that follows theirs is echo; one that does not
    /// (headphones) never is.
    /// </summary>
    public const int RoomEchoSamples = 10;
    public const double RoomEchoCorrelation = 0.3;
    /// <summary>
    /// macOS headphoneWindowsForCancellation: flat windows in a row before echo
    /// cancellation treats the mic as behind headphones. Echo replays read their
    /// first window as headphones and the next as echo (2026-11-13).
    /// </summary>
    public const int HeadphoneWindowsForCancellation = 3;
    public const int EchoRatioLimit = 60;
    public const int OwnVoiceLimit = 400;
    /// <summary>The voice detector hears speech this long after it began.</summary>
    public const double VoiceOnsetLead = 0.5;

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
    // The energy of the speaker's lane at its last sound, and the mic's share of it
    // in recent chunks that were their echo.
    private float _lastSpeakerRms;
    private readonly List<double> _echoRatios = [];
    private bool? _roomEchoes;
    private int _flatEchoWindows;
    private readonly List<(double Speaker, double Mic)> _echoJudgeSamples = [];
    private readonly List<DateTime> _ownVoiceTimes = [];

    public MicFinal? LastMicFinal
    {
        get { lock (_gate) return _lastMicFinal; }
    }

    /// <summary>A chunk of sound on the speaker's lane.</summary>
    public void HearSpeakerSound(DateTime now) => HearSpeakerSound(now, _lastSpeakerRms);

    /// <summary>A chunk of sound on the speaker's lane, at this energy.</summary>
    public void HearSpeakerSound(DateTime now, float rms)
    {
        lock (_gate)
        {
            _lastSpeakerRms = rms;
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
    /// A mic chunk. Echo carries a steady share of the speaker's own energy: the
    /// room, the speakers and the mic fix it. The user's voice is right at the mic
    /// and rides well above it. The share is learned from the meeting itself, as the
    /// middle of the chunks heard while the speaker played, because most of those
    /// are echo alone. This is evidence about the audio, not the words: text cannot
    /// tell echo from the user when the speaker's lane has not delivered a sentence
    /// the mic already transcribed.
    /// </summary>
    public void HearMicChunk(float rms, bool isSpeech, DateTime now)
    {
        lock (_gate)
        {
            bool underSpeaker = _speakerSoundSpans.Count > 0 && (now - _speakerSoundSpans[^1].End).TotalSeconds < EchoTail;
            if (underSpeaker) JudgeRoomEcho(rms);
            if (!isSpeech) return;
            if (!underSpeaker || _roomEchoes == false)
            {
                // macOS hearMicChunk: nothing of the speaker reaches this mic
                // (headphones), so speech under them is the user talking over them.
                NoteOwnVoice(now);
                return;
            }
            double ratio = rms / Math.Max(_lastSpeakerRms, 0.0001f);
            if (_echoRatios.Count >= EchoRatioSamplesNeeded)
            {
                var sorted = _echoRatios.OrderBy(value => value).ToList();
                if (ratio > sorted[sorted.Count / 2] * OwnVoiceMargin)
                {
                    NoteOwnVoice(now);
                    return;
                }
            }
            _echoRatios.Add(ratio);
            TrimFront(_echoRatios, EchoRatioLimit);
        }
    }

    /// <summary>Whether the mic heard something other than the speaker's echo since <paramref name="since"/>.</summary>
    public bool MicHadOwnVoice(DateTime since)
    {
        lock (_gate) return _ownVoiceTimes.Any(time => time >= since);
    }

    /// <summary>Whether the mic heard something other than the speaker's echo inside the range.</summary>
    public bool MicHadOwnVoice(DateTime from, DateTime to)
    {
        lock (_gate) return _ownVoiceTimes.Any(time => time >= from && time <= to);
    }

    /// <summary>When the user's voice first appears at or after <paramref name="since"/>.</summary>
    public DateTime? FirstOwnVoice(DateTime since)
    {
        lock (_gate) return _ownVoiceTimes.Where(time => time >= since).Select(time => (DateTime?)time).Min();
    }

    /// <summary>When the user's voice first appears inside the range.</summary>
    public DateTime? FirstOwnVoice(DateTime from, DateTime to)
    {
        lock (_gate) return _ownVoiceTimes.Where(time => time >= from && time <= to).Select(time => (DateTime?)time).Min();
    }

    private void NoteOwnVoice(DateTime now)
    {
        _ownVoiceTimes.Add(now);
        TrimFront(_ownVoiceTimes, OwnVoiceLimit);
    }

    /// <summary>
    /// The earliest a streamed turn can have begun, given when the provider ended it
    /// and how long its words ran. A microphone whose voice detector never goes quiet
    /// has one burst stretching back to the start of the meeting, and a turn stamped
    /// with it was filed above the speaker line it answered.
    /// </summary>
    public static DateTime EarliestStreamedOnset(DateTime endedAt, double speechSeconds) =>
        endedAt.AddSeconds(-(Math.Max(0, speechSeconds) + StreamedOnsetLagAllowance));

    /// <summary>
    /// Where a microphone turn's own words begin once the speaker's echo has been cut
    /// from the front of it: when the speaker stopped, not when their sound first
    /// reached the mic.
    /// </summary>
    public DateTime OnsetAfterEcho(DateTime turnStartedAt)
    {
        lock (_gate)
        {
            return _speakerSoundSpans.Count > 0 && turnStartedAt < _speakerSoundSpans[^1].End
                ? _speakerSoundSpans[^1].End
                : turnStartedAt;
        }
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

    /// <summary>Every speaker final still retained (macOS recentSpeakerFinals).</summary>
    public List<string> RecentSpeakerFinalTexts()
    {
        lock (_gate) return _recentSpeakerFinals.Select(final => final.Text).ToList();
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
            _lastSpeakerRms = 0;
            _echoRatios.Clear();
            _ownVoiceTimes.Clear();
            _roomEchoes = null;
            _flatEchoWindows = 0;
            _echoJudgeSamples.Clear();
        }
    }

    /// <summary>Whether the speaker's sound reaches the mic, judged from raw levels (null while undecided).</summary>
    public bool? RoomEchoes
    {
        get { lock (_gate) return _roomEchoes; }
    }

    /// <summary>
    /// macOS echoVerdictForCancellation: echo once a window says so, headphones only
    /// after several flat windows, undecided (cancel) between.
    /// </summary>
    public bool? EchoVerdictForCancellation
    {
        get
        {
            lock (_gate)
            {
                if (_roomEchoes == true) return true;
                return _flatEchoWindows >= HeadphoneWindowsForCancellation ? false : null;
            }
        }
    }

    /// <summary>
    /// macOS judgeRoomEcho: whether the speaker's sound reaches the mic. "No echo"
    /// stays open to revision; a later window that follows the speaker overturns it.
    /// </summary>
    private void JudgeRoomEcho(float micRms)
    {
        if (_roomEchoes == true) return;
        _echoJudgeSamples.Add((_lastSpeakerRms, micRms));
        if (_echoJudgeSamples.Count < RoomEchoSamples) return;
        if (LevelCorrelation(_echoJudgeSamples) is not { } correlation)
        {
            // A speaker at one steady level says nothing either way: keep looking.
            _echoJudgeSamples.RemoveAt(0);
            return;
        }
        bool echoes = correlation >= RoomEchoCorrelation;
        bool wasJudged = _roomEchoes is not null;
        _roomEchoes = echoes;
        _flatEchoWindows = echoes ? 0 : _flatEchoWindows + 1;
        _echoJudgeSamples.Clear();
        // What was learned before the first verdict was the user's voice or the room.
        if (!echoes && !wasJudged) _echoRatios.Clear();
    }

    /// <summary>Pearson correlation of the two lanes' chunk levels: 0 for a flat mic, null for a flat speaker.</summary>
    internal static double? LevelCorrelation(IReadOnlyList<(double Speaker, double Mic)> pairs)
    {
        if (pairs.Count < 2) return null;
        double meanS = pairs.Average(p => p.Speaker), meanM = pairs.Average(p => p.Mic);
        double cov = 0, varS = 0, varM = 0;
        foreach (var (speaker, mic) in pairs)
        {
            double ds = speaker - meanS, dm = mic - meanM;
            cov += ds * dm; varS += ds * ds; varM += dm * dm;
        }
        if (varS <= 1e-12) return null;
        if (varM <= 1e-12) return 0;
        return cov / Math.Sqrt(varS * varM);
    }

    private List<string> FinalsAround(DateTime time) =>
        _recentSpeakerFinals.Where(final => Gap(final.At, time) < DeduplicationWindow).Select(final => final.Text).ToList();

    private static double Gap(DateTime first, DateTime second) => Math.Abs((first - second).TotalSeconds);

    private static void TrimFront<T>(List<T> list, int limit)
    {
        if (list.Count > limit) list.RemoveRange(0, list.Count - limit);
    }
}
