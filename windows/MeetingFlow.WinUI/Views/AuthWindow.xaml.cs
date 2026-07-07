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
                UpdateTabVisuals();
            if (e.PropertyName == nameof(ViewModel.IsSignUp) ||
                e.PropertyName == nameof(ViewModel.IsBusy))
                Bindings.Update();
        };

        this.InitializeComponent();

        Title = "Meeting Flow";
        ExtendsContentIntoTitleBar = true;

        // Apply dark window chrome + backdrop
        WindowHelper.ApplyDarkWindowChrome(this);

        // 460×640 fits the sign-in form without any scrolling.
        // Sign-up adds two extra fields; the window is tall enough to accommodate both.
        SetSizeAndCenter(460, 640);

        // Kick off entrance animations once loaded
        RootGrid.Loaded += OnRootLoaded;
    }

    // ── Window Sizing & Centering ────────────────────────────

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int nIndex);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    private const int SM_CXSCREEN = 0;
    private const int SM_CYSCREEN = 1;

    private void SetSizeAndCenter(int width, int height)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);

        // Get DPI scale factor
        float dpiScale = GetDpiScale(hwnd);
        int scaledWidth = (int)(width * dpiScale);
        int scaledHeight = (int)(height * dpiScale);

        // Get screen dimensions
        int screenWidth = GetSystemMetrics(SM_CXSCREEN);
        int screenHeight = GetSystemMetrics(SM_CYSCREEN);

        // Center position
        int x = (screenWidth - scaledWidth) / 2;
        int y = (screenHeight - scaledHeight) / 2;

        // Use MoveAndResize via AppWindow for cleaner approach
        var appWindow = GetAppWindow();
        if (appWindow != null)
        {
            appWindow.MoveAndResize(new Windows.Graphics.RectInt32(x, y, scaledWidth, scaledHeight));
        }
        else
        {
            WindowHelper.SetWindowSize(this, scaledWidth, scaledHeight);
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
        if (!ViewModel.IsSignUp) return;
        ViewModel.ToggleModeCommand.Execute("signin");
    }

    private void SignUpTab_Click(object sender, RoutedEventArgs e)
    {
        if (ViewModel.IsSignUp) return;
        ViewModel.ToggleModeCommand.Execute("signup");
    }

    private void UpdateTabVisuals()
    {
        if (ViewModel.IsSignUp)
        {
            SignInTab.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
            SignInTab.FontWeight = Microsoft.UI.Text.FontWeights.Normal;
            SignInTab.Foreground = (SolidColorBrush)RootGrid.Resources["TextMuted"];

            SignUpTab.Background = (SolidColorBrush)RootGrid.Resources["TabSelectedBg"];
            SignUpTab.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
            SignUpTab.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);
        }
        else
        {
            SignInTab.Background = (SolidColorBrush)RootGrid.Resources["TabSelectedBg"];
            SignInTab.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
            SignInTab.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);

            SignUpTab.Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent);
            SignUpTab.FontWeight = Microsoft.UI.Text.FontWeights.Normal;
            SignUpTab.Foreground = (SolidColorBrush)RootGrid.Resources["TextMuted"];
        }

        // Tab switch content animation (macOS: spring(0.35, 0.8))
        AnimateTabSwitchContent();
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
                        Foreground = new SolidColorBrush(Microsoft.UI.Colors.White),
                        Opacity = 0.7
                    },
                    emailBox
                }
            },
            PrimaryButtonText = "Send Reset Link",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = RootGrid.XamlRoot,
            RequestedTheme = ElementTheme.Dark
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
