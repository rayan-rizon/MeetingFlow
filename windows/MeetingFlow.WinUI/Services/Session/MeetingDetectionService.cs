using System.Net.Http;
using CoreCallMuteState = uniffi.meeting_flow_core.CallMuteState;
using CoreDetectedMeeting = uniffi.meeting_flow_core.DetectedMeeting;
using CoreMeetingPromptDecision = uniffi.meeting_flow_core.MeetingPromptDecision;
using CoreMeetingPromptPolicy = uniffi.meeting_flow_core.MeetingPromptPolicy;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;
using CoreMicMuteGate = uniffi.meeting_flow_core.MicMuteGate;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// macOS MeetingDetectionService: offers to start when a call begins, and
/// while a meeting runs closes the microphone lane whenever the user is muted
/// in the call. Detection and mute decisions come from the shared core; this
/// class only samples and schedules.
/// </summary>
internal sealed class MeetingDetectionService : IDisposable
{
    private readonly CoreMeetingPromptPolicy _policy = new(CoreMethods.DefaultMeetingPromptTiming());
    private readonly CoreMicMuteGate _gate = new(CoreMethods.DefaultMicMuteGateTiming());
    private readonly Func<bool> _meetingRunning;
    private readonly Func<bool> _speakerLaneRunning;
    private readonly Action<bool> _setMicMuted;
    private readonly Action<CoreDetectedMeeting> _showPrompt;
    private readonly Action _hidePrompt;
    private readonly Func<IReadOnlyList<string>> _readMuteLabels;
    private readonly Func<uniffi.meeting_flow_core.MeetingSignals> _sample;
    private readonly Func<bool> _systemMuted;
    private CancellationTokenSource? _cts;
    private bool _promptShowing;
    private bool _wasRunning;

    public MeetingDetectionService(
        Func<bool> meetingRunning,
        Func<bool> speakerLaneRunning,
        Action<bool> setMicMuted,
        Action<CoreDetectedMeeting> showPrompt,
        Action hidePrompt,
        Func<IReadOnlyList<string>>? readMuteLabels = null,
        Func<uniffi.meeting_flow_core.MeetingSignals>? sample = null,
        Func<bool>? systemMuted = null)
    {
        _meetingRunning = meetingRunning;
        _speakerLaneRunning = speakerLaneRunning;
        _setMicMuted = setMicMuted;
        _showPrompt = showPrompt;
        _hidePrompt = hidePrompt;
        _readMuteLabels = readMuteLabels ?? (() => CallMuteReader.Labels());
        _sample = sample ?? MeetingSignalSampler.Sample;
        _systemMuted = systemMuted ?? (() => MicrophoneMuteMonitor.Shared.IsMuted);
    }

    public CoreCallMuteState CallMuteState { get; private set; } = CoreCallMuteState.Unknown;

    public void Start()
    {
        if (_cts is not null) return;
        _cts = new CancellationTokenSource();
        var token = _cts.Token;
        _ = Task.Run(async () =>
        {
            while (!token.IsCancellationRequested)
            {
                var running = _meetingRunning();
                try
                {
                    if (running) MuteTick(DateTime.UtcNow);
                    else DetectTick(DateTime.UtcNow);
                }
                catch (Exception ex)
                {
                    AppLogger.Core.Warning($"Meeting detection tick failed: {ex.Message}");
                }
                // One second while a meeting runs (mute follows the button
                // closely); three while idle (only the prompt depends on it).
                try { await Task.Delay(running ? 1000 : 3000, token).ConfigureAwait(false); }
                catch (OperationCanceledException) { return; }
            }
        }, token);
    }

    internal void DetectTick(DateTime now)
    {
        if (_wasRunning)
        {
            _wasRunning = false;
            _gate.Reset();
            CallMuteState = CoreCallMuteState.Unknown;
        }
        if (!AppPreferences.Shared.AutoDetectMeetings && !_promptShowing) return;
        var found = CoreMethods.ClassifyMeetingSignals(_sample());
        Apply(_policy.Observe(found, ToMs(now), false, AppPreferences.Shared.AutoDetectMeetings));
    }

    internal void MuteTick(DateTime now)
    {
        if (!_wasRunning)
        {
            _wasRunning = true;
            _gate.Reset();
            // Starting by any route answers the prompt for this call.
            Apply(_policy.Observe(null, ToMs(now), true, AppPreferences.Shared.AutoDetectMeetings));
        }
        if (!AppPreferences.Shared.PauseMicWhenMuted)
        {
            _setMicMuted(false);
            return;
        }
        var state = CoreMethods.ResolveCallMuteState(_readMuteLabels().ToList());
        CallMuteState = state;
        var pause = _gate.Observe(state, _systemMuted(), _speakerLaneRunning(), ToMs(now));
        _setMicMuted(pause);
    }

    private void Apply(CoreMeetingPromptDecision decision)
    {
        switch (decision)
        {
            case CoreMeetingPromptDecision.Show show:
                _promptShowing = true;
                AppLogger.Core.Info($"Call detected: {show.meeting.displayName} ({show.meeting.evidence})");
                _showPrompt(show.meeting);
                break;
            case CoreMeetingPromptDecision.Hide:
                _promptShowing = false;
                _hidePrompt();
                break;
        }
    }

    /// <summary>The user pressed Start or Not now.</summary>
    public void Answered()
    {
        _policy.Answered();
        _promptShowing = false;
        _hidePrompt();
    }

    private static ulong ToMs(DateTime utc) => (ulong)new DateTimeOffset(utc).ToUnixTimeMilliseconds();

    public void Dispose()
    {
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;
        _policy.Dispose();
        _gate.Dispose();
    }
}

/// <summary>
/// The call the overlay is offering to start, shown under the control bar
/// (macOS CallDetectionCenter). App routes the prompt here when the overlay is
/// visible, so it shares the overlay's stealth protection.
/// </summary>
internal sealed class CallDetectionCenter
{
    public static readonly CallDetectionCenter Shared = new();

    private Action? _onStart;
    private Action? _onDismiss;

    public CoreDetectedMeeting? Current { get; private set; }
    public event Action? Changed;

    public void Present(CoreDetectedMeeting meeting, Action onStart, Action onDismiss)
    {
        _onStart = onStart;
        _onDismiss = onDismiss;
        Current = meeting;
        Changed?.Invoke();
    }

    public void Start() => _onStart?.Invoke();
    public void NotNow() => _onDismiss?.Invoke();

    public void Clear()
    {
        if (Current is null) return;
        Current = null;
        _onStart = null;
        _onDismiss = null;
        Changed?.Invoke();
    }
}

/// <summary>
/// The call app's own icon, read from its running .exe (macOS MeetingAppIcon), so the
/// banner shows the real brand without shipping anyone's artwork. Null for browser
/// calls, which have no app to read; the banner then shows a plain Meet-green tile.
/// </summary>
internal static class MeetingAppIcons
{
    private static readonly Dictionary<uniffi.meeting_flow_core.MeetingPlatform, string[]> Processes = new()
    {
        [uniffi.meeting_flow_core.MeetingPlatform.Zoom] = ["Zoom"],
        [uniffi.meeting_flow_core.MeetingPlatform.MicrosoftTeams] = ["ms-teams", "Teams"],
        [uniffi.meeting_flow_core.MeetingPlatform.Webex] = ["CiscoCollabHost", "webex", "atmgr"],
        [uniffi.meeting_flow_core.MeetingPlatform.Slack] = ["slack"],
    };

    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(8) };

    /// <summary>Google Meet has no app; its official icon comes from Google's own CDN, cached on disk.</summary>
    private const string MeetIconUrl = "https://fonts.gstatic.com/s/i/productlogos/meet_2020q4/v1/web-96dp/logo_meet_2020q4_color_2x_web_96dp.png";

    /// <summary>The app's icon, or Meet's official icon; null falls back to the plain tile.</summary>
    public static async Task<byte[]?> PngForAsync(CoreDetectedMeeting meeting)
    {
        if (PngFor(meeting) is { } local) return local;
        if (meeting.platform != uniffi.meeting_flow_core.MeetingPlatform.GoogleMeet) return null;
        var cache = Path.Combine(Path.GetTempPath(), "MeetingFlow", "CallIcons", "googleMeet.png");
        try
        {
            if (File.Exists(cache)) return await File.ReadAllBytesAsync(cache);
            var bytes = await Http.GetByteArrayAsync(MeetIconUrl);
            if (bytes.Length is 0 or > 512_000) return null;
            Directory.CreateDirectory(Path.GetDirectoryName(cache)!);
            await File.WriteAllBytesAsync(cache, bytes);
            return bytes;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Meet icon unavailable: {ex.Message}");
            return null;
        }
    }

    /// <summary>PNG bytes of the installed app's icon (a browser call uses it too when the app exists), or null.</summary>
    public static byte[]? PngFor(CoreDetectedMeeting meeting)
    {
        if (!Processes.TryGetValue(meeting.platform, out var names)) return null;
        foreach (var name in names)
        {
            foreach (var process in System.Diagnostics.Process.GetProcessesByName(name))
            {
                using (process)
                {
                    try
                    {
                        var path = process.MainModule?.FileName;
                        if (path is null) continue;
                        using var icon = System.Drawing.Icon.ExtractAssociatedIcon(path);
                        if (icon is null) continue;
                        using var bitmap = icon.ToBitmap();
                        using var stream = new MemoryStream();
                        bitmap.Save(stream, System.Drawing.Imaging.ImageFormat.Png);
                        return stream.ToArray();
                    }
                    catch { /* access denied or exited; try the next one */ }
                }
            }
        }
        return null;
    }
}
