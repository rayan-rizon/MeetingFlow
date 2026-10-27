using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Where a batch (Whisper / Nova) speech segment is cut while the person is still
/// talking. Mirrors macOS <c>STTService.longSegmentCutIndex</c>. (macOS also stitches
/// windowed live captions; here <c>TranscriptDraftStabilizer</c> already
/// bridges the rolling window.)
/// </summary>
internal static class SpeechSegmentPolicy
{
    /// <summary>
    /// Where to cut a long unbroken segment: the index of the last chunk of the head,
    /// or null to keep growing.
    ///
    /// A segment used to grow until a long-enough silence, and past 30s the buffer
    /// kept only the newest audio: a 39s answer was committed without its first three
    /// sentences (macOS replay, 2026-10-28). Past <see cref="AppConfig.LongSegmentCutMinSeconds"/>
    /// the first clearly quiet chunk (a breath between sentences) is the cut; past
    /// <see cref="AppConfig.LongSegmentCutHardSeconds"/> with no such pause, the
    /// quietest chunk of the second half is.
    /// </summary>
    public static int? LongSegmentCutIndex(IReadOnlyList<float> levels, double segmentSeconds)
    {
        if (segmentSeconds < AppConfig.LongSegmentCutMinSeconds || levels.Count < 4) return null;
        float speechLevel = levels.OrderBy(level => level).ElementAt(levels.Count / 2);
        if (levels[levels.Count - 1] < speechLevel * AppConfig.LongSegmentPauseLevelRatio) return levels.Count - 1;
        if (segmentSeconds < AppConfig.LongSegmentCutHardSeconds) return null;

        int quietest = levels.Count / 2;
        for (int index = quietest + 1; index < levels.Count - 1; index++)
        {
            if (levels[index] < levels[quietest]) quietest = index;
        }
        return quietest;
    }
}
