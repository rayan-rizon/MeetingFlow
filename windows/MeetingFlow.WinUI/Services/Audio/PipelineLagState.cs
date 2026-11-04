using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The overlay's view of <see cref="PipelineLagMonitor"/>: is the device
/// currently falling behind on live audio. Written from the audio worker threads
/// only when the verdict changes (never per chunk); readers marshal to the UI
/// thread themselves, like <see cref="MicrophoneMuteMonitor.MuteChanged"/>.
/// </summary>
public sealed class PipelineLagState
{
    public static readonly PipelineLagState Shared = new();
    private PipelineLagState() { }

    private volatile bool _isFallingBehind;

    public bool IsFallingBehind => _isFallingBehind;

    /// <summary>Raised on the calling (audio) thread when the verdict flips.</summary>
    public event Action<bool>? Changed;

    internal void Set(bool value)
    {
        if (_isFallingBehind == value) return;
        _isFallingBehind = value;
        Changed?.Invoke(value);
    }
}
