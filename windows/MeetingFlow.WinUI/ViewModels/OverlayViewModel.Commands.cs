using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Windows.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.ViewModels;

public sealed partial class OverlayViewModel
{

    private void ToggleOverlayExpanded()
    {
        if (IsExpanded)
        {
            IsExpanded = false;
            return;
        }

        IsExpanded = true;
    }

    private void ToggleBarMinimized()
    {
        if (!IsBarMinimized)
        {
            // macOS: minimizing collapses everything (a tiny pill with a wide, mostly empty panel under it
            // looked broken) and remembers that the transcript was open.
            if (IsExpanded)
            {
                _transcriptHiddenByMinimize = true;
                IsExpanded = false;
            }
            IsBarMinimized = true;
            return;
        }

        // Expanding the pill brings the transcript back if minimizing is what hid it. Expanding clears the
        // minimized state itself, so the bar, the pill and the panel morph as one surface.
        if (_transcriptHiddenByMinimize)
        {
            _transcriptHiddenByMinimize = false;
            IsExpanded = true;
            return;
        }
        IsBarMinimized = false;
    }

    /// <summary>
    /// An automatic reveal (a meeting starting, a report arriving). A minimized overlay stays a pill until the
    /// user expands it (macOS setTranscriptVisible while isBarMinimized): the reveal is remembered, not shown.
    /// </summary>
    public void RevealTranscriptAutomatically()
    {
        if (_isBarMinimized)
        {
            _transcriptHiddenByMinimize = true;
            return;
        }
        IsExpanded = true;
    }

    // ── Command Handlers ─────────────────────────────────────

    private void ToggleListening()
    {
        // macOS parity: the Start/Stop button drives the real capture pipeline.
        // Require auth first (mirrors ControlBarView.toggleMeeting → showAuthGate).
        if (!IsAuthenticated)
        {
            EventBus.Shared.PublishOpenAuthRequested();
            return;
        }

        if (_isMeetingTransitioning)
        {
            return;
        }

        // Ask the App composition root (which owns the MeetingSessionService) to
        // start/stop capture. IsListening is then driven by the SessionEvent
        // (Started/Stopped) in HandleSessionEvent, keeping UI and pipeline in sync.
        var shouldStart = !IsListening;
        // A stray click must not end the interview: the first press only arms.
        if (!shouldStart && !ConfirmStop(StopPointerSettle)) return;
        BeginMeetingToggle(shouldStart);
    }

    private void RequestClearHistory()
    {
        if (IsListening)
        {
            ShowNewSessionConfirm = true;
            return;
        }
        PerformClearWithUndo();
    }

    private void ConfirmNewSession()
    {
        ShowNewSessionConfirm = false;
        PerformClearWithUndo();
    }

    private void PerformClearWithUndo()
    {
        _undoSnapshot = (
            items: [.. TranscriptItems],
            responses: [.. _answers.Snapshot()],
            question: _streamingQuestion
        );
        _undoQuestionsAnswered = _questionsAnswered;
        _restoreSession = ClearSessionWithUndo?.Invoke();
        ClearHistory();
        ShowUndoToastImpl();
    }

    private void ShowUndoToastImpl()
    {
        _undoTimer?.Stop();
        ShowUndoToast = true;
        _undoTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        _undoTimer.Tick += (_, _) =>
        {
            _undoTimer?.Stop();
            _undoTimer = null;
            ShowUndoToast = false;
            _undoSnapshot = null;
            _restoreSession = null;
        };
        _undoTimer.Start();
    }

    private void UndoClear()
    {
        if (_undoSnapshot is not { } snapshot) return;

        _undoTimer?.Stop();
        _undoTimer = null;
        ShowUndoToast = false;
        _undoSnapshot = null;

        _restoreSession?.Invoke();
        _restoreSession = null;
        _questionsAnswered = _undoQuestionsAnswered;
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
        TranscriptItems.Clear();
        foreach (var item in snapshot.items) TranscriptItems.Add(item);

        _variants.Reset(Guid.Empty, "");
        _alternativesLoading = false; _alternativesError = null; NotifyAlternatives();
        _answers.Restore(snapshot.responses);
        StreamingQuestion = snapshot.question;
        _streamingBuffer = _answers.Count > 0 ? string.Empty : _streamingBuffer;

        ApplyHistoryItem();
        NotifyResponseChanged();
        UpdateFilteredTranscripts();
        OnPropertyChanged(nameof(PinnedCount));
        OnPropertyChanged(nameof(HasPinnedItems));
    }

    public void ResetForAccountChange()
    {
        _undoTimer?.Stop();
        _undoTimer = null;
        _undoSnapshot = null;
        _restoreSession = null;
        ShowUndoToast = false;
        ClearHistory();
    }

    private void ClearHistory()
    {
        _hasShownTranscriptPane = false;
        TranscriptItems.Clear();
        _variants.Reset(Guid.Empty, "");
        _alternativesLoading = false; _alternativesError = null; NotifyAlternatives();
        _answers.Clear();
        _streamingBuffer = string.Empty;
        StreamingQuestion = string.Empty;
        IsGenerating = false;
        IsLoadingFollowUps = false;
        ResetTranscriptPresence();
        FollowUpSuggestions.Clear();
        LatencyText = string.Empty;
        TokenCountText = string.Empty;
        QuestionCategory = "General";
        _questionsAnswered = 0;
        NotifyResponseChanged();
        OnPropertyChanged(nameof(PinnedCount));
        OnPropertyChanged(nameof(HasPinnedItems));
        OnPropertyChanged(nameof(HasFollowUps));
        OnPropertyChanged(nameof(QuestionsAnsweredText));
        OnPropertyChanged(nameof(ShowFooter));
    }

    private void NextResponse()
    {
        if (!_answers.StepNewer()) return;
        ApplyHistoryItem();
    }

    private void PrevResponse()
    {
        if (!_answers.StepEarlier()) return;
        ApplyHistoryItem();
    }

    private void CopyCurrentResponse()
    {
        if (string.IsNullOrWhiteSpace(CurrentResponseText)) return;
        var package = new DataPackage();
        package.SetText(CurrentResponseText);
        Clipboard.SetContent(package);
        StatusText = "Response copied";
    }

    private void ToggleSearch()
    {
        IsSearching = !IsSearching;
        if (!IsSearching) SearchQuery = string.Empty;
    }

    private void ApplyHistoryItem()
    {
        if (_answers.Current is not { } item) return;
        QuestionCategory = item.Category;
        LatencyText = $"{item.LatencyMs:F0} ms";
        TokenCountText = $"{item.EstimatedTokens} tokens";
        NotifyResponseChanged();
    }

    private void RequestPause()
    {
            if (RuntimeLaunchOptions.MeetingPreview) { IsUserPaused = !IsUserPaused; return; }
            if (!CanPauseMeeting) return;
            _isPauseTransitioning = true;
            OnPropertyChanged(nameof(CanPauseMeeting));
            EventBus.Shared.PublishMeetingPauseRequested();
    }

    private void ToggleTranscriptPin(TranscriptItem? item)
    {
            if (item is not null)
            {
                item.IsPinned = !item.IsPinned;
                if (!item.IsPinned && PinnedCount == 0)
                    IsShowingOnlyPinned = false;
                UpdateFilteredTranscripts();
                OnPropertyChanged(nameof(PinnedCount));
                OnPropertyChanged(nameof(HasPinnedItems));
            }
    }
}
