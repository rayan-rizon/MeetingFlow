using System;
using System.Runtime.InteropServices;
using System.Windows.Input;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Auth window code-behind — dark glass UI matching macOS AuthGateView.
/// Sign in, sign up, Google OAuth, forgot password.
/// </summary>
public sealed partial class AuthWindow : Window
{
    public AuthViewModel ViewModel { get; }

    public AuthWindow()
    {
        ViewModel = new AuthViewModel();
        ViewModel.CloseRequested += () => this.Close();
        ViewModel.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(ViewModel.IsSignUp))
            {
                UpdateTabVisuals();
                SetSizeAndCenter(460, ViewModel.IsSignUp ? 720 : 650);
                // macOS `setMode`: focus = signUp ? .fullName : .email
                FocusFirstField();
            }
            // Every computed x:Bind source on this window is a getter over
            // IsSignUp / busy state / password text, so refresh on any of them.
            // The forgot-password link in particular used to be bound to a
            // non-notifying code-behind property (XAML compiler warning
            // WMC1506) and never re-evaluated when the mode changed.
            Bindings.Update();
        };

        this.InitializeComponent();

        Title = "Meeting Flow";
        ExtendsContentIntoTitleBar = true;

        // Apply dark window chrome + backdrop
        WindowHelper.ApplyDarkWindowChrome(this);
        ThemeManager.Initialize(this);
        Closed += (_, _) => ThemeManager.Unregister(this);
        RootGrid.ActualThemeChanged += (_, _) =>
        {
            ApplyAdaptiveAuthTheme();
            WindowHelper.ApplyWindowChrome(this, RootGrid.ActualTheme != ElementTheme.Light);
            UpdateTabVisuals();
        };
        ApplyAdaptiveAuthTheme();
        WindowHelper.ApplyWindowChrome(this, RootGrid.ActualTheme != ElementTheme.Light);
        UpdateTabVisuals();

        // 460×650 fits the sign-in form without scrolling. Sign-up adds the
        // name field, the confirm field and the strength meter.
        SetSizeAndCenter(460, ViewModel.IsSignUp ? 720 : 650);

        // macOS submits the form from any field via `.onSubmit(submit)`.
        foreach (var field in new[] { FullNameField, EmailField, PasswordField, ConfirmPasswordField })
        {
            field.Submitted += (_, _) =>
            {
                if (ViewModel.SubmitCommand.CanExecute(null))
                {
                    ViewModel.SubmitCommand.Execute(null);
                }
            };
        }

        // Kick off entrance animations once loaded
        RootGrid.Loaded += OnRootLoaded;
    }

    // ── Window Sizing & Centering ────────────────────────────

    private void SetSizeAndCenter(int width, int height)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);

        // Get DPI scale factor
        float dpiScale = GetDpiScale(hwnd);
        var appWindow = GetAppWindow();
        if (appWindow != null)
        {
            var display = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(
                appWindow.Id,
                Microsoft.UI.Windowing.DisplayAreaFallback.Nearest);
            var workArea = display.WorkArea;
            int scaledWidth = Math.Min((int)Math.Round(width * dpiScale), Math.Max(320, workArea.Width - 40));
            int scaledHeight = Math.Min((int)Math.Round(height * dpiScale), Math.Max(480, workArea.Height - 40));
            int x = workArea.X + (workArea.Width - scaledWidth) / 2;
            int y = workArea.Y + (workArea.Height - scaledHeight) / 2;
            appWindow.MoveAndResize(new Windows.Graphics.RectInt32(x, y, scaledWidth, scaledHeight));
        }
        else
        {
            WindowHelper.SetWindowSize(this, width, height);
        }
    }

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr hwnd);

    private static float GetDpiScale(IntPtr hwnd)
    {
        try
        {
            uint dpi = GetDpiForWindow(hwnd);
            return dpi / 96f;
        }
        catch
        {
            return 1f;
        }
    }

    private Microsoft.UI.Windowing.AppWindow? GetAppWindow()
    {
        try
        {
            var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
            var windowId = Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd);
            return Microsoft.UI.Windowing.AppWindow.GetFromWindowId(windowId);
        }
        catch
        {
            return null;
        }
    }

    // ── Tab Switching ────────────────────────────────────────

    private void SignInTab_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.IsSignUp = false;
    }

    private void SignUpTab_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.IsSignUp = true;
    }

    /// <summary>
    /// macOS `tab(_:selected:action:)`: the selected tab gets the raised fill,
    /// semibold weight and primary text; the other stays transparent, medium
    /// weight and secondary text.
    /// </summary>
    private void UpdateTabVisuals()
    {
        ApplyTabState(SignInTab, selected: !ViewModel.IsSignUp);
        ApplyTabState(SignUpTab, selected: ViewModel.IsSignUp);

        // Tab switch content animation (macOS: spring(0.3, 0.86))
        AnimateTabSwitchContent();
    }

    private void ApplyTabState(Button tab, bool selected)
    {
        tab.Background = selected
            ? AuthBrush("TabSelectedBg")
            : new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        tab.FontWeight = selected
            ? Microsoft.UI.Text.FontWeights.SemiBold
            : Microsoft.UI.Text.FontWeights.Medium;
        tab.Foreground = selected ? AuthBrush("AuthTextPrimary") : AuthBrush("TextMuted");
        AutomationProperties.SetName(tab, $"{tab.Content} {(selected ? "(selected)" : string.Empty)}".Trim());
    }

    private void FocusFirstField() =>
        (ViewModel.IsSignUp ? FullNameField : EmailField).FocusEntry();

    private SolidColorBrush AuthBrush(string key) =>
        RootGrid.Resources[key] as SolidColorBrush ??
        new SolidColorBrush(Microsoft.UI.Colors.Gray);

    /// <summary>
    /// Colour tokens taken straight from the macOS auth surfaces so light and
    /// dark carry the same weights on both platforms:
    /// <c>AuthGateView.authBackgroundColors</c> for the ramp,
    /// <c>AuthFormCard.cardFill/hairline/primaryTextColor/secondaryTextColor/
    /// tabTrackFill/selectedTabFill/secondaryButtonFill</c> for the card, and
    /// <c>AuthGateView.footerTextColor</c> for the footer.
    /// </summary>
    private void ApplyAdaptiveAuthTheme()
    {
        bool isLight = RootGrid.ActualTheme == ElementTheme.Light;

        ApplyBackgroundRamp(isLight);

        // primaryTextColor: black 0.90 / white 0.94
        SetAuthBrush("AuthTextPrimary", isLight ? Black(0.90) : White(0.94));
        // AuthGateView.subtitleColor: black 0.52 / white 0.45
        SetAuthBrush("TextDim", isLight ? Black(0.52) : White(0.45));
        // AuthFormCard.secondaryTextColor: black 0.50 / white 0.45
        SetAuthBrush("TextMuted", isLight ? Black(0.50) : White(0.45));
        // cardFill: white 0.92 / Color(white: 0.075)
        SetAuthBrush("CardBg", isLight ? White(0.92) : Gray(0.075));
        // hairline: black 0.10 / white 0.10
        SetAuthBrush("Hairline", isLight ? Black(0.10) : White(0.10));
        // tabTrackFill: black 0.05 / white 0.05
        SetAuthBrush("TabContainerBg", isLight ? Black(0.05) : White(0.05));
        // selectedTabFill: opaque white / white 0.13
        SetAuthBrush("TabSelectedBg", isLight ? White(1.0) : White(0.13));
        // secondaryButtonFill: white 0.80 / white 0.05
        SetAuthBrush("GoogleBtnBg", isLight ? White(0.80) : White(0.05));
        // AuthGateView.featurePill background: black 0.04 / white 0.05
        SetAuthBrush("PillBg", isLight ? Black(0.04) : White(0.05));
        // footerTextColor: black 0.38 / white 0.28
        SetAuthBrush("FooterText", isLight ? Black(0.38) : White(0.28));

        // Semantic status colours (macOS Color+Theme statusDanger/statusSuccess).
        SetAuthBrush("ErrorRed", isLight
            ? Windows.UI.Color.FromArgb(0xFF, 0xDC, 0x26, 0x26)
            : Windows.UI.Color.FromArgb(0xFF, 0xF8, 0x71, 0x71));
        SetAuthBrush("SuccessGreen", isLight
            ? Windows.UI.Color.FromArgb(0xFF, 0x05, 0x96, 0x69)
            : Windows.UI.Color.FromArgb(0xFF, 0x34, 0xD3, 0x99));

        ApplyFeedbackTint(ErrorBanner, AuthBrush("ErrorRed").Color);
        ApplyFeedbackTint(SuccessBanner, AuthBrush("SuccessGreen").Color);
    }

    /// <summary>
    /// macOS dark ramp is #0D0D11 → #07070A → black top-to-bottom; light is
    /// #F5F5F7 → #EBEBF0.
    /// </summary>
    private void ApplyBackgroundRamp(bool isLight)
    {
        var ramp = new LinearGradientBrush
        {
            StartPoint = new Windows.Foundation.Point(0.5, 0),
            EndPoint = new Windows.Foundation.Point(0.5, 1),
        };

        if (isLight)
        {
            ramp.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(0xFF, 0xF5, 0xF5, 0xF7) });
            ramp.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(0xFF, 0xEB, 0xEB, 0xF0) });
        }
        else
        {
            ramp.GradientStops.Add(new GradientStop { Offset = 0, Color = Windows.UI.Color.FromArgb(0xFF, 0x0D, 0x0D, 0x11) });
            ramp.GradientStops.Add(new GradientStop { Offset = 0.5, Color = Windows.UI.Color.FromArgb(0xFF, 0x07, 0x07, 0x0A) });
            ramp.GradientStops.Add(new GradientStop { Offset = 1, Color = Windows.UI.Color.FromArgb(0xFF, 0x00, 0x00, 0x00) });
        }

        RootGrid.Background = ramp;
        BackgroundRamp.Fill = ramp;
    }

    /// <summary>macOS feedbackRow: tint at 10% fill and 22% stroke.</summary>
    private static void ApplyFeedbackTint(Border banner, Windows.UI.Color tint)
    {
        banner.Background = new SolidColorBrush(
            Windows.UI.Color.FromArgb((byte)(0.10 * 255), tint.R, tint.G, tint.B));
        banner.BorderBrush = new SolidColorBrush(
            Windows.UI.Color.FromArgb((byte)(0.22 * 255), tint.R, tint.G, tint.B));
    }

    private static Windows.UI.Color White(double alpha) =>
        Windows.UI.Color.FromArgb((byte)Math.Round(alpha * 255), 0xFF, 0xFF, 0xFF);

    private static Windows.UI.Color Black(double alpha) =>
        Windows.UI.Color.FromArgb((byte)Math.Round(alpha * 255), 0x00, 0x00, 0x00);

    /// <summary>Opaque SwiftUI <c>Color(white:)</c> equivalent.</summary>
    private static Windows.UI.Color Gray(double level)
    {
        byte v = (byte)Math.Round(Math.Clamp(level, 0, 1) * 255);
        return Windows.UI.Color.FromArgb(0xFF, v, v, v);
    }

    private void SetAuthBrush(string key, Windows.UI.Color color)
    {
        if (RootGrid.Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }

    private void AnimateTabSwitchContent()
    {
        if (GlassCard is null) return;
        var storyboard = new Storyboard();
        var fadeAnim = new DoubleAnimation
        {
            From = 0.7,
            To = 1.0,
            Duration = new Duration(TimeSpan.FromMilliseconds(300)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
        };
        Storyboard.SetTarget(fadeAnim, GlassCard);
        Storyboard.SetTargetProperty(fadeAnim, "Opacity");
        storyboard.Children.Add(fadeAnim);
        storyboard.Begin();
    }

    // ── Forgot Password Dialog ───────────────────────────────

    /// <summary>
    /// Mirrors the macOS `forgotPasswordSheet`: a titled panel with the
    /// explanatory line, one prefilled email field, Cancel and "Send link".
    /// macOS always shows the sheet — it never fires the reset silently off a
    /// field the person may have mistyped — so this does the same.
    /// </summary>
    private async void ForgotPassword_Click(object sender, RoutedEventArgs e)
    {
        var emailField = new Controls.AuthTextField
        {
            Placeholder = "name@company.com",
            IconGlyph = Controls.AuthTextField.MailGlyph,
            Text = ViewModel.Email ?? string.Empty,
        };

        var body = new StackPanel { Spacing = 16 };
        body.Children.Add(new TextBlock
        {
            Text = "We'll email a secure reset link to your address.",
            TextWrapping = TextWrapping.Wrap,
            FontSize = 12,
            Foreground = AuthBrush("TextMuted"),
        });
        body.Children.Add(emailField);

        var dialog = new ContentDialog
        {
            Title = "Reset password",
            Content = body,
            PrimaryButtonText = "Send link",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = RootGrid.XamlRoot,
            RequestedTheme = RootGrid.ActualTheme,
        };

        var result = await dialog.ShowAsync();
        if (result == ContentDialogResult.Primary && !string.IsNullOrWhiteSpace(emailField.Text))
        {
            ViewModel.Email = emailField.Text.Trim();
            ViewModel.ResetPasswordCommand.Execute(null);
        }
    }

    // ── Entrance Animation ───────────────────────────────────

    private void OnRootLoaded(object sender, RoutedEventArgs e)
    {
        RootGrid.Loaded -= OnRootLoaded;

        // Start the storyboard entrance animation
        if (RootGrid.Resources.TryGetValue("EntranceAnimation", out var resource) &&
            resource is Storyboard storyboard)
        {
            storyboard.Begin();
        }

        // Park focus in a field, as macOS does. Without this WinUI gives focus
        // to the first tab button and paints a focus rectangle around it, which
        // reads as a heavy black outline on the selected tab.
        FocusFirstField();

        // No ambient drift animation here by design: macOS removed the pulsing
        // glow from the auth gate because a login screen that breathes is a
        // distraction and it kept a timer running for the window's lifetime.
        // The single warm radial in the XAML is static for the same reason.
    }
}
