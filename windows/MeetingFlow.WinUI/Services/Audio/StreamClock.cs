using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Where a live lane's audio clock stands against the wall clock. Mirrors macOS
/// <c>StreamClock</c>.
///
/// A provider says where a turn's words lie on its own audio clock, and tells us
/// when the turn ended some while after its last word. That wait is never negative,
/// so the quickest answer seen so far bounds the clock's offset from above, and each
/// turn that ends tightens it. Local voice-detector bursts cannot be trusted for
/// this: room noise or the speaker's echo holds them open back to the start of the
/// meeting.
/// </summary>
internal sealed class StreamClock
{
    /// <summary>Turns needed before the offset is trusted to a second rather than to
    /// the provider's worst plausible delay.</summary>
    public const int SettledAfter = 3;
    public const double SettledSlack = 1.0;
    public const double SettledSpanSlack = 2.0;
    /// <summary>How long after its last word a provider usually reports a turn.</summary>
    public const double TypicalLag = 1.2;

    private double? _offset;
    private int _samples;

    /// <summary>A turn ending at <paramref name="streamEnd"/> on the provider's clock reached us at <paramref name="arrivedAt"/>.</summary>
    public void Observe(DateTime arrivedAt, double streamEnd)
    {
        double candidate = Seconds(arrivedAt) - streamEnd;
        _offset = _offset is { } known ? Math.Min(known, candidate) : candidate;
        _samples++;
    }

    /// <summary>When the provider's <paramref name="second"/> happened: no later than this.</summary>
    public DateTime? WallTime(double second)
    {
        if (_offset is not { } offset) return null;
        double slack = _samples >= SettledAfter ? SettledSlack : AttributionArbiter.StreamedOnsetLagAllowance;
        return FromSeconds(offset + second - slack);
    }

    /// <summary>When the provider's <paramref name="second"/> most likely happened.</summary>
    public DateTime? BestGuess(double second) =>
        _offset is { } offset ? FromSeconds(offset + second - TypicalLag) : null;

    /// <summary>Where a window of the provider's clock lay: wide enough to hold it.</summary>
    public (DateTime Start, DateTime End)? WallSpan(double from, double to)
    {
        if (_offset is not { } offset) return null;
        double delay = _samples >= SettledAfter ? SettledSpanSlack : AttributionArbiter.StreamedOnsetLagAllowance;
        return (FromSeconds(offset + from - delay), FromSeconds(offset + to));
    }

    /// <summary>The stream restarted: its clock began again at zero.</summary>
    public void Reset()
    {
        _offset = null;
        _samples = 0;
    }

    private static double Seconds(DateTime time) => (time - DateTime.UnixEpoch).TotalSeconds;
    private static DateTime FromSeconds(double seconds) => DateTime.UnixEpoch.AddSeconds(seconds);
}
