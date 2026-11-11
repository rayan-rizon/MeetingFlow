using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OverlayWindow
{

    private void UpdateTeleprompterTimer()
    {
        if (!AppPreferences.Shared.TeleprompterMode)
        {
            _teleprompterTimer?.Stop();
            _teleprompterTimer = null;
            return;
        }

        if (_teleprompterTimer is not null) return;
        _teleprompterTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _teleprompterTimer.Tick += TeleprompterTimer_Tick;
        _teleprompterTimer.Start();
    }

    private void TeleprompterTimer_Tick(object? sender, object e)
    {
        if (!ViewModel.TeleprompterEnabled ||
            ResponsePanel.Visibility != Visibility.Visible ||
            !ViewModel.HasResponse)
            return;

        var nextOffset = ResponseScrollViewer.VerticalOffset + (AppConfig.TeleprompterScrollSpeed / 60.0);
        if (nextOffset < ResponseScrollViewer.ScrollableHeight)
            ResponseScrollViewer.ChangeView(null, nextOffset, null);
    }
}
