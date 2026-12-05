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

    /// <summary>
    /// Languages that use non-Latin scripts and require distil-large-v3
    /// for native script output. Smaller models romanize these languages.
    /// </summary>
    private static readonly HashSet<string> NonLatinLanguageCodes = ["bn", "hi", "ar", "zh", "ja", "ko", "ru"];

    /// <summary>
    /// Whisper's own failure floor: a segment averaging below this log
    /// probability per token is not a transcript.
    /// </summary>
    internal const float MinimumSegmentAvgLogProb = -1.0f;

    /// <summary>Bengali and Hindi decode as byte-level tokens: a segment cut mid-character comes back as
    /// U+FFFD, and the text loops inside a word ("জায়গায়ায়ায়"). macOS parity: <c>WhisperEngine.cleanedText</c>.</summary>
    internal static readonly HashSet<string> IndicScriptLanguages = new(StringComparer.OrdinalIgnoreCase) { "bn", "hi" };

    private static readonly System.Text.RegularExpressions.Regex InWordLoop =
        new(@"(.{2,6}?)\1{2,}", System.Text.RegularExpressions.RegexOptions.Singleline | System.Text.RegularExpressions.RegexOptions.Compiled);

    /// <summary>Broken-byte marks are never speech; an Indic unit of two to six characters repeated three or
    /// more times collapses to one. Latin text only loses the marks and extra spacing.</summary>
    internal static string CleanText(string text, string? languageCode)
    {
        var cleaned = text.Replace("\uFFFD", string.Empty);
        // Whisper's non-speech tags ([BLANK_AUDIO], [Music], [Silence]) are never words; they showed as
        // "You" lines in a live meeting (2026-12-06). macOS/core strip a fixed list; any bracketed tag goes here.
        cleaned = BracketTag.Replace(cleaned, " ");
        // A segment that is only sound captions, "(upbeat music)" or "♪ ♪", is not speech either.
        if (SoundCaptionOnly.IsMatch(cleaned)) return string.Empty;
        if (languageCode is not null && IndicScriptLanguages.Contains(languageCode))
            cleaned = InWordLoop.Replace(cleaned, "$1");
        return string.Join(' ', cleaned.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
    }

    private static readonly System.Text.RegularExpressions.Regex BracketTag = new(@"\[[^\]]*\]");
    private static readonly System.Text.RegularExpressions.Regex SoundCaptionOnly =
        new(@"^\s*(?:(?:\([^)]*\)|\*[^*]*\*|[♪♫]+)\s*)+$");

    internal const int MaximumRepetitionPeriod = 6;
    internal const int MinimumWordsBeforeRepetition = 3;

    /// <summary>
    /// The text up to a repetition loop (a run of one to six words repeated three times over), the text
    /// unchanged when it has no loop, or null when a loop starts with fewer than
    /// <see cref="MinimumWordsBeforeRepetition"/> words before it, which is invented text.
    /// Large-v3 tends to end a long Bengali sentence in such a loop; the words before it are real.
    /// macOS parity: <c>WhisperEngine.speechBeforeRepetition</c>, which runs where WhisperKit's compression
    /// ratio flags the segment. whisper.cpp reports no ratio, so a loop itself is the signal here.
    /// </summary>
    internal static string? TrimRepetition(string text)
    {
        var words = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        for (int start = 0; start < words.Length; start++)
        {
            for (int period = 1; period <= MaximumRepetitionPeriod; period++)
            {
                int end = start + period * 3;
                if (end > words.Length) continue;
                bool loops = true;
                for (int i = start; i < end - period && loops; i++) loops = words[i] == words[i + period];
                if (!loops) continue;
                return start >= MinimumWordsBeforeRepetition ? string.Join(' ', words[..start]) : null;
            }
        }
        return text;
    }

    /// <summary>
    /// Whether a decoded segment is speech rather than invented text.
    /// <para>
    /// Mirrors macOS <c>WhisperEngine.speechSegments</c>. On a quiet or noisy
    /// microphone the decoder fails its greedy pass; whisper.cpp then re-samples
    /// at a higher temperature (disabled below with <c>WithTemperatureInc(0)</c>)
    /// and that sampling writes fluent fiction ("…go back to the city") that
    /// showed as the candidate speaking. Without the retry, the failed greedy
    /// pass comes back under this floor and is dropped here. Measured on the
    /// same base model on macOS: 9 of 19 speech-like noise clips invented text
    /// before, none after, with real speech unchanged. whisper.cpp already
    /// applies its own no-speech and repetition checks, which WhisperKit lacks.
    /// </para>
    /// Segments without token data are kept: there is nothing to judge.
    /// </summary>
    internal static bool IsSpeechSegment(IReadOnlyList<WhisperToken>? tokens)
    {
        if (tokens is null) return true;
        float sum = 0f;
        int count = 0;
        foreach (var token in tokens)
        {
            // Timestamps and control tokens ("[_BEG_]", "<|endoftext|>") carry
            // no transcript; whisper.cpp's own average skips them too.
            var text = token.Text ?? string.Empty;
            if (text.StartsWith("[_", StringComparison.Ordinal) ||
                text.StartsWith("<|", StringComparison.Ordinal))
            {
                continue;
            }
            sum += token.ProbabilityLog;
            count += 1;
        }
        return count == 0 || sum / count >= MinimumSegmentAvgLogProb;
    }

    /// <summary>
    /// Lines the local model writes from the tail of speaker bleed or room noise, in
    /// any meeting language ("Thank you.", "Gracias.", "Let's see."). The shared
    /// blocklist runs only for English meetings. None ever needs an answer.
    /// Same list as macOS <c>STTService.whisperStockPhrases</c>.
    /// </summary>
    internal static readonly HashSet<string> StockPhrases = new(StringComparer.Ordinal) { "thank you", "thank you very much", "thank you so much", "thanks", "thanks a lot", "thank you for watching", "thanks for watching", "lets see", "bye", "bye bye", "see you", "gracias", "muchas gracias", "merci", "merci beaucoup", "danke", "danke schön", "vielen dank", "obrigado", "obrigada", "grazie", "grazie mille", "dank je", "dank je wel", "dank u", "teşekkürler", "teşekkür ederim", "dziękuję", "tack", "tack så mycket", "tak", "takk", "kiitos", "спасибо", "спасибо за просмотр", "شكرا", "شكرا لكم", "धन्यवाद", "ধন্যবাদ", "谢谢", "謝謝", "谢谢观看", "謝謝觀看", "ありがとう", "ありがとうございました", "ご視聴ありがとうございました", "감사합니다", "시청해주셔서 감사합니다" };

    internal static bool IsStockPhrase(string text)
    {
        var letters = new System.Text.StringBuilder();
        foreach (var rune in text.ToLowerInvariant().Replace("’", "").Replace("'", "").EnumerateRunes())
        {
            var category = System.Text.Rune.GetUnicodeCategory(rune);
            if (System.Text.Rune.IsLetter(rune) || System.Text.Rune.IsWhiteSpace(rune)
                || category is System.Globalization.UnicodeCategory.NonSpacingMark or System.Globalization.UnicodeCategory.SpacingCombiningMark)
            {
                letters.Append(rune.ToString());
            }
        }
        var normalized = string.Join(' ', letters.ToString().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        return StockPhrases.Contains(normalized);
    }

    /// <summary>
    /// Whether a stock phrase on the microphone is the candidate saying it, not the
    /// decoder filling silence. The filter also dropped every real "Thank you." the
    /// candidate said (replay, 2026-10-29: "Thank you.", "Bye." and "Thanks." all
    /// vanished in a quiet room). A clear voice while the other side was silent is
    /// the candidate. Mirrors macOS <c>STTService.micStockPhraseIsSpoken</c>.
    /// </summary>
    internal static bool MicStockPhraseIsSpoken(float[] samples, bool couldBeSpeakerBleed) =>
        !couldBeSpeakerBleed && AudioHasVoicedPeak(samples);

    /// <summary>
    /// The loudest 0.1s of <paramref name="samples"/> is at least 2.5x its quiet
    /// level (the 10th-percentile window: near silence in a quiet room, the noise
    /// in a loud one) and above the voice detector's floor. Steady noise varies by
    /// 5–15% window to window. Mirrors macOS <c>STTService.audioHasVoicedPeak</c>.
    /// </summary>
    internal static bool AudioHasVoicedPeak(float[] samples)
    {
        int frame = AppConfig.AudioSampleRate / 10;
        if (samples.Length < frame * 6) return false;
        var levels = new List<float>();
        for (int start = 0; start + frame <= samples.Length; start += frame)
        {
            double sum = 0;
            for (int i = start; i < start + frame; i++) sum += samples[i] * samples[i];
            levels.Add((float)Math.Sqrt(sum / frame));
        }
        levels.Sort();
        float quiet = levels[levels.Count / 10];
        float peak = levels[^1];
        return peak >= AppConfig.VadThreshold && peak >= quiet * VoicedPeakRatio;
    }

    internal const float VoicedPeakRatio = 2.5f;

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
    /// <param name="repairDownload">
    /// Remove this model's cached download first, then fetch it again (macOS
    /// <c>loadModel(repairDownload:)</c>). Only the selected model's files go.
    /// </param>
    public async Task InitializeAsync(Action<double>? onProgress = null, bool retry = false, bool repairDownload = false)
    {
        ThrowIfDisposed();

        var preferredLanguage = AppPreferences.Shared.MeetingAudioLanguage;
        var languageCode = MapLanguageCode(preferredLanguage);
        var preferredModel = ResolveEffectiveModelPreference(
            AppPreferences.Shared.SelectedWhisperModel,
            languageCode);

        var modelType = ResolveModelType(preferredModel);
        var modelPath = BuildModelPath(preferredModel);

        bool openingModel = false;
        bool previouslyBlocked = false;
        await _initLock.WaitAsync();
        await _transcriptionLock.WaitAsync();
        try
        {
            if (_isInitialized &&
                _processor is not null &&
                _factory is not null &&
                WhisperState.Shared.IsModelReady &&
                string.Equals(_loadedPreferenceKey, preferredModel, StringComparison.OrdinalIgnoreCase) &&
                string.Equals(_loadedLanguageKey, languageCode, StringComparison.OrdinalIgnoreCase))
            {
                return;
            }

            previouslyBlocked = !retry && WhisperState.Shared.Phase is OfflineModelPhase.Failed or OfflineModelPhase.Paused;
            if (previouslyBlocked)
                throw new UserFacingException(WhisperState.Shared.FailureMessage);
            WhisperState.Shared.FailureMessage = string.Empty;
            WhisperState.Shared.CanRepairDownload = false;
            Directory.CreateDirectory(_modelDirectory);
            if (repairDownload)
            {
                // The processor holds the file open; release it before deleting.
                ResetProcessor();
                DeleteCachedModel(modelPath);
            }
            var drive = new DriveInfo(Path.GetPathRoot(_modelDirectory)!);
            OfflineModelResources.Validate(preferredModel, GC.GetGCMemoryInfo().TotalAvailableMemoryBytes,
                MemoryPressureHandler.Shared.CurrentLevel == MemoryPressureLevel.Critical,
                drive.AvailableFreeSpace, File.Exists(modelPath) ? new FileInfo(modelPath).Length : 0,
                System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture,
                cpuSupported: SupportsBundledRuntime());
            ResetProcessor();
            WhisperState.Shared.IsModelReady = false;

            if (!File.Exists(modelPath))
            {
                // Surface download progress to the UI (overlay chip + Settings card).
                WhisperState.Shared.Phase = OfflineModelPhase.Downloading;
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
                WhisperState.Shared.Phase = OfflineModelPhase.Loading;
                WhisperState.Shared.DownloadMessage = "Loading model…";
            }

            WhisperState.Shared.Phase = OfflineModelPhase.Loading;
            openingModel = true;
            _factory = WhisperFactory.FromPath(modelPath);
            _processor = _factory.CreateBuilder()
                .WithLanguage(languageCode)
                .WithNoContext()
                .WithProbabilities()
                .WithTemperatureInc(0f)
                .Build();

            _loadedPreferenceKey = preferredModel;
            _loadedLanguageKey = languageCode;
            _isInitialized = true;

            WhisperState.Shared.IsDownloading = false;
            WhisperState.Shared.Phase = OfflineModelPhase.Ready;
            WhisperState.Shared.IsModelReady = true;
            WhisperState.Shared.DownloadMessage = string.Empty;
            AppLogger.STT.Info($"Whisper initialized with model '{preferredModel}' and language '{languageCode}'");
        }
        catch (Exception ex) when (!previouslyBlocked)
        {
            WhisperState.Shared.IsDownloading = false;
            WhisperState.Shared.IsModelReady = false;
            WhisperState.Shared.CanRepairDownload = OfflineModelResources.CanRepairDownload(
                WhisperState.Shared.Phase, ex is OperationCanceledException, ex);
            WhisperState.Shared.Phase = ex is OperationCanceledException ? OfflineModelPhase.Cancelled : OfflineModelPhase.Failed;
            WhisperState.Shared.FailureMessage = ex is OperationCanceledException
                ? "Offline model setup was cancelled. Retry in Audio & Models when you’re ready."
                : ErrorPresentation.Message(ex, "Couldn’t open the offline model. Retry setup in Audio & Models, or choose another transcription option.");
            OnError?.Invoke(WhisperState.Shared.FailureMessage);
            EventBus.Shared.PublishWarning(new WarningEvent("OfflineModel", "Offline transcription is unavailable. Open Settings › Audio & Models to retry setup or choose another option."));
            // The file stays: deleting it is the user's explicit "Download again"
            // (repairDownload), exactly as on macOS. Release the handle so that
            // repair, or a retry, can replace it.
            if (WhisperState.Shared.Phase == OfflineModelPhase.Failed && openingModel)
                ResetProcessor();
            AppLogger.STT.Error("Whisper init failed", ex);
            throw;
        }
        finally
        {
            _transcriptionLock.Release();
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
                ? _factory!.CreateBuilder().WithLanguage("auto").WithTranslate().WithNoContext().WithProbabilities().WithTemperatureInc(0f).Build()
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
                if (!IsSpeechSegment(segment.Tokens))
                {
                    AppLogger.STT.Debug("Discarding Whisper segment below the -1.0 log-prob floor as non-speech");
                    continue;
                }

                var cleaned = CleanText(segment.Text, languageCode);
                var spoken = cleaned.Length == 0 ? null : TrimRepetition(cleaned);
                if (spoken is null)
                {
                    AppLogger.STT.Debug("Discarding Whisper segment that is empty or a repetition loop");
                    continue;
                }

                segments.Add(spoken);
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
            OnError?.Invoke(ErrorPresentation.Message(ex, "Couldn’t transcribe this audio. Check Audio & Models and try again."));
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
    /// only after an explicit retry once pressure subsides.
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
                WhisperState.Shared.IsDownloading = false;
                WhisperState.Shared.Phase = OfflineModelPhase.Paused;
                WhisperState.Shared.FailureMessage = OfflineModelResources.MemoryMessage;
                EventBus.Shared.PublishWarning(new WarningEvent("OfflineModel", "Offline transcription paused because memory is low. Open Settings › Audio & Models for recovery options."));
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

    /// <summary>Removes one model's download, including a partial one. Absent files are fine.</summary>
    private static void DeleteCachedModel(string modelPath)
    {
        foreach (var path in new[] { modelPath, modelPath + ".tmp" })
        {
            try { if (File.Exists(path)) File.Delete(path); }
            catch (IOException) { throw new UserFacingException("Couldn’t remove the old download. Close other apps using it, then try again."); }
            catch (UnauthorizedAccessException) { throw new UserFacingException("Couldn’t remove the old download. Check the folder’s permissions, then try again."); }
        }
    }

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

        if (totalBytes >= 0 && bytesRead != totalBytes)
            throw new IOException("The model download ended before all bytes arrived.");
        if (bytesRead == 0) throw new IOException("The model download was empty.");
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
        OfflineModelResources.Validate(preferredModel, long.MaxValue, false, drive.AvailableFreeSpace, existingLength);

    }

    // Whisper.net.Runtime 1.9.0's bundled x64 CPU binary requires all four features.
    // Do not enter native code on unsupported CPUs: illegal instructions cannot be caught.
    private static bool SupportsBundledRuntime()
    {
        if (System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture != System.Runtime.InteropServices.Architecture.X64) return true;
        return System.Runtime.Intrinsics.X86.Avx.IsSupported &&
            System.Runtime.Intrinsics.X86.Avx2.IsSupported &&
            System.Runtime.Intrinsics.X86.Fma.IsSupported &&
            System.Runtime.Intrinsics.X86.X86Base.IsSupported &&
            (System.Runtime.Intrinsics.X86.X86Base.CpuId(1, 0).Ecx & (1 << 29)) != 0;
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
