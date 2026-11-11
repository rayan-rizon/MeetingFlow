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

    private void HandleSessionEvent(SessionEvent evt)
    {
        AppLogger.Core.Info($"Session event: {evt.Type}");
        // RegisterHotKey belongs to the thread that owns the overlay window.
        if (evt.Type is SessionEventType.Started or SessionEventType.Stopped)
        {
            var running = evt.Type == SessionEventType.Started;
            _dispatcherQueue?.TryEnqueue(() =>
            {
                _hotkeys?.SetMeetingShortcutsEnabled(running);
                RefreshOnScreenShortcuts(running);
            });
        }
    }

    private void HandleResponseComplete(ResponseCompleteEvent evt)
    {
        if (!evt.IsRefinement) _questionsAnswered++;
    }
}
