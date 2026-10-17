using System;
using System.ComponentModel;
using System.Linq;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OnboardingWindow : Window
{
    private readonly OnboardingState _state = new();
    private FrameworkElement[] _pages = Array.Empty<FrameworkElement>();
    private DispatcherTimer? _demoTimer;
    private int _demoTick;
    private bool _closed;
    private readonly bool _animate = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
    public bool Completed { get; private set; }
    private static readonly string[] Roles = { "Software Engineer", "Product Manager", "Data Scientist", "Data Analyst", "Product Designer", "UX Designer", "Business Analyst", "Consultant", "Finance / Investment Banking", "Marketing Manager", "Sales / Account Executive", "Engineering Manager", "Product Leader", "Digital Marketer", "Other" };
    private static readonly string[] Experiences = { "0-1 years", "1-3 years", "3-5 years", "5-8 years", "8-12 years", "12+ years" };
    private static readonly string[] Languages = { "English", "Spanish", "French", "German", "Japanese", "Chinese", "Hindi", "Portuguese" };
    private const string DemoAnswer = "I have 4+ years of Swift experience, building production iOS apps with SwiftUI, Combine, and premium UI animations like this one.";

    public OnboardingWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(DragRegion);
        WindowHelper.ApplyWindowChrome(this, true);
        if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
        {
            presenter.IsMinimizable = false; presenter.IsMaximizable = false; presenter.IsResizable = false;
        }
        var scale = WindowHelper.GetRasterizationScale(this);
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea;
        AppWindow.ResizeClient(new Windows.Graphics.SizeInt32((int)Math.Min(500 * scale, area.Width - 40), (int)Math.Min(600 * scale, area.Height - 60)));
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X + (area.Width - AppWindow.Size.Width) / 2, area.Y + (area.Height - AppWindow.Size.Height) / 2));
        AppWindow.TitleBar.ButtonBackgroundColor = Colors.Transparent;
        AppWindow.TitleBar.ButtonInactiveBackgroundColor = Colors.Transparent;
        AppWindow.TitleBar.ButtonForegroundColor = Colors.White;
        _pages = new FrameworkElement[] { PermissionsPage, AccountPage, PersonalizePage, HotkeyPage, PreviewPage, DonePage };
        OutputLanguageBox.ItemsSource = Languages; OutputLanguageBox.SelectedItem = "English";
        AudioLanguageBox.ItemsSource = new[] { "Auto-detect", "English", "Spanish", "French", "German", "Japanese", "Chinese" };
        AudioLanguageBox.SelectedItem = "English";
        BuildChips(RoleChips, Roles, true); BuildChips(ExperienceChips, Experiences, false);
        for (int i = 0; i < 5; i++) StepDots.Children.Add(new Border { Height = 5, CornerRadius = new CornerRadius(3) });
        var shortcut = OverlayShortcut.Resolve(AppPreferences.Shared.OverlayShortcutId).DisplayName;
        foreach (var key in shortcut.Split('+').Select((value, index) => (value, index)))
        {
            if (key.index > 0) ShortcutKeys.Children.Add(new TextBlock { Text = "+", FontSize = 18, Foreground = Brush(Color.FromArgb(51, 255, 255, 255)), VerticalAlignment = VerticalAlignment.Center });
            ShortcutKeys.Children.Add(new Border { CornerRadius = new CornerRadius(12), Background = Brush(Color.FromArgb(15, 255, 255, 255)), BorderBrush = Brush(Color.FromArgb(38, 255, 255, 255)), BorderThickness = new Thickness(1), Padding = new Thickness(16, 18, 16, 18), Child = new TextBlock { Text = key.value, FontSize = 23, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = Brush(Colors.White) } });
        }
        ShortcutDescription.Text = $"Press {shortcut} anywhere — over Zoom, Google Meet, Teams, or any other app.";
        DemoHintText.Text = $"3   Press {shortcut} to show/hide the overlay anytime";
        DoneDescription.Text = $"Meeting Flow is in your system tray.\nPress {shortcut} whenever you need help.";
        try { _state.MicrophoneGranted = Windows.Devices.Enumeration.DeviceAccessInformation.CreateFromDeviceClass(Windows.Devices.Enumeration.DeviceClass.AudioCapture).CurrentStatus == Windows.Devices.Enumeration.DeviceAccessStatus.Allowed; } catch { }
        if (_state.MicrophoneGranted) { MicPermissionBtn.Visibility = Visibility.Collapsed; MicGrantedCheck.Visibility = Visibility.Visible; ShowMicrophoneGrantedTint(); }
        SupabaseService.Shared.PropertyChanged += AuthenticationChanged;
        Closed += (_, _) => { _closed = true; StopDemo(); SupabaseService.Shared.PropertyChanged -= AuthenticationChanged; };
        Render(false);
    }

    private void AuthenticationChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(SupabaseService.IsAuthenticated))
            DispatcherQueue.TryEnqueue(() => { if (!_closed && _state.AdvancePastAccount(SupabaseService.Shared.IsAuthenticated)) Render(); });
    }

    private void Next_Click(object sender, RoutedEventArgs e)
    {
        if (!_state.CanProceed) return;
        if (_state.Step == OnboardingStep.Done)
        {
            if (!RuntimeLaunchOptions.ReviewUI)
            {
                var profile = ProfileManager.Shared.ActiveProfile;
                profile.Role = (_state.Role == "Other" ? _state.CustomRole : _state.Role).Trim();
                profile.ExperienceLevel = _state.Experience;
                profile.InterviewLanguage = LanguageCode(OutputLanguageBox.SelectedItem?.ToString());
                ProfileManager.Shared.SaveProfile(profile);
                AppPreferences.Shared.MeetingAudioLanguage = AudioLanguageBox.SelectedItem?.ToString() ?? "English";
                ConversationContextManager.Shared.InvalidateSystemPromptCache();
                AppPreferences.Shared.OnboardingComplete = true;
            }
            Completed = true; Close(); return;
        }
        if (_state.Advance()) { _state.AdvancePastAccount(SupabaseService.Shared.IsAuthenticated); Render(); }
    }

    private void Back_Click(object sender, RoutedEventArgs e) { if (_state.Back()) Render(); }
    private void Render(bool animate = true)
    {
        StopDemo();
        for (int i = 0; i < _pages.Length; i++) _pages[i].Visibility = i == (int)_state.Step ? Visibility.Visible : Visibility.Collapsed;
        foreach (var dot in StepDots.Children.OfType<Border>().Select((value, index) => (value, index)))
        {
            dot.value.Width = dot.index == (int)_state.Step ? 24 : 8;
            dot.value.Background = Brush(dot.index <= (int)_state.Step ? Color.FromArgb(255, 255, 85, 0) : Color.FromArgb(46, 255, 255, 255));
        }
        StepDots.Visibility = _state.Step == OnboardingStep.Done ? Visibility.Collapsed : Visibility.Visible;
        BackBtn.Visibility = _state.Step is OnboardingStep.Permissions or OnboardingStep.Done ? Visibility.Collapsed : Visibility.Visible;
        UpdatePrimary();
        if (_state.Step == OnboardingStep.Preview) StartDemo();
        if (animate && _animate)
        {
            var page = _pages[(int)_state.Step];
            var transform = new TranslateTransform(); page.RenderTransform = transform;
            var story = new Storyboard();
            var fade = new DoubleAnimation { From = 0, To = 1, Duration = TimeSpan.FromMilliseconds(300) };
            Storyboard.SetTarget(fade, page); Storyboard.SetTargetProperty(fade, "Opacity"); story.Children.Add(fade);
            var slide = new DoubleAnimation { From = 18, To = 0, Duration = TimeSpan.FromMilliseconds(350), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            Storyboard.SetTarget(slide, transform); Storyboard.SetTargetProperty(slide, "X"); story.Children.Add(slide); story.Begin();
        }
    }

    private void UpdatePrimary()
    {
        NextBtn.Content = _state.PrimaryLabel + (_state.Step == OnboardingStep.Done ? "" : "   →");
        NextBtn.IsEnabled = _state.CanProceed;
        BlockedReasonText.Text = _state.BlockedReason ?? string.Empty;
        BlockedReasonText.Visibility = _state.BlockedReason is null ? Visibility.Collapsed : Visibility.Visible;
        AutomationProperties.SetName(NextBtn, _state.PrimaryLabel);
        AutomationProperties.SetHelpText(NextBtn, $"Step {(int)_state.Step + 1} of 6");
    }

    private void BuildChips(Panel panel, string[] options, bool roles)
    {
        foreach (string option in options)
        {
            var chip = new ToggleButton { Style = (Style)RootGrid.Resources["OnboardingChip"], Content = option, Tag = option, FontSize = 13, CornerRadius = new CornerRadius(20), Padding = new Thickness(13, 8, 13, 8), MinWidth = 0, MinHeight = 0, Foreground = Brush(Color.FromArgb(217, 255, 255, 255)), Background = Brush(Color.FromArgb(13, 255, 255, 255)), BorderBrush = Brush(Color.FromArgb(38, 255, 255, 255)), BorderThickness = new Thickness(1) };
            if (!roles) { Grid.SetColumn(chip, panel.Children.Count % 3); Grid.SetRow(chip, panel.Children.Count / 3); chip.HorizontalAlignment = HorizontalAlignment.Stretch; }
            chip.Click += (_, _) =>
            {
                if (roles) { _state.Role = option; CustomRoleBox.Visibility = option == "Other" ? Visibility.Visible : Visibility.Collapsed; if (option != "Other") { _state.CustomRole = ""; CustomRoleBox.Text = ""; } }
                else _state.Experience = option;
                foreach (var item in panel.Children.OfType<ToggleButton>())
                {
                    bool selected = item == chip; item.IsChecked = selected;
                    item.Background = Brush(selected ? Color.FromArgb(255, 255, 85, 0) : Color.FromArgb(13, 255, 255, 255));
                    item.BorderBrush = Brush(selected ? Colors.Transparent : Color.FromArgb(38, 255, 255, 255));
                }
                UpdatePrimary();
                if (roles && option == "Other") CustomRoleBox.Focus(FocusState.Programmatic);
                else if (roles) DispatcherQueue.TryEnqueue(() => ExperienceSection.StartBringIntoView());
            };
            panel.Children.Add(chip);
        }
    }
    private void CustomRole_Changed(object sender, TextChangedEventArgs e) { _state.CustomRole = CustomRoleBox.Text; UpdatePrimary(); }

    // macOS tints the microphone badge green once access is granted, like the system-audio row.
    private void ShowMicrophoneGrantedTint()
    {
        MicIconBacking.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Windows.UI.Color.FromArgb(0x22, 0x34, 0xD3, 0x99));
        MicIconGlyph.Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(Windows.UI.Color.FromArgb(0xFF, 0x34, 0xD3, 0x99));
    }

    private async void MicPermission_Click(object sender, RoutedEventArgs e)
    {
        _state.CheckingMicrophone = true; MicPermissionBtn.IsEnabled = false; MicPermissionBtn.Content = "Checking…"; UpdatePrimary();
        try
        {
            using var capture = new Windows.Media.Capture.MediaCapture();
            await capture.InitializeAsync(new Windows.Media.Capture.MediaCaptureInitializationSettings { StreamingCaptureMode = Windows.Media.Capture.StreamingCaptureMode.Audio });
            _state.MicrophoneGranted = true;
            if (!_closed) { MicPermissionBtn.Visibility = Visibility.Collapsed; MicGrantedCheck.Visibility = Visibility.Visible; ShowMicrophoneGrantedTint(); PermissionHelp.Text = "Audio is ready. You can change your audio sources in Settings."; }
        }
        catch (Exception ex)
        {
            AppLogger.UI.Warning($"Microphone setup failed: {ex.Message}");
            if (!_closed) { MicPermissionBtn.Content = "Try again"; PermissionHelp.Text = "Microphone access is unavailable. You can continue and enable access in Windows Settings later."; }
        }
        finally { _state.CheckingMicrophone = false; if (!_closed) { MicPermissionBtn.IsEnabled = !_state.MicrophoneGranted; UpdatePrimary(); } }
    }
    private void StartDemo()
    {
        _demoTick = _animate ? 0 : 110; UpdateDemo();
        if (!_animate) return;
        _demoTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(100) };
        _demoTimer.Tick += (_, _) => { _demoTick++; UpdateDemo(); if (_demoTick >= 110) StopDemo(); }; _demoTimer.Start();
    }
    private void StopDemo() { _demoTimer?.Stop(); _demoTimer = null; }
    private void UpdateDemo()
    {
        DemoTranscriptPanel.Opacity = _demoTick >= 8 ? 1 : 0;
        DemoCandidatePanel.Opacity = _demoTick >= 30 ? 1 : 0;
        DemoStatusText.Text = _demoTick >= 20 ? "Listening…" : "Ready";
        DemoStatusDot.Fill = Brush(_demoTick >= 20 ? Color.FromArgb(255, 52, 211, 153) : Color.FromArgb(51, 255, 255, 255));
        DemoResponseCard.Opacity = _demoTick >= 42 ? 1 : 0;
        DemoResponseText.Text = _demoTick < 55 ? "Writing your answer…" : string.Join(" ", DemoAnswer.Split(' ').Take(Math.Max(1, _demoTick - 54)));
    }
    private static SolidColorBrush Brush(Color color) => new(color);
    private static string LanguageCode(string? language) => language switch { "Spanish" => "es", "French" => "fr", "German" => "de", "Japanese" => "ja", "Chinese" => "zh", "Hindi" => "hi", "Portuguese" => "pt", _ => "en" };
}
