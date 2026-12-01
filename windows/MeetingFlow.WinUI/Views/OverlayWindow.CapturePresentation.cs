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
    private void ApplyIdleScreenPresentation()
    {
        var iconOnly = OverlayLayoutStyles.IconOnlyScreen(AppPreferences.Shared.OverlayLayoutStyle);
        IdleScreenLabel.Visibility = BarVisibility(!iconOnly);
        var glyphOnly = iconOnly && !ViewModel.ShowScreenKeycap;
        IdleScreenCapsule.Width = glyphOnly ? 26 : double.NaN;
        if (IsRefinedLayout)
        {
            var padding = glyphOnly ? 0 : 8;
            IdleScreenCapsule.Padding = new Thickness(padding, 0, padding, 0);
        }
        IdleScreenIcon.Glyph = "\uE722";
        IdleScreenIcon.FontSize = iconOnly ? 12 : 14;
        IdleScreenIcon.HorizontalAlignment = HorizontalAlignment.Center;
        if (IdleScreenIcon.Parent is StackPanel content)
            content.HorizontalAlignment = HorizontalAlignment.Center;
    }

    private void OnNoMeetingRefused() =>
        ViewModel.ShowCompactNotice("Start a meeting to capture your screen", TimeSpan.FromSeconds(2.5));

    private void OnScreenCapturePropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(ScreenCaptureViewModel.IsCapturing) or nameof(ScreenCaptureViewModel.IsAnalyzing) or nameof(ScreenCaptureViewModel.IsSolvingCode) or nameof(ScreenCaptureViewModel.IsRunningFollowUp) or nameof(ScreenCaptureViewModel.StatusText) or nameof(ScreenCaptureViewModel.IsBusyOnCurrent):
                UpdateCapturePhasePresentation(e.PropertyName);
                break;

            case nameof(ScreenCaptureViewModel.CaptureThumbnailBase64):
                CodePanel?.SetCaptureThumbnail(_screenCapture.CaptureThumbnailBase64);
                break;
            case nameof(ScreenCaptureViewModel.ErrorMessage):
                CodePanel?.SetError(_screenCapture.ErrorMessage);
                break;
            case nameof(ScreenCaptureViewModel.AnalysisResult):
                ShowCaptureRecord();
                break;
            case nameof(ScreenCaptureViewModel.CodeSolution):
                ShowCaptureSolution();
                break;
            case nameof(ScreenCaptureViewModel.Note):
                CodePanel?.SetNote(_screenCapture.Note);
                break;
            case nameof(ScreenCaptureViewModel.IsRunningExamples) or nameof(ScreenCaptureViewModel.ExamplesNote):
                CodePanel?.SetExamplesState(_screenCapture.IsRunningExamples, _screenCapture.ExamplesNote);
                break;
            case nameof(ScreenCaptureViewModel.FollowUpLabels):
                CodePanel?.SetFollowUps(_screenCapture.FollowUpLabels);
                break;
            case nameof(ScreenCaptureViewModel.HistoryLabel):
                CodePanel?.SetHistory(_screenCapture.HistoryLabel, _screenCapture.HasPreviousCapture, _screenCapture.HasNextCapture);
                break;
            case nameof(ScreenCaptureViewModel.TypingLineText):
                CodePanel?.SetTypingLine(_screenCapture.TypingPosition, _screenCapture.TypingLineText, _screenCapture.IsTypingMode ? _screenCapture.TypingLine + 1 : 0);
                break;
            case nameof(ScreenCaptureViewModel.SolutionLanguage):
                CodePanel?.SetLanguage(_screenCapture.LanguagePreference, _screenCapture.SolutionLanguage, _screenCapture.IsDebugging);
                break;
            case nameof(ScreenCaptureViewModel.IsCodePanelVisible):
                ApplyCapturePanelVisibility();
                break;
        }
    }

    /// <summary>A new reading (a fresh capture or paging through history).</summary>
    private void ShowCaptureRecord()
    {
        if (CodePanel is null) return;
        var analysis = _screenCapture.AnalysisResult;
        if (ReferenceEquals(analysis, _shownAnalysis)) return;
        bool wasSolutionTab = CodePanel.IsSolutionTab;
        _shownAnalysis = analysis;
        _shownSolution = null;
        if (analysis is null)
        {
            CodePanel.Clear();
            return;
        }
        CodePanel.SetAnalysis(analysis);
        CodePanel.SetSource(_screenCapture.SourceName);
        CodePanel.SetNote(_screenCapture.Note);
        CodePanel.SetFollowUps(_screenCapture.FollowUpLabels);
        CodePanel.SetHistory(_screenCapture.HistoryLabel, _screenCapture.HasPreviousCapture, _screenCapture.HasNextCapture);
        CodePanel.SetLanguage(_screenCapture.LanguagePreference, _screenCapture.SolutionLanguage, _screenCapture.IsDebugging);
        ShowCaptureSolution();
        if (_screenCapture.IsCurrentFromHistory && wasSolutionTab && CodePanel.ShowSolutionTab)
            CodePanel.IsProblemTab = false;
        ViewModel.ShowCodePanel = true;
        ViewModel.IsExpanded = true;
        if (ViewModel.IsExpanded) FitWindowToCodePanel();
    }

    private void ShowCaptureSolution()
    {
        if (CodePanel is null) return;
        if (_screenCapture.CodeSolution is not { } solution) return;
        if (ReferenceEquals(solution, _shownSolution)) return;
        // Move to the Solution tab only when the first part of a solution arrives on a live capture,
        // never when paging through history or on every streamed token.
        bool first = _shownSolution is null && !_screenCapture.IsCurrentFromHistory;
        _shownSolution = solution;
        CodePanel.SetSolution(solution, _screenCapture.ChangedSolutionLines, selectTab: first,
            isStreaming: _screenCapture.IsSolvingCode || _screenCapture.IsRunningFollowUp);
        CodePanel.SetLanguage(_screenCapture.LanguagePreference, _screenCapture.SolutionLanguage, _screenCapture.IsDebugging);
    }

    private void UpdateCapturePhasePresentation(string? propertyName)
    {
        if (CodePanel is null) return;
        // The full loading card only while there is no reading yet; afterwards the
        // panel keeps its content and shows progress in the status line.
        CodePanel.IsAnalyzing = _screenCapture.IsCapturing || (_screenCapture.IsAnalyzing && _screenCapture.AnalysisResult is null);
        CodePanel.AnalysisStatusText = _screenCapture.StatusText;
        CodePanel.SetBusy(_screenCapture.IsBusyOnCurrent);
        CodePanel.SetFollowUps(_screenCapture.FollowUpLabels);
        if (propertyName == nameof(ScreenCaptureViewModel.StatusText)) return;
        if (!ViewModel.IsExpanded || !ViewModel.ShowCodePanel) return;
        FitWindowToCodePanel();
    }

    /// <summary>Ctrl+Alt+T: give the capture panel the keyboard.</summary>
    private void FocusCapturePanel()
    {
        if (!ViewModel.ShowCodePanel || CodePanel is null) return;
        Activate();
        CodePanel.ArmKeyboard();
    }

    private void CycleCapturePanelTab() => CodePanel?.CycleTab();

    private void ScrollCapturePanel(int step) => CodePanel?.ScrollBy(step);
    private void ApplyCapturePanelVisibility()
    {
        ViewModel.ShowCodePanel = _screenCapture.IsCodePanelVisible;
        if (!_screenCapture.IsCodePanelVisible)
        {
            CodePanel?.Clear();
            _shownAnalysis = null;
            _shownSolution = null;
        }
        else
        {
            ViewModel.IsExpanded = true;
            // Closing cleared what was drawn; reopening draws the kept reading again.
            ShowCaptureRecord();
            ShowCaptureSolution();
            CodePanel?.SetExamplesState(_screenCapture.IsRunningExamples, _screenCapture.ExamplesNote);
        }
    }

}
