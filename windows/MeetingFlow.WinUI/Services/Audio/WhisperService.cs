using System;
using System.Collections.Generic;
using System.IO;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using Whisper.net;
using Whisper.net.Ggml;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Local speech-to-text using Whisper.net (OpenAI Whisper running locally via GGUF).
/// Windows equivalent of WhisperKit.swift on macOS.
/// Downloads and caches the selected model on first run.
/// </summary>
public sealed class WhisperService : IDisposable
{
    private const long DistilLargeV3MinDiskBytes = 1_300_000_000;

    /// <summary>
    /// Languages that use non-Latin scripts and require distil-large-v3
    /// for native script output. Smaller models romanize these languages.
    /// </summary>
    private static readonly HashSet<string> NonLatinLanguageCodes = ["bn", "hi", "ar", "zh", "ja", "ko", "ru"];

    /// <summary>Returns the user's current language code (e.g. "en", "bn").</summary>
    public static string GetCurrentLanguageCode()
        => MapLanguageCode(AppPreferences.Shared.MeetingAudioLanguage);

    /// <summary>Whether the user's selected language uses a non-Latin script.</summary>
    public static bool IsNonLatinLanguage()
        => NonLatinLanguageCodes.Contains(GetCurrentLanguageCode());
    public event Action<string, float, bool>? OnTranscription;
    public event Action<string>? OnError;

    private WhisperFactory? _factory;
    private WhisperProcessor? _processor;
    private bool _isInitialized;
    private bool _disposed;
    private string _loadedPreferenceKey = string.Empty;
    private string _loadedLanguageKey = string.Empty;
    private readonly SemaphoreSlim _initLock = new(1, 1);
    private readonly SemaphoreSlim _transcriptionLock = new(1, 1);

    private readonly string _modelDirectory;

    public WhisperService(string? modelDirectory = null)
    {
        _modelDirectory = modelDirectory
            ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                "MeetingFlow",
                "models");
    }

    /// <summary>
    /// Download (if needed) and load the currently selected Whisper model.
    /// Re-initializes if the user changed the model in Settings.
    /// </summary>
    public async Task InitializeAsync(Action<double>? onProgress = null)
    {
        ThrowIfDisposed();

        var preferredLanguage = AppPreferences.Shared.MeetingAudioLanguage;
        var languageCode = MapLanguageCode(preferredLanguage);
        var preferredModel = ResolveEffectiveModelPreference(
            AppPreferences.Shared.SelectedWhisperModel,
            languageCode);

        var modelType = ResolveModelType(preferredModel);
        var modelPath = BuildModelPath(preferredModel);

        await _initLock.WaitAsync();
        try
        {
            if (_isInitialized &&
                _processor is not null &&
                _factory is not null &&
                string.Equals(_loadedPreferenceKey, preferredModel, StringComparison.OrdinalIgnoreCase) &&
                string.Equals(_loadedLanguageKey, languageCode, StringComparison.OrdinalIgnoreCase))
            {
                return;
            }

            ResetProcessor();
            Directory.CreateDirectory(_modelDirectory);
            WhisperState.Shared.IsModelReady = false;

            if (!File.Exists(modelPath))
            {
                // Surface download progress to the UI (overlay chip + Settings card).
                WhisperState.Shared.IsDownloading = true;
                WhisperState.Shared.DownloadProgress = 0;
                WhisperState.Shared.DownloadMessage = "Preparing download…";

                onProgress?.Invoke(0);
                await DownloadModelAsync(modelType, modelPath, preferredModel, fraction =>
                {
                    onProgress?.Invoke(fraction);
                    WhisperState.Shared.DownloadProgress = fraction;
                    WhisperState.Shared.DownloadMessage = $"Downloading… {(int)(fraction * 100)}%";
                });

                // Keep the indicator visible through the load/pre-warm phase below —
                // the model isn't usable until the processor is built.
                WhisperState.Shared.DownloadProgress = 1.0;
                WhisperState.Shared.DownloadMessage = "Loading model…";
            }

            _factory = WhisperFactory.FromPath(modelPath);
            _processor = _factory.CreateBuilder()
                .WithLanguage(languageCode)
                .WithNoContext()
                .WithProbabilities()
                .Build();

            _loadedPreferenceKey = preferredModel;
            _loadedLanguageKey = languageCode;
            _isInitialized = true;

            WhisperState.Shared.IsDownloading = false;
            WhisperState.Shared.IsModelReady = true;
            WhisperState.Shared.DownloadMessage = string.Empty;
            AppLogger.STT.Info($"Whisper initialized with model '{preferredModel}' and language '{languageCode}'");
        }
        catch (Exception ex)
        {
            WhisperState.Shared.IsDownloading = false;
            OnError?.Invoke($"Whisper init failed: {ex.Message}");
            AppLogger.STT.Error("Whisper init failed", ex);
            throw;
        }
        finally
        {
            _initLock.Release();
        }
    }

    /// <summary>
    /// Transcribe a buffer of 16kHz mono float32 samples.
    /// Returns the transcript text and average probability (confidence).
    /// </summary>
    public async Task<(string Text, float Confidence)> TranscribeAsync(float[] samples, bool translateToEnglish = false)
    {
        ThrowIfDisposed();

        if (samples.Length == 0)
        {
            return (string.Empty, 0f);
        }

        var languageCode = MapLanguageCode(AppPreferences.Shared.MeetingAudioLanguage);
        var effectiveModel = ResolveEffectiveModelPreference(
            AppPreferences.Shared.SelectedWhisperModel,
            languageCode);

        if (!_isInitialized ||
            !string.Equals(_loadedPreferenceKey, effectiveModel, StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(_loadedLanguageKey, languageCode, StringComparison.OrdinalIgnoreCase))
        {
            await InitializeAsync();
        }

        if (_processor is null)
        {
            throw new InvalidOperationException("WhisperService not initialized. Call InitializeAsync first.");
        }

        await _transcriptionLock.WaitAsync();
        try
        {
            // The translation pass shares the loaded model and serialized
            // decoder lane. English-only models keep their pinned English pass,
            // as on macOS; multilingual models use Whisper's translation task.
            using var translator = translateToEnglish && !_loadedPreferenceKey.EndsWith(".en", StringComparison.Ordinal)
                ? _factory!.CreateBuilder().WithLanguage("auto").WithTranslate().WithNoContext().WithProbabilities().Build()
                : null;
            var processor = translator ?? _processor;
            var segments = new List<string>();
            float totalProb = 0f;
            int segmentCount = 0;

            await foreach (var segment in processor.ProcessAsync(samples))
            {
                if (string.IsNullOrWhiteSpace(segment.Text))
                {
                    continue;
                }

                segments.Add(segment.Text.Trim());
                totalProb += segment.Probability;
                segmentCount += 1;
            }

            string text = string.Join(" ", segments);
            float confidence = segmentCount > 0 ? totalProb / segmentCount : 0f;
            return (text, confidence);
        }
        finally
        {
            _transcriptionLock.Release();
        }
    }

    /// <summary>
    /// Process audio and fire OnTranscription event.
    /// </summary>
    public async Task ProcessChunkAsync(float[] samples, bool isFinal = false)
    {
        if (_disposed)
        {
            return;
        }

        try
        {
            var (text, confidence) = await TranscribeAsync(samples);
            if (!string.IsNullOrWhiteSpace(text))
            {
                OnTranscription?.Invoke(text, confidence, isFinal);
            }
        }
        catch (Exception ex)
        {
            OnError?.Invoke($"Transcription error: {ex.Message}");
            AppLogger.STT.Error("Whisper transcription failed", ex);
        }
    }

    /// <summary>
    /// Resample audio from source rate to 16kHz (Whisper requirement).
    /// Uses linear interpolation to avoid the aliasing from nearest-neighbor downsampling.
    /// </summary>
    public static float[] ResampleTo16kHz(float[] samples, int sourceSampleRate)
    {
        if (sourceSampleRate == 16000)
        {
            return samples;
        }

        double ratio = 16000.0 / sourceSampleRate;
        int outputLength = Math.Max(1, (int)Math.Round(samples.Length * ratio));
        var output = new float[outputLength];

        for (int i = 0; i < outputLength; i++)
        {
            double sourceIndex = i / ratio;
            int left = (int)sourceIndex;
            int right = Math.Min(left + 1, samples.Length - 1);
            double frac = sourceIndex - left;

            output[i] = left >= 0 && left < samples.Length
                ? (float)(samples[left] * (1.0 - frac) + samples[right] * frac)
                : 0f;
        }

        return output;
    }

    /// <summary>
    /// Releases the on-device model under critical memory pressure (macOS
    /// <c>WhisperEngine.unload</c>). Waits for an in-flight transcription instead
    /// of disposing the model under it. The next transcription re-initializes
    /// lazily, so this costs a reload rather than the meeting.
    /// </summary>
    public async Task UnloadAsync()
    {
        if (_disposed) return;

        await _initLock.WaitAsync();
        try
        {
            if (_disposed || _processor is null) return;
            await _transcriptionLock.WaitAsync();
            try
            {
                ResetProcessor();
                WhisperState.Shared.IsModelReady = false;
                AppLogger.STT.Info("Whisper model unloaded");
            }
            finally
            {
                _transcriptionLock.Release();
            }
        }
        finally
        {
            _initLock.Release();
        }
    }

    public void Dispose()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        ResetProcessor();
        _initLock.Dispose();
        _transcriptionLock.Dispose();
    }

    private static string NormalizePreference(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            return "base.en";
        }

        return raw.Trim().ToLowerInvariant();
    }

    internal static string ResolveEffectiveModelPreference(string? selectedModel, string languageCode)
        => uniffi.meeting_flow_core.MeetingFlowCoreMethods.CompatibleWhisperModel(selectedModel ?? "", languageCode);

    private static GgmlType ResolveModelType(string preference) => preference switch
    {
        "tiny.en" => GgmlType.TinyEn,
        "base" => GgmlType.Base,
        "small" => GgmlType.Small,
        "distil-small.en" => GgmlType.SmallEn,
        "distil-large-v3" => GgmlType.LargeV3Turbo,
        _ => GgmlType.BaseEn,
    };

    private string BuildModelPath(string preference)
    {
        var safeName = preference
            .Replace('.', '_')
            .Replace('-', '_');
        return Path.Combine(_modelDirectory, $"ggml-{safeName}.bin");
    }

    private async Task DownloadModelAsync(GgmlType modelType, string modelPath, string preferredModel, Action<double>? onProgress)
    {
        string tempPath = modelPath + ".tmp";
        EnsureEnoughDiskSpace(modelPath, preferredModel, existingLength: 0);

        try
        {
            using var httpClient = new HttpClient();
            var downloader = new WhisperGgmlDownloader(httpClient);
            using var modelStream = await downloader.GetGgmlModelAsync(modelType);
            await StoreModelStreamAsync(modelStream, modelPath, onProgress);
        }
        catch
        {
            if (File.Exists(tempPath) && new FileInfo(tempPath).Length == 0)
            {
                File.Delete(tempPath);
            }
            throw;
        }
    }

    internal static async Task StoreModelStreamAsync(
        Stream modelStream,
        string modelPath,
        Action<double>? onProgress = null)
    {
        string? directory = Path.GetDirectoryName(modelPath);
        if (!string.IsNullOrEmpty(directory))
        {
            Directory.CreateDirectory(directory);
        }

        string tempPath = modelPath + ".tmp";
        long existingLength = File.Exists(tempPath) ? new FileInfo(tempPath).Length : 0;
        long totalBytes = TryGetStreamLength(modelStream);
        FileMode writeMode = FileMode.Create;

        if (existingLength > 0 && totalBytes > 0 && modelStream.CanSeek)
        {
            if (existingLength == totalBytes)
            {
                PromoteCompletedDownload(tempPath, modelPath);
                onProgress?.Invoke(1.0);
                return;
            }

            if (existingLength < totalBytes)
            {
                modelStream.Seek(existingLength, SeekOrigin.Begin);
                writeMode = FileMode.Append;
                onProgress?.Invoke((double)existingLength / totalBytes);
            }
            else
            {
                existingLength = 0;
            }
        }
        else
        {
            // HTTP response streams are normally non-seekable and expose no reliable length.
            // Appending a fresh response to an old partial duplicates the model on every retry.
            existingLength = 0;
        }

        var buffer = new byte[81920];
        long bytesRead = existingLength;

        await using (var fileStream = new FileStream(
            tempPath,
            writeMode,
            FileAccess.Write,
            FileShare.None,
            buffer.Length,
            useAsync: true))
        {
            int read;
            while ((read = await modelStream.ReadAsync(buffer.AsMemory(0, buffer.Length))) > 0)
            {
                await fileStream.WriteAsync(buffer.AsMemory(0, read));
                bytesRead += read;
                if (totalBytes > 0)
                {
                    onProgress?.Invoke(Math.Min(1.0, (double)bytesRead / totalBytes));
                }
            }

            await fileStream.FlushAsync();
        }

        // The temporary file must be closed before promotion. Moving it inside the
        // await-using scope causes Windows ERROR_SHARING_VIOLATION on every first run.
        PromoteCompletedDownload(tempPath, modelPath);
        onProgress?.Invoke(1.0);
    }

    private static long TryGetStreamLength(Stream stream)
    {
        if (!stream.CanSeek)
        {
            return -1;
        }

        try
        {
            return stream.Length;
        }
        catch (NotSupportedException)
        {
            return -1;
        }
    }

    private static void PromoteCompletedDownload(string tempPath, string modelPath)
    {
        if (File.Exists(modelPath))
        {
            File.Delete(modelPath);
        }

        File.Move(tempPath, modelPath);
    }

    private static void EnsureEnoughDiskSpace(string modelPath, string preferredModel, long existingLength)
    {
        var root = Path.GetPathRoot(modelPath);
        if (string.IsNullOrWhiteSpace(root))
        {
            return;
        }

        var drive = new DriveInfo(root);
        long minimumRequired = preferredModel.Equals("distil-large-v3", StringComparison.OrdinalIgnoreCase)
            ? DistilLargeV3MinDiskBytes
            : 250_000_000;

        long remainingRequired = Math.Max(0, minimumRequired - existingLength);
        if (drive.AvailableFreeSpace < remainingRequired)
        {
            throw new IOException($"Not enough disk space to download Whisper model. Need at least {remainingRequired / (1024 * 1024)} MB free.");
        }
    }

    private void ResetProcessor()
    {
        _processor?.Dispose();
        _factory?.Dispose();
        _processor = null;
        _factory = null;
        _isInitialized = false;
        _loadedLanguageKey = string.Empty;
    }

    private static string MapLanguageCode(string languageName)
        => uniffi.meeting_flow_core.MeetingFlowCoreMethods.MeetingAudioLanguageCode(languageName);

    private void ThrowIfDisposed()
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
    }
}
