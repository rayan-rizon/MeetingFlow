using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Code-behind for the WinUI 3 OverlayWindow.
/// Manages window lifecycle, always-on-top, stealth mode, and hotkey integration.
/// </summary>
public sealed partial class OverlayWindow : Window
{
    public OverlayViewModel ViewModel { get; }

    public OverlayWindow()
    {
        ViewModel = new OverlayViewModel();

        this.InitializeComponent();

        // Configure window appearance
        Title = "Meeting Flow";
        ExtendsContentIntoTitleBar = true;

        // Apply Mica/Acrylic backdrop and modern styling
        WindowHelper.ApplyModernWindowStyle(this);
        WindowHelper.SetTopmost(this, true);

        // Set initial size from preferences
        var width = (int)AppPreferences.Shared.OverlayWidth;
        var height = (int)AppPreferences.Shared.OverlayHeight;
        WindowHelper.SetWindowSize(this, width, height);

        // Apply stealth mode
        if (AppPreferences.Shared.StealthMode)
        {
            WindowStealthManager.Apply(this, true);
        }

        // Apply theme
        ThemeManager.Initialize(this);

        // Listen for size changes to persist
        this.SizeChanged += OnSizeChanged;

        // Handle expansion changes to resize window
        ViewModel.ExpansionChanged += OnExpansionChanged;

        // Hook animations to ViewModel properties
        ViewModel.PropertyChanged += OnViewModelPropertyChanged;

        // Initial orb state
        UpdateOrbAnimation();
    }

    private void OnSizeChanged(object sender, WindowSizeChangedEventArgs args)
    {
        AppPreferences.Shared.OverlayWidth = args.Size.Width;
        AppPreferences.Shared.OverlayHeight = args.Size.Height;
    }

    private void OnExpansionChanged(bool expanded)
    {
        if (expanded)
        {
            WindowHelper.SetWindowSize(this,
                (int)AppPreferences.Shared.OverlayWidth,
                (int)AppPreferences.Shared.OverlayHeight);
        }
        else
        {
            // Collapse to compact height
            WindowHelper.SetWindowSize(this,
                (int)AppPreferences.Shared.OverlayWidth,
                180);
        }
    }

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(OverlayViewModel.OrbState))
        {
            UpdateOrbAnimation();
        }
        else if (e.PropertyName == nameof(OverlayViewModel.ShowUndoToast))
        {
            // The undo toast UI element is anonymous in XAML, so we rely on bindings for visibility,
            // but if we named it, we could apply SpringIn here.
        }
    }

    private void UpdateOrbAnimation()
    {
        if (StatusOrb is null) return;
        var state = ViewModel.OrbState;
        if (state == "Listening" || state == "Processing")
        {
            AnimationHelper.StartPulse(StatusOrb);
        }
        else
        {
            AnimationHelper.StopPulse(StatusOrb);
        }
    }

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        ViewModel.Dispose();
        ViewModel.PropertyChanged -= OnViewModelPropertyChanged;
    }
}
