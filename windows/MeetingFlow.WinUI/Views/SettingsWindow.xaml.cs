using System;
using System.ComponentModel;
using System.Linq;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Settings window code-behind — sidebar navigation, Mica, theme.
/// </summary>
public sealed partial class SettingsWindow : Window
{
    private bool _animateNextSettingsTabChange;
    private double? _lastNavigationY;
    private int _settingsNavigationVersion;
    private readonly WindowSizeConstraints _windowSizeConstraints;

    private void PromoCodeChanged(object sender, TextChangedEventArgs e)
    {
        if (sender is TextBox input) ViewModel.PromoCode = input.Text;
    }

    private void PlanAction_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { DataContext: PlanCardModel plan })
        {
            if (!ViewModel.IsAuthenticated) ViewModel.SignInCommand.Execute(null);
            else if (plan.IsLowerTier && !plan.CanUpgrade) ShowPlanChangeDialog(plan);
            else ViewModel.UpgradePlanCommand.Execute(plan.Id);
        }
    }

    private enum PlanChangePhase { Loading, Review, Confirming, Done, Unavailable }

    /// <summary>
    /// Moves a subscriber to a lower plan without leaving the app: reviews the
    /// change with the server, says exactly when it takes effect, and schedules
    /// it for the end of the paid period. Used to open the billing website.
    /// macOS parity: <c>PlanChangeSheet</c>.
    /// </summary>
    private async void ShowPlanChangeDialog(PlanCardModel plan)
    {
        string interval = ViewModel.IsAnnualBilling ? "annual" : "monthly";
        var body = new StackPanel { Spacing = 14, MinWidth = 380, MaxWidth = 420 };
        var dialog = new ContentDialog
        {
            Title = $"Switch to {plan.Name}",
            Content = body,
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            RequestedTheme = RootGrid.ActualTheme,
            XamlRoot = Content.XamlRoot,
        };

        var phase = PlanChangePhase.Loading;
        PlanChangePreview? preview = null;
        bool contactSupport = false;

        string? EndDate() =>
            preview?.EndsAt is { } raw && DateTimeOffset.TryParse(raw, out var date)
                ? date.LocalDateTime.ToString("MMM d, yyyy") : null;
        string When() => EndDate() is { } end ? $"on {end}" : "at your next renewal";

        TextBlock Paragraph(string text) => new()
        {
            Text = text, TextWrapping = TextWrapping.Wrap, FontSize = 12.5, Foreground = SettingsBrush("TextSecondary"),
        };

        UIElement ComparisonRow(string label, string planName, int? amount, string? rowInterval)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(110) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.Children.Add(new TextBlock { Text = label, FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.Medium, Foreground = SettingsBrush("TextMuted"), VerticalAlignment = VerticalAlignment.Center });
            var name = new TextBlock { Text = planName, FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(name, 1);
            row.Children.Add(name);
            if (amount is { } cents)
            {
                var price = new TextBlock
                {
                    Text = SubscriptionService.Shared.FormatPrice(cents) + (rowInterval == "year" ? "/yr" : "/mo"),
                    FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center,
                };
                Grid.SetColumn(price, 2);
                row.Children.Add(price);
            }
            return row;
        }

        string Explanation(PlanChangePreview p)
        {
            if (p.CanSchedule)
                return $"You keep {p.CurrentPlan} and its credits until then. {plan.Name} starts {When()}, and nothing is charged today.";
            if (p.Cancelling)
                return "Your subscription is set to end, so it can't be switched here. Renew it in Billing first.";
            if (p.HasSchedule)
                return $"A plan change is already scheduled{(p.PendingPlan is { } pending ? $" ({pending})" : "")}. Review it in Billing.";
            return "This change has to be confirmed in Billing.";
        }

        void Render(string? message = null)
        {
            body.Children.Clear();
            switch (phase)
            {
                case PlanChangePhase.Loading:
                    var loading = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, MinHeight = 80 };
                    loading.Children.Add(new ProgressRing { IsActive = true, Width = 16, Height = 16, VerticalAlignment = VerticalAlignment.Center });
                    loading.Children.Add(new TextBlock { Text = "Checking your subscription…", FontSize = 12, Foreground = SettingsBrush("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
                    body.Children.Add(loading);
                    dialog.PrimaryButtonText = string.Empty;
                    break;
                case PlanChangePhase.Review or PlanChangePhase.Confirming when preview is not null:
                    var comparison = new StackPanel { Spacing = 10, Padding = new Thickness(12) };
                    comparison.Children.Add(ComparisonRow("Now", preview.CurrentPlan, preview.CurrentAmount, preview.CurrentInterval));
                    comparison.Children.Add(ComparisonRow("From " + (EndDate() ?? "renewal"), preview.TargetPlan ?? plan.Name, preview.TargetAmount, preview.TargetInterval));
                    body.Children.Add(new Border { Child = comparison, CornerRadius = new CornerRadius(10), Background = new SolidColorBrush(Color.FromArgb(0x14, 0x80, 0x80, 0x80)) });
                    body.Children.Add(Paragraph(Explanation(preview)));
                    dialog.PrimaryButtonText = phase == PlanChangePhase.Confirming ? "Switching…"
                        : preview.CanSchedule ? "Confirm Switch" : "Open Billing";
                    dialog.IsPrimaryButtonEnabled = phase != PlanChangePhase.Confirming;
                    break;
                case PlanChangePhase.Done:
                    var done = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                    done.Children.Add(new FontIcon { Glyph = "\uE73E", FontSize = 14, Foreground = SafeBrush("AccentGreen") });
                    done.Children.Add(new TextBlock { Text = message ?? "Done.", TextWrapping = TextWrapping.Wrap, FontSize = 12.5, FontWeight = Microsoft.UI.Text.FontWeights.Medium, MaxWidth = 380 });
                    body.Children.Add(done);
                    dialog.PrimaryButtonText = string.Empty;
                    dialog.CloseButtonText = "Done";
                    break;
                default:
                    body.Children.Add(Paragraph(message ?? "Couldn't check your subscription. Try again."));
                    dialog.PrimaryButtonText = contactSupport ? "Contact Support" : string.Empty;
                    dialog.IsPrimaryButtonEnabled = true;
                    break;
            }
        }

        string UnavailableMessage(Exception error)
        {
            // 404: no Stripe subscription behind this plan (granted directly).
            contactSupport = BillingActions.ServerStatus(error) == 404;
            if (contactSupport)
                return $"Your {ViewModel.PlanNameText} plan isn't billed through a subscription, so it can't be switched here. Contact support to change it.";
            return BillingActions.ServerMessage(error)
                ?? ErrorPresentation.Message(error, "Couldn't check your subscription. Try again.");
        }

        dialog.PrimaryButtonClick += async (_, args) =>
        {
            if (phase == PlanChangePhase.Review && preview is { CanSchedule: true } reviewed)
            {
                // Keep the dialog open through the server call and show the result in place.
                args.Cancel = true;
                var deferral = args.GetDeferral();
                phase = PlanChangePhase.Confirming;
                Render();
                try
                {
                    await BillingActions.SchedulePlanChangeAsync(plan.Id, interval, reviewed.Version);
                    phase = PlanChangePhase.Done;
                    Render($"Done. You'll move to {plan.Name} {When()}.");
                }
                catch (Exception ex)
                {
                    AppLogger.Core.Error("Failed to schedule plan change", ex);
                    phase = PlanChangePhase.Unavailable;
                    Render(UnavailableMessage(ex));
                }
                deferral.Complete();
            }
            else if (phase == PlanChangePhase.Review)
            {
                ViewModel.OpenBillingPortalCommand.Execute(null);
            }
            else if (phase == PlanChangePhase.Unavailable && contactSupport)
            {
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo { FileName = "https://meetingflow.app/contact", UseShellExecute = true });
            }
        };

        Render();
        var shown = dialog.ShowAsync();
        try
        {
            preview = await BillingActions.PreviewPlanChangeAsync(plan.Id, interval);
            phase = PlanChangePhase.Review;
            Render();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to preview plan change", ex);
            phase = PlanChangePhase.Unavailable;
            Render(UnavailableMessage(ex));
        }
        await shown;
    }

    private void PackAction_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { DataContext: CreditPackRow pack })
        {
            if (!ViewModel.IsAuthenticated) ViewModel.SignInCommand.Execute(null);
            else if (ViewModel.CreditPackPurchaseAvailable) ViewModel.BuyCreditPackCommand.Execute(pack.Id);
        }
    }
    public SettingsViewModel ViewModel { get; }


    /// Set by the control bar's "New Profile…" before Settings opens; the
    /// window consumes it once its content can host a dialog.
    public static bool PendingNewProfile { get; set; }

    private void ConsumePendingNewProfile()
    {
        if (!PendingNewProfile || RootGrid?.XamlRoot is null) return;
        PendingNewProfile = false;
        DispatcherQueue.TryEnqueue(() => AddProfileBtn_Click(this, new RoutedEventArgs()));
    }

    public SettingsWindow()
    {
        ViewModel = new SettingsViewModel();
        this.InitializeComponent();
        RootGrid.Loaded += (_, _) => ConsumePendingNewProfile();
        // Phone Companion: the card opens in one motion and the code arrives in place
        // (macOS parity) instead of placeholder → spinner row → card at another height.
        CompanionReadyPanel.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (element, _) =>
        {
            if (((UIElement)element).Visibility == Visibility.Visible)
                AnimationHelper.Reveal((UIElement)element, TimeSpan.FromMilliseconds(280), rise: 6);
        });
        CompanionQrImage.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (element, _) =>
        {
            if (((UIElement)element).Visibility == Visibility.Visible)
                AnimationHelper.Reveal((UIElement)element, TimeSpan.FromMilliseconds(220), rise: 0);
        });

        Title = "Settings — Meeting Flow";

        // Picks up plan changes made on the website or another device.
        Activated += async (_, e) =>
        {
            if (e.WindowActivationState == WindowActivationState.Deactivated) return;
            try { await SubscriptionService.Shared.RefreshIfStaleAsync(TimeSpan.FromSeconds(60)); }
            catch (Exception ex) { AppLogger.Net.Warning($"Activation refresh failed: {ex.Message}"); }
        };
        ExtendsContentIntoTitleBar = true;
        WindowHelper.ApplyDarkWindowChrome(this);
        ThemeManager.Initialize(this);
        RootGrid.ActualThemeChanged += (_, _) => ApplyAdaptiveSettingsTheme();
        SideNav.Loaded += (_, _) =>
        {
            ApplySettingsNavigationTransitions();
            MoveSettingsSelection(animate: false);
        };
        SideNav.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(SideNav_PointerPressed), true);
        SideNav.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler(SideNav_PointerReleased), true);
        SideNav.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler(SideNav_KeyDown), true);
        RootGrid.SizeChanged += (_, _) => MoveSettingsSelection(animate: false);

        // Current macOS reference: 980×740 logical points.
        var appWindow = Microsoft.UI.Windowing.AppWindow.GetFromWindowId(
            Microsoft.UI.Win32Interop.GetWindowIdFromWindow(
                WinRT.Interop.WindowNative.GetWindowHandle(this)));

        appWindow.TitleBar.ExtendsContentIntoTitleBar = true;
        appWindow.TitleBar.PreferredHeightOption = Microsoft.UI.Windowing.TitleBarHeightOption.Standard;
        appWindow.TitleBar.ButtonBackgroundColor = Microsoft.UI.Colors.Transparent;
        appWindow.TitleBar.ButtonForegroundColor = Color.FromArgb(230, 255, 255, 255);
        appWindow.TitleBar.ButtonHoverBackgroundColor = Color.FromArgb(31, 255, 255, 255);
        appWindow.TitleBar.ButtonHoverForegroundColor = Microsoft.UI.Colors.White;
        appWindow.TitleBar.ButtonPressedBackgroundColor = Color.FromArgb(46, 255, 255, 255);
        appWindow.TitleBar.ButtonPressedForegroundColor = Microsoft.UI.Colors.White;
        appWindow.TitleBar.ButtonInactiveBackgroundColor = Microsoft.UI.Colors.Transparent;
        appWindow.TitleBar.ButtonInactiveForegroundColor = Color.FromArgb(102, 255, 255, 255);

        SystemBackdrop = null;
        ApplyAdaptiveSettingsTheme();
        DetailScrollViewer.SizeChanged += (_, e) =>
        {
            if (_embeddedReport is not null) _embeddedReport.Height = Math.Max(240, e.NewSize.Height - 28);
        };

        var scale = WindowHelper.GetRasterizationScale(this);
        var display = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(appWindow.Id,
            Microsoft.UI.Windowing.DisplayAreaFallback.Nearest);
        var workArea = display.WorkArea;
        int width = (int)Math.Min(980 * scale, Math.Max(320, workArea.Width - 40));
        int height = (int)Math.Min(740 * scale, Math.Max(320, workArea.Height - 40));
        appWindow.Resize(new Windows.Graphics.SizeInt32(width, height));

        // Hide minimize/maximize, keep close (macOS settings window parity)
        if (appWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
        {
            presenter.IsMinimizable = false;
            presenter.IsMaximizable = false;
            presenter.IsResizable = true;
            // Match DesktopWindowLayout.settingsMinimum/settingsMaximum in macOS.
            int frameWidth = appWindow.Size.Width - appWindow.ClientSize.Width;
            int frameHeight = appWindow.Size.Height - appWindow.ClientSize.Height;
            presenter.PreferredMinimumWidth = (int)Math.Ceiling(920 * scale) + frameWidth;
            presenter.PreferredMinimumHeight = (int)Math.Ceiling(620 * scale) + frameHeight;
            presenter.PreferredMaximumWidth = (int)Math.Ceiling(1100 * scale) + frameWidth;
            presenter.PreferredMaximumHeight = (int)Math.Ceiling(820 * scale) + frameHeight;
        }

        _windowSizeConstraints = new WindowSizeConstraints(this, 920, 620, 1100, 820);

        // Center on screen
        appWindow.Move(new Windows.Graphics.PointInt32(workArea.X + (workArea.Width - width) / 2,
            workArea.Y + (workArea.Height - height) / 2));

        ViewModel.PropertyChanged += OnViewModelPropertyChanged;
        this.Closed += Window_Closed;

        // Initialize ComboBox selections once the visual tree is ready. Persona/profile
        // dropdowns are driven via SelectionChanged (not TwoWay x:Bind) to avoid a
        // binding-engine re-entrancy crash when the setter mutates shared state and
        // re-notifies synchronously during SelectionChanged.
        if (this.Content is FrameworkElement root)
            root.Loaded += SettingsRoot_Loaded;
    }

    private bool _initializingSelections;

    private void SettingsRoot_Loaded(object sender, RoutedEventArgs e)
    {
        _initializingSelections = true;
        try
        {
            SelectComboValue(ToneBox, ViewModel.Tone);
            SelectComboValue(LengthBox, ViewModel.ResponseLength);
            SelectComboValue(MeetingTypeBox, ViewModel.MeetingType);
            SelectLanguageOption();
            SelectModelOption();
            SelectComboValue(MeetingAudioLangBox, ViewModel.MeetingAudioLanguage);
            MeetingAudioLangBox.ItemEnabled = item => ViewModel.IsMeetingAudioLanguageSelectable(item as string);
            MeetingAudioLangBox.ItemLabel = item => ViewModel.MeetingAudioLanguageLabel(item as string);
            SelectComboValue(WhisperModelBox, ViewModel.SelectedWhisperModel);
            SelectComboValue(ThemeBox, ViewModel.Theme);
            OverlayShortcutBox.SelectedItem = OverlayShortcut.Resolve(AppPreferences.Shared.OverlayShortcutId);
            if (ProfileBox is not null) ProfileBox.SelectedItem = ViewModel.ActiveProfile;
            if (RoutingModeBox is not null)
                RoutingModeBox.SelectedIndex = ViewModel.SelectedTranscriptionRoutingIndex;
            UpdateRoutingCards();
            WhisperModelBox.ItemLabel = item => SettingsViewModel.WhisperModelTitle(item as string);
            if (STTEngineBox is not null) STTEngineBox.SelectedIndex = ViewModel.SelectedSTTEngineIndex;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to initialize settings selections", ex);
        }
        finally
        {
            _initializingSelections = false;
        }
    }

    /// <summary>Select the option whose text matches <paramref name="value"/> (or the
    /// closest canonical match), without firing model writes.</summary>
    private static void SelectComboValue(ComboBox? box, string? value)
    {
        if (box is null) return;
        if (string.IsNullOrEmpty(value)) { box.SelectedIndex = -1; return; }

        // Exact match first.
        for (int i = 0; i < box.Items.Count; i++)
        {
            if (string.Equals(box.Items[i]?.ToString(), value, StringComparison.OrdinalIgnoreCase))
            {
                box.SelectedIndex = i;
                return;
            }
        }

        // Fallback: prefix match (e.g. stored "Detailed" → option "Detailed & Thorough").
        for (int i = 0; i < box.Items.Count; i++)
        {
            var item = box.Items[i]?.ToString() ?? string.Empty;
            if (item.StartsWith(value, StringComparison.OrdinalIgnoreCase) ||
                value.StartsWith(item.Split(' ')[0], StringComparison.OrdinalIgnoreCase))
            {
                box.SelectedIndex = i;
                return;
            }
        }

        box.SelectedIndex = -1;
    }

    private void SelectLanguageOption()
    {
        if (OutputLangBox is null) return;
        var code = ViewModel.InterviewLanguage;
        for (int i = 0; i < ViewModel.OutputLanguageOptions.Count; i++)
        {
            if (string.Equals(ViewModel.OutputLanguageOptions[i].Code, code, StringComparison.OrdinalIgnoreCase))
            {
                OutputLangBox.SelectedIndex = i;
                return;
            }
        }
        OutputLangBox.SelectedIndex = 0; // default English
    }

    private void ToneBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ToneBox?.SelectedItem is string value)
            ViewModel.SetTone(value);
    }

    private void LengthBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (LengthBox?.SelectedItem is string value)
            ViewModel.SetResponseLength(value);
    }

    private void MeetingTypeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (MeetingTypeBox?.SelectedItem is string value)
            ViewModel.SetMeetingType(value);
    }

    private void OutputLangBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (OutputLangBox?.SelectedItem is SupportedLanguageOption opt)
            ViewModel.SetInterviewLanguage(opt.Code);
    }

    private void ModelBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ModelBox?.SelectedItem is SettingsViewModel.ModelOptionItem option)
            ViewModel.SetSelectedModel(option.RawValue);
    }

    private void SelectModelOption()
    {
        if (ModelBox is null) return;
        for (int i = 0; i < ModelBox.Items.Count; i++)
        {
            if (ModelBox.Items[i] is SettingsViewModel.ModelOptionItem option &&
                string.Equals(option.RawValue, ViewModel.SelectedModel, StringComparison.OrdinalIgnoreCase))
            {
                ModelBox.SelectedIndex = i;
                return;
            }
        }

        ModelBox.SelectedIndex = ModelBox.Items.Count > 0 ? 0 : -1;
    }

    private void ProfileBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ProfileBox?.SelectedItem is UserProfileModel profile)
            ViewModel.SetActiveProfile(profile.Id);
    }

    private async void AddProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        var nameBox = new TextBox { PlaceholderText = "e.g. Google SWE Meeting", MinWidth = 260 };
        var dialog = new ContentDialog
        {
            Title = "New Profile",
            Content = new StackPanel
            {
                Spacing = 10,
                Children =
                {
                    nameBox,
                    new TextBlock
                    {
                        Text = ViewModel.ProfileLimitDescription,
                        FontSize = 11,
                        TextWrapping = TextWrapping.Wrap,
                        Foreground = SettingsBrush("TextSecondary")
                    }
                }
            },
            PrimaryButtonText = "Create",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = RootGrid.XamlRoot,
            RequestedTheme = RootGrid.ActualTheme
        };

        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var createResult = await ViewModel.TryCreateProfileAsync(nameBox.Text);
        if (!createResult.Success)
        {
            await new ContentDialog
            {
                Title = "Profile not created",
                Content = new TextBlock { Text = createResult.Error, TextWrapping = TextWrapping.Wrap },
                CloseButtonText = "OK",
                XamlRoot = RootGrid.XamlRoot,
                RequestedTheme = RootGrid.ActualTheme
            }.ShowAsync();
        }
    }

    private void AccountPlanBilling_Click(object sender, RoutedEventArgs e) =>
        SelectTab(SettingsViewModel.SubscriptionTabIndex);

    private async void AccountSignOut_Click(object sender, RoutedEventArgs e)
    {
        if (await ConfirmDestructiveAsync(
                "Sign out of Meeting Flow?",
                "You can sign back in at any time.",
                "Sign Out"))
        {
            ViewModel.SignOutCommand.Execute(null);
        }
    }

    private async void RenameProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        var nameBox = new TextBox { Text = ViewModel.ActiveProfileName, MinWidth = 260 };
        nameBox.SelectAll();
        var dialog = new ContentDialog
        {
            Title = "Rename Profile",
            Content = nameBox,
            PrimaryButtonText = "Save",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = RootGrid.XamlRoot,
            RequestedTheme = RootGrid.ActualTheme
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        ViewModel.RenameActiveProfile(nameBox.Text);
    }

    private async void DeleteProfileBtn_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.CanDeleteActiveProfile) return;
        if (await ConfirmDestructiveAsync(
                $"Delete {ViewModel.ActiveProfileName}?",
                "This removes the saved profile and its interview preferences. This cannot be undone.",
                "Delete Profile"))
        {
            ViewModel.DeleteActiveProfile();
        }
    }

    private void RoutingModeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (RoutingModeBox is null || RoutingModeBox.SelectedIndex < 0 ||
            RoutingModeBox.SelectedIndex >= ViewModel.TranscriptionRoutingModeValues.Count) return;

        ViewModel.SetTranscriptionRoutingMode(
            ViewModel.TranscriptionRoutingModeValues[RoutingModeBox.SelectedIndex]);
        UpdateRoutingCards();

        _initializingSelections = true;
        try
        {
            if (STTEngineBox is not null)
                STTEngineBox.SelectedIndex = ViewModel.SelectedSTTEngineIndex;
        }
        finally { _initializingSelections = false; }
    }

    private void RoutingCard_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string tag } && int.TryParse(tag, out var index) && RoutingModeBox is not null)
            RoutingModeBox.SelectedIndex = index; // runs RoutingModeBox_SelectionChanged
    }

    /// <summary>Selected mode: brand-tinted fill and stroke; others neutral.</summary>
    private void UpdateRoutingCards()
    {
        var selected = ViewModel.SelectedTranscriptionRoutingIndex;
        var cards = new[] { RoutingCard0, RoutingCard1, RoutingCard2 };
        for (var i = 0; i < cards.Length; i++)
        {
            if (cards[i] is null) continue;
            var on = i == selected;
            cards[i].Background = new SolidColorBrush(on ? Windows.UI.Color.FromArgb(26, 0xFF, 0x55, 0x00) : Windows.UI.Color.FromArgb(9, 0xFF, 0xFF, 0xFF));
            cards[i].BorderBrush = new SolidColorBrush(on ? Windows.UI.Color.FromArgb(140, 0xFF, 0x55, 0x00) : Windows.UI.Color.FromArgb(26, 0xFF, 0xFF, 0xFF));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetItemStatus(cards[i], on ? "Selected" : string.Empty);
        }
    }

    // ── Microphone test (macOS parity): a few seconds of level, then stop. ──
    private NAudio.CoreAudioApi.WasapiCapture? _micTest;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _micTestTimer;
    private bool _micTestHeard;

    private void MicTestButton_Click(object sender, RoutedEventArgs e)
    {
        if (_micTest is not null || App.Current?.IsMicrophoneCapturing == true) return;
        try
        {
            var capture = new NAudio.CoreAudioApi.WasapiCapture();
            var isFloat = capture.WaveFormat.Encoding == NAudio.Wave.WaveFormatEncoding.IeeeFloat;
            var channels = Math.Max(1, capture.WaveFormat.Channels);
            capture.DataAvailable += (_, args) =>
            {
                // Peak of channel 0 only: never converts, so multi-channel inputs cannot zero it.
                double peak = 0;
                var bytesPerSample = isFloat ? 4 : 2;
                var frame = bytesPerSample * channels;
                for (var offset = 0; offset + bytesPerSample <= args.BytesRecorded; offset += frame)
                {
                    var sample = isFloat
                        ? Math.Abs(BitConverter.ToSingle(args.Buffer, offset))
                        : Math.Abs(BitConverter.ToInt16(args.Buffer, offset) / 32768.0);
                    if (sample > peak) peak = sample;
                }
                var db = 20 * Math.Log10(Math.Max(peak, 0.00001));
                var level = Math.Clamp((db + 50) / 40, 0, 1);
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_micTest is null) return;
                    MicTestLevel.Value = level;
                    if (level > 0.45 && !_micTestHeard)
                    {
                        _micTestHeard = true;
                        MicTestLabel.Text = "Hearing you";
                        MicTestLabel.Foreground = SafeBrush("StatusSuccess");
                    }
                });
            };
            _micTest = capture;
            _micTestHeard = false;
            MicTestLabel.Text = "Say something…";
            MicTestLabel.Foreground = SafeBrush("TextSecondary");
            MicTestPanel.Visibility = Visibility.Visible;
            MicTestButton.Visibility = Visibility.Collapsed;
            capture.StartRecording();

            _micTestTimer = DispatcherQueue.CreateTimer();
            _micTestTimer.Interval = TimeSpan.FromSeconds(6);
            _micTestTimer.IsRepeating = false;
            _micTestTimer.Tick += (_, _) => StopMicTest();
            _micTestTimer.Start();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Microphone test failed: {ex.Message}");
            StopMicTest();
            MicTestLabel.Text = "Couldn't open the microphone";
            MicTestPanel.Visibility = Visibility.Visible;
        }
    }

    /// <summary>A themed brush that never throws when the key is missing.</summary>
    private static Brush SafeBrush(string key)
    {
        if (Application.Current.Resources.TryGetValue(key, out var value) && value is Brush brush) return brush;
        return new SolidColorBrush(Microsoft.UI.Colors.Gray);
    }

    private void StopMicTest()
    {
        _micTestTimer?.Stop();
        _micTestTimer = null;
        var capture = _micTest;
        _micTest = null;
        if (capture is not null)
        {
            try { capture.StopRecording(); } catch { }
            capture.Dispose();
        }
        MicTestLevel.Value = 0;
        MicTestPanel.Visibility = Visibility.Collapsed;
        MicTestButton.Visibility = Visibility.Visible;
    }

    private void STTEngineBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (STTEngineBox is not null && STTEngineBox.SelectedIndex >= 0)
            ViewModel.SetSelectedSTTEngineByIndex(STTEngineBox.SelectedIndex);
    }

    private void WhisperModelBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (WhisperModelBox?.SelectedItem is string value)
            ViewModel.SetSelectedWhisperModel(value);
    }

    /// <summary>
    /// Reset the content scroll to the top whenever the user switches tabs, so each
    /// tab opens at its top instead of inheriting the previous tab's scroll offset.
    /// (macOS SettingsView parity.)
    /// </summary>
    private void SideNav_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        ContentScrollViewer?.ChangeView(null, 0, null, disableAnimation: true);
        MoveSettingsSelection(_animateNextSettingsTabChange);
    }

    private void MoveSettingsSelection(bool animate)
    {
        if (SideNav.ContainerFromIndex(SideNav.SelectedIndex) is not ListBoxItem item) return;
        var position = item.TransformToVisual(SettingsNavigationHost).TransformPoint(new Windows.Foundation.Point());
        var offset = animate && _lastNavigationY is { } previous ? previous - position.Y : 0;
        _lastNavigationY = position.Y;
        NavigationSelectionCapsule.Margin = new Thickness(position.X, position.Y, 0, 0);
        NavigationSelectionCapsule.Width = item.ActualWidth;
        NavigationSelectionCapsule.Height = item.ActualHeight;
        AnimationHelper.MoveSettingsSelection(NavigationSelectionCapsule, offset);
    }

    private void SideNav_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        _animateNextSettingsTabChange = true;
    }

    private void SideNav_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        // A press on the already-selected destination produces no property change.
        // Defer cleanup until this routed input event finishes so a selection committed
        // on pointer-up can capture its pointer intent before a later keyboard action.
        DispatcherQueue.TryEnqueue(() => { _animateNextSettingsTabChange = false; });
    }

    private void SideNav_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        _animateNextSettingsTabChange = false;
    }

    private void ApplySettingsNavigationTransitions()
    {
        if (SideNav is null) return;

        bool animationsEnabled = !AnimationHelper.ReducedMotion;
        foreach (var item in SideNav.Items)
        {
            if (SideNav.ContainerFromItem(item) is not ListBoxItem container) continue;
            container.ApplyTemplate();
            if (Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(container, 0) is not FrameworkElement templateRoot)
                continue;

            foreach (var group in VisualStateManager.GetVisualStateGroups(templateRoot))
            {
                double durationMs = group.Name switch
                {
                    "CommonStates" => 160,
                    "SelectionStates" => 0,
                    _ => 0
                };
                if (!animationsEnabled) durationMs = 0;
                foreach (var transition in group.Transitions)
                    transition.GeneratedDuration = new Duration(TimeSpan.FromMilliseconds(durationMs));
            }
        }
    }

    private void MeetingAudioLangBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (MeetingAudioLangBox?.SelectedItem is string value)
            ViewModel.SetMeetingAudioLanguage(value);
    }

    private void OverlayShortcutBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections || OverlayShortcutBox.SelectedItem is not OverlayShortcut shortcut) return;
        var changed = ((App)Application.Current).TryChangeOverlayShortcut(shortcut.Id);
        OverlayShortcutError.Text = changed ? string.Empty : "This shortcut is used by another app. Choose a different one.";
        OverlayShortcutError.Visibility = changed ? Visibility.Collapsed : Visibility.Visible;
        if (changed) return;
        _initializingSelections = true;
        try { OverlayShortcutBox.SelectedItem = OverlayShortcut.Resolve(AppPreferences.Shared.OverlayShortcutId); }
        finally { _initializingSelections = false; }
    }

    private void ThemeBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (ThemeBox?.SelectedItem is string value)
            ViewModel.SetTheme(value);
    }

    private void MonthlyBilling_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.IsAnnualBilling = false;
    }

    private void AnnualBilling_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.IsAnnualBilling = true;
    }

    public void SelectTab(int index)
    {
        try
        {
            // OnViewModelPropertyChanged loads History / refreshes Subscription for the new tab.
            ViewModel.SelectedTabIndex = index;
            ConsumePendingNewProfile();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("SelectTab failed", ex);
        }
    }

    private bool _resumeWindowClosed;
    private (Guid Generation, Guid ProfileId, string? UserId) CaptureResumeContext() =>
        (ProfileManager.Shared.EditGeneration, ProfileManager.Shared.ActiveProfile.Id, SupabaseService.Shared.CurrentUser?.Id);
    private bool IsResumeContextCurrent((Guid Generation, Guid ProfileId, string? UserId) context) =>
        !_resumeWindowClosed && context == CaptureResumeContext();

    private async void UploadResumeBtn_Click(object sender, RoutedEventArgs e)
    {
        var context = CaptureResumeContext();
        try
        {
            var picker = new FileOpenPicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
            picker.ViewMode = PickerViewMode.List;
            picker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
            picker.FileTypeFilter.Add(".pdf");
            picker.FileTypeFilter.Add(".txt");

            var file = await picker.PickSingleFileAsync();
            if (file is null) return;

            string rawText;
            if (file.FileType.Equals(".pdf", StringComparison.OrdinalIgnoreCase))
            {
                using var stream = await file.OpenStreamForReadAsync();
                using var document = PdfDocument.Open(stream);
                var sb = new StringBuilder();
                foreach (var page in document.GetPages())
                {
                    sb.AppendLine(page.Text);
                }
                rawText = sb.ToString();
            }
            else
            {
                rawText = await Windows.Storage.FileIO.ReadTextAsync(file);
            }

            await ParseAndApplyResumeAsync(rawText, context);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open or parse file", ex);
        }
    }

    private async void PasteParseBtn_Click(object sender, RoutedEventArgs e)
    {
        var context = CaptureResumeContext();
        try
        {
            var typedText = ResumeTextBox?.Text;
            if (!string.IsNullOrWhiteSpace(typedText))
            {
                await ParseAndApplyResumeAsync(typedText, context);
                return;
            }

            var dataPackageView = Clipboard.GetContent();
            if (dataPackageView.Contains(StandardDataFormats.Text))
            {
                var clipboardText = await dataPackageView.GetTextAsync();
                await ParseAndApplyResumeAsync(clipboardText, context);
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to parse from clipboard", ex);
        }
    }

    private async System.Threading.Tasks.Task ParseAndApplyResumeAsync(string rawText, (Guid Generation, Guid ProfileId, string? UserId) context)
    {
        if (string.IsNullOrWhiteSpace(rawText) || !IsResumeContextCurrent(context)) return;

        try
        {
            // Parse using the new AI Service
            var result = await ResumeParsingService.Shared.ParseTextAsync(rawText);
            if (!IsResumeContextCurrent(context)) return;

            // Persist to the ACTIVE PROFILE — this is what the AI runtime reads.
            // (Mirrors macOS InterviewSetupView.parseRawText writing to activeProfile.)
            var profile = ProfileManager.Shared.ActiveProfile;
            var changed = new System.Collections.Generic.List<string>();
            if (!string.IsNullOrWhiteSpace(result.Role) && result.Role != profile.Role) changed.Add("role");
            if (!string.IsNullOrWhiteSpace(result.ExperienceLevel) && result.ExperienceLevel != profile.ExperienceLevel) changed.Add("level");
            if (!string.IsNullOrWhiteSpace(result.Industry) && result.Industry != profile.Industry) changed.Add("industry");
            if (!string.IsNullOrWhiteSpace(result.Role)) profile.Role = result.Role;
            // Keep the full text. The parser's summary is 2-3 sentences; replacing
            // the CV with it left the answer model without the employers, metrics,
            // degree and certifications it is told to answer from.
            profile.ResumeText = rawText;
            if (!string.IsNullOrWhiteSpace(result.ExperienceLevel)) profile.ExperienceLevel = result.ExperienceLevel;
            if (!string.IsNullOrWhiteSpace(result.Industry)) profile.Industry = result.Industry;
            ProfileManager.Shared.SaveProfile(profile);
            ConversationContextManager.Shared.InvalidateSystemPromptCache();

            // Refresh the bound settings fields so the UI reflects the parsed values.
            ViewModel.RefreshProfileFields();
            // Re-sync the SelectionChanged-driven dropdowns to the parsed profile.
            _initializingSelections = true;
            try
            {
                SelectComboValue(ToneBox, ViewModel.Tone);
                SelectComboValue(LengthBox, ViewModel.ResponseLength);
                SelectComboValue(MeetingTypeBox, ViewModel.MeetingType);
                SelectLanguageOption();
            }
            finally { _initializingSelections = false; }

            AppLogger.Core.Info("Resume auto-filled successfully.");
            ProfileParseErrorText.Visibility = Visibility.Collapsed;
            ProfileParseConfirmText.Text = changed.Count == 0
                ? "✓ Résumé read. Nothing new to fill in."
                : "✓ Updated your " + JoinNatural(changed) + " below.";
            ProfileParseConfirmText.Visibility = Visibility.Visible;
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("AI resume parsing failed", ex);
            ProfileParseConfirmText.Visibility = Visibility.Collapsed;
            ProfileParseErrorText.Text = "Couldn't read that résumé. Try again or paste the text instead.";
            ProfileParseErrorText.Visibility = Visibility.Visible;
        }
    }

    private static string JoinNatural(System.Collections.Generic.IReadOnlyList<string> parts) => parts.Count switch
    {
        1 => parts[0],
        2 => $"{parts[0]} and {parts[1]}",
        _ => string.Join(", ", parts.Take(parts.Count - 1)) + $" and {parts[^1]}",
    };

    // macOS: the "/yr billed annually" caption arrives with .move(edge: .top).combined(with: .opacity).
    private void BillingDetail_Loaded(object sender, RoutedEventArgs e)
    {
        if (sender is not TextBlock caption || caption.Tag is "wired") return;
        caption.Tag = "wired";
        caption.RegisterPropertyChangedCallback(UIElement.VisibilityProperty, (element, _) =>
        {
            if (((UIElement)element).Visibility == Visibility.Visible)
                AnimationHelper.Reveal((UIElement)element, TimeSpan.FromMilliseconds(280), rise: -8);
        });
    }
    private void AnimateBillingSelection()
    {
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(BillingSelection);
        float target = ViewModel.IsAnnualBilling ? 78 : 0;
        visual.StopAnimation("Offset.X");
        if (AnimationHelper.ReducedMotion) { visual.Offset = new System.Numerics.Vector3(target, visual.Offset.Y, visual.Offset.Z); return; }
        var animation = visual.Compositor.CreateScalarKeyFrameAnimation();
        animation.InsertKeyFrame(1, target, visual.Compositor.CreateCubicBezierEasingFunction(new(.22f, 1), new(.36f, 1)));
        animation.Duration = TimeSpan.FromMilliseconds(320); // SwiftUI .smooth(duration: 0.32)
        visual.StartAnimation("Offset.X", animation);
    }

    private void AnimateTabChange(bool animatePointerSelection)
    {
        if (ContentGrid is null) return;
        ContentScrollViewer?.ChangeView(null, 0, null, true);
        var page = ContentGrid.Children.OfType<FrameworkElement>()
            .FirstOrDefault(element => element.Visibility == Visibility.Visible);
        if (page is null) return;
        var sections = page is Panel panel ? panel.Children.OfType<FrameworkElement>() : new[] { page };
        // Page content appears at once; only the sidebar capsule slides. The
        // staggered fade-and-rise read as the page jumping on every switch,
        // which people do many times a session (macOS parity). Still called so
        // a section left mid-animation is settled.
        foreach (var section in sections.Where(element => element.Visibility == Visibility.Visible))
            AnimationHelper.RevealSettingsSection(section, animate: false);
    }

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(SettingsViewModel.ModelOptionItems)
            or nameof(SettingsViewModel.SelectedModel))
        {
            // x:Bind may replace ItemsSource after this notification handler.
            // Select the canonical model after that replacement has completed.
            DispatcherQueue.TryEnqueue(() =>
            {
                _initializingSelections = true;
                try { SelectModelOption(); }
                finally { _initializingSelections = false; }
            });
        }

        if (e.PropertyName is nameof(SettingsViewModel.VisibleSessions)
            or nameof(SettingsViewModel.HistorySearchQuery)
            or nameof(SettingsViewModel.HistoryFilterIndex))
        {
            UpdateNoSessionsLabel();
        }

        if (e.PropertyName == nameof(SettingsViewModel.IsAnnualBilling))
            DispatcherQueue.TryEnqueue(AnimateBillingSelection);

        if (e.PropertyName == nameof(SettingsViewModel.SelectedTabIndex))
        {
            // Capture input intent before dispatch. A pointer-up on the old item must
            // not turn a mouse selection into an immediate keyboard-style update.
            bool animatePointerSelection = _animateNextSettingsTabChange;
            int navigationVersion = ++_settingsNavigationVersion;
            DispatcherQueue.TryEnqueue(() =>
            {
                if (navigationVersion == _settingsNavigationVersion)
                    AnimateTabChange(animatePointerSelection);
            });

            if (ViewModel.SelectedTabIndex == SettingsViewModel.HistoryTabIndex)
            {
                ViewModel.LoadSessions();
                UpdateNoSessionsLabel();
            }
            else if (ViewModel.SelectedTabIndex == SettingsViewModel.SubscriptionTabIndex)
            {
                ViewModel.RefreshSubscriptionCommand.Execute(null);
            }
        }

        if (e.PropertyName == nameof(SettingsViewModel.SelectedSession))
        {
            UpdateSessionDetailPane();
        }
    }

    private void UpdateNoSessionsLabel()
    {
        if (NoSessionsPanel is null) return;
        bool none = ViewModel.Sessions.Count == 0;
        var query = (ViewModel.HistorySearchQuery ?? string.Empty).Trim();
        // Says what was searched and offers the way back (macOS parity).
        NoSessionsTitle.Text = none ? "No meetings saved yet"
            : query.Length > 0 ? $"No meetings match “{query}”" : "No meetings in this view";
        NoSessionsLabel.Text = none
            ? "Completed meetings will appear here with their transcript and report."
            : query.Length > 0 ? "Search looks at each meeting's first question and profile name."
            : "Nothing matches the current filter.";
        NoSessionsIcon.Glyph = none ? "\uE81C" : "\uE721";
        NoSessionsShowAll.Visibility = none ? Visibility.Collapsed : Visibility.Visible;
        NoSessionsPanel.Visibility = ViewModel.VisibleSessions.Count == 0
            ? Visibility.Visible
            : Visibility.Collapsed;
    }

    private void NoSessionsShowAll_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.HistorySearchQuery = string.Empty;
        ViewModel.HistoryFilterIndex = 0;
        HistoryFilterIcon.Foreground = SettingsBrush("TextSecondary");
    }

    private void HistoryFilterFlyout_Opening(object? sender, object e)
    {
        HistoryFilterAll.IsChecked = ViewModel.HistoryFilterIndex == 0;
        HistoryFilterReports.IsChecked = ViewModel.HistoryFilterIndex == 1;
        HistoryFilterTranscripts.IsChecked = ViewModel.HistoryFilterIndex == 2;
    }

    private void HistoryFilterItem_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string tag } && int.TryParse(tag, out var index))
            ViewModel.HistoryFilterIndex = index;
        // macOS tints the funnel brand orange while a filter is applied.
        HistoryFilterIcon.Foreground = ViewModel.HistoryFilterIndex == 0
            ? SettingsBrush("TextSecondary")
            : SettingsBrush("AccentOrange");
    }

    // macOS DeleteButton: neutral until hovered, then a red tint, a filled can, and a confirmation.
    private void DeleteSession_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        DeleteSessionButton.Background = new SolidColorBrush(Color.FromArgb(38, 248, 113, 113));
        DeleteSessionIcon.Glyph = "\uE74D-fill";
        DeleteSessionIcon.Foreground = SettingsBrush("AccentRed");
    }

    private void DeleteSession_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        DeleteSessionButton.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        DeleteSessionIcon.Glyph = "\uE74D";
        DeleteSessionIcon.Foreground = SettingsBrush("TextSecondary");
    }

    private async void DeleteSession_Click(object sender, RoutedEventArgs e)
    {
        if (ViewModel.SelectedSession is not { } session) return;
        if (await ConfirmDestructiveAsync(
                "Delete this session?",
                "This will permanently remove the transcript and summary for this interview.",
                "Delete"))
        {
            ViewModel.DeleteSessionCommand.Execute(session);
        }
    }
    private void UpdateSessionDetailPane()
    {
        if (SessionDetailPane is null || SessionEmptyState is null || DetailContentPanel is null)
            return;

        var session = ViewModel.SelectedSession;
        if (session is null)
        {
            SessionDetailPane.Visibility = Visibility.Collapsed;
            SessionEmptyState.Visibility = Visibility.Visible;
            return;
        }

        SessionDetailPane.Visibility = Visibility.Visible;
        SessionEmptyState.Visibility = Visibility.Collapsed;

        // Update tab button states
        if (ReportTabBtn is not null)
            ReportTabBtn.IsEnabled = session.HasReport;

        // Default to transcript tab
        ShowTranscriptContent(session);
    }

    private static string StripMarkdown(string text)
    {
        // Remove heading markers (## Title → Title)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"(?m)^#{1,6} +", "");
        // Remove bold (**text** or __text__)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"\*\*(.+?)\*\*", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"__(.+?)__", "$1");
        // Remove italic (*text* or _text_)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"\*(.+?)\*", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"_(.+?)_", "$1");
        // Remove inline code (`text`)
        text = System.Text.RegularExpressions.Regex.Replace(text, @"`(.+?)`", "$1");
        return text.Trim();
    }

    private int _transcriptRenderVersion;

    private void ShowTranscriptContent(SessionHistoryItem item)
    {
        if (DetailContentPanel is null) return;
        _embeddedReport = null;
        DetailScrollViewer.VerticalScrollMode = ScrollMode.Auto;
        UpdateHistoryTabs(false);
        DetailContentPanel.Children.Clear();

        var legend = new Controls.ChipFlowPanel
        {
            CenterRows = false,
            Spacing = 12,
            Margin = new Thickness(0, 0, 0, 4),
        };
        legend.Children.Add(TranscriptLegendItem("You", Color.FromArgb(255, 16, 185, 129)));
        legend.Children.Add(TranscriptLegendItem("Speaker", Color.FromArgb(255, 91, 155, 255)));
        legend.Children.Add(TranscriptLegendItem("AI answer", Color.FromArgb(255, 168, 85, 247)));
        legend.Children.Add(new TextBlock
        {
            Text = "Select text to copy",
            FontSize = 9,
            Foreground = SettingsBrush("TextMuted"),
            HorizontalAlignment = HorizontalAlignment.Right,
        });
        DetailContentPanel.Children.Add(legend);

        if (item.Session.Turns.Count == 0)
        {
            var empty = new StackPanel
            {
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Spacing = 8,
                Margin = new Thickness(20, 48, 20, 48),
            };
            empty.Children.Add(new Controls.AppIcon
            {
                Glyph = "\uE90A",
                FontSize = 30,
                Foreground = SettingsBrush("AccentOrange"),
                HorizontalAlignment = HorizontalAlignment.Center,
            });
            empty.Children.Add(new TextBlock
            {
                Text = "No transcript captured",
                FontSize = 15,
                FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                Foreground = SettingsBrush("TextPrimary"),
                HorizontalAlignment = HorizontalAlignment.Center,
            });
            empty.Children.Add(new TextBlock
            {
                Text = "This meeting did not contain a saved spoken exchange.",
                FontSize = 12,
                Foreground = SettingsBrush("TextMuted"),
                TextWrapping = TextWrapping.Wrap,
                TextAlignment = TextAlignment.Center,
                MaxWidth = 280,
                HorizontalAlignment = HorizontalAlignment.Center,
            });
            DetailContentPanel.Children.Add(empty);
            return;
        }

        DateTime? previousStamp = null;
        // Without back-to-back repeats: an answer recorded twice (a retry, a regenerated
        // copy) showed as two identical bubbles (macOS parity).
        var allTurns = new System.Collections.Generic.List<ConversationTurn>();
        foreach (var expanded in Models.HistoryTranscript.Expand(item.Session.Turns))
        {
            if (allTurns.Count > 0 && allTurns[^1].Speaker == expanded.Speaker
                && allTurns[^1].SpeakerIdentityId == expanded.SpeakerIdentityId && allTurns[^1].SpeakerName == expanded.SpeakerName
                && (allTurns[^1].Text ?? string.Empty).Trim() == (expanded.Text ?? string.Empty).Trim()) continue;
            allTurns.Add(expanded);
        }
        int renderVersion = ++_transcriptRenderVersion;
        int nextTurn = 0;

        // A long session has hundreds of bubbles. Build the first screenful now and the rest in small
        // low-priority batches, so switching to History never waits on the whole transcript.
        void RenderBatch()
        {
            if (renderVersion != _transcriptRenderVersion) return;
            int stop = Math.Min(nextTurn + 16, allTurns.Count);
            for (; nextTurn < stop; nextTurn++)
            {
                var turn = allTurns[nextTurn];
            bool isInterviewer = turn.Speaker == "interviewer";
            bool isAi = turn.Speaker is "ai" or "assistant";
            // macOS: microphone audio captured without speaker capture is not proof
            // the candidate spoke, so it keeps the speaker's side with its own label.
            bool isUnattributed = !isInterviewer && !isAi && turn.IsUnattributedMicrophone;
            bool isLeft = isInterviewer || isAi || isUnattributed;

            // macOS SessionDetailView: AI is the soft brand orange, the interviewer is info blue,
            // the candidate is success green, and unattributed microphone audio is brand orange.
            // Same names as the live overlay: "Speaker", "You", "AI answer".
            string labelText = isAi ? "AI ANSWER" : turn.SpeakerIdentityId != null || turn.SpeakerName != null ? turn.DisplaySpeaker : isInterviewer ? "SPEAKER" : isUnattributed ? "MIC · UNATTRIBUTED" : "YOU";
            Color roleColor = isAi ? Color.FromArgb(255, 0xFF, 0x9D, 0x5C)
                : isInterviewer ? Color.FromArgb(255, 91, 155, 255)
                : isUnattributed ? Color.FromArgb(255, 0xFF, 0x55, 0x00)
                : Color.FromArgb(255, 52, 211, 153);
            var roleBrush = new SolidColorBrush(roleColor);
            var hAlign = isLeft ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            string displayText = isAi ? StripMarkdown(turn.Text) : turn.Text;

            var heading = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4, HorizontalAlignment = hAlign };
            heading.Children.Add(new Controls.AppIcon
            {
                Glyph = isAi ? "ph:brain-fill" : isInterviewer ? "ph:user-fill" : "ph:waveform",
                FontSize = 8,
                Foreground = roleBrush,
                VerticalAlignment = VerticalAlignment.Center,
            });
            heading.Children.Add(new TextBlock
            {
                Text = labelText,
                FontSize = 9,
                FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                Foreground = roleBrush,
                VerticalAlignment = VerticalAlignment.Center,
            });
            if (!isAi) {
                var rename = new Button { Content = "Name speaker", FontSize = 9, Padding = new Thickness(4, 0, 4, 0) };
                rename.Click += async (_, _) => {
                    string? account = SupabaseService.Shared.CurrentUser?.Id;
                    var name = new TextBox { Header = "Name (blank resets label)", Text = turn.SpeakerName ?? "", MaxLength = 80 };
                    var all = new CheckBox { Content = "Apply to this detected voice", IsChecked = turn.SpeakerIdentityId != null, IsEnabled = turn.SpeakerIdentityId != null };
                    var form = new StackPanel { Spacing = 10 }; form.Children.Add(name); form.Children.Add(all);
                    form.Children.Add(new TextBlock { Text = "Voice labels can be wrong. Original words and action owners stay unchanged.", TextWrapping = TextWrapping.Wrap });
                    var dialog = new ContentDialog { XamlRoot = SessionDetailPane.XamlRoot, Title = "Speaker label", Content = form, PrimaryButtonText = "Save label", CloseButtonText = "Cancel" };
                    if (await dialog.ShowAsync() == ContentDialogResult.Primary && account == SupabaseService.Shared.CurrentUser?.Id && SessionStore.Shared.NameSpeaker(item.Session.Id, turn.Id, name.Text, all.IsChecked == true)) {
                        foreach (var saved in item.Session.Turns.Where(t => t.Id == turn.Id || (all.IsChecked == true && turn.SpeakerIdentityId != null && t.SpeakerIdentityId == turn.SpeakerIdentityId))) saved.SpeakerName = name.Text.Trim();
                        UpdateSessionDetailPane();
                    }
                };
                heading.Children.Add(rename);
            }
            if (isInterviewer && !string.Equals(turn.QuestionCategory, "unknown", StringComparison.OrdinalIgnoreCase))
                heading.Children.Add(new Controls.CategoryBadge { Category = turn.QuestionCategory });

            var bubble = new Border
            {
                CornerRadius = new CornerRadius(12),
                Padding = new Thickness(12, 8, 12, 8),
                MaxWidth = 500,
                HorizontalAlignment = hAlign,
                Background = new SolidColorBrush(Color.FromArgb(20, roleColor.R, roleColor.G, roleColor.B)),
                BorderBrush = new SolidColorBrush(Color.FromArgb(46, roleColor.R, roleColor.G, roleColor.B)),
                BorderThickness = new Thickness(0.5),
                Child = new TextBlock
                {
                    Text = displayText,
                    FontSize = 13,
                    LineHeight = 18,
                    Foreground = SettingsBrush("TextPrimary"),
                    TextWrapping = TextWrapping.Wrap,
                    IsTextSelectionEnabled = true,
                }
            };

            var row = new StackPanel { Spacing = 4, HorizontalAlignment = hAlign };
            row.Children.Add(heading);
            row.Children.Add(bubble);

            // macOS prints the time only when the minute changes.
            var stamp = turn.Timestamp.ToLocalTime();
            if (previousStamp is not { } last || stamp.Date != last.Date || stamp.Hour != last.Hour || stamp.Minute != last.Minute)
            {
                row.Children.Add(new TextBlock
                {
                    Text = stamp.ToString("h:mm tt"),
                    FontSize = 9,
                    Foreground = SettingsBrush("TextMuted"),
                    Opacity = 0.7,
                    HorizontalAlignment = hAlign,
                });
            }
            previousStamp = stamp;
            DetailContentPanel.Children.Add(row);
            }
            if (nextTurn < allTurns.Count)
                DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, RenderBatch);
        }
        RenderBatch();
    }
    private StackPanel TranscriptLegendItem(string title, Color color)
    {
        var item = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        item.Children.Add(new Ellipse
        {
            Width = 6,
            Height = 6,
            Fill = new SolidColorBrush(color),
            VerticalAlignment = VerticalAlignment.Center,
        });
        item.Children.Add(new TextBlock
        {
            Text = title,
            FontSize = 9,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            Foreground = SettingsBrush("TextSecondary"),
        });
        return item;
    }

    // ── Tab button handlers ───────────────────────────────────

    private void TranscriptTabButton_Click(object sender, RoutedEventArgs e)
    {
        if (ViewModel.SelectedSession is { } session)
            ShowTranscriptContent(session);
    }

    private void ReportTabButton_Click(object sender, RoutedEventArgs e)
    {
        if (ViewModel.SelectedSession?.Report is { } report)
            ShowReportContent(report);
    }

    // ── Destructive data actions (macOS HistoryDataView parity: confirm before wiping) ──

    private async void DeleteAllSessions_Click(object sender, RoutedEventArgs e)
    {
        if (await ConfirmDestructiveAsync(
                "Delete all sessions?",
                "This removes every saved meeting transcript and report. This cannot be undone.",
                "Delete All"))
        {
            ViewModel.DeleteAllSessions();
        }
    }

    private async void WipeAllData_Click(object sender, RoutedEventArgs e)
    {
        if (await ConfirmDestructiveAsync(
                "Wipe all data?",
                "This clears all cached responses, session history, and profiles, resets all settings, and signs you out. This cannot be undone.",
                "Wipe All Data"))
        {
            await ViewModel.WipeAllDataAsync();
        }
    }

    private async void DeleteAccount_Click(object sender, RoutedEventArgs e)
    {
        if (!await ConfirmDestructiveAsync(
                "Delete your account?",
                "Your account and all its data are removed from our servers and this PC. This cannot be undone.",
                "Delete Account"))
            return;

        DeleteAccountButton.IsEnabled = false;
        try
        {
            await ViewModel.DeleteAccountAsync();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Account deletion failed", ex);
            var canContactSupport = ErrorPresentation.ShouldContactAccountDeletionSupport(ex);
            var message = ErrorPresentation.Message(ex, "Couldn’t confirm account deletion. Check your account before trying again.")
                + (canContactSupport
                    ? " If it still cannot be deleted, contact support so we can check the request."
                    : string.Empty);
            var dialog = new ContentDialog
            {
                Title = "Account deletion needs attention",
                Content = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap },
                CloseButtonText = canContactSupport ? "Not now" : "OK",
                RequestedTheme = RootGrid.ActualTheme,
                XamlRoot = Content.XamlRoot,
            };
            if (canContactSupport)
            {
                dialog.PrimaryButtonText = "Contact support";
                dialog.PrimaryButtonClick += async (_, _) =>
                {
                    await Windows.System.Launcher.LaunchUriAsync(new Uri("https://meetingflow.app/contact"));
                };
            }
            await dialog.ShowAsync();
        }
        finally
        {
            DeleteAccountButton.IsEnabled = true;
        }
    }

    /// <summary>Shows a destructive-action confirmation dialog. Returns true if confirmed.</summary>
    private async System.Threading.Tasks.Task<bool> ConfirmDestructiveAsync(string title, string message, string confirmLabel)
    {
        var dialog = new ContentDialog
        {
            Title = title,
            Content = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap },
            PrimaryButtonText = confirmLabel,
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Close,
            RequestedTheme = RootGrid.ActualTheme,
            XamlRoot = Content.XamlRoot,
        };
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }

    private Controls.MeetingReportPanel? _embeddedReport;

    private void UpdateHistoryTabs(bool report)
    {
        foreach (var (button, selected) in new[] { (TranscriptTabBtn, !report), (ReportTabBtn, report) })
        {
            button.BorderThickness = new Thickness(0, 0, 0, 2);
            button.BorderBrush = selected ? new SolidColorBrush(Color.FromArgb(255, 91, 155, 255)) : new SolidColorBrush(Microsoft.UI.Colors.Transparent);
            var tint = SettingsBrush(!button.IsEnabled ? "TextMuted" : selected ? "TextPrimary" : "TextSecondary");
            button.Foreground = tint;
            (button == TranscriptTabBtn ? TranscriptTabIcon : ReportTabIcon).Foreground = tint;
        }
    }

    private void ShowReportContent(MeetingReportModel report)
    {
        if (DetailContentPanel is null) return;
        _transcriptRenderVersion++;
        DetailContentPanel.Children.Clear();
        UpdateHistoryTabs(true);
        _embeddedReport = new Controls.MeetingReportPanel
        {
            IsEmbedded = true,
            WindowHandle = WinRT.Interop.WindowNative.GetWindowHandle(this),
            Height = Math.Max(240, DetailScrollViewer.ActualHeight - 28)
        };
        _embeddedReport.SetReport(report, SubscriptionService.Shared.IsFreePlan);
        DetailScrollViewer.VerticalScrollMode = ScrollMode.Disabled;
        DetailContentPanel.Children.Add(_embeddedReport);
    }

    private SolidColorBrush SettingsBrush(string key) =>
        RootGrid.Resources[key] as SolidColorBrush ?? new SolidColorBrush(Microsoft.UI.Colors.Gray);

    private void ApplyAdaptiveSettingsTheme()
    {
        bool isLight = RootGrid.ActualTheme == ElementTheme.Light;
        // Settings uses opaque native chrome; glass belongs to the section cards.
        SetSettingsBrush("Bg", isLight ? Color.FromArgb(255, 242, 242, 244) : Color.FromArgb(255, 48, 48, 48));
        SetSettingsBrush("SidebarBg", isLight ? Color.FromArgb(255, 232, 232, 234) : Color.FromArgb(255, 62, 62, 62));
        SetSettingsBrush("CardBg", isLight ? Color.FromArgb(240, 255, 255, 255) : Color.FromArgb(235, 64, 64, 64));
        SetSettingsBrush("CardBorder", isLight ? Color.FromArgb(20, 17, 24, 39) : Color.FromArgb(31, 255, 255, 255));
        SetSettingsBrush("TextPrimary", isLight ? Color.FromArgb(255, 17, 24, 39) : Color.FromArgb(255, 241, 245, 249));
        SetSettingsBrush("TextSecondary", isLight ? Color.FromArgb(255, 75, 85, 99) : Color.FromArgb(179, 255, 255, 255));
        SetSettingsBrush("TextMuted", isLight ? Color.FromArgb(255, 107, 114, 128) : Color.FromArgb(102, 255, 255, 255));
        SetSettingsBrush("TextDimmed", isLight ? Color.FromArgb(255, 107, 114, 128) : Color.FromArgb(102, 255, 255, 255));
        SetSettingsBrush("Divider", isLight ? Color.FromArgb(18, 17, 24, 39) : Color.FromArgb(31, 255, 255, 255));
        SetSettingsBrush("SidebarSelected", isLight ? Color.FromArgb(24, 17, 24, 39) : Color.FromArgb(45, 255, 255, 255));
        SetSettingsBrush("SidebarSelectedStroke", isLight ? Color.FromArgb(10, 17, 24, 39) : Color.FromArgb(10, 255, 255, 255));
        SetSettingsBrush("SidebarHoverFill", isLight ? Color.FromArgb(11, 17, 24, 39) : Color.FromArgb(11, 255, 255, 255));
        SetSettingsBrush("SidebarHoverStroke", isLight ? Color.FromArgb(18, 17, 24, 39) : Color.FromArgb(18, 255, 255, 255));
        SetSettingsBrush("SidebarFocus", isLight ? Color.FromArgb(255, 3, 105, 161) : Color.FromArgb(255, 125, 211, 252));
        if (RootGrid.Resources["SidebarSelectedHighlight"] is LinearGradientBrush selectedHighlight
            && selectedHighlight.GradientStops.Count >= 2)
        {
            selectedHighlight.GradientStops[0].Color = Color.FromArgb(isLight ? (byte)51 : (byte)18, 255, 255, 255);
            selectedHighlight.GradientStops[1].Color = Color.FromArgb(3, 255, 255, 255);
        }
        SetSettingsBrush("SidebarAccent", isLight ? Color.FromArgb(32, 14, 116, 144) : Color.FromArgb(22, 125, 211, 252));
        SetSettingsBrush("GlassHighlight", isLight ? Color.FromArgb(85, 255, 255, 255) : Color.FromArgb(38, 255, 255, 255));
        // Both of these were added as fixed white values and so disappeared in light theme:
        // a white sidebar glyph on a light sidebar, and a white@8% badge on a white card.
        SetSettingsBrush("NavIcon", isLight ? Color.FromArgb(230, 55, 65, 81) : Color.FromArgb(216, 255, 255, 255));
        SetSettingsBrush("ValueBadgeBg", isLight ? Color.FromArgb(20, 17, 24, 39) : Color.FromArgb(20, 255, 255, 255));

        if (SideNav is not null)
        {
            SetSideNavBrush("ListBoxItemBackgroundSelected", isLight ? Color.FromArgb(32, 17, 24, 39) : Color.FromArgb(61, 255, 255, 255));
            SetSideNavBrush("ListBoxItemBackgroundPointerOver", isLight ? Color.FromArgb(16, 17, 24, 39) : Color.FromArgb(26, 255, 255, 255));
            SetSideNavBrush("ListBoxItemBackgroundSelectedPointerOver", isLight ? Color.FromArgb(42, 17, 24, 39) : Color.FromArgb(77, 255, 255, 255));
        }

        var appWindow = AppWindow;
        if (appWindow is not null)
        {
            Color foreground = isLight ? Color.FromArgb(230, 17, 24, 39) : Color.FromArgb(230, 255, 255, 255);
            Color hoverBackground = isLight ? Color.FromArgb(18, 17, 24, 39) : Color.FromArgb(31, 255, 255, 255);
            appWindow.TitleBar.ButtonForegroundColor = foreground;
            appWindow.TitleBar.ButtonHoverBackgroundColor = hoverBackground;
            appWindow.TitleBar.ButtonHoverForegroundColor = isLight ? Color.FromArgb(255, 17, 24, 39) : Microsoft.UI.Colors.White;
            appWindow.TitleBar.ButtonPressedBackgroundColor = isLight ? Color.FromArgb(28, 17, 24, 39) : Color.FromArgb(46, 255, 255, 255);
            appWindow.TitleBar.ButtonPressedForegroundColor = appWindow.TitleBar.ButtonHoverForegroundColor;
            appWindow.TitleBar.ButtonInactiveForegroundColor = isLight ? Color.FromArgb(128, 17, 24, 39) : Color.FromArgb(102, 255, 255, 255);
        }

        WindowHelper.ApplyWindowChrome(this, !isLight);
        WindowHelper.UpdateBackdropTheme(!isLight);
    }

    private void SetSettingsBrush(string key, Color color)
    {
        if (RootGrid.Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }

    private void SetSideNavBrush(string key, Color color)
    {
        if (SideNav.Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }

    /// <summary>
    /// x:Bind function helper — returns Visible when tabIndex == expected.
    /// </summary>
    public Visibility IsTabVisible(int tabIndex, int expected)
        => tabIndex == expected ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>x:Bind helper — returns Collapsed when value is true, Visible when false.</summary>
    public Visibility InverseVisibility(bool value) =>
        value ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>x:Bind helper for a bool-backed visibility gate.</summary>
    public Visibility VisibilityFor(bool value) =>
        value ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// x:Bind function helper — collapses element when text is null or empty.
    /// </summary>
    public Visibility IsTextVisible(string? text)
        => string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>x:Bind helper — green dot when a companion device is connected, dim otherwise.</summary>
    public Microsoft.UI.Xaml.Media.Brush DeviceDotBrush(bool connected)
        => new Microsoft.UI.Xaml.Media.SolidColorBrush(connected
            ? Color.FromArgb(0xFF, 0x22, 0xC5, 0x5E)
            : ThemeManager.IsDark
                ? Color.FromArgb(0x66, 0xFF, 0xFF, 0xFF)
                : Color.FromArgb(0x66, 0x11, 0x18, 0x27));

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        _resumeWindowClosed = true;
        StopMicTest();
        _windowSizeConstraints.Dispose();
        try
        {
            // Stop ThemeManager from touching this (now-closed) window later — accessing a
            // closed window's .Content throws and broke re-opening Settings.
            ThemeManager.Unregister(this);
            // Dispose the acrylic backdrop controller for this window — without this the
            // compositor target leaks and re-opening Settings shows a blank/no window.
            WindowHelper.DisposeBackdrop(this);
            ViewModel.PropertyChanged -= OnViewModelPropertyChanged;
            ViewModel.Dispose();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to dispose settings window", ex);
        }
    }

    public Visibility IsVisible(bool value) => value ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// Opens Stripe's cancellation page, which carries the one-time win-back
    /// offer when the subscription qualifies, or renewal when it is already set
    /// to end.
    /// </summary>
    private async void CancelSubscription_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var url = await BillingActions.CreateCancellationPortalUrlAsync();
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo { FileName = url, UseShellExecute = true });
        }
        catch (Exception ex)
        {
            AppLogger.Core.Error("Failed to open the cancellation page", ex);
            // Its own title and reason; it used to fail silently (macOS said "Checkout Failed").
            string message = BillingActions.ServerStatus(ex) == 404
                ? "This plan isn't billed through a subscription, so there is nothing to cancel here. Contact support if you want to change it."
                : BillingActions.ServerMessage(ex)
                    ?? ErrorPresentation.Message(ex, "Couldn't open the cancellation page. Check your connection and try again.");
            var dialog = new ContentDialog
            {
                Title = "Couldn't Open Cancellation",
                Content = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = "Contact Support",
                CloseButtonText = "OK",
                DefaultButton = ContentDialogButton.Close,
                RequestedTheme = RootGrid.ActualTheme,
                XamlRoot = Content.XamlRoot,
            };
            if (await dialog.ShowAsync() == ContentDialogResult.Primary)
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo { FileName = "https://meetingflow.app/contact", UseShellExecute = true });
        }
    }

    /// <summary>
    /// The promo field stays behind a quiet link: an always-open code box sent
    /// people away from checkout to hunt for a code they don't have (macOS parity).
    /// </summary>
    private void PromoReveal_Click(object sender, RoutedEventArgs e)
    {
        PromoRevealLink.Visibility = Visibility.Collapsed;
        PromoCard.Visibility = Visibility.Visible;
        AnimationHelper.Reveal(PromoCard, TimeSpan.FromMilliseconds(240), rise: 4);
        PromoCodeInput.Focus(FocusState.Programmatic);
    }

    private void PromoCard_Loaded(object sender, RoutedEventArgs e)
    {
        bool open = !string.IsNullOrEmpty(ViewModel.PromoCode) || !string.IsNullOrEmpty(ViewModel.PromoMessage);
        PromoCard.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        PromoRevealLink.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
    }
}
