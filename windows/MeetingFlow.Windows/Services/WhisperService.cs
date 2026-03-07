using System;
using System.IO;
using System.Threading.Tasks;
using System.Collections.Generic;
using Whisper.net;
using Whisper.net.Ggml;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Local speech-to-text using Whisper.net (OpenAI Whisper running locally via GGUF).
/// Windows equivalent of WhisperKit.swift on macOS.
/// Downloads and caches the model on first run.
/// </summary>
public sealed class WhisperService : IDisposable
{
    public event Action<string, float, bool>? OnTranscription; // text, confidence, isFinal
    public event Action<string>? OnError;

    private WhisperFactory? _factory;
    private WhisperProcessor? _processor;
    private bool _isInitialized;

    private readonly string _modelDirectory;
    private readonly GgmlType _modelType;

    // Whisper base model is ~150MB — good balance of speed/accuracy
    public WhisperService(
        string? modelDirectory = null,
        GgmlType modelType = GgmlType.BaseEn)
    {
        _modelDirectory = modelDirectory
            ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                           "MeetingFlow", "models");
        _modelType = modelType;
    }

    // ── Lifecycle ───────────────────────────────────────────

    /// <summary>
    /// Download (if needed) and load the Whisper model.
    /// Shows progress during first-time download.
    /// </summary>
    public async Task InitializeAsync(Action<double>? onProgress = null)
    {
        if (_isInitialized) return;

        try
        {
            Directory.CreateDirectory(_modelDirectory);
            var modelPath = Path.Combine(_modelDirectory, $"ggml-{_modelType.ToString().ToLower()}.bin");

            if (!File.Exists(modelPath))
            {
                onProgress?.Invoke(0);
                using var httpClient = new System.Net.Http.HttpClient();
                var downloader = new WhisperGgmlDownloader(httpClient);
                using var modelStream = await downloader.GetGgmlModelAsync(_modelType);
                using var fileStream = File.Create(modelPath);

                var totalBytes = modelStream.CanSeek ? modelStream.Length : -1L;
                var buffer = new byte[81920];
                long bytesRead = 0;
                int read;

                while ((read = await modelStream.ReadAsync(buffer)) > 0)
                {
                    await fileStream.WriteAsync(buffer.AsMemory(0, read));
                    bytesRead += read;
                    if (totalBytes > 0)
                        onProgress?.Invoke((double)bytesRead / totalBytes);
                }
                onProgress?.Invoke(1.0);
            }

            _factory = WhisperFactory.FromPath(modelPath);
            _processor = _factory.CreateBuilder()
                .WithLanguage("auto")
                .WithProbabilities()
                .Build();

            _isInitialized = true;
        }
        catch (Exception ex)
        {
            OnError?.Invoke($"Whisper init failed: {ex.Message}");
            throw;
        }
    }

    // ── Transcription ───────────────────────────────────────

    /// <summary>
    /// Transcribe a buffer of 16kHz mono float32 samples.
    /// Returns the transcript text and avg probability (confidence).
    /// </summary>
    public async Task<(string Text, float Confidence)> TranscribeAsync(float[] samples)
    {
        if (!_isInitialized || _processor is null)
            throw new InvalidOperationException("WhisperService not initialized. Call InitializeAsync first.");

        if (samples.Length == 0)
            return (string.Empty, 0f);

        var segments = new List<string>();
        float totalProb = 0f;
        int segCount = 0;

        await foreach (var seg in _processor.ProcessAsync(samples))
        {
            if (!string.IsNullOrWhiteSpace(seg.Text))
            {
                segments.Add(seg.Text.Trim());
                totalProb += seg.Probability;
                segCount++;
            }
        }

        string text = string.Join(" ", segments);
        float confidence = segCount > 0 ? totalProb / segCount : 0f;

        return (text, confidence);
    }

    /// <summary>
    /// Process audio and fire OnTranscription event. 
    /// Use this when piping from AudioCaptureService.
    /// </summary>
    public async Task ProcessChunkAsync(float[] samples, bool isFinal = false)
    {
        if (!_isInitialized) return;

        try
        {
            var (text, confidence) = await TranscribeAsync(samples);
            if (!string.IsNullOrWhiteSpace(text))
                OnTranscription?.Invoke(text, confidence, isFinal);
        }
        catch (Exception ex)
        {
            OnError?.Invoke($"Transcription error: {ex.Message}");
        }
    }

    // ── Utilities ───────────────────────────────────────────

    /// <summary>
    /// Resample audio from source rate to 16kHz (Whisper requirement).
    /// Simple nearest-neighbor for now; MediaFoundation resampler for production.
    /// </summary>
    public static float[] ResampleTo16kHz(float[] samples, int sourceSampleRate)
    {
        if (sourceSampleRate == 16000) return samples;

        double ratio = (double)sourceSampleRate / 16000.0;
        int outputLength = (int)(samples.Length / ratio);
        var output = new float[outputLength];

        for (int i = 0; i < outputLength; i++)
        {
            int srcIdx = (int)(i * ratio);
            output[i] = srcIdx < samples.Length ? samples[srcIdx] : 0f;
        }

        return output;
    }

    public void Dispose()
    {
        _processor?.Dispose();
        _factory?.Dispose();
    }
}
