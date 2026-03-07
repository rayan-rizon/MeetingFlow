using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Windows speech pipeline: mic/system-audio capture, VAD, partial transcripts,
/// turn commit timing, and light cross-source dedupe.
/// </summary>
internal sealed class WindowsSpeechPipeline : IDisposable
{
    private readonly AudioCaptureService _microphone;
    private readonly SystemAudioService _systemAudio;
    private readonly WhisperService _whisper;
    private readonly VADProcessor _micVad = new();
    private readonly VADProcessor _systemVad = new();
    private readonly object _bufferLock = new();

    private readonly List<float> _micBuffer = new();
    private readonly List<float> _systemBuffer = new();

    private CancellationTokenSource? _micCommitCts;
    private CancellationTokenSource? _systemCommitCts;

    private string _lastCandidatePartial = string.Empty;
    private string _lastInterviewerPartial = string.Empty;
    private (string Text, SpeakerLabel Speaker, DateTime Timestamp)? _lastCommittedTurn;
    private DateTime _lastSystemSpeechAt = DateTime.MinValue;
    private bool _systemAudioEnabled;

    public WindowsSpeechPipeline(
        AudioCaptureService microphone,
        SystemAudioService systemAudio,
        WhisperService whisper)
    {
        _microphone = microphone;
        _systemAudio = systemAudio;
        _whisper = whisper;
    }

    public bool IsListening { get; private set; }

    public async Task StartAsync(bool enableSystemAudio)
    {
        if (IsListening)
        {
            return;
        }

        _systemAudioEnabled = enableSystemAudio;

        _microphone.OnAudioChunk += HandleMicrophoneChunk;
        _systemAudio.OnAudioChunk += HandleSystemAudioChunk;

        await _microphone.StartAsync();
        if (_systemAudioEnabled)
        {
            await _systemAudio.StartAsync();
        }

        IsListening = true;
    }

    public void Stop()
    {
        if (!IsListening)
        {
            return;
        }

        _microphone.OnAudioChunk -= HandleMicrophoneChunk;
        _systemAudio.OnAudioChunk -= HandleSystemAudioChunk;

        _microphone.Stop();
        _systemAudio.Stop();

        _micCommitCts?.Cancel();
        _systemCommitCts?.Cancel();

        lock (_bufferLock)
        {
            _micBuffer.Clear();
            _systemBuffer.Clear();
        }

        _lastCandidatePartial = string.Empty;
        _lastInterviewerPartial = string.Empty;
        _lastCommittedTurn = null;
        IsListening = false;
    }

    public void Reset()
    {
        lock (_bufferLock)
        {
            _micBuffer.Clear();
            _systemBuffer.Clear();
        }

        _micVad.Reset();
        _systemVad.Reset();
        _lastCandidatePartial = string.Empty;
        _lastInterviewerPartial = string.Empty;
        _lastCommittedTurn = null;
    }

    private void HandleMicrophoneChunk(AudioChunk chunk)
    {
        var vad = _micVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Candidate, vad.Energy));

        if (IsSystemAudioDominant(chunk.RMSEnergy))
        {
            lock (_bufferLock)
            {
                _micBuffer.Clear();
            }
            return;
        }

        if (!vad.IsSpeech)
        {
            return;
        }

        lock (_bufferLock)
        {
            _micBuffer.AddRange(chunk.Samples);
            TrimBuffer(_micBuffer);
        }

        _ = PublishPartialAsync(SpeakerLabel.Candidate);
        ScheduleCommit(SpeakerLabel.Candidate);
    }

    private void HandleSystemAudioChunk(AudioChunk chunk)
    {
        if (!_systemAudioEnabled)
        {
            return;
        }

        var vad = _systemVad.Process(chunk.Samples);
        EventBus.Shared.PublishSpeechDetection(new SpeechDetectionEvent(vad.IsSpeech, SpeakerLabel.Interviewer, vad.Energy));

        if (!vad.IsSpeech)
        {
            return;
        }

        _lastSystemSpeechAt = DateTime.UtcNow;

        lock (_bufferLock)
        {
            _systemBuffer.AddRange(chunk.Samples);
            TrimBuffer(_systemBuffer);
        }

        _ = PublishPartialAsync(SpeakerLabel.Interviewer);
        ScheduleCommit(SpeakerLabel.Interviewer);
    }

    private bool IsSystemAudioDominant(float micEnergy)
    {
        if (!_systemAudioEnabled)
        {
            return false;
        }

        var activeRecently = DateTime.UtcNow - _lastSystemSpeechAt < TimeSpan.FromMilliseconds(450);
        return activeRecently && micEnergy < AppConfig.SystemAudioEnergyThreshold * 5;
    }

    private void ScheduleCommit(SpeakerLabel speaker)
    {
        var cts = new CancellationTokenSource();
        var delay = TimeSpan.FromSeconds(AppConfig.TurnCommitDelay);

        if (speaker == SpeakerLabel.Candidate)
        {
            _micCommitCts?.Cancel();
            _micCommitCts = cts;
        }
        else
        {
            _systemCommitCts?.Cancel();
            _systemCommitCts = cts;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(delay, cts.Token);
                await CommitTurnAsync(speaker);
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    private async Task PublishPartialAsync(SpeakerLabel speaker)
    {
        var audio = SnapshotBuffer(speaker);
        if (audio.Length < AppConfig.MinPartialAudioSeconds * AppConfig.AudioSampleRate)
        {
            return;
        }

        try
        {
            var (text, _) = await _whisper.TranscribeAsync(audio);
            if (string.IsNullOrWhiteSpace(text))
            {
                return;
            }

            if (speaker == SpeakerLabel.Candidate)
            {
                if (text == _lastCandidatePartial)
                {
                    return;
                }
                _lastCandidatePartial = text;
            }
            else
            {
                if (text == _lastInterviewerPartial)
                {
                    return;
                }
                _lastInterviewerPartial = text;
            }

            EventBus.Shared.PublishPartialTranscription(new PartialTranscriptionEvent(text, speaker, true));
        }
        catch (Exception ex)
        {
            AppLogger.STT.Debug($"Partial transcription skipped: {ex.Message}");
        }
    }

    private async Task CommitTurnAsync(SpeakerLabel speaker)
    {
        var audio = TakeBuffer(speaker);
        if (audio.Length == 0)
        {
            return;
        }

        try
        {
            var (text, confidence) = await _whisper.TranscribeAsync(audio);
            if (string.IsNullOrWhiteSpace(text))
            {
                return;
            }

            if (IsDuplicateOfRecent(text, speaker))
            {
                AppLogger.STT.Info($"Dropped duplicate {speaker} turn: {text}");
                return;
            }

            if (speaker == SpeakerLabel.Candidate)
            {
                _lastCandidatePartial = string.Empty;
            }
            else
            {
                _lastInterviewerPartial = string.Empty;
            }

            var evt = new TranscriptionEvent(text, speaker, confidence, "en");
            _lastCommittedTurn = (text, speaker, DateTime.UtcNow);
            EventBus.Shared.PublishTranscription(evt);
        }
        catch (Exception ex)
        {
            EventBus.Shared.PublishError(new ErrorEvent("STT", ex.Message, ex));
        }
    }

    private bool IsDuplicateOfRecent(string text, SpeakerLabel speaker)
    {
        if (_lastCommittedTurn is null)
        {
            return false;
        }

        var previous = _lastCommittedTurn.Value;
        if (previous.Speaker == speaker)
        {
            return false;
        }

        if (DateTime.UtcNow - previous.Timestamp > TimeSpan.FromSeconds(3))
        {
            return false;
        }

        return JaccardSimilarity(previous.Text, text) >= 0.72;
    }

    private float[] SnapshotBuffer(SpeakerLabel speaker)
    {
        lock (_bufferLock)
        {
            return speaker == SpeakerLabel.Candidate
                ? _micBuffer.ToArray()
                : _systemBuffer.ToArray();
        }
    }

    private float[] TakeBuffer(SpeakerLabel speaker)
    {
        lock (_bufferLock)
        {
            var source = speaker == SpeakerLabel.Candidate ? _micBuffer : _systemBuffer;
            var copy = source.ToArray();
            source.Clear();
            return copy;
        }
    }

    private static void TrimBuffer(List<float> buffer)
    {
        var maxSamples = (int)(AppConfig.MaxWhisperContextSeconds * AppConfig.AudioSampleRate);
        if (buffer.Count > maxSamples)
        {
            buffer.RemoveRange(0, buffer.Count - maxSamples);
        }
    }

    private static double JaccardSimilarity(string left, string right)
    {
        var a = Tokenize(left);
        var b = Tokenize(right);
        if (a.Count == 0 || b.Count == 0)
        {
            return 0;
        }

        var intersection = a.Intersect(b).Count();
        var union = a.Union(b).Count();
        return union == 0 ? 0 : (double)intersection / union;
    }

    private static HashSet<string> Tokenize(string text)
    {
        char[] separators = [' ', '\t', '\r', '\n', '.', ',', '?', '!', ':', ';', '-', '"'];
        return text
            .ToLowerInvariant()
            .Split(separators, StringSplitOptions.RemoveEmptyEntries)
            .Where(token => token.Length > 1)
            .ToHashSet();
    }

    public void Dispose()
    {
        Stop();
        _micCommitCts?.Dispose();
        _systemCommitCts?.Dispose();
    }
}
