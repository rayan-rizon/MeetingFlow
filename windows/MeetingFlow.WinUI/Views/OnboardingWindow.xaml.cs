using System;
using System.Runtime.CompilerServices;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OnboardingWindow : Window
{
    public bool Completed { get; private set; }

    public OnboardingWindow()
    {
        this.InitializeComponent();

        Title = "Welcome to Meeting Flow";
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyDarkWindowChrome(this);
        WindowHelper.SetWindowSize(this, 580, 680);

        // No minimize/maximize for onboarding (macOS parity)
        var appWindow = this.AppWindow;
        if (appWindow?.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
        {
            presenter.IsMinimizable = false;
            presenter.IsMaximizable = false;
            presenter.IsResizable = false;
        }

        if (appWindow is not null)
        {
            var displayArea = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(
                appWindow.Id,
                Microsoft.UI.Windowing.DisplayAreaFallback.Nearest);
            var cx = displayArea.WorkArea.X + (displayArea.WorkArea.Width - 580) / 2;
            var cy = displayArea.WorkArea.Y + (displayArea.WorkArea.Height - 680) / 2;
            appWindow.Move(new Windows.Graphics.PointInt32(cx, cy));
        }

        BackBtn.Click += (_, _) => Logic.Back(this);
        NextBtn.Click += (_, _) => Logic.Next(this);
        PagesFlip.SelectionChanged += (_, _) => Logic.SelectionChanged(this);
        MicPermissionBtn.Click += async (_, _) => await Logic.RequestMicAsync(this);
        MtInterview.PointerPressed += (_, _) => Logic.SelectMeetingType(this, MtInterview);
        MtTeam.PointerPressed += (_, _) => Logic.SelectMeetingType(this, MtTeam);
        MtClient.PointerPressed += (_, _) => Logic.SelectMeetingType(this, MtClient);
        MtPresentation.PointerPressed += (_, _) => Logic.SelectMeetingType(this, MtPresentation);
        MtOneOnOne.PointerPressed += (_, _) => Logic.SelectMeetingType(this, MtOneOnOne);
        MtBrainstorm.PointerPressed += (_, _) => Logic.SelectMeetingType(this, MtBrainstorm);
        Closed += (_, _) => Logic.StopDemo(this);

        Logic.Initialize(this);
    }

    private void BackBtn_Click(object sender, RoutedEventArgs e) { }
    private void NextBtn_Click(object sender, RoutedEventArgs e) { }
    private void PagesFlip_SelectionChanged(object sender, SelectionChangedEventArgs e) { }
    private void MeetingType_Pressed(object sender, PointerRoutedEventArgs e) { }
    private async void MicPermissionBtn_Click(object sender, RoutedEventArgs e) { await Task.CompletedTask; }

    private static class Logic
    {
        private const int TotalPages = 6;
        private static readonly ConditionalWeakTable<OnboardingWindow, State> States = new();

        private sealed class State
        {
            public int CurrentPage;
            public string SelectedMeetingType = "Interview";
            public DispatcherTimer? DemoTimer;
            public int DemoStep;
        }

        private static State GetState(OnboardingWindow window) => States.GetOrCreateValue(window);

        public static void Initialize(OnboardingWindow window)
        {
            UpdateDots(window);
            UpdateNavButtons(window);
        }

        public static void Next(OnboardingWindow window)
        {
            var state = GetState(window);
            SaveCurrentPage(window, state);
            if (state.CurrentPage < TotalPages - 1)
            {
                window.PagesFlip.SelectedIndex = ++state.CurrentPage;
            }
            else
            {
                // Seed the active profile from the values collected during onboarding so
                // they actually reach the AI runtime (which reads ProfileManager.ActiveProfile).
                ProfileManager.Shared.SeedFromPreferences();
                AppPreferences.Shared.OnboardingComplete = true;
                window.Completed = true;
                window.Close();
            }
        }

        public static void Back(OnboardingWindow window)
        {
            var state = GetState(window);
            if (state.CurrentPage > 0)
                window.PagesFlip.SelectedIndex = --state.CurrentPage;
        }

        public static void SelectionChanged(OnboardingWindow window)
        {
            var state = GetState(window);
            state.CurrentPage = window.PagesFlip.SelectedIndex;
            UpdateDots(window);
            UpdateNavButtons(window);

            if (state.CurrentPage == 5)
            {
                PopulateRecap(window);
                StartDemo(window, state);
            }
            else
            {
                StopDemo(state);
            }
        }

        public static void SelectMeetingType(OnboardingWindow window, object sender)
        {
            if (sender is Border border && border.Tag is string tag)
            {
                var state = GetState(window);
                state.SelectedMeetingType = tag;
                HighlightMeetingTypeCard(window, tag);
            }
        }

        public static async Task RequestMicAsync(OnboardingWindow window)
        {
            try
            {
                var capture = new Windows.Media.Capture.MediaCapture();
                await capture.InitializeAsync(new Windows.Media.Capture.MediaCaptureInitializationSettings
                {
                    StreamingCaptureMode = Windows.Media.Capture.StreamingCaptureMode.Audio
                });
                capture.Dispose();
                window.MicPermissionBtn.Content = "Microphone Access Granted \u2713";
                window.MicPermissionBtn.IsEnabled = false;
            }
            catch
            {
                window.MicPermissionBtn.Content = "Permission Denied \u2014 Check Windows Settings";
            }
        }

        private static void UpdateDots(OnboardingWindow window)
        {
            var state = GetState(window);
            var active = new SolidColorBrush(Color.FromArgb(255, 246, 165, 13));
            var inactive = new SolidColorBrush(Color.FromArgb(46, 255, 255, 255));

            // macOS capsule dots: current = 24px wide, others = 8px wide
            Border[] dots = { window.Dot0, window.Dot1, window.Dot2, window.Dot3, window.Dot4, window.Dot5 };
            for (int i = 0; i < dots.Length; i++)
            {
                var dot = dots[i];
                bool isCurrent = i == state.CurrentPage;
                bool isCompleted = i <= state.CurrentPage;
                dot.Background = isCompleted ? active : inactive;
                dot.Width = isCurrent ? 24 : 8;
            }
        }

        private static void UpdateNavButtons(OnboardingWindow window)
        {
            var state = GetState(window);
            window.BackBtn.Visibility = state.CurrentPage > 0 ? Visibility.Visible : Visibility.Collapsed;
            window.StepCountText.Text = $"{state.CurrentPage + 1} of {TotalPages}";
            window.NextBtn.Content = state.CurrentPage == TotalPages - 1 ? "Start Using Meeting Flow" : "Continue";

            if (state.CurrentPage == 0)
                window.NextBtn.Content = "Get Started";
        }

        private static void SaveCurrentPage(OnboardingWindow window, State state)
        {
            switch (state.CurrentPage)
            {
                case 1:
                    if (!string.IsNullOrWhiteSpace(window.NameBox?.Text))
                        AppPreferences.Shared.UserName = window.NameBox.Text.Trim();
                    if (!string.IsNullOrWhiteSpace(window.RoleBox?.Text))
                        AppPreferences.Shared.JobRole = window.RoleBox.Text.Trim();
                    if (window.IndustryBox?.SelectedItem is ComboBoxItem industryItem)
                        AppPreferences.Shared.Industry = industryItem.Content?.ToString() ?? "Technology";
                    if (window.ExperienceLevelBox?.SelectedItem is ComboBoxItem expItem)
                        AppPreferences.Shared.ExperienceLevel = expItem.Content?.ToString() ?? "Mid-Level (3–5 years)";
                    break;

                case 2:
                    AppPreferences.Shared.MeetingType = state.SelectedMeetingType;
                    break;

                case 3:
                    AppPreferences.Shared.EnableSystemAudio = window.SystemAudioToggle?.IsOn ?? true;
                    if (window.AudioLangBox?.SelectedItem is ComboBoxItem langItem)
                    {
                        var lang = langItem.Content?.ToString() ?? "Auto (Detect)";
                        AppPreferences.Shared.MeetingAudioLanguage = lang == "Auto (Detect)" ? "Auto-detect" : lang;
                    }
                    break;

                case 4:
                    if (window.ToneBox?.SelectedItem is ComboBoxItem toneItem)
                        AppPreferences.Shared.ResponseTone = toneItem.Content?.ToString() ?? "Professional";
                    if (window.LengthBox?.SelectedItem is ComboBoxItem lengthItem)
                    {
                        var length = lengthItem.Content?.ToString() ?? "Medium";
                        AppPreferences.Shared.ResponseLength = length.StartsWith("Short") ? "Short"
                            : length.StartsWith("Long") ? "Long" : "Medium";
                    }
                    AppPreferences.Shared.UseBulletPoints = window.BulletPointsToggle?.IsOn ?? true;
                    AppPreferences.Shared.SimpleLanguage = window.SimpleLangToggle?.IsOn ?? false;
                    break;
            }
        }

        /// <summary>
        /// Copy the onboarding values from AppPreferences into the active UserProfile so
        /// they shape AI responses. Delegates to ProfileManager.SeedFromPreferences.
        /// </summary>
        private static void SeedActiveProfileFromPreferences()
            => ProfileManager.Shared.SeedFromPreferences();

        private static void PopulateRecap(OnboardingWindow window)
        {
            var role = AppPreferences.Shared.JobRole;
            var name = AppPreferences.Shared.UserName;
            window.RecapRole.Text = string.IsNullOrWhiteSpace(name)
                ? $"Role: {role}"
                : $"Profile: {name} — {role}";
            window.RecapMeetingType.Text = $"Meeting type: {AppPreferences.Shared.MeetingType}";
            var audioState = AppPreferences.Shared.EnableSystemAudio ? "System + Mic" : "Microphone only";
            window.RecapAudio.Text = $"Audio: {audioState}";
        }

        private static void StartDemo(OnboardingWindow window, State state)
        {
            StopDemo(state);
            state.DemoStep = 0;
            RenderDemo(window, state.DemoStep);
            state.DemoTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(950) };
            state.DemoTimer.Tick += (_, _) =>
            {
                state.DemoStep = state.DemoStep >= 5 ? 0 : state.DemoStep + 1;
                RenderDemo(window, state.DemoStep);
            };
            state.DemoTimer.Start();
        }

        public static void StopDemo(OnboardingWindow window) => StopDemo(GetState(window));

        private static void StopDemo(State state)
        {
            state.DemoTimer?.Stop();
            state.DemoTimer = null;
        }

        private static void RenderDemo(OnboardingWindow window, int step)
        {
            window.DemoTranscriptPanel.Opacity = step >= 1 ? 1 : 0;
            window.DemoStatusDot.Fill = new SolidColorBrush(step >= 2 ? Color.FromArgb(255, 16, 185, 129) : Color.FromArgb(51, 255, 255, 255));
            window.DemoStatusText.Text = step >= 2 ? "Listening…" : "Ready";
            window.DemoCandidateText.Opacity = step >= 3 ? 1 : 0;
            window.DemoResponseCard.Opacity = step >= 4 ? 1 : 0;
            window.DemoResponseText.Text = step switch
            {
                4 => "Architecting answer…",
                5 => "I have 4+ years of Swift experience, building production iOS apps with SwiftUI and Combine.",
                _ => "Architecting answer…"
            };
            window.DemoHintText.Foreground = new SolidColorBrush(step >= 5 ? Color.FromArgb(255, 246, 165, 13) : Color.FromArgb(102, 255, 255, 255));
        }

        private static void HighlightMeetingTypeCard(OnboardingWindow window, string selected)
        {
            var cards = new[] { window.MtInterview, window.MtTeam, window.MtClient, window.MtPresentation, window.MtOneOnOne, window.MtBrainstorm };
            var tags = new[] { "Interview", "Team Meeting", "Client Call", "Presentation", "One-on-One", "Brainstorm" };
            var accentBrush = new SolidColorBrush(Color.FromArgb(255, 91, 155, 255));
            var inactiveBrush = new SolidColorBrush(Color.FromArgb(40, 255, 255, 255));

            for (int i = 0; i < cards.Length; i++)
            {
                bool isSelected = tags[i] == selected;
                cards[i].BorderThickness = new Thickness(isSelected ? 2 : 1);
                cards[i].BorderBrush = isSelected ? accentBrush : inactiveBrush;
                cards[i].Background = isSelected
                    ? new SolidColorBrush(Color.FromArgb(26, 91, 155, 255))
                    : new SolidColorBrush(Color.FromArgb(10, 255, 255, 255));
            }
        }
    }
}
