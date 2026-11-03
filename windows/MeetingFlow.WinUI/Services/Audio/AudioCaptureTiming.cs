namespace MeetingFlow.WinUI.Services;

internal static class AudioCaptureTiming
{
    internal static ulong EndMilliseconds(long inputEnd, int pendingSamples, int laterSamples) => (ulong)System.Math.Max(0, inputEnd - ((long)pendingSamples + laterSamples) / 16);
}
