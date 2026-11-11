using System;
using System.Collections.Generic;
using System.Linq;
using System.ComponentModel;
using System.Threading.Tasks;
using System.Web;
using CommunityToolkit.Mvvm.Input;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using MeetingFlow.WinUI.Views;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.AppLifecycle;
using TaskbarIcon = H.NotifyIcon.TaskbarIcon;

namespace MeetingFlow.WinUI;

public sealed partial class App
{

    /// <summary>
    /// The capture panel for the phone's Screen tab (macOS LocalWebServer.screenState):
    /// the reading, and for a problem the solution, checks and follow-ups.
    /// </summary>
    private static Dictionary<string, object?>? ScreenStateForPhone(ScreenCaptureViewModel capture)
    {
        if (capture.RecordCount == 0) return null;
        var analysis = capture.AnalysisResult;
        var screen = new Dictionary<string, object?>
        {
            ["id"] = $"{capture.CurrentIndex}:{capture.RecordCount}",
            ["source"] = capture.SourceName,
            ["busy"] = capture.IsBusyOnCurrent,
            ["status"] = capture.StatusText,
            ["position"] = capture.RecordCount > 1 ? $"{capture.CurrentIndex + 1} of {capture.RecordCount}" : "",
            ["reading"] = analysis is not null,
            ["kind"] = analysis?.ScreenKind is { Length: > 0 } kind ? kind : "Screen",
        };
        if (analysis is not null)
        {
            screen["headline"] = analysis.HasInsight ? analysis.Headline : "Couldn't read that";
            screen["say"] = analysis.Say;
            screen["points"] = analysis.KeyPoints.ToArray();
            screen["ask"] = analysis.Ask;
            screen["watch"] = analysis.WatchOut;
            screen["problem"] = analysis.ProblemStatement;
            screen["examples"] = analysis.Examples;
            screen["debugging"] = capture.IsDebugging;
            screen["followUps"] = capture.FollowUpLabels.ToArray();
        }
        if (capture.CodeSolution is { } solution)
        {
            screen["solution"] = new Dictionary<string, object?>
            {
                ["approach"] = solution.Approach,
                ["language"] = solution.Language,
                ["time"] = solution.TimeComplexity,
                ["space"] = solution.SpaceComplexity,
                ["code"] = solution.Code,
                ["changes"] = solution.Changes,
                ["checks"] = solution.Checks.ToArray(),
                ["passing"] = solution.PassingChecks,
                ["edgeCases"] = solution.EdgeCases.ToArray(),
                ["explanation"] = solution.Explanation,
                ["changedLines"] = capture.ChangedSolutionLines.ToArray(),
            };
        }
        if (capture.Note is { } note)
            screen["note"] = new Dictionary<string, object?> { ["label"] = note.Label, ["text"] = note.Text, ["streaming"] = note.IsStreaming };
        return screen;
    }

    /// <summary>
    /// The phone companion (macOS LocalWebServer.pushState / handleCommandText): what the
    /// phone shows, and what each verified phone command does.
    /// </summary>
    private void WireCompanionPhone()
    {
        var server = LocalWebServer.Shared;
        server.StateProvider = () =>
        {
            var vm = _overlayWindow?.ViewModel;
            var area = AreaCaptureService.Shared;
            var prefs = AppPreferences.Shared;
            var listening = vm?.IsListening ?? false;
            return new Dictionary<string, object?>
            {
                ["meeting"] = listening,
                ["paused"] = false,
                ["startedAt"] = listening ? _meetingStartedAtMs : 0,
                ["mode"] = ReplyModePolicy.Title(ReplyModePolicy.Parse(prefs.ReplyMode)),
                ["chips"] = vm?.MeetingActionChips.Select(chip => chip.Label).ToArray() ?? Array.Empty<string>(),
                ["generating"] = vm?.IsGenerating ?? false,
                ["canAnswer"] = ConversationContextManager.Shared.History.Any(turn => turn.Speaker == "interviewer"),
                ["stealth"] = prefs.StealthMode,
                ["capturing"] = area.IsSelecting,
                ["notice"] = _replyNotice,
                ["error"] = area.ErrorMessage,
                ["attachment"] = area.AttachmentJpeg is { } latest ? Convert.ToBase64String(latest) : null,
                ["attachments"] = area.Attachments.Select(Convert.ToBase64String).ToArray(),
                ["canAddAttachment"] = area.CanAddAttachment,
                ["screen"] = ScreenStateForPhone(ScreenCaptureViewModel.Shared),
            };
        };
        server.HistoryProvider = () => (_overlayWindow?.ViewModel.RecentAnswers ?? Array.Empty<ResponseHistoryItem>())
            .Select(item => new Dictionary<string, object?>
            {
                ["id"] = Guid.NewGuid().ToString(),
                ["text"] = item.Text,
                ["question"] = item.Question,
                ["category"] = item.Category,
            })
            .ToList();
        server.CommandReceived += command => _dispatcherQueue?.TryEnqueue(() =>
        {
            var vm = _overlayWindow?.ViewModel;
            var area = AreaCaptureService.Shared;
            // The phone cannot capture or ask with no meeting running (macOS requiresMeeting).
            if (command is not (CompanionCommand.AnswerNow or CompanionCommand.Refine or CompanionCommand.ClearAttachment)
                && vm is not null && !vm.IsListening)
            {
                area.Report(AreaCaptureService.NoMeetingReason);
                return;
            }
            switch (command)
            {
                case CompanionCommand.AnswerNow:
                    EventBus.Shared.PublishExplicitReplyRequested(null);
                    break;
                case CompanionCommand.Refine refine:
                    vm?.RunMeetingAction(refine.Index);
                    break;
                case CompanionCommand.Ask ask when vm is not null && vm.CanSendNote:
                    if (area.AttachmentBase64 is { } image)
                    {
                        vm.AskAboutImage(ask.Text, image);
                        area.Clear();
                    }
                    else if (!string.IsNullOrWhiteSpace(ask.Text))
                    {
                        vm.SendNote(ask.Text);
                    }
                    break;
                case CompanionCommand.CaptureScreen:
                    area.CaptureFullScreen();
                    break;
                case CompanionCommand.ClearAttachment:
                    area.Clear();
                    break;
                case CompanionCommand.ReadStack:
                    _ = ScreenCaptureViewModel.Shared.AnalyzeStackAsync();
                    break;
                case CompanionCommand.CaptureFollowUp followUp:
                    _ = ScreenCaptureViewModel.Shared.RunFollowUpAsync(followUp.Index);
                    break;
            }
        });
        AreaCaptureService.Shared.Changed += server.NotifyStateChanged;
        // The phone's Screen tab follows the capture panel, including a streaming solution.
        // One update of the panel raises many property changes; they are coalesced into
        // one push per ~120 ms (macOS scheduleStatePush), or every token would resend the state.
        var screenPushPending = false;
        ScreenCaptureViewModel.Shared.PropertyChanged += (_, _) =>
        {
            if (screenPushPending) return;
            screenPushPending = true;
            _dispatcherQueue?.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, async () =>
            {
                await Task.Delay(120);
                screenPushPending = false;
                server.NotifyStateChanged();
            });
        };
        EventBus.Shared.OnReplyRoutingNotice += notice => { _replyNotice = notice; server.NotifyStateChanged(); };
        EventBus.Shared.OnIntentGenerationStateChanged += _ => server.NotifyStateChanged();
        EventBus.Shared.OnSessionEvent += evt =>
        {
            if (evt.Type == SessionEventType.Started) _meetingStartedAtMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            server.NotifyStateChanged();
        };
        AppPreferences.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName is nameof(AppPreferences.ReplyMode) or nameof(AppPreferences.StealthMode)) server.NotifyStateChanged();
        };
    }
}
