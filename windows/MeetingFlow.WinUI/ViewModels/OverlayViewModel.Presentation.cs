using System.Threading;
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

    private void InitializeMomentRow()
    {
        CatchUpCommand = new WinUIRelayCommand(() => RunMeetingTask("recap"));
        YourQuestionCommand = new WinUIRelayCommand(() => RunMeetingTask("discovery"));
        StopAnswerCommand = new WinUIRelayCommand(StopAnswerFromShortcut);
        // Committed turns only: live partial words do not republish history.
        // History changes arrive from the speech pipeline's thread; bindings update on the UI thread.
        var ui = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        ConversationContextManager.Shared.HistoryChanged += () => ui?.TryEnqueue(NotifyMoment);
        PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(ShowInteractionBubbles) or nameof(IsGenerating) or nameof(IsGeneratingIntent)
                or nameof(IsListening) or nameof(HasResponse) or nameof(IsOnline) or nameof(IsBrowsingEarlierAnswer))
                NotifyMoment();
            if (e.PropertyName is nameof(IsListening) or nameof(ShowMicrophoneMuted)
                or nameof(ShowDeviceFallingBehind) or nameof(ShowMetronomeDot) or nameof(ShowConfidenceCoach)
                or nameof(PopoverSystemAudioNeedsAttention) or nameof(SystemAudioEnabled))
                OnPropertyChanged(nameof(ShowHeaderStatus));
            if (e.PropertyName is nameof(IsGenerating) or nameof(IsOnline))
                OnPropertyChanged(nameof(ShowBarStatus));
            if (e.PropertyName is nameof(IsListening))
            {
                OnPropertyChanged(nameof(ShowBarStatus));
                OnPropertyChanged(nameof(ShowQuestionCategory));
                OnPropertyChanged(nameof(ShowHeaderActions));
                OnPropertyChanged(nameof(ShowReasoningSection));
            }
            if (e.PropertyName is nameof(HasReasoningHints)) OnPropertyChanged(nameof(ShowReasoningSection));
            if (e.PropertyName is nameof(HasResponse) or nameof(IsBrowsingEarlierAnswer))
                OnPropertyChanged(nameof(ShowQuestionCategory));
            if (e.PropertyName is nameof(UsesTranscriptTicker)) OnPropertyChanged(nameof(ShowTranscriptTicker));
            if (e.PropertyName is nameof(LiveLevel) or nameof(IsUserPaused)) OnPropertyChanged(nameof(LiveDotOpacity));
        };
        Whisper.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(WhisperState.IsDownloading)) OnPropertyChanged(nameof(ShowHeaderStatus));
        };
        ScreenCaptureViewModel.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(ScreenCaptureViewModel.IsBusy) or nameof(ScreenCaptureViewModel.IsCapturing)
                or nameof(ScreenCaptureViewModel.IsAnalyzing))
                OnPropertyChanged(nameof(ShowHeaderStatus));
        };
    }

    // ── Answer-first overlay (macOS OverlayView.showsHeader / answerHoldsFocus) ──

    /// <summary>
    /// Outside a meeting the header is the overlay's status line and toolbar. In a meeting the bar
    /// carries the status and the tools, so the header returns only when something needs attention.
    /// </summary>
    public bool ShowHeaderStatus => ShowMicrophoneMuted || ShowDeviceFallingBehind
        || ShowMetronomeDot || ShowConfidenceCoach || PopoverSystemAudioNeedsAttention || !SystemAudioEnabled
        || ScreenCapture.IsBusy || Whisper.IsDownloading;

    /// <summary>
    /// The "Ready" / "Offline" chip lives in the control bar (a dot and a label before the profile and settings),
    /// so the overlay has no row of its own for it. In a meeting the bar's live capsule says it instead.
    /// </summary>
    /// <summary>The status chip appears only for Offline; "Writing" is shown in the overlay, where the answer appears.</summary>
    public bool ShowBarStatus => !IsListening && !IsOnline;

    /// <summary>
    /// While an answer is written, or is up and nobody has spoken since, the answer is the one
    /// thing to read: the moving transcript line and the facts strip step aside.
    /// </summary>
    public bool AnswerHoldsFocus => IsListening && !IsBrowsingEarlierAnswer
        && (ShowMomentWriting || (HasResponse && !OtherPersonSpokeSinceAnswer()));

    public bool ShowTranscriptTicker => UsesTranscriptTicker && !AnswerHoldsFocus;

    /// <summary>The question type changes nothing about what to say mid-meeting or while browsing earlier answers (macOS parity).</summary>
    public bool ShowQuestionCategory => HasResponse && !IsListening && !IsBrowsingEarlierAnswer;

    /// <summary>Optional reading; hidden in a meeting so the answer stays the focus.</summary>
    public bool ShowReasoningSection => HasReasoningHints && !IsListening;

    /// <summary>Glance keeps its key (shown in the tooltip; the Ctrl+Alt strip lists it too).</summary>
    public string CaptureToolTip => $"Read the screen during an active meeting: drag an area, click a window, or F for full screen ({ShortcutCatalog.Label("capture")})";

    public string GlanceToolTip => $"Key points only ({ShortcutCatalog.Label("glance")})";

    /// <summary>The live dot glows with the louder source (macOS LiveLevelDot); steady while paused.</summary>
    public double LiveDotOpacity => IsUserPaused ? 0.7 : 0.7 + 0.3 * Math.Min(1, LiveLevel * 4);


    /// <summary>The other person has said something new since this answer: the meeting moved on.</summary>
    private bool OtherPersonSpokeSinceAnswer()
    {
        var last = ConversationContextManager.Shared.History.LastOrDefault(t => t.Speaker == "interviewer");
        return last is not null && last.Timestamp > _answerShownAt;
    }

    private void NotifyMoment()
    {
        OnPropertyChanged(nameof(AnswerHoldsFocus));
        OnPropertyChanged(nameof(ShowTranscriptTicker));
        OnPropertyChanged(nameof(ShowLiveFacts));
        OnPropertyChanged(nameof(ShowMomentWriting));
        OnPropertyChanged(nameof(ShowMomentAnswer));
        OnPropertyChanged(nameof(ShowMomentListening));
        OnPropertyChanged(nameof(CanRunMeetingTask));
        OnPropertyChanged(nameof(HasNewSpeechSinceAnswer));
    }
    public string CompactNotice { get; private set; } = string.Empty;
    private CancellationTokenSource? _compactNoticeDismiss;

    public bool ShowCompactNoticeBanner =>
        !IsBarMinimized && !HasError && !HasWarning && !HasShortcutConflictBanner && !HasReminder && !HasCall && CompactNotice.Length != 0;

    public void ShowCompactNotice(string message, TimeSpan duration)
    {
        CompactNotice = message;
        OnPropertyChanged(nameof(CompactNotice));
        NotifyBannerChanged();
        ScheduleBannerAutoDismiss(ref _compactNoticeDismiss, message, duration, () =>
        {
            if (CompactNotice == message) DismissCompactNotice();
        });
    }

    public void DismissCompactNotice()
    {
        _compactNoticeDismiss?.Cancel();
        _compactNoticeDismiss?.Dispose();
        _compactNoticeDismiss = null;
        CompactNotice = string.Empty;
        OnPropertyChanged(nameof(CompactNotice));
        NotifyBannerChanged();
    }

    private void NotifyBannerChanged()
    {
        OnPropertyChanged(nameof(ShowCompactNoticeBanner));
        OnPropertyChanged(nameof(ShowBanner));
        OnPropertyChanged(nameof(ShowWarningBanner));
        OnPropertyChanged(nameof(ShowShortcutConflictBanner));
        OnPropertyChanged(nameof(ShowReminderBanner));
        OnPropertyChanged(nameof(ShowCallBanner));
    }

    private bool _hasShortcutConflictBanner;
    public bool HasShortcutConflictBanner
    {
        get => _hasShortcutConflictBanner;
        private set
        {
            if (SetField(ref _hasShortcutConflictBanner, value))
                NotifyBannerChanged();
        }
    }

    private string _shortcutConflictPrefix = string.Empty;
    public string ShortcutConflictPrefix { get => _shortcutConflictPrefix; private set => SetField(ref _shortcutConflictPrefix, value); }

    private IReadOnlyList<string> _shortcutConflictKeys = [];
    public IReadOnlyList<string> ShortcutConflictKeys { get => _shortcutConflictKeys; private set => SetField(ref _shortcutConflictKeys, value); }

    private string _shortcutConflictSuffix = string.Empty;
    public string ShortcutConflictSuffix { get => _shortcutConflictSuffix; private set => SetField(ref _shortcutConflictSuffix, value); }

    private string _shortcutConflictTooltip = string.Empty;
    public string ShortcutConflictTooltip { get => _shortcutConflictTooltip; private set => SetField(ref _shortcutConflictTooltip, value); }

    private void HandleShortcutConflictsChanged() => EventBus.DispatchUI(ApplyShortcutConflicts);

    private void ApplyShortcutConflicts()
    {
        var service = ShortcutConflictService.Shared;
        var snapshot = service.Current;
        if (!service.IsBannerVisible || snapshot.PrimaryConflict is not { } primary)
        {
            ShortcutConflictPrefix = string.Empty;
            ShortcutConflictKeys = [];
            ShortcutConflictSuffix = string.Empty;
            ShortcutConflictTooltip = string.Empty;
            HasShortcutConflictBanner = false;
            OnPropertyChanged(nameof(ShowScreenKeycap));
            OnPropertyChanged(nameof(ShowStartKeycap));
            return;
        }

        ShortcutConflictPrefix = snapshot.BannerPrefix();
        ShortcutConflictKeys = primary.Chord.Keys;
        ShortcutConflictSuffix = snapshot.BannerSuffix();
        ShortcutConflictTooltip = snapshot.BannerTooltip();
        HasShortcutConflictBanner = true;
        OnPropertyChanged(nameof(ShowScreenKeycap));
        OnPropertyChanged(nameof(ShowStartKeycap));
    }

    private void HandleCallChanged() => EventBus.DispatchUI(async () =>
    {
        var call = CallDetectionCenter.Shared.Current;
        CallIcon = null;
        if (call is not null && await Task.Run(() => MeetingAppIcons.PngForAsync(call)) is { } png)
        {
            var image = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
            using var stream = new MemoryStream(png);
            await image.SetSourceAsync(stream.AsRandomAccessStream());
            CallIcon = image;
        }
        OnPropertyChanged(nameof(ShowCallTile));
        CallDetail = call?.surface == uniffi.meeting_flow_core.MeetingSurface.Browser
            ? "In your browser. Start Meeting Flow to follow along."
            : "Start Meeting Flow to follow along.";
        CallTitle = call is null ? string.Empty : $"{call.displayName} detected";
    });

    private void HandleReminderChanged() => EventBus.DispatchUI(() => ReminderMessage = CalendarReminderCenter.Shared.Message);

    private void NotifyGlancePresentationChanged()
    {
        OnPropertyChanged(nameof(ShowGlanceBullets));
        OnPropertyChanged(nameof(ShowFullResponse));
    }

    /// <summary>Retry speaker capture from the popover's attention row.</summary>
    public void RetrySpeakerCapture() => _ = ApplySystemAudioSwitchAsync(true);

    public void RefreshProfileChoices()
    {
        OnPropertyChanged(nameof(MeetingActions));
        OnPropertyChanged(nameof(MeetingActionChips));
        OnPropertyChanged(nameof(ShowInterviewGuidance));
        var activeId = ProfileManager.Shared.ActiveProfile.Id;
        ProfileChoices.Clear();
        foreach (var profile in ProfileManager.Shared.Profiles)
            ProfileChoices.Add(new ProfileChoice(profile.Id, profile.ProfileName, profile.Id == activeId));
        OnPropertyChanged(nameof(ShowManageProfiles));
        OnPropertyChanged(nameof(CanCreateProfile));
    }

    /// <summary>Ctrl+Alt+6: the next alternative answer, or asks for alternatives when there are none yet.</summary>
    public void AlternatesFromShortcut()
    {
        if (ShowMoreResponses) CycleAlternatesCommand.Execute(null);
        else if (ShowGenerateAlternates && CanGenerateAlternates)
        {
            GenerateAlternatesCommand.Execute(null);
            ShowShortcutFeedback("Finding other answers", "\uE734");
        }
        else ShowShortcutFeedback("No other answers for this one", "\uE8B7");
    }

    public void DisarmStop()
    {
        _stopArmTimer?.Stop();
        _stopArmTimer = null;
        SetStopArmed(false);
    }

    /// <summary>Ends the meeting once the stop has been confirmed (the shortcut's second press).</summary>
    public void EndMeetingConfirmed()
    {
        if (!IsListening || _isMeetingTransitioning) return;
        BeginMeetingToggle(shouldStart: false);
    }

    public void DismissReport()
    {
        ShowMeetingReport = false;
        CurrentMeetingReport = null;
    }

    /// <summary>Ctrl+Alt+N before any answer: open the answer column with just the note field.</summary>
    public void BeginComposingNote()
    {
        if (_isComposingNote) return;
        _isComposingNote = true;
        NotifyResponseChanged();
    }

    public void EndComposingNote()
    {
        if (!_isComposingNote) return;
        _isComposingNote = false;
        NotifyResponseChanged();
    }

    public void RefreshThemePresentation()
    {
        NotifyStatusPresentationChanged();
        RefreshProfileChoices();
    }

    private void UpdateFilteredTranscripts()
    {
        // Newest first everywhere, aligned with the current AI answer. Search and
        // pinned views used to switch to oldest first, so opening search turned
        // the transcript upside down.
        var wanted = TranscriptItems.Reverse()
            .Where(item => TranscriptFilterPolicy.Includes(item, SearchQuery, IsShowingOnlyPinned))
            .ToList();
        // In place, not Clear() + re-add: a reset rebuilt every row and the transcript blinked on each line.
        CollectionSync.SyncTo(FilteredTranscriptItems, wanted);
        OnPropertyChanged(nameof(SearchMatchText));
    }
}
