using System;
using System.Threading;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What the speaker's lane is doing right now, for the answer hold in
/// <c>WindowsResponseManager</c> (macOS <c>speakerHasNewWords</c> /
/// <c>speakerSoundedAfter</c>). Raw sound, not the voice detector: that holds
/// "speech" well after the audio stops and reported the speaker still talking.
/// </summary>
internal static class SpeakerLaneActivity
{
    private static long _lastSoundTicks;
    private static int _hasNewWords;

    public static void NoteSound() => Interlocked.Exchange(ref _lastSoundTicks, DateTime.UtcNow.Ticks);

    public static void SetNewWords(bool hasWords) => Interlocked.Exchange(ref _hasNewWords, hasWords ? 1 : 0);

    public static bool HasNewWords => Volatile.Read(ref _hasNewWords) == 1;

    /// <summary>Sound on the speaker's lane after <paramref name="time"/>.</summary>
    public static bool SoundedAfter(DateTime time)
        => new DateTime(Interlocked.Read(ref _lastSoundTicks), DateTimeKind.Utc) > time.AddSeconds(0.1);

    /// <summary>Sound on the speaker's lane in the last chunk or so: they are talking now.</summary>
    public static bool Sounding(DateTime now)
        => (now - new DateTime(Interlocked.Read(ref _lastSoundTicks), DateTimeKind.Utc)).TotalSeconds <= 0.5;

    /// <summary>Seconds since the speaker's lane last made a sound; infinite when it never has.</summary>
    public static double QuietFor(DateTime now)
    {
        long ticks = Interlocked.Read(ref _lastSoundTicks);
        return ticks == 0 ? double.PositiveInfinity : (now - new DateTime(ticks, DateTimeKind.Utc)).TotalSeconds;
    }

    public static void Reset()
    {
        Interlocked.Exchange(ref _lastSoundTicks, 0);
        Interlocked.Exchange(ref _hasNewWords, 0);
    }
}
