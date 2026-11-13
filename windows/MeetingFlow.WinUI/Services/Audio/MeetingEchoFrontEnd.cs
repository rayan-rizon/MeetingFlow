using System;
using System.Diagnostics;
using System.Globalization;
using System.Linq;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Neural echo cancellation on the microphone, before any recognizer hears it
/// (macOS MeetingEchoFrontEnd). Automatic by default: on for a cloud streaming
/// mic lane while the meeting's playback is captured, aside only when Windows
/// reports the default output as headphones or a headset, and on the on-device
/// Whisper path. The room-echo judge's level guess never switches it off. The decision is the shared core's
/// <c>EchoCancellationDecision</c>; a capture it cannot process in time passes
/// through unchanged. AEC3 is retired: the backend is always neural.
/// </summary>
internal sealed class MeetingEchoFrontEnd : IDisposable
{
    /// <summary>Captures by outcome since the meeting began, and the worker's DSP time.</summary>
    internal sealed record EchoReport
    {
        public int Processed { get; init; }
        public int Disabled { get; init; }
        public int Headphones { get; init; }
        public int NotAdmitted { get; init; }
        public int SilentReference { get; init; }
        public int MissingReference { get; init; }
        public int DeadlineMissed { get; init; }
        public int Failed { get; init; }
        public int ProcessingCount { get; init; }
        public double TotalProcessingMillis { get; init; }
        public double MaxProcessingMillis { get; init; }
        public double MaxCaptureMillis { get; init; }
        public int Bypassed => Disabled + Headphones + NotAdmitted + SilentReference + MissingReference + DeadlineMissed + Failed;
    }

    private readonly object _gate = new();
    private readonly AcousticEchoProcessor _core = new(false);
    private EchoCancellationOverride _preference = EchoCancellationOverride.Automatic;
    private bool _capturesSystemAudio;
    private bool _micStreamsToCloud;
    private bool? _roomEchoes;
    private AudioOutputReading _output = AudioOutputReading.Unread;
    private bool _coreEnabled;
    private EchoReport _report = new();

    internal MeetingEchoFrontEnd()
    {
        // Selecting the backend now prepares the model on the worker, before speech.
        _core.SetNeuralEnabled(true);
    }

    /// <summary>A stored override: null is automatic, true / false force it on / off.</summary>
    internal static EchoCancellationOverride PreferenceFrom(bool? stored) => stored switch
    {
        true => EchoCancellationOverride.ForcedOn,
        false => EchoCancellationOverride.ForcedOff,
        null => EchoCancellationOverride.Automatic,
    };

    /// <summary>A new meeting: forget the last one's room verdict and counts.</summary>
    internal void BeginMeeting()
    {
        lock (_gate)
        {
            _roomEchoes = null;
            _report = new EchoReport();
        }
        _core.Reset();
    }

    /// <summary>
    /// What this meeting captures and how the user set it. Safe to repeat: the
    /// worker resets only when cancellation becomes possible or impossible.
    /// </summary>
    internal void Configure(EchoCancellationOverride preference, bool capturesSystemAudio, bool micStreamsToCloud)
    {
        bool? enable;
        lock (_gate)
        {
            _preference = preference;
            _capturesSystemAudio = capturesSystemAudio;
            _micStreamsToCloud = micStreamsToCloud;
            // Behind headphones the worker keeps its reference, so unplugging
            // them resumes cancellation without waiting for new playback.
            bool possible = DecisionLocked(AudioOutputKind.Speakers) == EchoCancellationDecision.Cancel;
            enable = possible == _coreEnabled ? null : possible;
            _coreEnabled = possible;
        }
        if (enable is { } value) _core.SetEnabled(value);
    }

    /// <summary>
    /// The room-echo judge's verdict from raw mic levels (null while undecided).
    /// Diagnostics only: it does not switch cancellation off.
    /// </summary>
    internal void SetRoomEchoes(bool? echoes)
    {
        lock (_gate) _roomEchoes = echoes;
    }

    /// <summary>The OS default render endpoint, read again on every route change.</summary>
    internal void SetOutputRoute(AudioOutputReading reading)
    {
        lock (_gate) _output = reading;
    }

    internal EchoCancellationDecision Decision
    {
        get { lock (_gate) return DecisionLocked(_output.Kind); }
    }

    internal EchoReport Report
    {
        get { lock (_gate) return _report; }
    }

    internal string Diagnostics
    {
        get
        {
            lock (_gate)
            {
                var r = _report;
                double mean = r.ProcessingCount > 0 ? r.TotalProcessingMillis / r.ProcessingCount : 0;
                return string.Create(CultureInfo.InvariantCulture,
                    $"mode={Name(_preference)} decision={DecisionLocked(_output.Kind)} " +
                    $"output={AudioOutputRoute.Name(_output.Kind)}({_output.Detail}) backend=neural " +
                    $"roomEchoes={(_roomEchoes is { } echoes ? echoes.ToString() : "nil")} " +
                    $"processed={r.Processed} bypass={r.Bypassed} [disabled={r.Disabled} headphones={r.Headphones} " +
                    $"notAdmitted={r.NotAdmitted} silentReference={r.SilentReference} missingReference={r.MissingReference} " +
                    $"deadline={r.DeadlineMissed} failed={r.Failed}] " +
                    $"dsp n={r.ProcessingCount} mean={mean:F2}ms max={r.MaxProcessingMillis:F2}ms capture max={r.MaxCaptureMillis:F2}ms");
            }
        }
    }

    /// <summary>Pause or stop: drop the worker's reference and state, keep the counts.</summary>
    internal void Reset() => _core.Reset();

    internal void Render(AudioChunk chunk)
    {
        bool enabled;
        lock (_gate) enabled = _coreEnabled;
        if (!enabled || chunk.CaptureEndMs == 0) return;
        _core.PushRender(chunk.Samples.ToList(), chunk.CaptureEndMs);
    }

    internal AudioChunk Capture(AudioChunk chunk)
    {
        var decision = Decision;
        if (decision != EchoCancellationDecision.Cancel)
        {
            lock (_gate)
            {
                _report = decision == EchoCancellationDecision.Headphones
                    ? _report with { Headphones = _report.Headphones + 1 }
                    : _report with { Disabled = _report.Disabled + 1 };
            }
            return chunk;
        }
        if (chunk.CaptureEndMs == 0)
        {
            lock (_gate) _report = _report with { NotAdmitted = _report.NotAdmitted + 1 };
            return chunk;
        }
        long started = Stopwatch.GetTimestamp();
        var result = _core.ProcessCapture(chunk.Samples.ToList(), chunk.CaptureEndMs);
        double captureMillis = Stopwatch.GetElapsedTime(started).TotalMilliseconds;
        lock (_gate) _report = Recorded(_report, result, captureMillis);
        if (!result.processed) return chunk;
        var samples = result.samples.ToArray();
        double squares = samples.Sum(sample => (double)sample * sample);
        return chunk with { Samples = samples, RMSEnergy = (float)Math.Sqrt(squares / samples.Length), EchoProcessed = true };
    }

    private EchoCancellationDecision DecisionLocked(AudioOutputKind output) =>
        MeetingFlowCoreMethods.EchoCancellationDecision(_preference, _capturesSystemAudio, _micStreamsToCloud, output);

    private static EchoReport Recorded(EchoReport report, EchoResult result, double captureMillis)
    {
        report = report with { MaxCaptureMillis = Math.Max(report.MaxCaptureMillis, captureMillis) };
        double millis = result.processingMicros / 1000.0;
        return result.bypass switch
        {
            EchoBypassReason.Processed => report with
            {
                Processed = report.Processed + 1,
                ProcessingCount = report.ProcessingCount + 1,
                TotalProcessingMillis = report.TotalProcessingMillis + millis,
                MaxProcessingMillis = Math.Max(report.MaxProcessingMillis, millis),
            },
            EchoBypassReason.Disabled => report with { Disabled = report.Disabled + 1 },
            EchoBypassReason.NotAdmitted => report with { NotAdmitted = report.NotAdmitted + 1 },
            EchoBypassReason.SilentReference => report with { SilentReference = report.SilentReference + 1 },
            EchoBypassReason.MissingReference => report with { MissingReference = report.MissingReference + 1 },
            EchoBypassReason.DeadlineMissed => report with { DeadlineMissed = report.DeadlineMissed + 1 },
            _ => report with { Failed = report.Failed + 1 },
        };
    }

    private static string Name(EchoCancellationOverride preference) => preference switch
    {
        EchoCancellationOverride.ForcedOn => "forcedOn",
        EchoCancellationOverride.ForcedOff => "forcedOff",
        _ => "automatic",
    };

    public void Dispose() => _core.Dispose();
}
