using System;
using System.Runtime.InteropServices;
using System.Windows.Input;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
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

    // x:Bind helpers
    public bool IsNotBusy => !ViewModel.IsBusy;
    public bool IsNotSignUp => !ViewModel.IsSignUp;

    public AuthWindow()
    {
        ViewModel = new AuthViewModel();
        ViewModel.CloseRequested += () => this.Close();
        ViewModel.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(ViewModel.IsSignUp))
            {
                UpdateTabVisuals();
                SetSizeAndCenter(460, ViewModel.IsSignUp ? 700 : 640);
            }
            if (e.PropertyName == nameof(ViewModel.IsSignUp) ||
                e.PropertyName == nameof(ViewModel.IsBusy))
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

        // 460×640 fits the sign-in form without any scrolling.
        // Sign-up adds two extra fields; the window is tall enough to accommodate both.
        SetSizeAndCenter(460, ViewModel.IsSignUp ? 700 : 640);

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

    private void UpdateTabVisuals()
    {
        if (ViewModel.IsSignUp)
        {
            SignInTab.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
            SignInTab.FontWeight = Microsoft.UI.Text.FontWeights.Normal;
            SignInTab.Foreground = AuthBrush("TextMuted");

            SignUpTab.Background = AuthBrush("TabSelectedBg");
            SignUpTab.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
            SignUpTab.Foreground = AuthBrush("AuthTextPrimary");
        }
        else
        {
            SignInTab.Background = AuthBrush("TabSelectedBg");
            SignInTab.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
            SignInTab.Foreground = AuthBrush("AuthTextPrimary");

            SignUpTab.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
            SignUpTab.FontWeight = Microsoft.UI.Text.FontWeights.Normal;
            SignUpTab.Foreground = AuthBrush("TextMuted");
        }

        // Tab switch content animation (macOS: spring(0.35, 0.8))
        AnimateTabSwitchContent();
    }

    private SolidColorBrush AuthBrush(string key) =>
        RootGrid.Resources[key] as SolidColorBrush ??
        new SolidColorBrush(Microsoft.UI.Colors.Gray);

    private void ApplyAdaptiveAuthTheme()
    {
        bool isLight = RootGrid.ActualTheme == ElementTheme.Light;
        RootGrid.Background = new SolidColorBrush(isLight
            ? Windows.UI.Color.FromArgb(255, 240, 244, 250)
            : Windows.UI.Color.FromArgb(255, 8, 10, 20));
        SetAuthBrush("AuthTextPrimary", isLight ? Windows.UI.Color.FromArgb(255, 17, 24, 39) : Windows.UI.Color.FromArgb(255, 255, 255, 255));
        SetAuthBrush("TextDim", isLight ? Windows.UI.Color.FromArgb(255, 75, 85, 99) : Windows.UI.Color.FromArgb(153, 255, 255, 255));
        SetAuthBrush("TextMuted", isLight ? Windows.UI.Color.FromArgb(255, 107, 114, 128) : Windows.UI.Color.FromArgb(128, 255, 255, 255));
        SetAuthBrush("CardBg", isLight ? Windows.UI.Color.FromArgb(220, 255, 255, 255) : Windows.UI.Color.FromArgb(26, 255, 255, 255));
        SetAuthBrush("InputBg", isLight ? Windows.UI.Color.FromArgb(235, 255, 255, 255) : Windows.UI.Color.FromArgb(13, 255, 255, 255));
        SetAuthBrush("InputBorder", isLight ? Windows.UI.Color.FromArgb(28, 17, 24, 39) : Windows.UI.Color.FromArgb(26, 255, 255, 255));
        SetAuthBrush("TabContainerBg", isLight ? Windows.UI.Color.FromArgb(20, 17, 24, 39) : Windows.UI.Color.FromArgb(31, 255, 255, 255));
        SetAuthBrush("TabSelectedBg", isLight ? Windows.UI.Color.FromArgb(230, 255, 255, 255) : Windows.UI.Color.FromArgb(51, 255, 255, 255));
        SetAuthBrush("GoogleBtnBg", isLight ? Windows.UI.Color.FromArgb(230, 255, 255, 255) : Windows.UI.Color.FromArgb(31, 255, 255, 255));
        SetAuthBrush("GoogleBtnBorder", isLight ? Windows.UI.Color.FromArgb(31, 17, 24, 39) : Windows.UI.Color.FromArgb(51, 255, 255, 255));
        SetAuthBrush("DividerColor", isLight ? Windows.UI.Color.FromArgb(22, 17, 24, 39) : Windows.UI.Color.FromArgb(26, 255, 255, 255));
        SetAuthBrush("FooterText", isLight ? Windows.UI.Color.FromArgb(255, 75, 85, 99) : Windows.UI.Color.FromArgb(128, 255, 255, 255));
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

    private async void ForgotPassword_Click(object sender, RoutedEventArgs e)
    {
        // If user has already typed an email, just run the reset command directly
        if (!string.IsNullOrWhiteSpace(ViewModel.Email))
        {
            ViewModel.ResetPasswordCommand.Execute(null);
            return;
        }

        // Otherwise show a dialog prompting for email
        var emailBox = new TextBox
        {
            PlaceholderText = "you@example.com",
            InputScope = new InputScope
            {
                Names = { new InputScopeName(InputScopeNameValue.EmailSmtpAddress) }
            }
        };

        var dialog = new ContentDialog
        {
            Title = "Reset Password",
            Content = new StackPanel
            {
                Spacing = 12,
                Children =
                {
                    new TextBlock
                    {
                        Text = "Enter your email address and we'll send you a reset link.",
                        TextWrapping = TextWrapping.Wrap,
                        Foreground = AuthBrush("TextDim"),
                        Opacity = 0.7
                    },
                    emailBox
                }
            },
            PrimaryButtonText = "Send Reset Link",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = RootGrid.XamlRoot,
            RequestedTheme = RootGrid.ActualTheme
        };

        var result = await dialog.ShowAsync();
        if (result == ContentDialogResult.Primary && !string.IsNullOrWhiteSpace(emailBox.Text))
        {
            ViewModel.Email = emailBox.Text.Trim();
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

        // Animate glow blobs with a gentle drift using composition
        StartGlowAnimation();
    }

    private void StartGlowAnimation()
    {
        try
        {
            // Subtle offset animations for each glow blob via composition
            AnimateGlowBlob(BlueGlow, 15, 10, TimeSpan.FromSeconds(6));
            AnimateGlowBlob(PurpleGlow, -12, 14, TimeSpan.FromSeconds(8));
            AnimateGlowBlob(TealGlow, 10, -12, TimeSpan.FromSeconds(7));
        }
        catch
        {
            // Composition animations are optional visual polish; ignore failures
        }
    }

    private static void AnimateGlowBlob(UIElement element, double dx, double dy, TimeSpan duration)
    {
        try
        {
            var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(element);
            var compositor = visual.Compositor;

            var offsetAnim = compositor.CreateVector3KeyFrameAnimation();
            var startOffset = visual.Offset;
            offsetAnim.InsertKeyFrame(0f, startOffset);
            offsetAnim.InsertKeyFrame(0.5f, new System.Numerics.Vector3(
                startOffset.X + (float)dx,
                startOffset.Y + (float)dy,
                startOffset.Z));
            offsetAnim.InsertKeyFrame(1f, startOffset);
            offsetAnim.Duration = duration;
            offsetAnim.IterationBehavior = Microsoft.UI.Composition.AnimationIterationBehavior.Forever;

            visual.StartAnimation("Offset", offsetAnim);
        }
        catch
        {
            // Ignore composition animation failures on unsupported systems
        }
    }
}
