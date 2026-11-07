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

    /// <summary>
    /// Esc while an answer is being written: stop it and keep what streamed as the answer (macOS
    /// stopGenerating). A stopped refine leaves the answer it was reshaping on screen.
    /// </summary>
    public void StopAnswerFromShortcut()
    {
        if (!IsGenerating && !IsGeneratingIntent) return;
        EventBus.Shared.PublishStopAnswerRequested();
        if (IsGenerating)
            HandleResponseComplete(new ResponseCompleteEvent(_activeResponseId, _streamingBuffer.Trim(), QuestionCategory, 0, 0, 0, [], []));
        ShowShortcutFeedback("Answer stopped", "\uE71A");
    }

    /// <summary>Ctrl+Alt+/: open or close the cheat sheet, with the overlay expanded under it.</summary>
    public void ToggleCheatSheet()
    {
        if (!IsCheatSheetOpen) IsExpanded = true;
        IsCheatSheetOpen = !IsCheatSheetOpen;
    }

    /// <summary>Ctrl+Alt+C: copy the answer without the mouse, so it can be pasted into the meeting chat.</summary>
    public void CopyAnswerFromShortcut()
    {
        if (string.IsNullOrWhiteSpace(CurrentResponseText))
        {
            ShowShortcutFeedback("No answer to copy yet", "\uE8C8");
            return;
        }
        CopyCurrentResponse();
        ShowShortcutFeedback("Answer copied");
    }

    /// <summary>Ctrl+Alt+L: pause or resume listening, as the Pause button does.</summary>
    public void TogglePauseFromShortcut()
    {
        if (!CanPauseMeeting) return;
        var wasPaused = IsUserPaused;
        TogglePauseCommand.Execute(null);
        if (wasPaused) ShowShortcutFeedback("Listening again", "\uE768");
        else ShowShortcutFeedback($"Paused · {ShortcutCatalog.Label("pause")} to resume", "\uE769");
    }

    /// <summary>Ctrl+Alt+B: key points instead of full answers. Same setting as the Glance button and Settings.</summary>
    public void ToggleGlanceFromShortcut()
    {
        LiveAssist.IsGlanceMode = !LiveAssist.IsGlanceMode;
        ShowShortcutFeedback(LiveAssist.IsGlanceMode ? "Glance mode on · key points only" : "Glance mode off", "\uE8FD");
    }
}
