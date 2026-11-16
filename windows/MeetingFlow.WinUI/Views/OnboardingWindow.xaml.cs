using System;
using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Linq;
using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// First-run setup. Two panes: the left asks one thing at a time, the right shows what that choice
/// does. Five screens: Welcome, Use case, Access, Account, Ready. macOS parity: <c>OnboardingView</c>.
/// The step is saved so a relaunch resumes where the person left off, and the palette follows the
/// Windows setting (Ember in dark mode, Paper in light).
/// </summary>
public sealed partial class OnboardingWindow : Window
{
    private readonly OnboardingState _state = new();
    private FrameworkElement[] _pages = Array.Empty<FrameworkElement>();
    private FrameworkElement[] _stages = Array.Empty<FrameworkElement>();
    private readonly OnboardingOverlayPreview _useCasePreview = new();
    private readonly OnboardingOverlayPreview _readyPreview = new();
    private readonly OnboardingControlBarPreview _readyBar = new();
    private int _presses;
    private readonly MicrophoneLevelProbe _micProbe = new();
    private readonly Rectangle[] _meterBars = new Rectangle[22];
    private readonly float[] _levels = new float[22];
    private readonly ToggleButton[] _useCaseButtons = new ToggleButton[4];
    private DispatcherQueueTimer? _pollTimer;
    private DispatcherQueueTimer? _signedInTimer;
    private bool _closed;
    private bool _windowActive = true;
    private bool _overlayVisible = true;
    private bool _heroStarted;
    private string _outputLanguage = "English";
    private string _audioLanguage = "Auto-detect";
    private readonly bool _animate = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
    private ToggleButton[] _shortcutKeyButtons = Array.Empty<ToggleButton>();
    private Windows.Media.Playback.MediaPlayer? _heroMedia;
    private static readonly string[] Roles = { "Software Engineer", "Product Manager", "Data", "Design", "Finance", "Marketing", "Sales", "Other" };
    private static readonly string[] Experiences = { "0–1", "1–3", "3–5", "5–8", "8–12", "12+" };

    public bool Completed { get; private set; }

    /// <summary>Opened only to sign back in (setup was finished before): close once signed in.</summary>
    private readonly bool _closeAfterSignIn;

    public OnboardingWindow() : this(false, false) { }

    public OnboardingWindow(bool startAtAccount, bool closeAfterSignIn)
    {
        _closeAfterSignIn = closeAfterSignIn;
        InitializeComponent();
        ThemeManager.Initialize(this);
        WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
        void OnPreferences(object? _, PropertyChangedEventArgs e)
        {
            if (_closed) return;
            if (e.PropertyName is null or "" or nameof(AppPreferences.StealthMode))
                DispatcherQueue.TryEnqueue(() => { if (!_closed) WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode); });
        }
        AppPreferences.Shared.PropertyChanged += OnPreferences;
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(DragRegion);
        WindowHelper.ApplyWindowChrome(this, ThemeManager.IsDark);
        if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
        {
            // Close and minimize both work: setup can be tucked away while the person opens Windows Settings.
            presenter.IsMinimizable = true; presenter.IsMaximizable = false; presenter.IsResizable = false;
        }
        var scale = WindowHelper.GetRasterizationScale(this);
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea;
        AppWindow.ResizeClient(new Windows.Graphics.SizeInt32((int)Math.Min(940 * scale, area.Width - 40), (int)Math.Min(640 * scale, area.Height - 60)));
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X + (area.Width - AppWindow.Size.Width) / 2, area.Y + (area.Height - AppWindow.Size.Height) / 2));
        AppWindow.TitleBar.ButtonBackgroundColor = Windows.UI.Color.FromArgb(0, 0, 0, 0);
        AppWindow.TitleBar.ButtonInactiveBackgroundColor = Windows.UI.Color.FromArgb(0, 0, 0, 0);
        ApplyCaptionButtonColors();

        _pages = new FrameworkElement[] { WelcomePage, UseCasePage, AccessPage, AccountPage, ReadyPage };
        _stages = new FrameworkElement[] { WelcomeStage, UseCaseStage, AccessStage, AccountStage, ReadyStage };
        UseCaseOverlayHost.Content = _useCasePreview;
        ReadyOverlayHost.Content = _readyPreview;
        ReadyBarHost.Content = _readyBar;
        var shortcut = ShortcutCatalog.Label("toggle");
        _useCasePreview.ShortcutLabel = shortcut; _readyPreview.ShortcutLabel = shortcut; _readyBar.ShortcutLabel = shortcut;
        ReadyGhostText.Text = $"Transcript closed. Press {shortcut} to open it.";
        ReadyTip.Text = $"Tip: {ShortcutCatalog.Label("cheatSheet")} shows all shortcuts";

        ApplyAppIcon();
        BuildUseCaseRows(); BuildChips(); BuildMeter(); BuildShortcutKeys(shortcut); BuildLanguages();

        // Resume where a relaunch left off, and remember a use case already chosen.
        if (OnboardingUseCases.TryParse(AppPreferences.Shared.OnboardingUseCase, out var chosen)) SelectUseCase(chosen, persist: false);
        _state.GoTo(OnboardingState.ResumeStep(AppPreferences.Shared.OnboardingStep, SupabaseService.Shared.IsAuthenticated));
        if (startAtAccount && !SupabaseService.Shared.IsAuthenticated) _state.GoTo(OnboardingStep.Account);
        if (RuntimeLaunchOptions.OnboardingStep is { } previewStep)
        {
            SelectUseCase(OnboardingUseCase.Meeting, persist: false);
            _state.GoTo((OnboardingStep)previewStep);
        }
        RefreshMicrophoneStatus();

        SupabaseService.Shared.PropertyChanged += AuthenticationChanged;
        OnboardingSignals.ShortcutPressed += OnShortcutPressed;
        // Brushes built in code are resolved for the current palette, so refresh them when it changes.
        RootGrid.ActualThemeChanged += (_, _) => { ApplyPreviewTheme(); UpdatePreviewChips(); UpdateMicrophoneUi(); ApplyCaptionButtonColors(); };
        Activated += (_, args) =>
        {
            _windowActive = args.WindowActivationState != WindowActivationState.Deactivated;
            UpdateHeroPlayback();
            if (_windowActive) RefreshMicrophoneStatus();
        };
        Closed += (_, _) =>
        {
            _closed = true;
            AppPreferences.Shared.PropertyChanged -= OnPreferences;
            _pollTimer?.Stop(); _signedInTimer?.Stop();
            _useCasePreview.Stop(); _readyPreview.Stop(); StopMicMeter();
            _heroMedia?.Pause(); _heroMedia?.Dispose(); _heroMedia = null;
            SupabaseService.Shared.PropertyChanged -= AuthenticationChanged;
            OnboardingSignals.ShortcutPressed -= OnShortcutPressed;
        };
        // Permission switches flip as soon as Windows reports access, including when the person
        // turns it on in Windows Settings beside this window.
        _pollTimer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        _pollTimer.Interval = TimeSpan.FromSeconds(1); _pollTimer.IsRepeating = true;
        _pollTimer.Tick += (_, _) => { if (_state.Step is OnboardingStep.Access or OnboardingStep.Ready) RefreshMicrophoneStatus(); };
        _pollTimer.Start();

        ApplyPreviewTheme();
        Render(false);
        _state.AdvancePastAccount(SupabaseService.Shared.IsAuthenticated);
    }

    // ── Build ────────────────────────────────────────────────────────────

    private static readonly (OnboardingUseCase Case, string Glyph)[] UseCaseGlyphs =
    {
        // macOS: person.crop.circle, person.2, headphones, display.
        (OnboardingUseCase.Interview, "ph:user-circle"), (OnboardingUseCase.Meeting, "ph:users"),
        (OnboardingUseCase.ClientCall, "ph:headphones"), (OnboardingUseCase.Presentation, "ph:desktop"),
    };

    private void BuildUseCaseRows()
    {
        for (int i = 0; i < UseCaseGlyphs.Length; i++)
        {
            var (useCase, glyph) = UseCaseGlyphs[i];
            var text = new StackPanel { Spacing = 2 };
            text.Children.Add(new TextBlock { Text = OnboardingUseCases.Title(useCase), Style = (Style)OnboardingScope.Resources["ObRowTitle"] });
            text.Children.Add(new TextBlock { Text = OnboardingUseCases.Detail(useCase), Style = (Style)OnboardingScope.Resources["ObRowDetail"] });
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
            row.Children.Add(new MeetingFlow.WinUI.Controls.AppIcon { Glyph = glyph, FontSize = 18, Width = 24, VerticalAlignment = VerticalAlignment.Center, Foreground = ThemeBrush("ObFg") });
            row.Children.Add(text);
            var button = new ToggleButton { Style = (Style)OnboardingScope.Resources["ObOption"], Content = row };
            AutomationProperties.SetName(button, $"{OnboardingUseCases.Title(useCase)}. {OnboardingUseCases.Detail(useCase)}");
            var captured = useCase;
            button.Click += (_, _) => SelectUseCase(captured, persist: true);
            _useCaseButtons[i] = button;
            UseCaseList.Children.Add(button);
        }
    }

    private void BuildChips()
    {
        foreach (var role in Roles)
        {
            var chip = new ToggleButton { Style = (Style)OnboardingScope.Resources["ObChip"], Content = role };
            chip.Click += (_, _) =>
            {
                _state.Role = chip.IsChecked == true ? role : "";
                foreach (var other in RoleChips.Children.OfType<ToggleButton>()) if (other != chip) other.IsChecked = false;
                CustomRoleBox.Visibility = _state.Role == "Other" ? Visibility.Visible : Visibility.Collapsed;
                if (_state.Role == "Other") CustomRoleBox.Focus(FocusState.Programmatic);
                UpdatePreviewChips();
            };
            RoleChips.Children.Add(chip);
        }
        for (int i = 0; i < Experiences.Length; i++)
        {
            var option = Experiences[i];
            var chip = new ToggleButton { Style = (Style)OnboardingScope.Resources["ObChip"], Content = option, HorizontalAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetName(chip, $"{option} years");
            Grid.SetColumn(chip, i % 3); Grid.SetRow(chip, i / 3);
            chip.Click += (_, _) =>
            {
                _state.Experience = chip.IsChecked == true ? option : "";
                foreach (var other in ExperienceChips.Children.OfType<ToggleButton>()) if (other != chip) other.IsChecked = false;
                UpdatePreviewChips();
            };
            ExperienceChips.Children.Add(chip);
        }
    }

    private void BuildLanguages()
    {
        var names = SupportedLanguageOption.All.Select(option => option.DisplayName).ToList();
        // Both menus start from the PC's own language, so they read as a guess that can be changed.
        var suggested = SupportedLanguageOption.All.FirstOrDefault(option => option.Code == CultureInfo.CurrentUICulture.TwoLetterISOLanguageName)?.DisplayName ?? "English";
        _outputLanguage = suggested; _audioLanguage = suggested;
        OutputLanguageBox.ItemsSource = names; OutputLanguageBox.SelectedItem = suggested;
        AudioLanguageBox.ItemsSource = new[] { "Auto-detect" }.Concat(names).ToList(); AudioLanguageBox.SelectedItem = suggested;
    }

    private void BuildMeter()
    {
        for (int i = 0; i < _meterBars.Length; i++)
        {
            _meterBars[i] = new Rectangle { Width = 3, Height = 4, RadiusX = 1.5, RadiusY = 1.5, VerticalAlignment = VerticalAlignment.Bottom, Fill = ThemeBrush("ObLine2") };
            MicMeter.Children.Add(_meterBars[i]);
        }
    }

    private void BuildShortcutKeys(string shortcut)
    {
        var keys = OnboardingState.KeyCaps(shortcut);
        var buttons = new System.Collections.Generic.List<ToggleButton>();
        for (int i = 0; i < keys.Length; i++)
        {
            if (i > 0) ShortcutKeys.Children.Add(new TextBlock { Style = (Style)OnboardingScope.Resources["ObPlus"] });
            var key = new ToggleButton { Style = (Style)OnboardingScope.Resources["ObKey"], Content = keys[i], MinWidth = keys[i].Length > 1 ? 92 : 54 };
            AutomationProperties.SetName(key, keys[i]);
            key.Click += (_, _) => PressShortcut();
            ShortcutKeys.Children.Add(key);
            buttons.Add(key);
        }
        _shortcutKeyButtons = buttons.ToArray();
    }

    /// <summary>Resolve a palette brush for code-built elements; they refresh when the theme changes.</summary>
    private Brush ThemeBrush(string key)
    {
        var theme = RootGrid.ActualTheme == ElementTheme.Light ? "Light" : "Dark";
        ResourceDictionary? palette = null;
        if (OnboardingScope.Resources.ThemeDictionaries.TryGetValue(theme, out object? entry)) palette = entry as ResourceDictionary;
        object? found = null;
        if (palette is not null && palette.TryGetValue(key, out found) && found is Brush brush) return brush;
        return new SolidColorBrush(Windows.UI.Color.FromArgb(255, 128, 128, 128));
    }

    // ── Use case ─────────────────────────────────────────────────────────

    private void SelectUseCase(OnboardingUseCase useCase, bool persist)
    {
        _state.UseCase = useCase;
        for (int i = 0; i < _useCaseButtons.Length; i++) _useCaseButtons[i].IsChecked = UseCaseGlyphs[i].Case == useCase;
        if (useCase != OnboardingUseCase.Interview)
        {
            _state.Role = ""; _state.CustomRole = ""; _state.Experience = ""; CustomRoleBox.Text = "";
            foreach (var chip in RoleChips.Children.OfType<ToggleButton>()) chip.IsChecked = false;
            foreach (var chip in ExperienceChips.Children.OfType<ToggleButton>()) chip.IsChecked = false;
            CustomRoleBox.Visibility = Visibility.Collapsed;
        }
        RoleSection.Visibility = useCase == OnboardingUseCase.Interview ? Visibility.Visible : Visibility.Collapsed;
        if (persist && !RuntimeLaunchOptions.ReviewUI) AppPreferences.Shared.OnboardingUseCase = useCase.ToString();
        UpdateUseCaseStage(animateSample: true);
        UpdatePrimary();
    }

    private void FineTune_Click(object sender, RoutedEventArgs e)
    {
        var open = FineTunePanel.Visibility != Visibility.Visible;
        FineTunePanel.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        if (FineTuneChevron.RenderTransform is RotateTransform rotate) rotate.Angle = open ? 180 : 0;
        if (open && _animate) Reveal(FineTunePanel, rise: -4);
    }

    private void CustomRole_Changed(object sender, TextChangedEventArgs e)
    {
        _state.CustomRole = CustomRoleBox.Text;
        UpdatePreviewChips();
    }

    private void Language_Changed(object sender, SelectionChangedEventArgs e)
    {
        _outputLanguage = OutputLanguageBox.SelectedItem?.ToString() ?? _outputLanguage;
        _audioLanguage = AudioLanguageBox.SelectedItem?.ToString() ?? _audioLanguage;
        UpdatePreviewChips();
    }

    private string ResolvedRole => (_state.Role == "Other" ? _state.CustomRole : _state.Role).Trim();

    private void UpdateUseCaseStage(bool animateSample)
    {
        UseCaseHint.Visibility = _state.UseCase is null ? Visibility.Visible : Visibility.Collapsed;
        UseCaseOverlayHost.Opacity = _state.UseCase is null ? 0.4 : 1;
        if (animateSample || _state.Step == OnboardingStep.UseCase)
            _useCasePreview.Play(OnboardingUseCases.Sample(_state.UseCase), _animate && _state.UseCase is not null);
        UpdatePreviewChips();
    }

    private void UpdatePreviewChips()
    {
        if (PreviewChips is null) return;
        PreviewChips.Children.Clear();
        PreviewChips.Visibility = _state.UseCase is null ? Visibility.Collapsed : Visibility.Visible;
        if (_state.UseCase is OnboardingUseCase useCase) AddChip(OnboardingUseCases.Title(useCase), emphasized: true);
        if (ResolvedRole.Length > 0) AddChip(ResolvedRole + (_state.Experience.Length > 0 ? $" · {_state.Experience} yrs" : ""));
        AddChip($"Answers in {_outputLanguage}");
        AddChip($"Hearing {_audioLanguage}");
        UpdateProfileRows();
    }

    private void AddChip(string text, bool emphasized = false) =>
        PreviewChips.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(20), BorderThickness = new Thickness(1), Padding = new Thickness(11, 4, 11, 4),
            BorderBrush = ThemeBrush(emphasized ? "ObLine2" : "ObLine"),
            Child = new TextBlock { Text = text, FontSize = 11.5, Foreground = ThemeBrush(emphasized ? "ObFg" : "ObMuted") },
        });

    // ── Microphone ───────────────────────────────────────────────────────

    private void RefreshMicrophoneStatus()
    {
        var status = Windows.Devices.Enumeration.DeviceAccessStatus.Unspecified;
        try { status = Windows.Devices.Enumeration.DeviceAccessInformation.CreateFromDeviceClass(Windows.Devices.Enumeration.DeviceClass.AudioCapture).CurrentStatus; } catch { }
        var granted = status == Windows.Devices.Enumeration.DeviceAccessStatus.Allowed;
        var blocked = status is Windows.Devices.Enumeration.DeviceAccessStatus.DeniedByUser or Windows.Devices.Enumeration.DeviceAccessStatus.DeniedBySystem;
        // A successful MediaCapture initialization in this session also counts as granted.
        if (!granted && _state.MicrophoneGranted && !blocked) granted = true;
        if (granted == _state.MicrophoneGranted && blocked == _state.MicrophoneBlocked) return;
        _state.MicrophoneGranted = granted; _state.MicrophoneBlocked = blocked;
        UpdateMicrophoneUi();
    }

    private void UpdateMicrophoneUi()
    {
        MicSwitch.IsChecked = _state.MicrophoneGranted;
        MicSwitch.IsEnabled = !_state.MicrophoneGranted;
        MicMeter.Visibility = _state.MicrophoneGranted ? Visibility.Visible : Visibility.Collapsed;
        MicSettingsLink.Visibility = _state.MicrophoneBlocked && !_state.MicrophoneGranted ? Visibility.Visible : Visibility.Collapsed;
        MicDetail.Text = _state.MicrophoneGranted ? "Allowed. Say something to test it."
            : _state.MicrophoneBlocked ? "Off. Turn it on in Windows Settings."
            : "Hears you.";
        ReadyMicDot.Fill = ThemeBrush(_state.MicrophoneGranted ? "ObOk" : "ObFaint");
        ReadyMicText.Text = _state.MicrophoneGranted ? "Allowed" : _state.MicrophoneBlocked ? "Off in Windows Settings" : "Not allowed yet";
        ReadyMicFix.Visibility = _state.MicrophoneGranted ? Visibility.Collapsed : Visibility.Visible;
        if (_state.MicrophoneGranted && _state.Step == OnboardingStep.Access) StartMicMeter(); else if (!_state.MicrophoneGranted) StopMicMeter();
        UpdateProfileRows();
        UpdatePrimary();
    }

    private async void RequestMicrophone()
    {
        if (_state.MicrophoneGranted || _state.CheckingMicrophone) return;
        if (_state.MicrophoneBlocked) { await OpenMicrophoneSettings(); return; }
        _state.CheckingMicrophone = true; UpdatePrimary();
        try
        {
            using var capture = new Windows.Media.Capture.MediaCapture();
            await capture.InitializeAsync(new Windows.Media.Capture.MediaCaptureInitializationSettings { StreamingCaptureMode = Windows.Media.Capture.StreamingCaptureMode.Audio });
            _state.MicrophoneGranted = true; _state.MicrophoneBlocked = false;
        }
        catch (Exception ex)
        {
            AppLogger.UI.Warning($"Microphone setup failed: {ex.Message}");
            // Windows has no prompt for desktop apps: a refusal means the privacy switch is off.
            _state.MicrophoneBlocked = true;
        }
        finally
        {
            _state.CheckingMicrophone = false;
            if (!_closed) UpdateMicrophoneUi();
        }
    }

    private static async System.Threading.Tasks.Task OpenMicrophoneSettings()
    {
        try { await Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:privacy-microphone")); }
        catch (Exception ex) { AppLogger.UI.Warning($"Could not open Windows Settings: {ex.Message}"); }
    }

    private void MicSwitch_Click(object sender, RoutedEventArgs e)
    {
        // The switch only turns on when Windows reports access; a press asks (or opens Settings).
        MicSwitch.IsChecked = _state.MicrophoneGranted;
        RequestMicrophone();
    }

    private async void OpenMicSettings_Click(object sender, RoutedEventArgs e) => await OpenMicrophoneSettings();
    private async void ReadyMicFix_Click(object sender, RoutedEventArgs e)
    {
        if (_state.MicrophoneBlocked) await OpenMicrophoneSettings(); else RequestMicrophone();
    }

    private void StartMicMeter()
    {
        if (_micProbe.IsRunning) return;
        _micProbe.Level -= OnMicLevel; _micProbe.Level += OnMicLevel;
        _micProbe.Start();
    }

    private void StopMicMeter()
    {
        _micProbe.Level -= OnMicLevel;
        _micProbe.Stop();
    }

    private void OnMicLevel(float level, bool speech) =>
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_closed || !_micProbe.IsRunning) return;
            Array.Copy(_levels, 1, _levels, 0, _levels.Length - 1);
            _levels[^1] = level;
            for (int i = 0; i < _meterBars.Length; i++)
            {
                var value = Math.Clamp(_levels[i], 0, 1);
                _meterBars[i].Height = 4 + value * 14;
                _meterBars[i].Fill = ThemeBrush(value > 0.5 ? "ObFg" : "ObLine2");
            }
        });

    // ── Account ──────────────────────────────────────────────────────────

    private void AuthenticationChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(SupabaseService.IsAuthenticated)) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_closed || _state.Step != OnboardingStep.Account || !SupabaseService.Shared.IsAuthenticated) return;
            ShowSignedIn();
            // Signed in here: let the confirmation play, then move on. The guards re-check after the wait.
            _signedInTimer?.Stop();
            _signedInTimer = DispatcherQueue.CreateTimer();
            _signedInTimer.Interval = TimeSpan.FromMilliseconds(_animate ? 900 : 300); _signedInTimer.IsRepeating = false;
            _signedInTimer.Tick += (_, _) =>
            {
                if (_closed) return;
                // Someone who only signed back in has nothing left to set up.
                if (_closeAfterSignIn) { Close(); return; }
                if (_state.AdvancePastAccount(SupabaseService.Shared.IsAuthenticated)) Render();
            };
            _signedInTimer.Start();
        });
    }

    private void ShowSignedIn()
    {
        AccountTitle.Text = "You're signed in";
        AccountSubtitle.Text = "Your setup is saved.";
        AuthHost.Visibility = Visibility.Collapsed;
        UpdateProfileRows(); UpdatePrimary();
    }

    // ── Ready ────────────────────────────────────────────────────────────

    private void OnShortcutPressed() { if (!_closed && _state.Step == OnboardingStep.Ready) PressShortcut(); }

    /// <summary>
    /// The key caps press down, the transcript hides or shows, and the bar's button follows. The toggle is
    /// instant: a shortcut is used constantly, so it never animates.
    /// </summary>
    private void PressShortcut()
    {
        foreach (var key in _shortcutKeyButtons) key.IsChecked = true;
        _presses++;
        _overlayVisible = !_overlayVisible;
        ReadyOverlayHost.Visibility = _overlayVisible ? Visibility.Visible : Visibility.Collapsed;
        ReadyGhost.Visibility = _overlayVisible ? Visibility.Collapsed : Visibility.Visible;
        if (_overlayVisible) _readyPreview.Play(OnboardingUseCases.Sample(_state.UseCase), animate: false);
        _readyBar.SetState(_overlayVisible, shortcutDown: true);
        PressIdleIcon.Visibility = Visibility.Collapsed; PressDoneIcon.Visibility = Visibility.Visible;
        PressStatus.Text = _overlayVisible ? "Transcript open" : "Transcript closed. Press again to open it";
        var release = DispatcherQueue.CreateTimer();
        release.Interval = TimeSpan.FromMilliseconds(140); release.IsRepeating = false;
        release.Tick += (_, _) =>
        {
            foreach (var key in _shortcutKeyButtons) key.IsChecked = false;
            _readyBar.SetState(_overlayVisible, shortcutDown: false);
        };
        release.Start();
    }

    // ── Profile card ─────────────────────────────────────────────────────

    private bool _checkShown;

    /// <summary>Signed in: a check pops in over a soft ring with the line under it, in place of the setup summary.</summary>
    private void ShowSignedInConfirmation(bool signedIn)
    {
        AccountSummary.Visibility = signedIn ? Visibility.Collapsed : Visibility.Visible;
        SignedInCheck.Visibility = signedIn ? Visibility.Visible : Visibility.Collapsed;
        if (!signedIn) { _checkShown = false; return; }
        if (_checkShown) return;
        _checkShown = true;
        if (!_animate) return;
        var story = new Storyboard();
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckRing.RenderTransform, "ScaleX", 0.6, 1, 450));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckRing.RenderTransform, "ScaleY", 0.6, 1, 450));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckRing, "Opacity", 0, 0.35, 350));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckDisc.RenderTransform, "ScaleX", 0.4, 1, 450));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckDisc.RenderTransform, "ScaleY", 0.4, 1, 450));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckGlyph.RenderTransform, "ScaleX", 0.2, 1, 450));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckGlyph.RenderTransform, "ScaleY", 0.2, 1, 450));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckGlyph, "Opacity", 0, 1, 300));
        story.Children.Add(OnboardingOverlayPreview.Spline(CheckLabel, "Opacity", 0, 1, 400));
        story.Begin();
    }

    private void UpdateProfileRows()
    {
        ShowSignedInConfirmation(SupabaseService.Shared.IsAuthenticated);
        if (PfUseCase is null) return;
        var signedIn = SupabaseService.Shared.IsAuthenticated;
        PfUseCase.Text = _state.UseCase is OnboardingUseCase useCase ? OnboardingUseCases.Title(useCase) : "General";
        PfRole.Text = ResolvedRole.Length == 0 ? "Not set" : ResolvedRole + (_state.Experience.Length > 0 ? $" · {_state.Experience} yrs" : "");
        PfAnswers.Text = _outputLanguage; PfHearing.Text = _audioLanguage;
        PfMic.Text = _state.MicrophoneGranted ? "On" : "Skipped"; PfMicDot.Visibility = _state.MicrophoneGranted ? Visibility.Visible : Visibility.Collapsed;
        PfCall.Text = "On"; PfCallDot.Visibility = Visibility.Visible;
        SyncPill.Text = signedIn ? "Saves on finish" : "Not saved";
        AccountNote.Text = signedIn ? "Saved to your account when you finish" : "Saved to your account once you sign in";
    }

    // ── Navigation ───────────────────────────────────────────────────────

    private void Next_Click(object sender, RoutedEventArgs e)
    {
        _state.SignedIn = SupabaseService.Shared.IsAuthenticated;
        if (!_state.CanProceed) return;
        switch (_state.Step)
        {
            case OnboardingStep.Access when !_state.MicrophoneGranted:
                RequestMicrophone();
                return;
            case OnboardingStep.Ready:
                Finish();
                return;
        }
        if (_state.Advance()) { _state.AdvancePastAccount(SupabaseService.Shared.IsAuthenticated); Render(); }
    }

    private void Back_Click(object sender, RoutedEventArgs e) { if (_state.Back()) Render(); }

    // No skip: the microphone and an account are required, so neither screen offers a way around them.
    private void Skip_Click(object sender, RoutedEventArgs e) { }

    /// <summary>Writes the setup choices into the active profile. Runs on finish and when the
    /// window is closed as a skip, so setup is never marked complete with the profile unapplied.</summary>
    public void CommitProfile()
    {
        if (RuntimeLaunchOptions.ReviewUI) return;
        var profile = ProfileManager.Shared.ActiveProfile;
        if (_state.UseCase is OnboardingUseCase useCase) profile.MeetingType = OnboardingUseCases.MeetingType(useCase);
        if (ResolvedRole.Length > 0) profile.Role = ResolvedRole;
        if (_state.Experience.Length > 0) profile.ExperienceLevel = $"{_state.Experience} years";
        profile.InterviewLanguage = SupportedLanguageOption.All.FirstOrDefault(option => option.DisplayName == _outputLanguage)?.Code ?? "en";
        ProfileManager.Shared.SaveProfile(profile);
        AppPreferences.Shared.MeetingAudioLanguage = _audioLanguage;
        ConversationContextManager.Shared.InvalidateSystemPromptCache();
    }

    private void Finish()
    {
        if (!RuntimeLaunchOptions.ReviewUI)
        {
            CommitProfile();
            AppPreferences.Shared.OnboardingStep = 0;
            AppPreferences.Shared.OnboardingComplete = true;
        }
        Completed = true; Close();
    }

    // ── Render ───────────────────────────────────────────────────────────

    private void Render(bool animate = true)
    {
        _useCasePreview.Stop(); _readyPreview.Stop();
        var index = (int)_state.Step;
        if (!RuntimeLaunchOptions.ReviewUI) AppPreferences.Shared.OnboardingStep = index;
        for (int i = 0; i < _pages.Length; i++)
        {
            _pages[i].Visibility = i == index ? Visibility.Visible : Visibility.Collapsed;
            _stages[i].Visibility = i == index ? Visibility.Visible : Visibility.Collapsed;
        }
        ProgressFill.Width = 380.0 * (index + 1) / 5;
        StepCounter.Text = $"{index + 1} / 5";
        var signedIn = SupabaseService.Shared.IsAuthenticated;
        BackBtn.Visibility = _state.Step == OnboardingStep.Welcome || (_state.Step == OnboardingStep.Account && signedIn) ? Visibility.Collapsed : Visibility.Visible;
        AutomationProperties.SetHelpText(NextBtn, $"Step {index + 1} of 5");

        switch (_state.Step)
        {
            case OnboardingStep.UseCase: UpdateUseCaseStage(animateSample: true); break;
            case OnboardingStep.Access: UpdateMicrophoneUi(); break;
            case OnboardingStep.Account:
                if (signedIn) ShowSignedIn(); else { AuthHost.Visibility = Visibility.Visible; AccountTitle.Text = "Sign in or sign up"; AccountSubtitle.Text = "You need an account to get answers."; }
                UpdateProfileRows();
                break;
            case OnboardingStep.Ready:
                _overlayVisible = true; _presses = 0; ReadyOverlayHost.Visibility = Visibility.Visible; ReadyGhost.Visibility = Visibility.Collapsed;
                PressIdleIcon.Visibility = Visibility.Visible; PressDoneIcon.Visibility = Visibility.Collapsed; PressStatus.Text = "Waiting for you to press it";
                _readyBar.SetState(true, shortcutDown: false);
                _readyPreview.Play(OnboardingUseCases.Sample(_state.UseCase), _animate);
                UpdateMicrophoneUi();
                break;
        }
        if (_state.Step != OnboardingStep.Access) StopMicMeter();
        UpdatePrimary();
        UpdateHeroPlayback();
        if (animate && _animate)
        {
            Reveal(_pages[index], rise: 0, slide: 18);
            Reveal(_stages[index], rise: 0, slide: 0, scaleFrom: 0.985);
        }
    }

    private void UpdatePrimary()
    {
        NextBtn.Content = _state.PrimaryLabel;
        _state.SignedIn = SupabaseService.Shared.IsAuthenticated;
        NextBtn.IsEnabled = _state.CanProceed;
        AutomationProperties.SetName(NextBtn, _state.PrimaryLabel);

        string? skip = null;
        SkipBtn.Content = skip; AutomationProperties.SetName(SkipBtn, skip ?? "Skip");
        SkipBtn.Visibility = skip is null ? Visibility.Collapsed : Visibility.Visible;
        // The account form carries its own submit button, so only the skip link remains there.
        NextBtn.Visibility = _state.Step == OnboardingStep.Account ? Visibility.Collapsed : Visibility.Visible;
        FootNote.Text = _state.Step switch
        {
            OnboardingStep.Welcome => "About a minute",
            OnboardingStep.UseCase => _state.BlockedReason ?? "",
            OnboardingStep.Access when !_state.MicrophoneGranted => "Meeting Flow can't hear you until the microphone is allowed.",
            OnboardingStep.Account when !SupabaseService.Shared.IsAuthenticated => "Answers need an account.",
            _ => "",
        };
        FootNote.Visibility = string.IsNullOrEmpty(FootNote.Text) ? Visibility.Collapsed : Visibility.Visible;
    }

    private void ApplyPreviewTheme()
    {
        ApplyAppIcon();
        var dark = RootGrid.ActualTheme != ElementTheme.Light;
        _useCasePreview.ApplyTheme(dark); _readyPreview.ApplyTheme(dark); _readyBar.ApplyTheme(dark);
        StageBackdrop.ApplyTheme(dark);
    }

    private void ApplyAppIcon()
    {
        var filename = RootGrid.ActualTheme == ElementTheme.Light ? "app-icon-light.png" : "app-icon-dark.png";
        var path = AssetPath(filename);
        if (!File.Exists(path)) return;
        var icon = new BitmapImage(new Uri(path));
        AppIconImage.Source = icon;
        _readyBar.Icon = icon;
    }

    /// <summary>The caption buttons (minimize, close) follow the palette so they stay visible on Ember and on Paper.</summary>
    private void ApplyCaptionButtonColors()
    {
        var dark = RootGrid.ActualTheme != ElementTheme.Light;
        var foreground = dark ? Windows.UI.Color.FromArgb(255, 242, 242, 243) : Windows.UI.Color.FromArgb(255, 17, 17, 19);
        var hover = dark ? Windows.UI.Color.FromArgb(31, 255, 255, 255) : Windows.UI.Color.FromArgb(20, 0, 0, 0);
        var titleBar = AppWindow.TitleBar;
        titleBar.ButtonForegroundColor = foreground; titleBar.ButtonInactiveForegroundColor = Windows.UI.Color.FromArgb(255, 142, 142, 150);
        titleBar.ButtonHoverForegroundColor = foreground; titleBar.ButtonHoverBackgroundColor = hover;
        titleBar.ButtonPressedForegroundColor = foreground; titleBar.ButtonPressedBackgroundColor = hover;
    }

    // ── Hero clip ────────────────────────────────────────────────────────

    private static string AssetPath(string name) => System.IO.Path.Combine(AppContext.BaseDirectory, "Assets", "Onboarding", name);

    /// <summary>The Welcome screen's clip is the website's hero recording. The poster shows first and stays under Reduce Motion.</summary>
    private async void UpdateHeroPlayback()
    {
        var wanted = _state.Step == OnboardingStep.Welcome && _windowActive && _animate;
        if (HeroPoster.Source is null && File.Exists(AssetPath("onboarding-hero-poster.jpg")))
            HeroPoster.Source = new BitmapImage(new Uri(AssetPath("onboarding-hero-poster.jpg")));
        if (!_animate) return;
        if (!_heroStarted && wanted)
        {
            _heroStarted = true;
            try
            {
                var file = await Windows.Storage.StorageFile.GetFileFromPathAsync(AssetPath("onboarding-hero.mp4"));
                var player = new Windows.Media.Playback.MediaPlayer { IsMuted = true, IsLoopingEnabled = true, AutoPlay = false, Source = Windows.Media.Core.MediaSource.CreateFromStorageFile(file) };
                player.MediaOpened += (_, _) => DispatcherQueue.TryEnqueue(() =>
                {
                    if (_closed) return;
                    var fade = new Storyboard(); fade.Children.Add(OnboardingOverlayPreview.Spline(HeroPlayer, "Opacity", 0, 1, 350)); fade.Begin();
                });
                _heroMedia = player;
                HeroPlayer.SetMediaPlayer(player);
            }
            catch (Exception ex)
            {
                AppLogger.UI.Warning($"Onboarding clip unavailable, showing the poster: {ex.Message}");
            }
        }
        if (_heroMedia is null) return;
        if (wanted) _heroMedia.Play(); else _heroMedia.Pause();
    }

    // ── Motion ───────────────────────────────────────────────────────────

    /// <summary>Fade in with a small slide or scale on the strong ease-out curve. Never from nothing: the start state is already visible shape.</summary>
    private static void Reveal(UIElement element, double rise = 8, double slide = 0, double scaleFrom = 1)
    {
        var transform = new CompositeTransform { TranslateY = rise, TranslateX = slide, ScaleX = scaleFrom, ScaleY = scaleFrom };
        element.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        element.RenderTransform = transform;
        var story = new Storyboard();
        story.Children.Add(OnboardingOverlayPreview.Spline(element, "Opacity", 0, 1, 280));
        if (rise != 0) story.Children.Add(OnboardingOverlayPreview.Spline(transform, "TranslateY", rise, 0, 280));
        if (slide != 0) story.Children.Add(OnboardingOverlayPreview.Spline(transform, "TranslateX", slide, 0, 280));
        if (scaleFrom != 1)
        {
            story.Children.Add(OnboardingOverlayPreview.Spline(transform, "ScaleX", scaleFrom, 1, 280));
            story.Children.Add(OnboardingOverlayPreview.Spline(transform, "ScaleY", scaleFrom, 1, 280));
        }
        story.Begin();
    }
}
