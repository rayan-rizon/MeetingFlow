using System.ComponentModel;
using System.Windows;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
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
        Loaded += (_, _) => ApplyWindowPreferences();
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
        Height = expanded
            ? Math.Max(AppPreferences.Shared.OverlayHeight, ExpandedMinimumHeight)
            : CollapsedHeight;
        _isApplyingLayout = false;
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

        Width = Math.Max(MinWidth, Width + e.HorizontalChange);
        Height = Math.Max(MinHeight, Height + e.VerticalChange);
    }
}
