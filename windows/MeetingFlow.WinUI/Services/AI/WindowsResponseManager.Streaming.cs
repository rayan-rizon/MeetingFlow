using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using uniffi.meeting_flow_core;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    private sealed class StreamAccumulator
    {
        internal StringBuilder Text { get; } = new();
        internal UsageMetadata? Usage;
        internal string? FinishReason;
        internal bool FirstTokenReceived;
        internal bool FinishedCleanly;
        internal bool TimedOut;
        internal bool Degenerate;
        internal int LastHealthCheckLength;

        /// <summary>Characters of <see cref="Text"/> already handed to the UI.</summary>
        internal int PublishedLength;

        /// <summary>
        /// Words of the answer really reached the screen (macOS <c>previewShown</c>): a
        /// non-blank preview was published. Text held back by the preview policy is
        /// not committed to the user.
        /// </summary>
        internal bool PreviewShown;
        internal long LastFlushTimestamp;
    }

    private readonly record struct StreamLineRead(string? Line, bool TimedOut);
    private readonly record struct StreamConsumptionContext(
        StreamReader Reader,
        ProxyRequestOptions Request,
        PrimaryResponseContext Response,
        AdaptiveResponsePolicy Policy,
        DateTime AbortDeadline);
    private readonly record struct StreamConnectionContext(
        HttpResponseMessage Response,
        string SystemPrompt);
    private readonly record struct StreamModel(string Id)
    {
        // Claude Sonnet writes long code answers and pauses longer between
        // chunks; every other model uses the short timeouts (macOS
        // ResponseManager.streamIdleTimeout parity).
        internal bool UsesLongTimeout => Id == AppConfig.ClaudeSonnetModel;

        // First-token (TTFT) budget per model, from the shared core
        // (`first_token_timeout_seconds`): a stalled provider is abandoned for
        // the other one sooner than the generic 6s ceiling.
        internal double FirstTokenTimeoutSeconds =>
            MeetingFlowCoreMethods.FirstTokenTimeoutSeconds(CoreMappings.ParseGeminiModel(Id));

        // macOS streamTimingProfile parity: DeepSeek/GLM 4, GPT-6 Luna/Claude 6.
        internal int MinimumCharactersBeforeIdleTimeout => Id switch
        {
            AppConfig.FallbackGeminiModel or AppConfig.DeepSeekV41FlashModel or AppConfig.Glm53FlashModel => 4,
            _ => 6,
        };
    }
    private readonly record struct StreamPayload(string Value);

    private async Task<ProxyGenerationResult> StreamViaProxyAsync(
        ProxyRequestOptions requestOptions,
        PrimaryResponseContext context,
        AdaptiveResponsePolicy policy)
    {
        await _rateLimiter.ReserveRequestSlotAsync(requestOptions.CancellationToken);

        using var response = await SendProxyRequestAsync(requestOptions);
        RecordSuccessfulStreamConnection(new(response, requestOptions.SystemPrompt));

        using var stream = await response.Content.ReadAsStreamAsync(requestOptions.CancellationToken);
        using var reader = new StreamReader(stream);
        var state = new StreamAccumulator();
        DateTime abortDeadline = DateTime.UtcNow.AddSeconds(
            StreamAbortTimeoutSeconds(new StreamModel(requestOptions.Model)));
        var consumption = new StreamConsumptionContext(
            reader,
            requestOptions,
            context,
            policy,
            abortDeadline);

        try
        {
            while (await ConsumeNextStreamLineAsync(state, consumption))
            {
            }
        }
        catch (Exception ex) when (state.Text.Length > 0 && (ex is HttpRequestException or IOException)
            && !requestOptions.CancellationToken.IsCancellationRequested)
        {
            // macOS AIProxyClient.streamFailureRoute: a failure after text arrived must
            // not switch model (the fallback's words would replace or follow the opening
            // words already on screen, and mobile sync would get both streams). The
            // stream ends unclean and the recovery ladder keeps or trims what was shown.
            AppLogger.AI.Warning($"Stream failed after text arrived; ending it unclean instead of switching model: {ex.Message}");
            state.FinishedCleanly = false;
        }

        FlushRemainingStreamText(state, consumption);

        return new ProxyGenerationResult(
            state.Text.ToString().Trim(),
            state.Usage,
            FinishedCleanly: state.FinishedCleanly,
            TimedOut: state.TimedOut,
            Degenerate: state.Degenerate,
            // Published text is the only text that reached the screen.
            PreviewShown: state.PreviewShown, FinishReason: state.FinishReason);
    }

    private void RecordSuccessfulStreamConnection(StreamConnectionContext context)
    {
        _rateLimiter.RecordSuccess();
        ExtractRateLimitHeaders(context.Response);
        SystemPromptCache.Shared.StoreFromResponseHeaders(
            context.Response.Headers,
            context.SystemPrompt);
    }

    private async Task<bool> ConsumeNextStreamLineAsync(
        StreamAccumulator state,
        StreamConsumptionContext context)
    {
        StreamLineRead read = await ReadStreamLineAsync(
            context.Reader,
            state,
            context.Request,
            context.AbortDeadline);
        if (read.TimedOut)
        {
            state.TimedOut = true;
            AppLogger.AI.Warning($"Response stream timed out after {state.Text.Length} characters");
            return false;
        }
        if (read.Line is null) return false;

        var action = ProcessStreamLine(new StreamPayload(read.Line), state);
        if (action == StreamLineAction.ContinueWaiting) return true;
        state.FirstTokenReceived = true;
        if (action == StreamLineAction.StopStreaming)
        {
            state.FinishedCleanly = string.Equals(
                read.Line,
                "data: [DONE]",
                StringComparison.Ordinal);
            return false;
        }

        if (!CheckStreamHealth(state, context.Response)) return false;

        PublishStreamPreviewIfDisplayable(state, context);
        return true;
    }

    /// <summary>
    /// Hands newly streamed text to the UI only once it is worth showing (macOS
    /// <c>ResponseStreamConsumer.handleToken</c>): throttled to one flush per
    /// 16 ms, and held back while it is an empty-quote artifact, a fragment of a
    /// micro/short reply, or a generic acknowledgement of a long question.
    /// </summary>
    private void PublishStreamPreviewIfDisplayable(StreamAccumulator state, StreamConsumptionContext context)
    {
        if (!AnswerEvidenceIsCurrent(context.Response.ResponseId)) return;
        if (state.Text.Length <= state.PublishedLength) return;

        long now = Stopwatch.GetTimestamp();
        if (state.LastFlushTimestamp != 0 &&
            Stopwatch.GetElapsedTime(state.LastFlushTimestamp, now).TotalMilliseconds < 16)
        {
            return;
        }

        string full = state.Text.ToString();
        string preview = ResponseStreamingPreview.NormalizedStreamingPreviewText(full, context.Policy.Core.requiresCode);
        if (!ResponseStreamingPreview.ShouldDisplayStreamingPreview(
                preview,
                context.Response.Question,
                context.Response.DetectedLanguage,
                context.Policy))
        {
            return;
        }

        PublishPendingStreamText(state, full, preview, now);
    }

    /// <summary>Delivers whatever tokens are still held back when the stream ends.</summary>
    private void FlushRemainingStreamText(StreamAccumulator state, StreamConsumptionContext context)
    {
        if (!AnswerEvidenceIsCurrent(context.Response.ResponseId)) return;
        if (state.Text.Length <= state.PublishedLength) return;

        string full = state.Text.ToString();
        string preview = ResponseStreamingPreview.NormalizedStreamingPreviewText(full, context.Policy.Core.requiresCode);
        bool willAccept = !state.TimedOut && !state.Degenerate &&
            ResponseStreamingPreview.ShouldAcceptCompletedStream(full, state.FinishedCleanly);

        if (willAccept || ResponseStreamingPreview.ShouldDisplayStreamingPreview(
                preview,
                context.Response.Question,
                context.Response.DetectedLanguage,
                context.Policy))
        {
            PublishPendingStreamText(state, full, preview, Stopwatch.GetTimestamp());
        }
    }

    private static void PublishPendingStreamText(StreamAccumulator state, string full, string preview, long timestamp)
    {
        string pending = full[state.PublishedLength..];
        state.PublishedLength = full.Length;
        if (!string.IsNullOrWhiteSpace(preview)) state.PreviewShown = true;
        state.LastFlushTimestamp = timestamp;
        // The overlay shows the normalized full text; the raw delta still feeds
        // mobile sync, as on macOS.
        EventBus.Shared.PublishResponseStreamText(preview);
        EventBus.Shared.PublishResponseToken(pending);
    }

    private async Task<StreamLineRead> ReadStreamLineAsync(
        StreamReader reader,
        StreamAccumulator state,
        ProxyRequestOptions requestOptions,
        DateTime abortDeadline)
    {
        using var readCts = CancellationTokenSource.CreateLinkedTokenSource(
            requestOptions.CancellationToken);
        ArmStreamReadTimeout(
            readCts,
            state,
            new StreamModel(requestOptions.Model),
            abortDeadline);
        try
        {
            return new StreamLineRead(await reader.ReadLineAsync(readCts.Token), TimedOut: false);
        }
        catch (OperationCanceledException) when (!requestOptions.CancellationToken.IsCancellationRequested)
        {
            return new StreamLineRead(null, TimedOut: true);
        }
    }

    private static void ArmStreamReadTimeout(
        CancellationTokenSource readCts,
        StreamAccumulator state,
        StreamModel model,
        DateTime abortDeadline)
    {
        if (!state.FirstTokenReceived)
        {
            readCts.CancelAfter(TimeSpan.FromSeconds(model.FirstTokenTimeoutSeconds));
            return;
        }
        if (!ShouldArmStreamTimeout(state, model)) return;

        TimeSpan remainingAbort = abortDeadline - DateTime.UtcNow;
        TimeSpan idleTimeout = TimeSpan.FromSeconds(StreamIdleTimeoutSeconds(model));
        TimeSpan timeout = remainingAbort <= TimeSpan.Zero
            ? TimeSpan.FromMilliseconds(1)
            : (remainingAbort < idleTimeout ? remainingAbort : idleTimeout);
        readCts.CancelAfter(timeout);
    }

    private static bool CheckStreamHealth(
        StreamAccumulator state,
        PrimaryResponseContext context)
    {
        if (state.Text.Length - state.LastHealthCheckLength <
            AppConfig.StreamHealthCheckIntervalChars)
        {
            return true;
        }

        state.LastHealthCheckLength = state.Text.Length;
        state.Degenerate = ResponseQualityValidator.StreamCheckpoint(
            state.Text.ToString(),
            context.Question,
            context.DetectedLanguage) == StreamHealth.Degenerate;
        if (!state.Degenerate) return true;

        AppLogger.AI.Warning(
            $"Degenerate response stream stopped at {state.Text.Length} characters");
        return false;
    }

    private static bool ShouldArmStreamTimeout(StreamAccumulator state, StreamModel model) =>
        state.Text.Length >= model.MinimumCharactersBeforeIdleTimeout;

    // macOS parity: Sonnet idles 4.0 s and aborts at 25 s, deliberately above
    // the global ceilings, because complete code answers run long.
    private static double StreamIdleTimeoutSeconds(StreamModel model) =>
        model.UsesLongTimeout ? 4.0 : Math.Min(AppConfig.StreamIdleTimeoutSeconds, 2.2);

    private static double StreamAbortTimeoutSeconds(StreamModel model) =>
        model.UsesLongTimeout ? 25.0 : Math.Min(AppConfig.StreamAbortTimeoutSeconds, 10.0);

    private StreamLineAction ProcessStreamLine(StreamPayload payload, StreamAccumulator state)
    {
        if (!payload.Value.StartsWith("data: ", StringComparison.Ordinal))
        {
            return StreamLineAction.ContinueWaiting;
        }

        return ProcessStreamDataLine(new StreamPayload(payload.Value[6..]), state);
    }

    private StreamLineAction ProcessStreamDataLine(StreamPayload payload, StreamAccumulator state)
    {
        if (payload.Value == "[DONE]")
        {
            return StreamLineAction.StopStreaming;
        }

        try
        {
            return AppendParsedStreamChunk(payload, state);
        }
        catch
        {
            return StreamLineAction.ContinueStreaming;
        }
    }

    private StreamLineAction AppendParsedStreamChunk(StreamPayload payload, StreamAccumulator state)
    {
        // Keep SSE JSON parsing delegated to the shared Rust core; transport and token publishing stay native.
        var parsed = MeetingFlowCoreMethods.ParseSseChunk(payload.Value);
        if (parsed is null)
        {
            return StreamLineAction.ContinueStreaming;
        }

        state.FinishReason = parsed.finishReason ?? state.FinishReason;
        if (parsed.usage is { } coreUsage)
        {
            state.Usage = new UsageMetadata(
                coreUsage.promptTokenCount,
                coreUsage.candidatesTokenCount,
                coreUsage.totalTokenCount);
        }

        var tokenText = parsed.text;
        if (string.IsNullOrEmpty(tokenText))
        {
            return StreamLineAction.ContinueStreaming;
        }

        AppendStreamDelta(state.Text, tokenText);
        if (state.Text.Length > AppConfig.MaxStreamedResponseCharacters)
        {
            AppLogger.AI.Warning("Streamed response exceeded max size cap; truncating.");
            return StreamLineAction.StopStreaming;
        }

        // Publishing is decided by PublishStreamPreviewIfDisplayable so held-back
        // text is delivered in order once it is worth showing.
        return StreamLineAction.ContinueStreaming;
    }

    // Provider chunks are arbitrary subword deltas, not whole text blocks.
    // Match GeminiAPIClient PartJoinMode.verbatim; never invent separators.
    internal static string AppendStreamDelta(StringBuilder current, string delta)
    {
        current.Append(delta);
        return delta;
    }
}
