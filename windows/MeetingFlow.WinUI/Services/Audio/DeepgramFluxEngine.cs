using System.Buffers;
using System.Net.WebSockets;
using System.Text;
using System.Threading.Channels;
using CoreStreamingGapLedger = uniffi.meeting_flow_core.StreamingGapLedger;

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
    // ~41s of 80ms frames: room for a resume backlog (capped at 30s below) to be
    // flushed in one go without DropOldest discarding its opening.
    private const int SendQueueCapacity = 512;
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
    private readonly NovaTranscriptAssembler _novaTranscript = new();

    /// <summary>
    /// Audio sent on the live socket since the provider last committed a turn,
    /// for recovery when the socket dies (see <see cref="TakeUncommittedSpeech"/>),
    /// and how much speech has gone out with nothing coming back. The shared
    /// core's ledger locks internally. Mirrors macOS StreamingGapRecorder.
    /// </summary>
    private readonly CoreStreamingGapLedger _sent = new(
        (uint)AppConfig.AudioSampleRate,
        AppConfig.StreamingGapRecoverySeconds,
        AppConfig.VadThreshold);

    /// <summary>
    /// Credentials captured at connect so a resume can reopen without another
    /// round trip through the caller.
    /// </summary>
    private string _lastLanguageHint = "en";
    private string _engine = "deepgram_flux";
    internal bool PreservesConversationContext => _engine == "soniox";
    private bool? _diarizeSpeakers;

    /// <summary>
    /// Audio captured while suspended, replayed on resume so the first syllable
    /// of the utterance that woke the lane is not lost.
    /// </summary>
    private readonly RecentSampleBuffer _preRoll = new(
        (int)(AppConfig.AudioSampleRate * AppConfig.FluxResumePreRollSeconds));

    /// <summary>
    /// Audio held while a resume waits for the relay to accept the socket; null when
    /// no resume is in flight. Flushed ahead of newer chunks under
    /// <see cref="_stateGate"/>, so a chunk can never overtake it.
    /// </summary>
    private List<float>? _backlog;
    /// <summary>Relay admission has been measured at 20s; past this a resume is stale
    /// anyway, and the relay would reject a larger burst.</summary>
    private static readonly int BacklogCapacity = AppConfig.AudioSampleRate * 30;

    /// <summary>Bumped by every connect, disconnect and suspend, so a resume that was
    /// waiting on the relay can tell its lane was closed under it.</summary>
    private int _connectionGeneration;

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
    internal static Uri RelayUri(
        FluxAudioLane lane,
        string languageHint,
        string engine = "deepgram_flux",
        IReadOnlyList<string>? keyterms = null,
        bool? diarizeSpeakers = null)
    {
        // Vocabulary hints (SttVocabulary), Soniox and AssemblyAI Pro lanes only: Deepgram bills them
        // as a paid add-on, so its lanes use the free on-device correction
        // instead. EscapeDataString encodes '+', which the relay's
        // URLSearchParams would otherwise read as a space ("C++").
        string terms = engine is not ("soniox" or "assemblyai") ? string.Empty : string.Concat((keyterms ?? SttVocabulary.Current)
            .Take(SttVocabulary.MaxProviderTerms)
            .Select(term => $"&keyterm={Uri.EscapeDataString(term)}"));
        var builder = new UriBuilder(SupabaseService.FluxRelayUrl)
        {
            Scheme = Uri.UriSchemeWss,
            Port = -1,
            Query = $"lane={Uri.EscapeDataString(lane.ToWireValue())}" +
                    $"&language={Uri.EscapeDataString(DeepgramFluxProtocol.NormalizeLanguage(languageHint))}" +
                    DeepgramFluxProtocol.EngineQuery(engine, diarizeSpeakers ?? lane == FluxAudioLane.SystemAudio) +
                    terms +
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
        CancellationToken cancellationToken = default, string? engine = null, bool? diarizeSpeakers = null)
    {
        _engine = engine ?? AppPreferences.Shared.TranscriptionEngine;
        _diarizeSpeakers = diarizeSpeakers;
        lock (_stateGate) _connectionGeneration++;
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

        // A new socket starts a new account of what the provider has transcribed.
        _sent.Clear();
        lock (_stateGate)
        {
            _novaTranscript.Reset();
            _socket = socket;
            // The send queue is published only once the relay has upgraded: audio
            // that arrives meanwhile is held (backlog or ring), never queued onto
            // a socket the relay may still refuse.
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
            // The relay runs auth, the free-tier check and the lease before it
            // accepts, so a completed upgrade is the proof of admission and a
            // refused one throws here.
            using (var handshake = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token))
            {
                handshake.CancelAfter(TimeSpan.FromSeconds(AppConfig.FluxResumeHandshakeTimeoutSeconds));
                await socket.ConnectAsync(RelayUri(_lane, languageHint, _engine, diarizeSpeakers: _diarizeSpeakers), handshake.Token)
                    .ConfigureAwait(false);
            }
            int flushed;
            lock (_stateGate)
            {
                if (!ReferenceEquals(_socket, socket))
                {
                    throw new OperationCanceledException("Flux lane closed during the relay handshake");
                }
                _sendQueue = queue;
                float[] pending = _backlog?.ToArray() ?? [];
                _backlog = null;
                _lastRealSendAt = DateTime.UtcNow;
                _lastAnySendAt = _lastRealSendAt;
                EnqueueFrames(pending, queue);
                if (pending.Length > 0) _sent.Record([.. pending]);
                flushed = pending.Length;
            }
            if (flushed > 0)
            {
                AppLogger.STT.Info($"Flux lane ({_lane.ToWireValue()}) flushed {flushed} held samples after relay admission");
            }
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

        lock (_stateGate)
        {
            var queue = _sendQueue;
            if (queue is null)
            {
                if (_backlog is not null)
                {
                    // Resuming: hold all of it until the relay accepts.
                    _backlog.AddRange(samples);
                    int overflow = _backlog.Count - BacklogCapacity;
                    if (overflow > 0) _backlog.RemoveRange(0, overflow);
                    return;
                }
                // Suspended: hold the newest audio so the resume can replay it.
                // The ring is bounded, so a lane that stays quiet for an hour
                // costs the same memory as one quiet for a second.
                _preRoll.Append(samples);
                return;
            }
            _lastRealSendAt = DateTime.UtcNow;
            _lastAnySendAt = _lastRealSendAt;
            // Inside the lock, so these frames can never land ahead of a backlog
            // being flushed by a resume.
            EnqueueFrames(samples, queue);
        }
        _sent.Record([.. samples]);
    }

    /// <summary>
    /// Speech this lane sent that the provider never committed, trimmed to the
    /// speech; empty when there is none. Read it when the lane is lost, before
    /// the lane is disconnected.
    /// </summary>
    internal float[] TakeUncommittedSpeech() => [.. _sent.TakeUncommittedSpeech()];

    private static void EnqueueFrames(ReadOnlySpan<float> samples, Channel<byte[]> queue)
    {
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

        lock (_stateGate) _connectionGeneration++;
        // Keep the ring: chunks landing during this teardown belong to the
        // meeting that is still running, not to a finished one.
        await DisconnectAsync(clearPreRoll: false).ConfigureAwait(false);
        lock (_stateGate)
        {
            IsSuspended = true;
        }
        // A suspended lane was idle; a resume starts a new account.
        _sent.Clear();
        AppLogger.STT.Info(
            $"Flux lane suspended ({_lane.ToWireValue()}) — idle, meter stopped");
    }

    /// <summary>
    /// Reopen a suspended lane and replay everything said since it woke.
    ///
    /// Returns only once the relay has accepted the socket. Its admission (auth,
    /// free-tier check, lease) usually takes about a second but has been measured
    /// at 5-20s when the database stalls. The old resume published the send queue
    /// before the upgrade and replayed the ring after it, so chunks spoken during
    /// the handshake went out ahead of the onset that woke the lane, and a refused
    /// upgrade (409 while the closed socket's lease was still active) exhausted
    /// four 0.3s retries and dropped the lane to batch. Audio is now held in a
    /// backlog, flushed ahead of newer chunks once the relay accepts, and refusals
    /// back off linearly across the relay's ~10s one-stream guard. Mirrors macOS
    /// DeepgramFluxEngine.resume. Throws <see cref="OperationCanceledException"/>
    /// when the lane was closed or suspended while waiting.
    /// </summary>
    internal async Task ResumeAsync(
        string accessToken,
        CancellationToken cancellationToken = default)
    {
        string languageHint;
        int generation;
        lock (_stateGate)
        {
            if (!IsSuspended) return;
            languageHint = _lastLanguageHint;
            generation = _connectionGeneration;
            _backlog = [.. RecentSampleBuffer.ResumeAudio(_preRoll.Drain())];
        }
        var startedAt = DateTime.UtcNow;

        for (int attempt = 1; ; attempt++)
        {
            try
            {
                cancellationToken.ThrowIfCancellationRequested();
                await ConnectAsync(accessToken, languageHint, preservePreRoll: true, cancellationToken)
                    .ConfigureAwait(false);
                bool superseded;
                lock (_stateGate) superseded = generation != _connectionGeneration;
                if (superseded)
                {
                    // Disconnected or suspended while the relay admitted us: this
                    // socket is not wanted.
                    await DisconnectAsync(clearPreRoll: false).ConfigureAwait(false);
                    throw new OperationCanceledException("Flux lane closed while resuming");
                }
                AppLogger.STT.Info(
                    $"Flux lane resumed ({_lane.ToWireValue()}), relay accepted in " +
                    $"{(DateTime.UtcNow - startedAt).TotalMilliseconds:F0} ms (attempt {attempt})");
                return;
            }
            catch (Exception ex)
            {
                bool superseded;
                lock (_stateGate) superseded = generation != _connectionGeneration;
                if (superseded || cancellationToken.IsCancellationRequested)
                {
                    throw new OperationCanceledException("Flux lane closed while resuming", ex);
                }
                if (attempt >= AppConfig.FluxResumeMaxAttempts)
                {
                    lock (_stateGate)
                    {
                        _backlog = null;
                        IsSuspended = true;
                    }
                    throw;
                }
                AppLogger.STT.Warning(
                    $"Flux lane resume attempt {attempt} refused ({_lane.ToWireValue()}): {ex.Message} — retrying");
                // Usually the relay's one-stream guard: the lease of the socket
                // just closed is not finalized yet. Audio keeps accumulating in
                // the backlog meanwhile.
                await Task.Delay(
                    TimeSpan.FromSeconds(AppConfig.FluxResumeRetryDelaySeconds * attempt),
                    CancellationToken.None).ConfigureAwait(false);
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
            // A real teardown: a resume waiting on the relay now belongs to nobody.
            lock (_stateGate)
            {
                _connectionGeneration++;
                _backlog = null;
            }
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
                // Any frame proves the socket is alive.
                _sent.MarkReply();
                cancellationToken.ThrowIfCancellationRequested();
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
        DeepgramFluxEvent? fluxEvent;
        lock (_stateGate) fluxEvent = _engine == "nova_3" ? _novaTranscript.Parse(json) : DeepgramFluxProtocol.Parse(json);
        if (fluxEvent is null) return;
        if (fluxEvent.Type == DeepgramFluxEventType.Connected) IsConnected = true;
        switch (fluxEvent.Type)
        {
            // The provider has now transcribed everything sent before it.
            case DeepgramFluxEventType.TurnEnded:
                _sent.MarkCommitted();
                break;
            // A turn it has opened but not ended: its audio is not yet judged.
            case DeepgramFluxEventType.TurnStarted:
            case DeepgramFluxEventType.Draft:
            case DeepgramFluxEventType.EagerEnd:
            case DeepgramFluxEventType.TurnResumed:
                _sent.MarkTurnOpen();
                break;
        }
        EventReceived?.Invoke(fluxEvent);
    }

    private async Task SilencePumpAsync(CancellationToken cancellationToken)
    {
        using var timer = new PeriodicTimer(SilenceFrameDuration / 2);
        while (await timer.WaitForNextTickAsync(cancellationToken).ConfigureAwait(false))
        {
            AbortIfRepliesStalled();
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

    /// <summary>
    /// An open socket that takes speech and answers nothing is dead. Aborting it
    /// sends the lane down the normal disconnect path — the caller recovers the
    /// open turn and falls back — instead of waiting for the socket to time out
    /// with the question unheard. Mirrors macOS closeIfRepliesStalled.
    /// </summary>
    private void AbortIfRepliesStalled()
    {
        double silentFor = _sent.SpeechSecondsWithoutReply();
        if (silentFor < AppConfig.StreamingReplyStallSpeechSeconds) return;
        ClientWebSocket? socket;
        lock (_stateGate) socket = _socket;
        if (socket is null) return;
        // Reset first so the next tick cannot abort it twice.
        _sent.MarkReply();
        _sent.MarkStalled();
        AppLogger.STT.Error($"Flux lane ({_lane.ToWireValue()}) sent {silentFor:F0}s of speech with no reply — closing");
        socket.Abort();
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
