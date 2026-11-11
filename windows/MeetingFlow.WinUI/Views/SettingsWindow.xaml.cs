using System.Threading;
using System.Threading.Tasks;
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

    private bool? _lastSettingsStealthState;

    private void ApplyStealthRim()
    {
        bool stealth = AppPreferences.Shared.StealthMode || RuntimeLaunchOptions.StealthPreview;
        bool playSweep = stealth && _lastSettingsStealthState == false;
        _lastSettingsStealthState = stealth;

        var vis = stealth ? Visibility.Visible : Visibility.Collapsed;
        if (StealthRim is not null) StealthRim.Visibility = vis;
        if (StealthRimGlow is not null) StealthRimGlow.Visibility = vis;
        if (!stealth && StealthRimSweep is not null) StealthRimSweep.Visibility = Visibility.Collapsed;
        if (playSweep) AnimationHelper.PlayStealthRimSweep(StealthRimSweep);
    }

    /// <summary>
    /// A collapsed page is measured, arranged and realised the first time it becomes visible, which froze the UI for
    /// 90-170 ms on the heavy pages. Once the window is up, lay each page out once in the background (one per idle turn,
    /// invisible, never the selected one) so the first real switch has nothing left to do.
    /// </summary>
    private void WarmTabPages()
    {
        // Pages inside a collapsed scroll host (the Meetings tab) cannot be laid out; nothing to warm there.
        if (ContentGrid is null || ContentScrollViewer?.Visibility != Visibility.Visible) return;
        var pages = ContentGrid.Children.OfType<FrameworkElement>().Where(page => page.Visibility == Visibility.Collapsed).ToList();
        var next = 0;
        void Step()
        {
            if (next >= pages.Count) return;
            var page = pages[next++];
            if (page.Visibility != Visibility.Collapsed) { DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Step); return; }
            // Templates, Loaded handlers and the composition tree are realised by a rendered frame, not by UpdateLayout,
            // so the page stays visible (but see-through and untouchable) for one frame before it is put away again.
            page.Opacity = 0;
            page.IsHitTestVisible = false;
            page.Visibility = Visibility.Visible;
            page.UpdateLayout();
            var frame = DispatcherQueue.CreateTimer();
            frame.Interval = TimeSpan.FromMilliseconds(50);
            frame.IsRepeating = false;
            frame.Tick += (_, _) =>
            {
                // If the person opened this very page meanwhile it is the only visible one and stays; otherwise put it away.
                var visible = ContentGrid.Children.OfType<FrameworkElement>().Count(p => p.Visibility == Visibility.Visible);
                if (visible > 1) page.Visibility = Visibility.Collapsed;
                page.Opacity = 1;
                page.IsHitTestVisible = true;
                DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Step);
            };
            frame.Start();
        }
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Step);
    }

    /// <summary>Review-only: times each tab switch from the selection to the first frame the UI thread was free again.</summary>
    private void StartTabSwitchProbe()
    {
        var timer = new Microsoft.UI.Xaml.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        int step = 0;
        timer.Interval = TimeSpan.FromSeconds(6); timer.Tick += (_, _) => timer.Interval = TimeSpan.FromSeconds(2);
        timer.Tick += (_, _) =>
        {
            var tab = step++ % 8;
            var clock = System.Diagnostics.Stopwatch.StartNew();
            ViewModel.SelectedTabIndex = tab;
            var set = clock.ElapsedMilliseconds;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
                AppLogger.UI.Info($"TABPROBE tab={tab} setMs={set} idleMs={clock.ElapsedMilliseconds}"));
        };
        timer.Start();
    }

    private bool _entrancePlayed;

    /// <summary>
    /// The content settles in on a critically damped spring from slightly small, like the Mac
    /// window. A native window frame cannot be scaled cheaply, so the window itself fades up
    /// (<see cref="WindowFader"/>) while its content does the moving. Reduce motion keeps the fade.
    /// </summary>
    private void PlayEntrance()
    {
        if (_entrancePlayed) return;
        _entrancePlayed = true;
        try
        {
            var animate = new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;
            WindowFader.Fade(this, 0, 255, animate ? 220 : 120);
            if (!animate) return;

            var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(RootGrid);
            var compositor = visual.Compositor;
            visual.CenterPoint = new System.Numerics.Vector3((float)RootGrid.ActualWidth / 2f, 0f, 0f);
            var spring = compositor.CreateSpringVector3Animation();
            spring.InitialValue = new System.Numerics.Vector3(0.96f, 0.96f, 1f);
            spring.FinalValue = System.Numerics.Vector3.One;
            spring.DampingRatio = 1f;                      // no overshoot: nothing was thrown
            spring.Period = TimeSpan.FromMilliseconds(45);
            visual.StartAnimation("Scale", spring);
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Settings entrance animation failed: {ex.Message}");
        }
    }

    public SettingsWindow()
    {
        ViewModel = new SettingsViewModel();
        this.InitializeComponent();
        RootGrid.Loaded += (_, _) => ConsumePendingNewProfile();
        RootGrid.Loaded += (_, _) => WarmTabPages();
        if (RuntimeLaunchOptions.CycleTabs) RootGrid.Loaded += (_, _) => StartTabSwitchProbe();
        ApplyStealthRim();
        void OnPreferencesChanged(object? s, PropertyChangedEventArgs e) =>
            DispatcherQueue?.TryEnqueue(ApplyStealthRim);
        AppPreferences.Shared.PropertyChanged += OnPreferencesChanged;
        Closed += (_, _) => AppPreferences.Shared.PropertyChanged -= OnPreferencesChanged;
        void OnReferenceDocumentsChanged(object? s, EventArgs e) =>
            DispatcherQueue?.TryEnqueue(RenderReferenceDocuments);
        ReferenceDocumentStore.Shared.Changed += OnReferenceDocumentsChanged;
        Closed += (_, _) => ReferenceDocumentStore.Shared.Changed -= OnReferenceDocumentsChanged;
        RootGrid.Loaded += (_, _) => RenderReferenceDocuments();
        RootGrid.Loaded += (_, _) => { FillMicPicker(); RefreshAudioRouteLabels(); StartAudioRouteWatcher(); };
        Closed += (_, _) => { _audioRouteWatcher?.Dispose(); _audioRouteWatcher = null; };
        Closed += (_, _) => { StopMicTest(); StopSpeakerTest(); };
        RootGrid.Loaded += (_, _) => PlayEntrance();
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
        _meetingsPage = new Controls.MeetingsPage(SettingsBrush, () => WinRT.Interop.WindowNative.GetWindowHandle(this));
        MeetingsHost.Child = _meetingsPage;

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
        InitializeUpdateMotion();
        WireAppearanceSliders();
        InitializeSyncCard();
        InitializeShortcuts();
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
        if (ViewModel.SelectedTabIndex == SettingsViewModel.HistoryTabIndex) _meetingsPage.Refresh();
        _initializingSelections = true;
        try
        {
            SelectComboValue(ToneBox, MeetingModePolicy.ToneLabel(ViewModel.Tone));
            SelectComboValue(LengthBox, MeetingModePolicy.LengthLabel(ViewModel.ResponseLength));
            SelectComboValue(MeetingTypeBox, ViewModel.MeetingType);
            SelectLanguageOption();
            SelectModelOption();
            SelectComboValue(MeetingAudioLangBox, ViewModel.MeetingAudioLanguage);
            MeetingAudioLangBox.ItemEnabled = item => ViewModel.IsMeetingAudioLanguageSelectable(item as string);
            MeetingAudioLangBox.ItemLabel = item => ViewModel.MeetingAudioLanguageLabel(item as string);
            SelectComboValue(WhisperModelBox, ViewModel.SelectedWhisperModel);
            SelectComboValue(ThemeBox, ViewModel.Theme);
            PauseBox.SelectedIndex = ViewModel.PauseIndex;
            if (ProfileBox is not null) ProfileBox.SelectedItem = ViewModel.ActiveProfile;
            if (RoutingModeBox is not null)
                RoutingModeBox.SelectedIndex = ViewModel.SelectedTranscriptionRoutingIndex;
            UpdateRoutingCards();
            WhisperModelBox.ItemLabel = item => SttEngineCatalog.WhisperModelTitle(item as string);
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
        {
            ViewModel.SetTone(value);
            // Deferred: never re-enter the binding engine inside SelectionChanged.
            DispatcherQueue.TryEnqueue(ViewModel.NotifyStylePreview);
        }
    }

    private void PauseBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        ViewModel.SetPauseIndex(PauseBox.SelectedIndex);
    }

    private void LengthBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_initializingSelections) return;
        if (LengthBox?.SelectedItem is string value)
        {
            ViewModel.SetResponseLength(value);
            DispatcherQueue.TryEnqueue(ViewModel.NotifyStylePreview);
        }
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

    public BasicSyncService Sync => BasicSyncService.Shared;

    // Device sync card (macOS BasicSyncStatusView). The tint says what needs attention: warning
    // while versions differ on another device, green once synced, brand orange otherwise.
    public Brush SyncTint(bool isPaid, bool needsReview, string status) =>
        (Brush)Application.Current.Resources[
            !isPaid ? "AccentOrange"
            : needsReview ? "StatusWarning"
            : status.StartsWith("Synced", StringComparison.Ordinal) ? "StatusSuccess"
            : "AccentOrange"];
    public Brush SyncTileFill(bool isPaid, bool needsReview, string status)
    {
        var color = ((SolidColorBrush)SyncTint(isPaid, needsReview, status)).Color;
        return new SolidColorBrush(Windows.UI.Color.FromArgb(0x24, color.R, color.G, color.B));
    }
    public string SyncTitle(bool isPaid, bool isSyncing, string status) =>
        !isPaid ? "Take your setup everywhere" : isSyncing ? "Syncing…" : status;
    public string SyncSubtitle(bool isPaid) => isPaid
        ? "Profiles, CV and preferences. Meeting history stays on this device."
        : "Profiles, CV and preferences on Mac, Windows and web. Included with paid plans.";
    public string SyncActionLabel(bool isPaid, bool isSyncing) => !isPaid ? "Upgrade" : isSyncing ? "Syncing…" : "Sync now";
    public bool SyncActionEnabled(bool isPaid, bool isSyncing) => !isPaid || !isSyncing;
    public bool SyncNotBusy(bool isSyncing) => !isSyncing;
    public Visibility SyncReviewVisibility(bool isPaid, bool needsReview) => VisibilityFor(isPaid && needsReview);
    public string SyncConflictText(string names) => $"Different on another device: {names}";
    private async void SyncAction_Click(object sender, RoutedEventArgs e)
    {
        if (!Sync.IsPaid) SelectTab(SettingsViewModel.SubscriptionTabIndex);
        else
        {
            _syncByUser = true;
            try { await Sync.SyncAsync(); }
            finally
            {
                _syncByUser = false;
                UpdateSyncCard(animate: true);
            }
        }
    }
    private async void KeepLocalSync_Click(object sender, RoutedEventArgs e) => await Sync.ResolveConflictsAsync(false);
    private async void KeepCloudSync_Click(object sender, RoutedEventArgs e) => await Sync.ResolveConflictsAsync(true);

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
                $"Delete “{ViewModel.ActiveProfileName}”?",
                "Its job details, résumé and answer settings are removed. Meetings already saved stay in History.",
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

    // ── "Hold the slider to preview" (macOS AppearancePreviewController) ──
    //
    // Holding the opacity or text-size slider steps Settings out of the way and shows a sample overlay at
    // the live values; letting go brings Settings back. The preview only follows a slider the user is
    // touching: bindings set the value on load too, and that must not hide the window.
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int vKey);

    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _appearancePoll;
    private bool _appearanceHeldByPointer;
    private long _appearanceLastChange;

    private void WireAppearanceSliders()
    {
        foreach (var slider in new[] { OverlayOpacitySlider, TranscriptFontSlider })
        {
            // The slider handles its own pointer events; listen for them anyway.
            slider.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) =>
            {
                _appearanceHeldByPointer = true;
                BeginAppearancePreview(slider);
            }), true);
        }
    }

    private void BeginAppearancePreview(Slider slider)
    {
        _appearanceLastChange = Environment.TickCount64;
        App.Current?.BeginAppearancePreview();
        App.Current?.UpdateAppearancePreview(OverlayOpacitySlider.Value, TranscriptFontSlider.Value);
        _appearancePoll ??= DispatcherQueue.CreateTimer();
        _appearancePoll.Interval = TimeSpan.FromMilliseconds(60);
        _appearancePoll.IsRepeating = true;
        _appearancePoll.Tick -= AppearancePoll_Tick;
        _appearancePoll.Tick += AppearancePoll_Tick;
        _appearancePoll.Start();
    }

    /// <summary>
    /// Ends the preview when the mouse button is up. Polling the button, rather than waiting for a
    /// release event, means a release the slider swallowed can never leave Settings invisible. A
    /// keyboard-driven change has no button, so it ends a moment after the last key.
    /// </summary>
    private void AppearancePoll_Tick(Microsoft.UI.Dispatching.DispatcherQueueTimer sender, object args)
    {
        var buttonDown = (GetAsyncKeyState(0x01) & 0x8000) != 0;
        var idle = Environment.TickCount64 - _appearanceLastChange > 1200;
        if (buttonDown || (!_appearanceHeldByPointer && !idle)) return;
        EndAppearancePreview();
    }

    private void EndAppearancePreview()
    {
        _appearancePoll?.Stop();
        _appearanceHeldByPointer = false;
        App.Current?.EndAppearancePreview();
    }

    private void AppearanceSlider_ValueChanged(object sender, Microsoft.UI.Xaml.Controls.Primitives.RangeBaseValueChangedEventArgs e)
    {
        if (sender is not Slider { FocusState: not FocusState.Unfocused } slider || e.OldValue == e.NewValue) return;
        _appearanceLastChange = Environment.TickCount64;
        // A keyboard change starts the preview too; the pointer path already has.
        if (_appearancePoll is not { IsRunning: true }) BeginAppearancePreview(slider);
        // The value binds to the preference in the same turn; draw from the slider itself so the sample is never a step behind.
        App.Current?.UpdateAppearancePreview(OverlayOpacitySlider.Value, TranscriptFontSlider.Value);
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
            NAudio.CoreAudioApi.WasapiCapture capture;
            using (var enumerator = new NAudio.CoreAudioApi.MMDeviceEnumerator())
            {
                var preferred = MicrophoneRouting.PreferredCaptureDevice(enumerator);
                capture = preferred is null ? new NAudio.CoreAudioApi.WasapiCapture() : new NAudio.CoreAudioApi.WasapiCapture(preferred);
            }
            // Sound above the room's background, not raw loudness: a fan used
            // to fill the bar (shared core level_meter.rs, macOS parity).
            var meter = new uniffi.meeting_flow_core.SpeechLevelMeter();
            var format = capture.WaveFormat;
            capture.DataAvailable += (_, args) =>
            {
                var (rms, seconds) = ChannelZeroRms(args.Buffer, args.BytesRecorded, format);
                var reading = meter.Push(rms, seconds);
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_micTest is null) return;
                    MicTestLevel.Value = reading.level;
                    if (reading.isSpeech && !_micTestHeard)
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
            MicTestLevel.Visibility = Visibility.Visible;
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
            // The message replaces the Test button for a few seconds, without a level bar that has nothing to show.
            MicTestLabel.Text = "Couldn't open the microphone";
            MicTestLabel.Foreground = SafeBrush("StatusWarning");
            MicTestLevel.Visibility = Visibility.Collapsed;
            MicTestPanel.Visibility = Visibility.Visible;
            MicTestButton.Visibility = Visibility.Collapsed;
            _micTestTimer = DispatcherQueue.CreateTimer();
            _micTestTimer.Interval = TimeSpan.FromSeconds(4);
            _micTestTimer.IsRepeating = false;
            _micTestTimer.Tick += (_, _) => StopMicTest();
            _micTestTimer.Start();
        }
    }

    /// <summary>
    /// RMS of channel 0 and the seconds the buffer covers. Never converts, so a
    /// multi-channel input cannot zero it.
    /// </summary>
    private static (float Rms, float Seconds) ChannelZeroRms(byte[] buffer, int bytes, NAudio.Wave.WaveFormat format)
    {
        var isFloat = format.Encoding == NAudio.Wave.WaveFormatEncoding.IeeeFloat
            || (format is NAudio.Wave.WaveFormatExtensible ext && ext.SubFormat == NAudio.Dmo.AudioMediaSubtypes.MEDIASUBTYPE_IEEE_FLOAT);
        var bytesPerSample = Math.Max(1, format.BitsPerSample / 8);
        var frame = bytesPerSample * Math.Max(1, format.Channels);
        double sum = 0;
        var count = 0;
        for (var offset = 0; offset + bytesPerSample <= bytes; offset += frame)
        {
            double sample = isFloat && bytesPerSample == 4
                ? BitConverter.ToSingle(buffer, offset)
                : bytesPerSample == 2 ? BitConverter.ToInt16(buffer, offset) / 32768.0 : 0;
            sum += sample * sample;
            count++;
        }
        var rms = count == 0 ? 0 : (float)Math.Sqrt(sum / count);
        var seconds = format.SampleRate > 0 ? (float)count / format.SampleRate : 0f;
        return (rms, seconds);
    }

    // ── Microphone picker ─────────────────────────────────────────────────

    private List<MicrophoneEndpoint> _micPickerDevices = new();
    private bool _fillingMicPicker;

    /// <summary>"System default (name)" then every active microphone; the saved pick is selected.</summary>
    private void FillMicPicker()
    {
        _fillingMicPicker = true;
        try
        {
            _micPickerDevices = MicrophoneRouting.InputDevices().ToList();
            MicPickerBox.Items.Clear();
            var defaultName = MicrophoneRouting.DefaultInputName();
            MicPickerBox.Items.Add(defaultName is null ? "System default" : $"{defaultName} (default)");
            foreach (var device in _micPickerDevices) MicPickerBox.Items.Add(device.Name);
            var picked = AppPreferences.Shared.PickedMicrophoneId;
            var index = _micPickerDevices.FindIndex(d => d.Id == picked);
            MicPickerBox.SelectedIndex = index < 0 ? 0 : index + 1;
        }
        finally
        {
            _fillingMicPicker = false;
        }
    }

    private MicrophoneRouteWatcher? _audioRouteWatcher;
    private int _audioRouteRefreshPending;

    /// <summary>Follows a headset connecting while Settings is open (macOS AudioRouteObserver).</summary>
    private void StartAudioRouteWatcher()
    {
        if (_audioRouteWatcher is not null) return;
        try
        {
            _audioRouteWatcher = new MicrophoneRouteWatcher(() =>
            {
                // A connecting headset reports several changes in a row: refresh once.
                if (Interlocked.Exchange(ref _audioRouteRefreshPending, 1) != 0) return;
                _ = Task.Delay(400).ContinueWith(_ => DispatcherQueue.TryEnqueue(() =>
                {
                    Interlocked.Exchange(ref _audioRouteRefreshPending, 0);
                    FillMicPicker();
                    RefreshAudioRouteLabels();
                }));
            }, includesOutput: true);
        }
        catch (Exception ex)
        {
            AppLogger.Audio.Warning($"Audio route tracking unavailable in Settings: {ex.Message}");
        }
    }

    /// <summary>The "using the built-in mic" note and the headphones line.</summary>
    private void RefreshAudioRouteLabels()
    {
        var recordingId = MicrophoneRouting.RecordingInsteadId();
        MicRecordingNote.Visibility = AudioRouteSummaryPolicy.RecordsAnotherMicrophone(AppPreferences.Shared.PickedMicrophoneId, recordingId)
            ? Visibility.Visible : Visibility.Collapsed;

        bool headphones = MicrophoneRouting.DefaultOutputIsHeadphones();
        HeadphonesConnectedText.Visibility = headphones ? Visibility.Visible : Visibility.Collapsed;
        HeadphonesAdviceText.Visibility = headphones ? Visibility.Collapsed : Visibility.Visible;
    }

    private void MicPickerBox_DropDownOpened(object? sender, object e)
    {
        if (MicPickerBox.Items.Count != _micPickerDevices.Count + 1) FillMicPicker();
    }

    private void MicPickerBox_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_fillingMicPicker || MicPickerBox.SelectedIndex < 0) return;
        var index = MicPickerBox.SelectedIndex;
        AppPreferences.Shared.PickedMicrophoneId = index == 0 ? null : _micPickerDevices[index - 1].Id;
        if (_micTest is not null)
        {
            StopMicTest();
            MicTestButton_Click(MicTestButton, new RoutedEventArgs());
        }
    }

    // ── Speaker test ──────────────────────────────────────────────────────

    private NAudio.Wave.WasapiLoopbackCapture? _speakerTest;
    private NAudio.Wave.WasapiOut? _speakerTone;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _speakerTestTimer;
    private bool _speakerTestHeard;

    /// <summary>
    /// Plays three short tones and listens to the playback device the way a
    /// meeting hears the other side (macOS SpeakerTestMeter), so a wrong output
    /// device shows before the call instead of during it.
    /// </summary>
    private void SpeakerTestButton_Click(object sender, RoutedEventArgs e)
    {
        if (_speakerTest is not null || App.Current?.IsMicrophoneCapturing == true) return;
        try
        {
            var meter = new uniffi.meeting_flow_core.SpeechLevelMeter();
            var capture = new NAudio.Wave.WasapiLoopbackCapture();
            var format = capture.WaveFormat;
            capture.DataAvailable += (_, args) =>
            {
                var (rms, seconds) = ChannelZeroRms(args.Buffer, args.BytesRecorded, format);
                var reading = meter.Push(rms, seconds);
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_speakerTest is null) return;
                    SpeakerTestLevel.Value = reading.level;
                    if (reading.isSpeech) _speakerTestHeard = true;
                });
            };
            _speakerTest = capture;
            _speakerTestHeard = false;
            capture.StartRecording();

            // Three short tones: 0.35 s each, 0.65 s apart.
            static NAudio.Wave.ISampleProvider Beep(int delayMs) =>
                new NAudio.Wave.SampleProviders.OffsetSampleProvider(new NAudio.Wave.SampleProviders.SignalGenerator(48000, 1)
                {
                    Frequency = 880,
                    Gain = 0.25,
                    Type = NAudio.Wave.SampleProviders.SignalGeneratorType.Sin,
                })
                {
                    DelayBy = TimeSpan.FromMilliseconds(delayMs),
                    Take = TimeSpan.FromMilliseconds(350),
                };
            var beeps = new NAudio.Wave.SampleProviders.ConcatenatingSampleProvider(new[] { Beep(400), Beep(650), Beep(650) });
            _speakerTone = new NAudio.Wave.WasapiOut();
            _speakerTone.Init(new NAudio.Wave.SampleProviders.SampleToWaveProvider(beeps));
            _speakerTone.Play();

            SpeakerTestLabel.Visibility = Visibility.Collapsed;
            SpeakerTestPanel.Visibility = Visibility.Visible;
            SpeakerTestButton.Visibility = Visibility.Collapsed;

            _speakerTestTimer = DispatcherQueue.CreateTimer();
            _speakerTestTimer.Interval = TimeSpan.FromSeconds(3.6);
            _speakerTestTimer.IsRepeating = false;
            _speakerTestTimer.Tick += (_, _) =>
            {
                var heard = _speakerTestHeard;
                StopSpeakerTest();
                ShowSpeakerTestResult(heard ? "Heard it" : "Nothing came through", heard ? "StatusSuccess" : "StatusWarning");
            };
            _speakerTestTimer.Start();
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Speaker test failed: {ex.Message}");
            StopSpeakerTest();
            ShowSpeakerTestResult("Couldn't open the speaker audio", "StatusWarning");
        }
    }

    private void ShowSpeakerTestResult(string text, string brushKey)
    {
        SpeakerTestLabel.Text = text;
        SpeakerTestLabel.Foreground = SafeBrush(brushKey);
        SpeakerTestLabel.Visibility = Visibility.Visible;
    }

    private void StopSpeakerTest()
    {
        _speakerTestTimer?.Stop();
        _speakerTestTimer = null;
        var tone = _speakerTone;
        _speakerTone = null;
        if (tone is not null)
        {
            try { tone.Stop(); } catch { }
            tone.Dispose();
        }
        var capture = _speakerTest;
        _speakerTest = null;
        if (capture is not null)
        {
            try { capture.StopRecording(); } catch { }
            capture.Dispose();
        }
        SpeakerTestLevel.Value = 0;
        SpeakerTestPanel.Visibility = Visibility.Collapsed;
        SpeakerTestButton.Visibility = Visibility.Visible;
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
                    "CommonStates" => 60,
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

    // ── Reference documents ───────────────────────────────────────────────

    private void RenderReferenceDocuments()
    {
        var store = ReferenceDocumentStore.Shared;
        store.ReloadForActiveProfile();
        ReferenceDocsList.Children.Clear();
        foreach (var document in store.Documents)
        {
            var row = new Grid { ColumnSpacing = 10 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var text = new StackPanel { Spacing = 1 };
            text.Children.Add(new TextBlock { Text = document.Name, FontSize = 12, TextTrimming = TextTrimming.CharacterEllipsis });
            text.Children.Add(new TextBlock
            {
                Text = $"{document.Text.Length:N0} characters",
                FontSize = 11,
                Opacity = 0.7,
            });
            var remove = new Button { Content = "Remove", FontSize = 11, Padding = new Thickness(10, 3, 10, 3), CornerRadius = new CornerRadius(12) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(remove, $"Remove {document.Name}");
            var id = document.Id;
            remove.Click += (_, _) => store.Remove(id);
            Grid.SetColumn(remove, 1);
            row.Children.Add(text);
            row.Children.Add(remove);
            ReferenceDocsList.Children.Add(row);
        }
        string? status = store.Indexing switch
        {
            ReferenceDocumentStore.IndexingPhase.Indexing => $"Indexing for search… {store.IndexedDone} of {store.IndexedTotal} passages",
            ReferenceDocumentStore.IndexingPhase.Failed => "Searching by words only for now. Indexing retries when a meeting starts.",
            _ => null,
        };
        if (status is not null)
            ReferenceDocsList.Children.Add(new TextBlock { Text = status, FontSize = 11, Opacity = 0.7, TextWrapping = TextWrapping.Wrap });
        AddReferenceDocBtn.IsEnabled = store.Documents.Count < ReferenceDocumentStore.MaxDocuments;
    }

    private async void AddReferenceDocBtn_Click(object sender, RoutedEventArgs e)
    {
        ReferenceDocsError.Visibility = Visibility.Collapsed;
        try
        {
            var picker = new FileOpenPicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(this));
            picker.ViewMode = PickerViewMode.List;
            picker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
            foreach (var type in new[] { ".pdf", ".docx", ".txt", ".md" }) picker.FileTypeFilter.Add(type);

            var files = await picker.PickMultipleFilesAsync();
            foreach (var file in files)
            {
                using var stream = await file.OpenStreamForReadAsync();
                var name = file.Name;
                await Task.Run(() => ReferenceDocumentStore.Shared.Add(name, stream));
            }
        }
        catch (Exception ex)
        {
            AppLogger.Core.Warning($"Reference document not added: {ex.Message}");
            ReferenceDocsError.Text = ex is InvalidOperationException ? ex.Message : "Couldn't add that file. Try again.";
            ReferenceDocsError.Visibility = Visibility.Visible;
        }
        RenderReferenceDocuments();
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
                SelectComboValue(ToneBox, MeetingModePolicy.ToneLabel(ViewModel.Tone));
                SelectComboValue(LengthBox, MeetingModePolicy.LengthLabel(ViewModel.ResponseLength));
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
        animation.Duration = TimeSpan.FromMilliseconds(160); // SwiftUI .smooth(duration: 0.16)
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
        HandleUpdateMotion(e.PropertyName);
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

            // The page appears first; its data fills in on the next idle turn instead of holding the switch up.
            var selected = ViewModel.SelectedTabIndex;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (navigationVersion != _settingsNavigationVersion) return;
                if (selected == SettingsViewModel.HistoryTabIndex) _meetingsPage.Refresh();
                else if (selected == SettingsViewModel.DataPrivacyTabIndex) ViewModel.LoadSessions();
                else if (selected == SettingsViewModel.SubscriptionTabIndex) ViewModel.RefreshSubscriptionCommand.Execute(null);
            });
        }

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

    private readonly Controls.MeetingsPage _meetingsPage;

    private void OpenMeetings_Click(object sender, RoutedEventArgs e) => SelectTab(SettingsViewModel.HistoryTabIndex);

    private SolidColorBrush SettingsBrush(string key) =>
        RootGrid.Resources[key] as SolidColorBrush ?? new SolidColorBrush(Microsoft.UI.Colors.Gray);

    private void ApplyAdaptiveSettingsTheme()
    {
        bool isLight = RootGrid.ActualTheme == ElementTheme.Light;
        // macOS SettingsView + ModernSettingsSection parity: deep obsidian window (#111216) +
        // subtle elevated sidebar (#16171C) + recessed dark cards (black@0.35) in dark mode;
        // crisp macOS light window (#F5F5F7) + sidebar (#EBEBEF) + white@0.90 cards in light mode.
        SetSettingsBrush("Bg", isLight ? Color.FromArgb(255, 245, 245, 247) : Color.FromArgb(245, 17, 18, 22));
        SetSettingsBrush("SidebarBg", isLight ? Color.FromArgb(255, 235, 235, 239) : Color.FromArgb(250, 22, 23, 28));
        SetSettingsBrush("CardBg", isLight ? Color.FromArgb(230, 255, 255, 255) : Color.FromArgb(89, 0, 0, 0));
        SetSettingsBrush("CardBorder", isLight ? Color.FromArgb(24, 17, 24, 39) : Color.FromArgb(31, 255, 255, 255));
        SetSettingsBrush("TextControlBorderBrush", isLight ? Color.FromArgb(31, 17, 24, 39) : Color.FromArgb(36, 255, 255, 255));
        SetSettingsBrush("TextControlBorderBrushPointerOver", isLight ? Color.FromArgb(46, 17, 24, 39) : Color.FromArgb(51, 255, 255, 255));
        SetSettingsBrush("TextControlBorderBrushFocused", isLight ? Color.FromArgb(66, 17, 24, 39) : Color.FromArgb(71, 255, 255, 255));
        SetSettingsBrush("TextControlBorderBrushDisabled", isLight ? Color.FromArgb(18, 17, 24, 39) : Color.FromArgb(20, 255, 255, 255));
        SetSettingsBrush("TextControlElevationBorderBrush", Color.FromArgb(0, 0, 0, 0));
        SetSettingsBrush("TextControlElevationBorderFocusedBrush", Color.FromArgb(0, 0, 0, 0));
        SetSettingsBrush("TextControlBackground", isLight ? Color.FromArgb(230, 255, 255, 255) : Color.FromArgb(89, 0, 0, 0));
        SetSettingsBrush("TextControlBackgroundPointerOver", isLight ? Color.FromArgb(242, 255, 255, 255) : Color.FromArgb(72, 0, 0, 0));
        SetSettingsBrush("TextControlBackgroundFocused", isLight ? Color.FromArgb(250, 255, 255, 255) : Color.FromArgb(64, 0, 0, 0));
        SetSettingsBrush("TextControlBackgroundDisabled", isLight ? Color.FromArgb(160, 255, 255, 255) : Color.FromArgb(51, 0, 0, 0));
        SetSettingsBrush("ControlElevationBorderBrush", isLight ? Color.FromArgb(31, 17, 24, 39) : Color.FromArgb(36, 255, 255, 255));
        SetSettingsBrush("CircleElevationBorderBrush", isLight ? Color.FromArgb(31, 17, 24, 39) : Color.FromArgb(36, 255, 255, 255));
        SetSettingsBrush("ComboBoxBorderBrush", isLight ? Color.FromArgb(31, 17, 24, 39) : Color.FromArgb(36, 255, 255, 255));
        SetSettingsBrush("ComboBoxBorderBrushPointerOver", isLight ? Color.FromArgb(46, 17, 24, 39) : Color.FromArgb(51, 255, 255, 255));
        SetSettingsBrush("ComboBoxBorderBrushPressed", isLight ? Color.FromArgb(66, 17, 24, 39) : Color.FromArgb(71, 255, 255, 255));
        SetSettingsBrush("TextPrimary", isLight ? Color.FromArgb(255, 17, 24, 39) : Color.FromArgb(255, 245, 245, 247));
        SetSettingsBrush("TextSecondary", isLight ? Color.FromArgb(255, 75, 85, 99) : Color.FromArgb(191, 255, 255, 255));
        SetSettingsBrush("TextMuted", isLight ? Color.FromArgb(255, 107, 114, 128) : Color.FromArgb(140, 255, 255, 255));
        SetSettingsBrush("TextDimmed", isLight ? Color.FromArgb(255, 107, 114, 128) : Color.FromArgb(102, 255, 255, 255));
        SetSettingsBrush("Divider", isLight ? Color.FromArgb(18, 17, 24, 39) : Color.FromArgb(26, 255, 255, 255));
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
        if (RootGrid.Resources["SidebarSelectedEdge"] is LinearGradientBrush selectedEdge
            && selectedEdge.GradientStops.Count >= 3)
        {
            // Light scheme: the rim is ink, not white, or it vanishes against a pale sidebar.
            selectedEdge.GradientStops[0].Color = isLight ? Color.FromArgb(46, 17, 24, 39) : Color.FromArgb(56, 255, 255, 255);
            selectedEdge.GradientStops[1].Color = isLight ? Color.FromArgb(10, 17, 24, 39) : Color.FromArgb(10, 255, 255, 255);
            selectedEdge.GradientStops[2].Color = isLight ? Color.FromArgb(20, 17, 24, 39) : Color.FromArgb(20, 255, 255, 255);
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
        if (ShortcutsHost is not null && ShortcutsHost.Children.Count > 0)
            RebuildShortcuts();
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

    /// <summary>x:Bind helper — Collapsed when tabIndex == expected (the page scroll steps aside for Meetings).</summary>
    public Visibility IsTabHidden(int tabIndex, int expected)
        => tabIndex == expected ? Visibility.Collapsed : Visibility.Visible;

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
        EndAppearancePreview();
        DetachSyncCard();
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
