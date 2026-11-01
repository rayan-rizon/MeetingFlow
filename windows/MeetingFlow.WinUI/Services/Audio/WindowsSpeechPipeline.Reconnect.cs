using System;
using System.ComponentModel;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Bringing a live lane back after it fell back to batch. macOS parity:
/// <c>STTService.scheduleStreamingReconnect</c>, <c>handleNetworkStatusChange</c>
/// and <c>resumeLiveCaptionsAfterTopUp</c>. Only lanes that fell back are retried:
/// a lane that is still streaming keeps its socket.
/// </summary>
internal sealed partial class WindowsSpeechPipeline
{
    private readonly FluxReconnectPolicy _fluxReconnect = new();
    private CancellationTokenSource? _fluxReconnectCts;
    private bool _fluxReconnectObserversAttached;

    /// <summary>Called when a lane falls back. Reserves the next retry, if any.</summary>
    private void ScheduleFluxReconnect()
    {
        if (!IsListening || _isStopping) return;
        TimeSpan? delay = _fluxReconnect.Next(
            NetworkMonitor.Shared.IsConnected,
            MeetingCreditStages.CaptionsStoppedForCredits);
        if (delay is not { } wait)
        {
            if (_fluxReconnect.GaveUpFor is { } reason)
                AppLogger.STT.Info($"Live transcription reconnect paused: {reason}");
            return;
        }

        var cts = new CancellationTokenSource();
        Interlocked.Exchange(ref _fluxReconnectCts, cts)?.Cancel();
        bool slow = wait == FluxReconnectPolicy.SlowRetryDelay;
        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(wait, cts.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                return;
            }
            finally
            {
                _fluxReconnect.Release();
            }
            AppLogger.STT.Info($"Reconnecting live transcription ({(slow ? "slow retry" : $"after {wait.TotalSeconds:0.#}s")})");
            await ReconnectFallenBackLanesAsync().ConfigureAwait(false);
        });
    }

    /// <summary>Open a socket for every lane the meeting streams that fell back.</summary>
    private async Task ReconnectFallenBackLanesAsync()
    {
        if (!IsListening || _isStopping || !UsesFlux) return;
        string mode = AppPreferences.Shared.TranscriptionRoutingMode;
        string selected = AppPreferences.Shared.TranscriptionEngine;
        var lanes = SpeechLaneRouting.StreamingLanes(mode, selected, _systemAudioEnabled)
            .Where(lane => _fluxLanes.HasFallenBack(lane))
            .Where(lane => lane != SpeakerLabel.Candidate || SpeakerAttributionPolicy.ShouldTranscribeMicrophone(
                AppPreferences.Shared.TranscribeMicrophone, _systemAudioEnabled))
            .ToArray();
        if (lanes.Length == 0) return;

        string accessToken;
        try
        {
            accessToken = await SupabaseService.Shared.GetAccessTokenAsync().ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            // The lanes are still on batch; the next retry tries the token again.
            AppLogger.STT.Warning($"Live transcription reconnect skipped: {ex.Message}");
            ScheduleFluxReconnect();
            return;
        }

        // The meeting may have stopped while the token was fetched; a socket opened
        // now would bill a lease nobody closes.
        if (!IsListening || _isStopping) return;
        string language = WhisperService.GetCurrentLanguageCode();
        var rejoined = lanes.Where(_fluxLanes.Rejoin).ToArray();
        foreach (var lane in rejoined)
        {
            var engine = FluxFor(lane);
            engine.EventReceived -= FluxHandlerFor(lane);
            engine.EventReceived += FluxHandlerFor(lane);
        }
        // A lane that fails here falls back again, which schedules the next retry.
        await Task.WhenAll(rejoined.Select(lane => ConnectFluxLaneAsync(
            lane,
            accessToken,
            language,
            SpeechLaneRouting.LiveEngine(mode, selected, lane == SpeakerLabel.Interviewer, language)))).ConfigureAwait(false);
    }

    /// <summary>A lane went live: the next drop starts a fresh burst, and with no
    /// lane left on batch the fallback banner comes down.</summary>
    private void NoteFluxLaneRecovered()
    {
        _fluxReconnect.Succeeded();
        if (!_fluxLanes.AnyFallenBack) EventBus.Shared.PublishLiveTranscriptionRestored();
    }

    private void AttachFluxReconnectObservers()
    {
        if (_fluxReconnectObserversAttached) return;
        _fluxReconnectObserversAttached = true;
        NetworkMonitor.Shared.ConnectivityChanged += HandleFluxConnectivityChanged;
        SubscriptionService.Shared.PropertyChanged += HandleFluxSubscriptionChanged;
    }

    private void DetachFluxReconnect()
    {
        if (_fluxReconnectObserversAttached)
        {
            _fluxReconnectObserversAttached = false;
            NetworkMonitor.Shared.ConnectivityChanged -= HandleFluxConnectivityChanged;
            SubscriptionService.Shared.PropertyChanged -= HandleFluxSubscriptionChanged;
        }
        Interlocked.Exchange(ref _fluxReconnectCts, null)?.Cancel();
        _fluxReconnect.Reset();
    }

    /// <summary>Back online: the burst may already be spent, and nothing else restarts it.</summary>
    private void HandleFluxConnectivityChanged(object? sender, bool isConnected)
    {
        if (!isConnected || !_fluxLanes.AnyFallenBack) return;
        if (!_fluxReconnect.Restart(FluxGiveUp.Offline)) return;
        AppLogger.STT.Info("Network back — reconnecting live transcription");
        ScheduleFluxReconnect();
    }

    /// <summary>Credits were added: captions that stopped for lack of them come back.</summary>
    private void HandleFluxSubscriptionChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!_fluxLanes.AnyFallenBack || MeetingCreditStages.CaptionsStoppedForCredits) return;
        if (!_fluxReconnect.Restart(FluxGiveUp.OutOfCredits)) return;
        AppLogger.STT.Info("Credits added — reconnecting live transcription");
        ScheduleFluxReconnect();
    }
}
