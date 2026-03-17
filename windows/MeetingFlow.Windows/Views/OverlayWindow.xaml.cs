using System.ComponentModel;
using System.Windows;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using MeetingFlow.Windows.Services;
using MeetingFlow.Windows.ViewModels;

namespace MeetingFlow.Windows.Views;

public partial class OverlayWindow : Window
{
    private const double CollapsedHeight = 100;
    private const double ExpandedMinimumHeight = 340;
    private readonly OverlayViewModel _viewModel;
    private bool _isApplyingLayout;

    public OverlayWindow(OverlayViewModel viewModel)
    {
        InitializeComponent();
        _viewModel = viewModel;
        DataContext = viewModel;
        _viewModel.ExpansionChanged += ApplyExpansionState;
        Loaded += (_, _) =>
        {
            WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
            ApplyWindowPreferences();
            // Auto-scroll transcript to bottom whenever items change
            _viewModel.FilteredTranscriptItems.CollectionChanged += (_, _) =>
                TranscriptScrollViewer?.ScrollToBottom();
            _viewModel.PropertyChanged += (_, e) =>
            {
                if (e.PropertyName is nameof(OverlayViewModel.CandidatePartialTranscript)
                    or nameof(OverlayViewModel.SpeakerPartialTranscript))
                {
                    TranscriptScrollViewer?.ScrollToBottom();
                }
            };
        };
        LocationChanged += (_, _) => SaveGeometry();
        SizeChanged += (_, _) => SaveGeometry();
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (Application.Current?.Dispatcher.HasShutdownStarted == true)
        {
            base.OnClosing(e);
            return;
        }

        if (Application.Current?.ShutdownMode == ShutdownMode.OnExplicitShutdown)
        {
            e.Cancel = true;
            Hide();
            return;
        }

        base.OnClosing(e);
    }

    private void OnCloseClick(object sender, RoutedEventArgs e)
    {
        Hide();
    }


    private void OnHeaderDrag(object sender, MouseButtonEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed)
        {
            return;
        }

        if (e.OriginalSource is DependencyObject source)
        {
            DependencyObject? current = source;
            while (current is not null)
            {
                if (current is ButtonBase)
                {
                    return;
                }

                current = VisualTreeHelper.GetParent(current);
            }
        }

        DragMove();
    }

    private void ApplyWindowPreferences()
    {
        Width = AppPreferences.Shared.OverlayWidth;
        Opacity = AppPreferences.Shared.OverlayOpacity;
        ApplyExpansionState(_viewModel.IsExpanded);

        // Always center at the top on startup as requested
        var workArea = SystemParameters.WorkArea;
        Left = workArea.Left + (workArea.Width - Width) / 2;
        Top = workArea.Top + 20;

        WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
    }

    private void ApplyExpansionState(bool expanded)
    {
        _isApplyingLayout = true;
        ResizeMode = ResizeMode.NoResize;
        MinHeight = expanded ? ExpandedMinimumHeight : CollapsedHeight;

        double targetHeight = expanded
            ? Math.Max(AppPreferences.Shared.OverlayHeight, ExpandedMinimumHeight)
            : CollapsedHeight;

        // Animate height transition if the window is loaded
        if (IsLoaded && Math.Abs(Height - targetHeight) > 1)
        {
            var anim = new DoubleAnimation(targetHeight, new Duration(TimeSpan.FromSeconds(0.3)))
            {
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
            };
            anim.Completed += (_, _) => _isApplyingLayout = false;
            BeginAnimation(HeightProperty, anim);
        }
        else
        {
            Height = targetHeight;
            _isApplyingLayout = false;
        }
    }

    private void SaveGeometry()
    {
        if (!IsLoaded || _isApplyingLayout)
        {
            return;
        }

        AppPreferences.Shared.OverlayWidth = Width;
        if (_viewModel.IsExpanded)
        {
            AppPreferences.Shared.OverlayHeight = Height;
        }
    }

    private void OnResizeThumbDragDelta(object sender, DragDeltaEventArgs e)
    {
        if (!_viewModel.IsExpanded)
        {
            return;
        }

        const double maxWidth = 1200;
        const double maxHeight = 800;
        Width = Math.Clamp(Width + e.HorizontalChange, MinWidth, maxWidth);
        Height = Math.Clamp(Height + e.VerticalChange, MinHeight, maxHeight);
    }

    private void CodePanel_DismissRequested(object sender, RoutedEventArgs e)
    {
        _viewModel.DismissCodePanelCommand.Execute(null);
    }

    private void SearchBar_Closed(object sender, RoutedEventArgs e)
    {
        _viewModel.IsSearching = false;
    }
}
