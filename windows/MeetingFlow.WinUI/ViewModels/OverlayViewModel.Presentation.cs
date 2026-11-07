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
                or nameof(IsListening) or nameof(HasResponse) or nameof(IsOnline))
                NotifyMoment();
        };
    }

    /// <summary>The other person has said something new since this answer: the meeting moved on.</summary>
    private bool OtherPersonSpokeSinceAnswer()
    {
        var last = ConversationContextManager.Shared.History.LastOrDefault(t => t.Speaker == "interviewer");
        return last is not null && last.Timestamp > _answerShownAt;
    }

    private void NotifyMoment()
    {
        OnPropertyChanged(nameof(ShowMomentWriting));
        OnPropertyChanged(nameof(ShowMomentAnswer));
        OnPropertyChanged(nameof(ShowMomentListening));
        OnPropertyChanged(nameof(CanRunMeetingTask));
        OnPropertyChanged(nameof(HasNewSpeechSinceAnswer));
    }
    private void NotifyBannerChanged()
    {
        OnPropertyChanged(nameof(ShowBanner));
        OnPropertyChanged(nameof(ShowWarningBanner));
        OnPropertyChanged(nameof(ShowReminderBanner));
        OnPropertyChanged(nameof(ShowCallBanner));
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

    public void RefreshThemePresentation() => NotifyStatusPresentationChanged();

    private void UpdateFilteredTranscripts()
    {
        FilteredTranscriptItems.Clear();
        // Newest first everywhere, aligned with the current AI answer. Search and
        // pinned views used to switch to oldest first, so opening search turned
        // the transcript upside down.
        var items = TranscriptItems.Reverse();
        foreach (var item in items)
        {
            if (TranscriptFilterPolicy.Includes(item, SearchQuery, IsShowingOnlyPinned))
                FilteredTranscriptItems.Add(item);
        }
        OnPropertyChanged(nameof(SearchMatchText));
    }
}
