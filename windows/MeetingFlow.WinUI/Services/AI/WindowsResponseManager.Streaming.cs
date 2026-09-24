using System;
using System.Collections.Generic;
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
        internal bool FirstTokenReceived;
        internal bool FinishedCleanly;
        internal bool TimedOut;
        internal bool Degenerate;
        internal int LastHealthCheckLength;
    }

    private readonly record struct StreamLineRead(string? Line, bool TimedOut);
    private readonly record struct StreamConsumptionContext(
        StreamReader Reader,
        ProxyRequestOptions Request,
        PrimaryResponseContext Response,
        DateTime AbortDeadline);
    private readonly record struct StreamConnectionContext(
        HttpResponseMessage Response,
        string SystemPrompt);
    private readonly record struct StreamModel(string Id)
    {
        // No reasoning-tier model remains; both answer models use the short
        // timeouts (macOS ResponseManager.streamIdleTimeout parity).
        internal bool UsesLongTimeout => false;

        // macOS streamTimingProfile parity: DeepSeek 4, GPT-6 Luna 6.
        internal int MinimumCharactersBeforeIdleTimeout => Id switch
        {
            AppConfig.FallbackGeminiModel => 4,
            _ => 6,
        };
    }
    private readonly record struct StreamPayload(string Value);
    internal readonly record struct TokenBoundary(char Previous, char Next);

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
            abortDeadline);

        while (await ConsumeNextStreamLineAsync(state, consumption))
        {
        }

        return new ProxyGenerationResult(
            state.Text.ToString().Trim(),
            state.Usage,
            FinishedCleanly: state.FinishedCleanly,
            TimedOut: state.TimedOut,
            Degenerate: state.Degenerate);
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

        var action = ProcessStreamLine(new StreamPayload(read.Line), state.Text, ref state.Usage);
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

        return CheckStreamHealth(state, context.Response);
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
            readCts.CancelAfter(TimeSpan.FromSeconds(AppConfig.SseFirstTokenTimeoutSeconds));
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

    private static double StreamIdleTimeoutSeconds(StreamModel model) =>
        model.UsesLongTimeout
            ? Math.Min(Math.Max(AppConfig.StreamIdleTimeoutSeconds, 3.2), 4.2)
            : Math.Min(AppConfig.StreamIdleTimeoutSeconds, 2.2);

    private static double StreamAbortTimeoutSeconds(StreamModel model) =>
        model.UsesLongTimeout
            ? Math.Min(Math.Max(AppConfig.StreamAbortTimeoutSeconds, 12.0), 14.0)
            : Math.Min(AppConfig.StreamAbortTimeoutSeconds, 10.0);

    private StreamLineAction ProcessStreamLine(StreamPayload payload, StringBuilder streamBuilder, ref UsageMetadata? usage)
    {
        if (!payload.Value.StartsWith("data: ", StringComparison.Ordinal))
        {
            return StreamLineAction.ContinueWaiting;
        }

        return ProcessStreamDataLine(new StreamPayload(payload.Value[6..]), streamBuilder, ref usage);
    }

    private StreamLineAction ProcessStreamDataLine(StreamPayload payload, StringBuilder streamBuilder, ref UsageMetadata? usage)
    {
        if (payload.Value == "[DONE]")
        {
            return StreamLineAction.StopStreaming;
        }

        try
        {
            return AppendParsedStreamChunk(payload, streamBuilder, ref usage);
        }
        catch
        {
            return StreamLineAction.ContinueStreaming;
        }
    }

    private StreamLineAction AppendParsedStreamChunk(StreamPayload payload, StringBuilder streamBuilder, ref UsageMetadata? usage)
    {
        // Keep SSE JSON parsing delegated to the shared Rust core; transport and token publishing stay native.
        var parsed = MeetingFlowCoreMethods.ParseSseChunk(payload.Value);
        if (parsed is null)
        {
            return StreamLineAction.ContinueStreaming;
        }

        if (parsed.usage is { } coreUsage)
        {
            usage = new UsageMetadata(
                coreUsage.promptTokenCount,
                coreUsage.candidatesTokenCount,
                coreUsage.totalTokenCount);
        }

        var tokenText = parsed.text;
        if (string.IsNullOrEmpty(tokenText))
        {
            return StreamLineAction.ContinueStreaming;
        }

        string displayedToken = tokenText;
        if (ShouldPrependTokenBoundary(streamBuilder, new StreamPayload(tokenText)))
        {
            streamBuilder.Append(' ');
            displayedToken = " " + tokenText;
        }
        streamBuilder.Append(tokenText);
        if (streamBuilder.Length > AppConfig.MaxStreamedResponseCharacters)
        {
            AppLogger.AI.Warning("Streamed response exceeded max size cap; truncating.");
            return StreamLineAction.StopStreaming;
        }

        EventBus.Shared.PublishResponseToken(displayedToken);
        return StreamLineAction.ContinueStreaming;
    }

    private static bool ShouldPrependTokenBoundary(StringBuilder current, StreamPayload token)
    {
        if (current.Length == 0) return false;
        if (token.Value.Length == 0) return false;
        return ShouldInsertTokenBoundarySpace(new TokenBoundary(current[^1], token.Value[0]));
    }

    internal static bool ShouldInsertTokenBoundarySpace(TokenBoundary boundary)
    {
        if (char.IsWhiteSpace(boundary.Previous) || char.IsWhiteSpace(boundary.Next))
        {
            return false;
        }
        if (char.IsLetterOrDigit(boundary.Previous) && char.IsLetterOrDigit(boundary.Next))
        {
            return true;
        }
        bool isClosingBrace = boundary.Previous is ')' or ']' or '}' or '"';
        return char.IsPunctuation(boundary.Previous) &&
            !isClosingBrace &&
            char.IsLetterOrDigit(boundary.Next);
    }

}
