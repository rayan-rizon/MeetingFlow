using System;
using System.Globalization;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Cloud transcription via the Supabase ai-proxy, matching the macOS Nova-3 path.
/// </summary>
public sealed class OpenAITranscriptionService
{
    public static readonly OpenAITranscriptionService Shared = new();

    private const string ProxyUrl = SupabaseService.ProxyUrl;
    private const string Model = "microsoft/mai-transcribe-2";
    private readonly HttpClient _httpClient = new() { Timeout = TimeSpan.FromSeconds(AppConfig.OpenAITranscriptionTimeoutSeconds) };

    private OpenAITranscriptionService()
    {
    }

    public async Task<(string Text, float Confidence, string Language)> TranscribeAsync(float[] samples)
    {
        if (samples.Length == 0)
        {
            return (string.Empty, 0f, "en");
        }

        if (!SupabaseService.Shared.IsAuthenticated)
        {
            throw new InvalidOperationException("Sign in to use cloud transcription.");
        }

        await WaitForSubscriptionReadinessAsync();
        EnsureKnownQuotaAllowsTranscription();

        var cappedSamples = samples.Length > 240_000
            ? samples[(samples.Length - 240_000)..]
            : samples;
        double durationSeconds = cappedSamples.Length / (double)AppConfig.AudioSampleRate;

        // Optimistically track minutes locally before server confirms
        SubscriptionService.Shared.AddPendingMinutes(durationSeconds / 60.0);
        var audioData = BuildWav(cappedSamples);

        using var request = new HttpRequestMessage(HttpMethod.Post, ProxyUrl)
        {
            Content = new ByteArrayContent(audioData)
        };

        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", SupabaseService.Shared.GetAccessToken());
        request.Headers.Add("apikey", SupabaseService.GetAnonKeyValue());
        request.Headers.Add("x-request-type", "openrouter_stt");
        request.Headers.Add("x-model", Model);
        request.Headers.Add("x-audio-duration", durationSeconds.ToString("0.000", CultureInfo.InvariantCulture));
        // Pass user's selected language to the proxy for accurate transcription
        request.Headers.Add("x-language", WhisperService.GetCurrentLanguageCode());
        request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");

        using var response = await _httpClient.SendAsync(request);
        byte[] responseBody = await response.Content.ReadAsByteArrayAsync();

        if (!response.IsSuccessStatusCode)
        {
            throw BuildError(response.StatusCode, responseBody);
        }

        return ParseResponse(responseBody);
    }

    private static async Task WaitForSubscriptionReadinessAsync()
    {
        // Match macOS: wait briefly for a definitive local quota answer, then
        // let the authenticated server remain authoritative if startup refresh
        // is still in flight. A cold subscription fetch must not add seconds to
        // the speaker-to-transcript path.
        int attempts = (int)(AppConfig.SubscriptionReadinessWaitSeconds / 0.05);
        for (int i = 0; i < attempts && !SubscriptionService.Shared.HasLoadedInitialData; i++)
        {
            await Task.Delay(50);
        }
    }

    private static void EnsureKnownQuotaAllowsTranscription()
    {
        if (SubscriptionService.Shared.HasLoadedInitialData &&
            !SubscriptionService.Shared.CanStartBillableRequest)
        {
            throw new InvalidOperationException("Monthly cloud transcription usage is exhausted for the current plan.");
        }
    }

    private static Exception BuildError(System.Net.HttpStatusCode statusCode, byte[] responseBody)
    {
        string body = Encoding.UTF8.GetString(responseBody);
        return statusCode switch
        {
            System.Net.HttpStatusCode.Unauthorized => new InvalidOperationException("Cloud transcription authentication failed."),
            (System.Net.HttpStatusCode)429 => new InvalidOperationException("Cloud transcription is rate limited. Try again in a moment."),
            _ => new InvalidOperationException($"Cloud transcription failed ({(int)statusCode}): {body}")
        };
    }

    private static (string Text, float Confidence, string Language) ParseResponse(byte[] data)
    {
        using var document = JsonDocument.Parse(data);
        JsonElement root = document.RootElement;
        ThrowIfProxyReturnedError(root);
        return (
            ReadString(root, "text", string.Empty),
            ReadConfidence(root),
            ReadString(root, "language", "en"));
    }

    private static void ThrowIfProxyReturnedError(JsonElement root)
    {
        if (!root.TryGetProperty("error", out JsonElement errorElement)) return;
        if (errorElement.ValueKind != JsonValueKind.Object) return;
        if (!errorElement.TryGetProperty("message", out JsonElement messageElement)) return;
        throw new InvalidOperationException(messageElement.GetString() ?? "Cloud transcription failed.");
    }

    private static string ReadString(JsonElement root, string property, string fallback) =>
        root.TryGetProperty(property, out JsonElement element)
            ? element.GetString() ?? fallback
            : fallback;

    private static float ReadConfidence(JsonElement root)
    {
        if (!root.TryGetProperty("segments", out JsonElement segmentsElement)) return 0.95f;
        if (segmentsElement.ValueKind != JsonValueKind.Array) return 0.95f;
        return AverageSegmentConfidence(segmentsElement);
    }

    private static float AverageSegmentConfidence(JsonElement segments)
    {
        double total = 0;
        int count = 0;
        foreach (JsonElement segment in segments.EnumerateArray())
        {
            if (!segment.TryGetProperty("avg_logprob", out JsonElement avgLogProbElement)) continue;
            if (avgLogProbElement.ValueKind != JsonValueKind.Number) continue;
            total += Math.Exp(avgLogProbElement.GetDouble());
            count += 1;
        }
        return count == 0 ? 0.95f : (float)Math.Clamp(total / count, 0.0, 1.0);
    }

    private static byte[] BuildWav(float[] samples)
    {
        const ushort bitsPerSample = 16;
        const ushort channelCount = 1;
        const int sampleRate = AppConfig.AudioSampleRate;

        using var pcm = new System.IO.MemoryStream(samples.Length * 2);
        foreach (float sample in samples)
        {
            short pcmSample = (short)(Math.Clamp(sample, -1f, 1f) * short.MaxValue);
            pcm.WriteByte((byte)(pcmSample & 0xFF));
            pcm.WriteByte((byte)((pcmSample >> 8) & 0xFF));
        }

        byte[] pcmBytes = pcm.ToArray();
        uint dataSize = (uint)pcmBytes.Length;
        uint fileSize = 36 + dataSize;

        using var wav = new System.IO.MemoryStream(44 + pcmBytes.Length);
        using var writer = new System.IO.BinaryWriter(wav, Encoding.UTF8, leaveOpen: true);
        writer.Write(Encoding.ASCII.GetBytes("RIFF"));
        writer.Write(fileSize);
        writer.Write(Encoding.ASCII.GetBytes("WAVE"));
        writer.Write(Encoding.ASCII.GetBytes("fmt "));
        writer.Write(16u);
        writer.Write((ushort)1);
        writer.Write(channelCount);
        writer.Write(sampleRate);
        writer.Write(sampleRate * channelCount * (bitsPerSample / 8));
        writer.Write((ushort)(channelCount * (bitsPerSample / 8)));
        writer.Write(bitsPerSample);
        writer.Write(Encoding.ASCII.GetBytes("data"));
        writer.Write(dataSize);
        writer.Write(pcmBytes);
        writer.Flush();
        return wav.ToArray();
    }
}
