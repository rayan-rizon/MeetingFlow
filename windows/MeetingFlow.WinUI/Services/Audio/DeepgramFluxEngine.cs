using System.Buffers;
using System.Net.WebSockets;
using System.Text;
using System.Threading.Channels;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Ordered, bounded live transcription transport for one capture lane.
///
/// The desktop connects only to Meeting Flow's authenticated Supabase relay;
/// the provider credential and metering rules stay on the server. One engine is
/// required per capture source because microphone and loopback audio represent
/// different speakers.
/// </summary>
internal sealed class DeepgramFluxEngine : IAsyncDisposable
{
    private const int SendQueueCapacity = 256;
    private const int ReceiveBufferBytes = 16 * 1024;
    private const int MaximumMessageBytes = 1024 * 1024;
    private static readonly TimeSpan SilenceFrameDuration = TimeSpan.FromMilliseconds(80);
    private static readonly TimeSpan StallThreshold =
        TimeSpan.FromSeconds(AppConfig.AudioChunkDuration * 1.5);

    private readonly FluxAudioLane _lane;
    private readonly object _stateGate = new();
    private ClientWebSocket? _socket;
    private Channel<byte[]>? _sendQueue;
    private CancellationTokenSource? _lifetimeCts;
    private Task? _sendTask;
    private Task? _receiveTask;
    private Task? _silencePumpTask;
    private DateTime _lastRealSendAt = DateTime.MinValue;
    private DateTime _lastAnySendAt = DateTime.MinValue;
    private bool _expectedDisconnect;

    /// <summary>
    /// Credentials captured at connect so a resume can reopen without another
    /// round trip through the caller.
    /// </summary>
    private string _lastLanguageHint = "en";
    private string _engine = "deepgram_flux";

    /// <summary>
    /// Audio captured while suspended, replayed on resume so the first syllable
    /// of the utterance that woke the lane is not lost.
    /// </summary>
    private readonly RecentSampleBuffer _preRoll = new(
        (int)(AppConfig.AudioSampleRate * AppConfig.FluxResumePreRollSeconds));

    internal DeepgramFluxEngine(FluxAudioLane lane) => _lane = lane;

    internal event Action<DeepgramFluxEvent>? EventReceived;

    /// <summary>
    /// True only after the provider's Connected frame arrives. A successful
    /// HTTP upgrade proves the relay is reachable, not that the upstream Flux
    /// socket accepted its configuration.
    /// </summary>
    internal bool IsConnected { get; private set; }

    /// <summary>
    /// True while this lane is deliberately closed to stop the meter during
    /// silence. Distinct from "disconnected", which means something failed —
    /// the caller must not treat a suspension as a reason to fall back to the
    /// batch engine.
    /// </summary>
    internal bool IsSuspended { get; private set; }

    internal static int RecommendedFrameSampleCount =>
        (int)(AppConfig.AudioSampleRate * SilenceFrameDuration.TotalSeconds);

    /// <summary>
    /// Soniox rides the same relay and socket: the relay translates its tokens
    /// into Flux TurnInfo frames, so only the <c>engine</c> parameter differs.
    /// </summary>
    internal static Uri RelayUri(FluxAudioLane lane, string languageHint, string engine = "deepgram_flux")
    {
        var builder = new UriBuilder(SupabaseService.FluxRelayUrl)
        {
            Scheme = Uri.UriSchemeWss,
            Port = -1,
            Query = $"lane={Uri.EscapeDataString(lane.ToWireValue())}" +
                    $"&language={Uri.EscapeDataString(DeepgramFluxProtocol.NormalizeLanguage(languageHint))}" +
                    (string.Equals(engine, "soniox", StringComparison.OrdinalIgnoreCase) ? "&engine=soniox" : "") +
                    // Same region as the database (auth + lease run before accept).
                    $"&forceFunctionRegion={SupabaseService.DatabaseRegion}"
        };
        return builder.Uri;
    }

    internal static string ModelFor(string languageHint) =>
        DeepgramFluxProtocol.NormalizeLanguage(languageHint) == "en"
            ? "flux-general-en"
            : "flux-general-multi";

    internal Task ConnectAsync(
        string accessToken,
        string languageHint,
        CancellationToken cancellationToken = default, string? engine = null)
    {
        _engine = engine ?? AppPreferences.Shared.TranscriptionEngine;
        return ConnectAsync(accessToken, languageHint, preservePreRoll: false, cancellationToken);
    }

    private async Task ConnectAsync(
        string accessToken,
        string languageHint,
        bool preservePreRoll,
        CancellationToken cancellationToken)
    {
        // A resume keeps the ring: it is mid-meeting and that audio is the
        // speech that woke the lane. Any other connect crosses a meeting
        // boundary, where retained audio belongs to a call that is over.
        await DisconnectAsync(clearPreRoll: !preservePreRoll).ConfigureAwait(false);

        var socket = new ClientWebSocket();
        socket.Options.SetRequestHeader("Authorization", $"Bearer {accessToken}");
        socket.Options.SetRequestHeader(DeviceIdentity.HeaderName, DeviceIdentity.Identifier);
        socket.Options.SetRequestHeader("apikey", SupabaseService.GetAnonKeyValue());
        socket.Options.KeepAliveInterval = TimeSpan.FromSeconds(20);

        var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        var queue = Channel.CreateBounded<byte[]>(new BoundedChannelOptions(SendQueueCapacity)
        {
            SingleReader = true,
            SingleWriter = false,
            FullMode = BoundedChannelFullMode.DropOldest,
            AllowSynchronousContinuations = false
        });

        lock (_stateGate)
        {
            _socket = socket;
            _sendQueue = queue;
            _lifetimeCts = lifetime;
            _expectedDisconnect = false;
            _lastRealSendAt = DateTime.UtcNow;
            _lastAnySendAt = _lastRealSendAt;
            _lastLanguageHint = languageHint;
            IsConnected = false;
            IsSuspended = false;
        }

        try
        {
            await socket.ConnectAsync(RelayUri(_lane, languageHint, _engine), lifetime.Token)
                .ConfigureAwait(false);
            _sendTask = SendLoopAsync(socket, queue.Reader, lifetime.Token);
            _receiveTask = ReceiveLoopAsync(socket, lifetime.Token);
            _silencePumpTask = SilencePumpAsync(lifetime.Token);
            AppLogger.STT.Info($"Flux relay upgraded ({_lane.ToWireValue()}, {DeepgramFluxProtocol.NormalizeLanguage(languageHint)}); awaiting provider readiness");
        }
        catch
        {
            await DisconnectAsync(clearPreRoll: !preservePreRoll).ConfigureAwait(false);
            throw;
        }
    }

    /// <summary>
    /// Queues one 16 kHz mono float block as ordered 80 ms PCM16 frames.
    /// The bounded single-reader channel prevents concurrent ClientWebSocket
    /// sends and avoids an unbounded audio backlog during a network stall.
    /// </summary>
    internal void Send(ReadOnlySpan<float> samples)
    {
        if (samples.IsEmpty) return;

        Channel<byte[]>? queue;
        lock (_stateGate)
        {
            queue = _sendQueue;
            if (queue is null)
            {
                // Suspended (or mid-reconnect): hold the newest audio so the
                // resume can replay it. The ring is bounded, so a lane that
                // stays quiet for an hour costs the same memory as one quiet
                // for a second.
                _preRoll.Append(samples);
                return;
            }
            _lastRealSendAt = DateTime.UtcNow;
            _lastAnySendAt = _lastRealSendAt;
        }

        int samplesPerFrame = RecommendedFrameSampleCount;
        for (int start = 0; start < samples.Length; start += samplesPerFrame)
        {
            int count = Math.Min(samplesPerFrame, samples.Length - start);
            var pcm = new byte[count * sizeof(short)];
            for (int index = 0; index < count; index++)
            {
                float clamped = Math.Clamp(samples[start + index], -1f, 1f);
                short value = (short)(clamped * short.MaxValue);
                pcm[index * 2] = (byte)(value & 0xff);
                pcm[(index * 2) + 1] = (byte)((value >> 8) & 0xff);
            }
            queue.Writer.TryWrite(pcm);
        }
    }

    /// <summary>
    /// Close this lane's socket to stop the provider meter while nobody is
    /// speaking into it.
    ///
    /// This is not a disconnect: no Disconnected event is emitted, because the
    /// caller must not treat it as a failure and fall back to the batch engine.
    /// Audio keeps arriving and keeps filling the pre-roll ring.
    /// </summary>
    internal async Task SuspendAsync()
    {
        lock (_stateGate)
        {
            if (IsSuspended) return;
        }

        // Keep the ring: chunks landing during this teardown belong to the
        // meeting that is still running, not to a finished one.
        await DisconnectAsync(clearPreRoll: false).ConfigureAwait(false);
        lock (_stateGate)
        {
            IsSuspended = true;
        }
        AppLogger.STT.Info(
            $"Flux lane suspended ({_lane.ToWireValue()}) — idle, meter stopped");
    }

    /// <summary>
    /// Reopen a suspended lane and replay whatever the pre-roll caught.
    ///
    /// The relay can answer 409 when a resume outruns its own lease
    /// finalization — the socket closed locally, but the server has not yet
    /// committed the finalize. Retrying briefly is correct: audio is still
    /// accumulating in the ring, so nothing is lost while we wait.
    /// </summary>
    internal async Task ResumeAsync(
        string accessToken,
        CancellationToken cancellationToken = default)
    {
        lock (_stateGate)
        {
            if (!IsSuspended) return;
        }

        string languageHint;
        lock (_stateGate)
        {
            languageHint = _lastLanguageHint;
        }

        for (int attempt = 1; ; attempt++)
        {
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                await ConnectAsync(accessToken, languageHint, preservePreRoll: true, cancellationToken)
                    .ConfigureAwait(false);

                // Everything captured while the lane was closed, replayed
                // before the lane carries anything new. Chunks arriving during
                // the handshake itself queue directly (ConnectAsync publishes
                // the send queue before awaiting the upgrade), so a resume that
                // races live speech can interleave one frame boundary — the
                // same window macOS has, and it falls inside the 1.5 s of
                // pre-onset silence the ring exists to cover.
                float[] buffered = _preRoll.Drain();
                if (buffered.Length > 0)
                {
                    Send(buffered);
                }
                AppLogger.STT.Info(
                    $"Flux lane resumed ({_lane.ToWireValue()}), replayed {buffered.Length} samples");
                return;
            }
            catch (Exception) when (attempt < AppConfig.FluxResumeMaxAttempts)
            {
                await Task.Delay(
                    TimeSpan.FromSeconds(AppConfig.FluxResumeRetryDelaySeconds),
                    cancellationToken).ConfigureAwait(false);
            }
            catch
            {
                lock (_stateGate)
                {
                    IsSuspended = true;
                }
                throw;
            }
        }
    }

    internal Task DisconnectAsync() => DisconnectAsync(clearPreRoll: true);

    private async Task DisconnectAsync(bool clearPreRoll)
    {
        ClientWebSocket? socket;
        CancellationTokenSource? lifetime;
        Task? sendTask;
        Task? silenceTask;
        Channel<byte[]>? queue;

        lock (_stateGate)
        {
            socket = _socket;
            lifetime = _lifetimeCts;
            sendTask = _sendTask;
            silenceTask = _silencePumpTask;
            queue = _sendQueue;
            _expectedDisconnect = true;
            _socket = null;
            _lifetimeCts = null;
            _sendTask = null;
            _receiveTask = null;
            _silencePumpTask = null;
            _sendQueue = null;
            IsConnected = false;
            // A real teardown ends any suspension: the next ConnectAsync starts
            // a fresh lease, so retained pre-roll audio belongs to a meeting
            // that is over and must not be replayed into the new one.
            IsSuspended = false;
        }

        if (clearPreRoll)
        {
            _preRoll.Clear();
        }
        queue?.Writer.TryComplete();
        lifetime?.Cancel();

        if (socket is not null)
        {
            try
            {
                if (socket.State is WebSocketState.Open or WebSocketState.CloseReceived)
                {
                    await socket.CloseOutputAsync(
                        WebSocketCloseStatus.NormalClosure,
                        "Meeting ended",
                        CancellationToken.None).ConfigureAwait(false);
                }
            }
            catch (WebSocketException)
            {
                socket.Abort();
            }
        }

        // Do not await the receive loop here. A provider disconnect is reported
        // synchronously from that loop, and its handler tears both lanes down.
        // Awaiting the loop from that callback deadlocks the fallback forever.
        // Cancellation plus disposing the socket below makes the receive task
        // exit promptly without holding up the lane handoff.
        Task[] tasks = new Task?[] { sendTask, silenceTask }
            .Where(task => task is not null)
            .Cast<Task>()
            .ToArray();
        if (tasks.Length > 0)
        {
            try
            {
                await Task.WhenAll(tasks).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
            }
            catch (WebSocketException)
            {
            }
        }

        socket?.Dispose();
        lifetime?.Dispose();
    }

    private static async Task SendLoopAsync(
        ClientWebSocket socket,
        ChannelReader<byte[]> reader,
        CancellationToken cancellationToken)
    {
        await foreach (byte[] frame in reader.ReadAllAsync(cancellationToken).ConfigureAwait(false))
        {
            if (socket.State != WebSocketState.Open)
            {
                return;
            }
            await socket.SendAsync(
                new ArraySegment<byte>(frame),
                WebSocketMessageType.Binary,
                endOfMessage: true,
                cancellationToken).ConfigureAwait(false);
        }
    }

    private async Task ReceiveLoopAsync(ClientWebSocket socket, CancellationToken cancellationToken)
    {
        byte[] buffer = ArrayPool<byte>.Shared.Rent(ReceiveBufferBytes);
        try
        {
            while (!cancellationToken.IsCancellationRequested && socket.State == WebSocketState.Open)
            {
                string? json = await ReceiveMessageAsync(socket, buffer, cancellationToken)
                    .ConfigureAwait(false);
                if (json is null) return;
                PublishProviderEvent(json);
            }
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            HandleDisconnected(ex.Message);
        }
        finally
        {
            ArrayPool<byte>.Shared.Return(buffer);
        }
    }

    private async Task<string?> ReceiveMessageAsync(
        ClientWebSocket socket,
        byte[] buffer,
        CancellationToken cancellationToken)
    {
        using var message = new MemoryStream();
        while (true)
        {
            WebSocketReceiveResult result = await socket.ReceiveAsync(
                new ArraySegment<byte>(buffer),
                cancellationToken).ConfigureAwait(false);
            if (result.MessageType == WebSocketMessageType.Close)
            {
                HandleDisconnected(result.CloseStatusDescription ?? "Flux relay closed the socket");
                return null;
            }
            if (message.Length + result.Count > MaximumMessageBytes)
            {
                throw new InvalidDataException("Flux relay message exceeded the safety limit.");
            }
            message.Write(buffer, 0, result.Count);
            if (result.EndOfMessage)
            {
                return Encoding.UTF8.GetString(message.GetBuffer(), 0, (int)message.Length);
            }
        }
    }

    private void PublishProviderEvent(string json)
    {
        DeepgramFluxEvent? fluxEvent = DeepgramFluxProtocol.Parse(json);
        if (fluxEvent is null) return;
        if (fluxEvent.Type == DeepgramFluxEventType.Connected) IsConnected = true;
        EventReceived?.Invoke(fluxEvent);
    }

    private async Task SilencePumpAsync(CancellationToken cancellationToken)
    {
        using var timer = new PeriodicTimer(SilenceFrameDuration / 2);
        while (await timer.WaitForNextTickAsync(cancellationToken).ConfigureAwait(false))
        {
            Channel<byte[]>? queue;
            lock (_stateGate)
            {
                DateTime now = DateTime.UtcNow;
                queue = _sendQueue;
                if (queue is null) continue;
                if (!ShouldQueueSilenceFrame(now)) continue;
                _lastAnySendAt = now;
            }
            queue.Writer.TryWrite(new byte[RecommendedFrameSampleCount * sizeof(short)]);
        }
    }

    private bool ShouldQueueSilenceFrame(DateTime now)
    {
        if (now - _lastRealSendAt < StallThreshold) return false;
        return now - _lastAnySendAt >= SilenceFrameDuration;
    }

    private void HandleDisconnected(string reason)
    {
        bool shouldPublish;
        lock (_stateGate)
        {
            shouldPublish = !_expectedDisconnect;
            IsConnected = false;
        }
        if (shouldPublish)
        {
            AppLogger.STT.Warning($"Flux socket lost ({_lane.ToWireValue()}): {reason}");
            EventReceived?.Invoke(new DeepgramFluxEvent(
                DeepgramFluxEventType.Disconnected,
                Reason: reason));
        }
    }

    public ValueTask DisposeAsync() => new(DisconnectAsync());
}

internal enum DeepgramFluxEventType
{
    Connected,
    Disconnected,
    TurnStarted,
    Draft,
    EagerEnd,
    TurnResumed,
    TurnEnded
}

internal sealed record DeepgramFluxEvent(
    DeepgramFluxEventType Type,
    string Text = "",
    float Confidence = 0.95f,
    string Reason = "");
