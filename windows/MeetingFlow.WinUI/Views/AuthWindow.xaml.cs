using System;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class AuthWindow : Window
{
    public AuthViewModel ViewModel => AccountForm.ViewModel;
    public AuthWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        ViewModel.CloseRequested += Close;
        ViewModel.PropertyChanged += ModelChanged;
        ThemeManager.Initialize(this);
        ConstrainWindowSize();
        RootGrid.ActualThemeChanged += (_, _) => ApplyTheme();
        Closed += (_, _) => { ViewModel.PropertyChanged -= ModelChanged; ThemeManager.Unregister(this); _sizeConstraints?.Dispose(); };
        ApplyTheme(); SetSizeAndCenter();
        RootGrid.Loaded += (_, _) =>
        {
            AttachLogoGlow();
            if (new Windows.UI.ViewManagement.UISettings().AnimationsEnabled && RootGrid.Resources["EntranceAnimation"] is Storyboard story)
            {
                story.Begin();
                PlayEntranceMotion();
            }
            else HeaderPanel.Opacity = 1;
            AccountForm.FocusFirstField();
        };
    }
    // macOS AuthLogoView: .shadow(color: brandOrange @ 0.34, radius: size * 0.22, y: size * 0.08).
    private void AttachLogoGlow()
    {
        try
        {
            var compositor = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(AuthLogoHost).Compositor;
            var shadow = compositor.CreateDropShadow();
            shadow.BlurRadius = 24.6f;
            shadow.Opacity = 0.34f;
            shadow.Offset = new System.Numerics.Vector3(0, 4.5f, 0);
            shadow.Color = Color.FromArgb(255, 255, 85, 0);
            shadow.Mask = AuthLogo.GetAlphaMask();
            var sprite = compositor.CreateSpriteVisual();
            sprite.Size = new System.Numerics.Vector2(56, 56);
            sprite.Shadow = shadow;
            Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetElementChildVisual(AuthLogoHost, sprite);
        }
        catch { /* decorative only */ }
    }

    // macOS: logo scales .85 → 1 and fades in, the title block rises 8 pt, the card rises 12 pt
    // (spring response .6 / damping .82, hero +0.05 s, card +0.14 s).
    private void PlayEntranceMotion()
    {
        var logo = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(AuthLogoHost);
        var compositor = logo.Compositor;
        logo.CenterPoint = new System.Numerics.Vector3(28, 28, 0);
        var scale = compositor.CreateSpringVector3Animation();
        scale.InitialValue = new System.Numerics.Vector3(.85f, .85f, 1f);
        scale.FinalValue = System.Numerics.Vector3.One;
        scale.DampingRatio = .82f;
        scale.Period = TimeSpan.FromMilliseconds(600);
        scale.DelayTime = TimeSpan.FromMilliseconds(50);
        logo.StartAnimation("Scale", scale);

        RiseSpring(HeaderPanel, 8, 50);
        RiseSpring(AccountForm, 12, 140);
    }

    private static void RiseSpring(UIElement element, float from, int delayMs)
    {
        Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(element);
        visual.Properties.InsertVector3("Translation", new System.Numerics.Vector3(0, from, 0));
        var spring = visual.Compositor.CreateSpringVector3Animation();
        spring.InitialValue = new System.Numerics.Vector3(0, from, 0);
        spring.FinalValue = System.Numerics.Vector3.Zero;
        spring.DampingRatio = .82f;
        spring.Period = TimeSpan.FromMilliseconds(600);
        spring.DelayTime = TimeSpan.FromMilliseconds(delayMs);
        visual.Properties.StartAnimation("Translation", spring);
    }

    // macOS AuthGateView.minimumContentSize / the window's default content size.
    private const int MinClientWidth = 480, MinClientHeight = 680;
    private const int DefaultClientWidth = 500, DefaultClientHeight = 720;
    private WindowSizeConstraints? _sizeConstraints;

    // A resizable window with no floor can be dragged down until the form is clipped.
    // The presenter limit covers the normal case; the native GetMinMaxInfo hook keeps it
    // when something else changes the presenter later (same pairing as SettingsWindow).
    private void ConstrainWindowSize()
    {
        var scale = WindowHelper.GetRasterizationScale(this);
        if (AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
        {
            presenter.IsResizable = true;
            int frameWidth = AppWindow.Size.Width - AppWindow.ClientSize.Width;
            int frameHeight = AppWindow.Size.Height - AppWindow.ClientSize.Height;
            presenter.PreferredMinimumWidth = (int)Math.Ceiling(MinClientWidth * scale) + frameWidth;
            presenter.PreferredMinimumHeight = (int)Math.Ceiling(MinClientHeight * scale) + frameHeight;
        }
        _sizeConstraints = new WindowSizeConstraints(this, MinClientWidth, MinClientHeight, 10000, 10000);
    }

    // The headline follows the tab, so a mode change reads as one event.
    private async void ModelChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(AuthViewModel.IsSignUp)) return;
        var signUp = ViewModel.IsSignUp;
        void Apply()
        {
            HeadlineText.Text = signUp ? "Create your account" : "Welcome back";
            SubtitleText.Text = signUp
                ? "Live answers and transcripts in your very next call."
                : "Sign in to Meeting Flow, your AI meeting co-pilot.";
        }
        if (!new Windows.UI.ViewManagement.UISettings().AnimationsEnabled) { Apply(); return; }
        FadeHeadline(0, 90);
        await System.Threading.Tasks.Task.Delay(90);
        Apply();
        FadeHeadline(1, 200);
    }

    private void FadeHeadline(double to, int ms)
    {
        var fade = new DoubleAnimation
        {
            To = to,
            Duration = TimeSpan.FromMilliseconds(ms),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut },
            EnableDependentAnimation = true,
        };
        Storyboard.SetTarget(fade, HeadlinePanel);
        Storyboard.SetTargetProperty(fade, "Opacity");
        var story = new Storyboard();
        story.Children.Add(fade);
        story.Begin();
    }

    private void SetSizeAndCenter()
    {
        var scale = WindowHelper.GetRasterizationScale(this);
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea;
        int width = (int)Math.Min(DefaultClientWidth * scale, area.Width - 40);
        int height = (int)Math.Min(DefaultClientHeight * scale, area.Height - 40);
        AppWindow.ResizeClient(new Windows.Graphics.SizeInt32(width, height));
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X + (area.Width - AppWindow.Size.Width) / 2, area.Y + (area.Height - AppWindow.Size.Height) / 2));
    }
    private void ApplyTheme()
    {
        bool light = RootGrid.ActualTheme == ElementTheme.Light;
        WindowHelper.ApplyWindowChrome(this, !light);
        AccountForm.ApplyTheme(light);
        SetBrush("AuthTextPrimary", light ? Black(.9) : White(.94));
        SetBrush("TextDim", light ? Black(.52) : White(.45));
        SetBrush("PillBg", light ? Black(.04) : White(.05));
        SetBrush("Hairline", light ? Black(.10) : White(.10));
        SetBrush("FooterText", light ? Black(.38) : White(.28));
        var ramp = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(.5, 0), EndPoint = new Windows.Foundation.Point(.5, 1) };
        if (light)
        {
            ramp.GradientStops.Add(new GradientStop { Offset = 0, Color = Color.FromArgb(255, 245, 245, 247) });
            ramp.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb(255, 235, 235, 240) });
        }
        else
        {
            ramp.GradientStops.Add(new GradientStop { Offset = 0, Color = Color.FromArgb(255, 13, 13, 17) });
            ramp.GradientStops.Add(new GradientStop { Offset = .5, Color = Color.FromArgb(255, 7, 7, 10) });
            ramp.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb(255, 0, 0, 0) });
        }
        RootGrid.Background = ramp; BackgroundRamp.Fill = ramp;
    }
    private void SetBrush(string key, Color color) { if (RootGrid.Resources[key] is SolidColorBrush brush) brush.Color = color; }
    private static Color White(double alpha) => Color.FromArgb((byte)(alpha * 255), 255, 255, 255);
    private static Color Black(double alpha) => Color.FromArgb((byte)(alpha * 255), 0, 0, 0);
}
