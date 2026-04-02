using System;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// 6-step first-run onboarding wizard matching macOS flow.
/// Collects profile, meeting type, audio preferences, and AI preferences.
/// </summary>
public sealed partial class OnboardingWindow : Window
{
    private int _currentPage = 0;
    private const int TotalPages = 6;
    private string _selectedMeetingType = "Interview";

    public OnboardingWindow()
    {
        this.InitializeComponent();
        Title = "Welcome to Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyModernWindowStyle(this);
        WindowHelper.SetWindowSize(this, 580, 680);

        // Center on screen
        var appWindow = this.AppWindow;
        if (appWindow is not null)
        {
            var displayArea = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(
                appWindow.Id,
                Microsoft.UI.Windowing.DisplayAreaFallback.Nearest);
            var cx = displayArea.WorkArea.X + (displayArea.WorkArea.Width - 580) / 2;
            var cy = displayArea.WorkArea.Y + (displayArea.WorkArea.Height - 680) / 2;
            appWindow.Move(new Windows.Graphics.PointInt32(cx, cy));
        }

        UpdateDots();
        UpdateNavButtons();
    }

    // ── Page Navigation ───────────────────────────────────────

    private void NextBtn_Click(object sender, RoutedEventArgs e)
    {
        SaveCurrentPage();
        if (_currentPage < TotalPages - 1)
        {
            PagesFlip.SelectedIndex = ++_currentPage;
        }
        else
        {
            // Finish
            AppPreferences.Shared.OnboardingComplete = true;
            this.Close();
        }
    }

    private void BackBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_currentPage > 0)
            PagesFlip.SelectedIndex = --_currentPage;
    }

    private void PagesFlip_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        _currentPage = PagesFlip.SelectedIndex;
        UpdateDots();
        UpdateNavButtons();

        // Populate recap on last page
        if (_currentPage == 5)
            PopulateRecap();
    }

    // ── Meeting Type Card Selection ───────────────────────────

    private void MeetingType_Pressed(object sender, PointerRoutedEventArgs e)
    {
        if (sender is Border border && border.Tag is string tag)
        {
            _selectedMeetingType = tag;
            HighlightMeetingTypeCard(tag);
        }
    }

    private void HighlightMeetingTypeCard(string selected)
    {
        var cards = new[] { MtInterview, MtTeam, MtClient, MtPresentation, MtOneOnOne, MtBrainstorm };
        var tags = new[] { "Interview", "Team Meeting", "Client Call", "Presentation", "One-on-One", "Brainstorm" };
        var accentBrush = new SolidColorBrush(Color.FromArgb(255, 91, 155, 255));
        var inactiveBrush = new SolidColorBrush(Color.FromArgb(40, 255, 255, 255));

        for (int i = 0; i < cards.Length; i++)
        {
            bool isSelected = tags[i] == selected;
            cards[i].BorderThickness = new Thickness(isSelected ? 2 : 1);
            cards[i].BorderBrush = isSelected ? accentBrush : inactiveBrush;
            if (isSelected)
                cards[i].Background = new SolidColorBrush(Color.FromArgb(26, 91, 155, 255));
            else
                cards[i].Background = new SolidColorBrush(Color.FromArgb(10, 255, 255, 255));
        }
    }

    // ── Mic Permission ────────────────────────────────────────

    private async void MicPermissionBtn_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var capture = new Windows.Media.Capture.MediaCapture();
            await capture.InitializeAsync(new Windows.Media.Capture.MediaCaptureInitializationSettings
            {
                StreamingCaptureMode = Windows.Media.Capture.StreamingCaptureMode.Audio
            });
            capture.Dispose();
            MicPermissionBtn.Content = "Microphone Access Granted \u2713";
            MicPermissionBtn.IsEnabled = false;
        }
        catch
        {
            MicPermissionBtn.Content = "Permission Denied \u2014 Check Windows Settings";
        }
    }

    // ── Save Preferences ──────────────────────────────────────

    private void SaveCurrentPage()
    {
        switch (_currentPage)
        {
            case 1: // Profile
                if (!string.IsNullOrWhiteSpace(NameBox?.Text))
                    AppPreferences.Shared.UserName = NameBox.Text.Trim();
                if (!string.IsNullOrWhiteSpace(RoleBox?.Text))
                    AppPreferences.Shared.JobRole = RoleBox.Text.Trim();
                if (IndustryBox?.SelectedItem is ComboBoxItem industryItem)
                    AppPreferences.Shared.Industry = industryItem.Content?.ToString() ?? "Technology";
                if (ExperienceLevelBox?.SelectedItem is ComboBoxItem expItem)
                    AppPreferences.Shared.ExperienceLevel = expItem.Content?.ToString() ?? "Mid-Level (3–5 years)";
                break;

            case 2: // Meeting type
                AppPreferences.Shared.MeetingType = _selectedMeetingType;
                break;

            case 3: // Audio
                AppPreferences.Shared.EnableSystemAudio = SystemAudioToggle?.IsOn ?? true;
                if (AudioLangBox?.SelectedItem is ComboBoxItem langItem)
                {
                    var lang = langItem.Content?.ToString() ?? "Auto (Detect)";
                    AppPreferences.Shared.MeetingAudioLanguage = lang == "Auto (Detect)" ? "Auto" : lang;
                }
                break;

            case 4: // AI Preferences
                if (ToneBox?.SelectedItem is ComboBoxItem toneItem)
                    AppPreferences.Shared.ResponseTone = toneItem.Content?.ToString() ?? "Professional";
                if (LengthBox?.SelectedItem is ComboBoxItem lengthItem)
                {
                    var length = lengthItem.Content?.ToString() ?? "Medium";
                    AppPreferences.Shared.ResponseLength = length.StartsWith("Short") ? "Short"
                        : length.StartsWith("Long") ? "Long" : "Medium";
                }
                AppPreferences.Shared.UseBulletPoints = BulletPointsToggle?.IsOn ?? true;
                AppPreferences.Shared.SimpleLanguage = SimpleLangToggle?.IsOn ?? false;
                break;
        }
    }

    private void PopulateRecap()
    {
        var role = AppPreferences.Shared.JobRole;
        var name = AppPreferences.Shared.UserName;
        RecapRole.Text = string.IsNullOrWhiteSpace(name)
            ? $"Role: {role}"
            : $"Profile: {name} — {role}";
        RecapMeetingType.Text = $"Meeting type: {AppPreferences.Shared.MeetingType}";
        var audioState = AppPreferences.Shared.EnableSystemAudio ? "System + Mic" : "Microphone only";
        RecapAudio.Text = $"Audio: {audioState}";
    }

    // ── UI Helpers ────────────────────────────────────────────

    private void UpdateDots()
    {
        var active = new SolidColorBrush(Color.FromArgb(255, 246, 165, 13));   // orange
        var inactive = new SolidColorBrush(Color.FromArgb(60, 255, 255, 255)); // dim white

        Dot0.Fill = _currentPage == 0 ? active : inactive;
        Dot1.Fill = _currentPage == 1 ? active : inactive;
        Dot2.Fill = _currentPage == 2 ? active : inactive;
        Dot3.Fill = _currentPage == 3 ? active : inactive;
        Dot4.Fill = _currentPage == 4 ? active : inactive;
        Dot5.Fill = _currentPage == 5 ? active : inactive;
    }

    private void UpdateNavButtons()
    {
        BackBtn.Visibility = _currentPage > 0 ? Visibility.Visible : Visibility.Collapsed;
        StepCountText.Text = $"{_currentPage + 1} of {TotalPages}";

        NextBtn.Content = _currentPage == TotalPages - 1 ? "Start Using Meeting Flow" : "Continue";
        if (_currentPage == 0) NextBtn.Content = "Get Started";
    }
}
