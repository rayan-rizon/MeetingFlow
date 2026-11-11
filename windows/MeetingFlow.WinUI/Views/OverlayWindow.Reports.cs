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

    private void SetReportPresented(bool isPresented)
    {
        var appWindow = GetAppWindow();
        if (appWindow is null)
        {
            return;
        }

        if (isPresented)
        {
            if (_frameBeforeReport is not null)
            {
                return;
            }

            _wasExpandedBeforeReport = ViewModel.IsExpanded;
            _frameBeforeReport = GetLogicalFrame(appWindow);
            var workArea = GetLogicalWorkArea(appWindow);
            _reportTargetFrame = ReportWindowLayout.ExpandedFrame(
                _frameBeforeReport.Value,
                workArea);

            MoveLogicalWindow(appWindow, _reportTargetFrame.Value);
            SetLogicalWindowSize(
                (int)Math.Round(_reportTargetFrame.Value.Width),
                (int)Math.Round(appWindow.Size.Height / RasterizationScale));
            if (!ViewModel.IsExpanded)
            {
                ViewModel.IsExpanded = true;
            }
            else
            {
                AnimateWindowHeight(
                    (int)Math.Round(_reportTargetFrame.Value.Height),
                    TimeSpan.FromMilliseconds(280));
            }
            return;
        }

        if (_frameBeforeReport is not { } savedFrame)
        {
            return;
        }

        var restored = ReportWindowLayout.Constrain(savedFrame, GetLogicalWorkArea(appWindow));
        _frameBeforeReport = null;
        _reportTargetFrame = null;
        MoveLogicalWindow(appWindow, restored);

        if (!_wasExpandedBeforeReport)
        {
            ViewModel.IsExpanded = false;
            return;
        }

        SetLogicalWindowSize(
            (int)Math.Round(restored.Width),
            (int)Math.Round(AppWindow.Size.Height / RasterizationScale));
        AnimateWindowHeight(
            (int)Math.Round(restored.Height),
            TimeSpan.FromMilliseconds(280));
    }
}
