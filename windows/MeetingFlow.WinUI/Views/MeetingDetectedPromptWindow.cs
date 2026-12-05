using MeetingFlow.WinUI.Services;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;
using CoreDetectedMeeting = uniffi.meeting_flow_core.DetectedMeeting;
using CoreMeetingPlatform = uniffi.meeting_flow_core.MeetingPlatform;
using CoreMeetingSurface = uniffi.meeting_flow_core.MeetingSurface;
using CoreMethods = uniffi.meeting_flow_core.MeetingFlowCoreMethods;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// The "Zoom call · Start Meeting Flow?" card, top-right (macOS MeetingDetectedPrompt).
/// A non-activating tool window: it never takes focus from the call, and with stealth
/// on it is excluded from screen capture like every other Meeting Flow window.
///
/// Same design as macOS: platform tile with a live dot, one primary Start pill, a
/// notification-style close button on hover, and a hairline that drains over the
/// time the prompt stays up. The card drops in from the top edge and leaves the
/// same way, faster; with animations turned off in Windows it only fades.
/// </summary>
internal sealed class MeetingDetectedPromptWindow : Window
{
    private const int CardWidth = 420;
    private const int CardHeight = 74;
    private const int Inset = 10; // room for the close button that sits on the corner

    private static readonly Color Brand = Color.FromArgb(255, 0xFF, 0x55, 0x00);
    private static readonly Color Live = Color.FromArgb(255, 0x34, 0xC7, 0x59);
    private static readonly Color Paper = Color.FromArgb(245, 0xF7, 0xF7, 0xF7);
    private static readonly Color Ink = Color.FromArgb(255, 0x17, 0x17, 0x17);

    private readonly Grid _card;
    private readonly TranslateTransform _offset = new();
    private readonly ScaleTransform _scale = new() { CenterX = CardWidth / 2.0, CenterY = 0 };
    private readonly Button _close;

    private static bool AnimationsEnabled => new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;

    public MeetingDetectedPromptWindow(CoreDetectedMeeting meeting, Action onStart, Action onDismiss)
    {
        var title = $"{meeting.displayName} detected";

        // ── Platform tile + live dot ──
        var glyph = meeting.platform switch
        {
            CoreMeetingPlatform.MicrosoftTeams => "", // People
            CoreMeetingPlatform.Slack => "",          // Headphone
            _ => "",                                  // Video
        };
        var tile = new Grid { Width = 32, Height = 32, VerticalAlignment = VerticalAlignment.Center };
        tile.Children.Add(new Border { CornerRadius = new CornerRadius(9), Background = new SolidColorBrush(Brand) });
        tile.Children.Add(new FontIcon { Glyph = glyph, FontSize = 13, Foreground = new SolidColorBrush(Colors.White), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        tile.Children.Add(LiveDot());
        if (meeting.surface == CoreMeetingSurface.Browser)
        {
            tile.Children.Add(new Border
            {
                Width = 14, Height = 14, CornerRadius = new CornerRadius(7), Margin = new Thickness(0, -4, -4, 0),
                HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
                Background = new SolidColorBrush(Color.FromArgb(255, 0x29, 0x29, 0x29)),
                Child = new FontIcon { Glyph = "", FontSize = 8, Foreground = new SolidColorBrush(Color.FromArgb(200, 255, 255, 255)) },
            });
        }

        // ── Text ──
        var text = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(new TextBlock { Text = title, Foreground = new SolidColorBrush(Ink), FontSize = 13, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
        text.Children.Add(new TextBlock { Text = meeting.surface == CoreMeetingSurface.Browser ? "In your browser. Start Meeting Flow to follow along." : "Start Meeting Flow to follow along.", Foreground = new SolidColorBrush(Ink), FontSize = 12, Opacity = 0.62, TextTrimming = TextTrimming.CharacterEllipsis });

        // ── Start pill (press feedback comes from the button's own pressed state) ──
        var start = new Button
        {
            Content = "Start", FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, FontSize = 13,
            CornerRadius = new CornerRadius(14), Padding = new Thickness(16, 5, 16, 6), BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Brand), Foreground = new SolidColorBrush(Colors.White),
            VerticalAlignment = VerticalAlignment.Center,
        };
        start.Click += (_, _) => onStart();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(start, $"Start Meeting Flow for this {meeting.displayName} call");

        var row = new Grid { ColumnSpacing = 12, Padding = new Thickness(14, 0, 16, 0) };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(text, 1);
        Grid.SetColumn(start, 2);
        row.Children.Add(tile);
        row.Children.Add(text);
        row.Children.Add(start);

        // ── Countdown hairline: drains over the time the prompt stays up ──
        var visible = TimeSpan.FromMilliseconds(CoreMethods.DefaultMeetingPromptTiming().visibleMs);
        var drain = new ScaleTransform { ScaleX = 1 };
        var hairline = new Rectangle
        {
            Height = 2, RadiusX = 1, RadiusY = 1, Margin = new Thickness(16, 0, 16, 5),
            VerticalAlignment = VerticalAlignment.Bottom, Fill = new SolidColorBrush(Color.FromArgb(128, Brand.R, Brand.G, Brand.B)),
            RenderTransform = drain,
        };
        var drainAnimation = new DoubleAnimation { From = 1, To = 0, Duration = new Duration(visible) };
        Storyboard.SetTarget(drainAnimation, drain);
        Storyboard.SetTargetProperty(drainAnimation, "ScaleX");
        var drainStoryboard = new Storyboard();
        drainStoryboard.Children.Add(drainAnimation);

        // ── Card: flat charcoal with a lighter top edge (macOS overlay surface) ──
        _card = new Grid
        {
            Width = CardWidth, Height = CardHeight, CornerRadius = new CornerRadius(14),
            BorderThickness = new Thickness(1),
            BorderBrush = new LinearGradientBrush
            {
                StartPoint = new Windows.Foundation.Point(0, 0), EndPoint = new Windows.Foundation.Point(0, 1),
                GradientStops = { new GradientStop { Color = Color.FromArgb(128, 255, 255, 255), Offset = 0 }, new GradientStop { Color = Color.FromArgb(40, 0, 0, 0), Offset = 1 } },
            },
            Background = new SolidColorBrush(Paper),
            RenderTransform = new TransformGroup { Children = { _scale, _offset } },
            Opacity = 0,
        };
        _card.Children.Add(row);
        _card.Children.Add(hairline);

        // ── Close: notification-style, top-left, shown on hover ──
        _close = new Button
        {
            Width = 18, Height = 18, Padding = new Thickness(0), CornerRadius = new CornerRadius(9),
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
            Background = new SolidColorBrush(Colors.White),
            BorderBrush = new SolidColorBrush(Color.FromArgb(40, 0, 0, 0)), BorderThickness = new Thickness(1),
            Content = new FontIcon { Glyph = "", FontSize = 8, Foreground = new SolidColorBrush(Color.FromArgb(200, 255, 255, 255)) },
            Opacity = 0,
        };
        _close.Click += (_, _) => onDismiss();
        ToolTipService.SetToolTip(_close, "Not now");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_close, "Not now");

        var root = new Grid { Padding = new Thickness(Inset), RequestedTheme = ElementTheme.Light, Background = new SolidColorBrush(Colors.Transparent) };
        root.Children.Add(_card);
        root.Children.Add(_close);
        _close.Margin = new Thickness(Inset - 16, Inset - 16, 0, 0);
        root.PointerEntered += (_, _) => Fade(_close, 1, 150);
        root.PointerExited += (_, _) => Fade(_close, 0, 150);
        Content = root;
        UiZoom.Attach(this); // the 125% look on low-density displays (UiZoomPolicy)

        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
            presenter.SetBorderAndTitleBar(false, false);
        }
        WindowHelper.MakeBorderlessPopup(this);
        WindowHelper.SetToolWindow(this);
        WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode);
        // Turning stealth on while the card is up hides it from capture at once.
        void OnPreferences(object? _, System.ComponentModel.PropertyChangedEventArgs e)
        {
            if (e.PropertyName is null or "" or nameof(AppPreferences.StealthMode))
                DispatcherQueue.TryEnqueue(() => WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode));
        }
        AppPreferences.Shared.PropertyChanged += OnPreferences;
        Closed += (_, _) => AppPreferences.Shared.PropertyChanged -= OnPreferences;
        SystemBackdrop = null;

        var area = DisplayArea.Primary.WorkArea;
        var scale = WindowHelper.GetRasterizationScale(this);
        int width = (int)((CardWidth + Inset * 2) * scale), height = (int)((CardHeight + Inset * 2) * scale);
        AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + area.Width - width - (int)(14 * scale), area.Y + (int)(10 * scale), width, height));

        root.Loaded += (_, _) =>
        {
            Enter();
            drainStoryboard.Begin();
        };
    }

    private static Ellipse PulseRing() => new()
    {
        Width = 10, Height = 10, Fill = new SolidColorBrush(Color.FromArgb(128, Live.R, Live.G, Live.B)),
        RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5), RenderTransform = new ScaleTransform(),
    };

    /// <summary>"The call is live": a green dot with a soft 1.6s ring (static when animations are off).</summary>
    private static Grid LiveDot()
    {
        var dot = new Grid { Width = 10, Height = 10, Margin = new Thickness(0, 0, -3, -3), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom };
        if (AnimationsEnabled)
        {
            var ring = PulseRing();
            dot.Children.Add(ring);
            var storyboard = new Storyboard { RepeatBehavior = RepeatBehavior.Forever };
            var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
            foreach (var property in new[] { "ScaleX", "ScaleY" })
            {
                var grow = new DoubleAnimation { From = 1, To = 2.2, Duration = TimeSpan.FromSeconds(1.6), EasingFunction = ease };
                Storyboard.SetTarget(grow, ring.RenderTransform);
                Storyboard.SetTargetProperty(grow, property);
                storyboard.Children.Add(grow);
            }
            var fade = new DoubleAnimation { From = 0.8, To = 0, Duration = TimeSpan.FromSeconds(1.6), EasingFunction = ease };
            Storyboard.SetTarget(fade, ring);
            Storyboard.SetTargetProperty(fade, "Opacity");
            storyboard.Children.Add(fade);
            ring.Loaded += (_, _) => storyboard.Begin();
        }
        dot.Children.Add(new Ellipse { Fill = new SolidColorBrush(Live), Stroke = new SolidColorBrush(Paper), StrokeThickness = 1.5 });
        return dot;
    }

    /// <summary>Drops in from the top edge (−10px, 0.96 scale) with the overlay's ease-out; fade only without animations.</summary>
    private void Enter()
    {
        var motion = AnimationsEnabled;
        _offset.Y = motion ? -10 : 0;
        _scale.ScaleX = _scale.ScaleY = motion ? 0.96 : 1;
        var ease = new ExponentialEase { EasingMode = EasingMode.EaseOut, Exponent = 6 };
        var storyboard = new Storyboard();
        Add(storyboard, _card, "Opacity", 1, 280, ease);
        if (motion)
        {
            Add(storyboard, _offset, "Y", 0, 380, ease);
            Add(storyboard, _scale, "ScaleX", 1, 380, ease);
            Add(storyboard, _scale, "ScaleY", 1, 380, ease);
        }
        storyboard.Begin();
    }

    /// <summary>Leaves along the entry path, faster, then closes the window.</summary>
    private void Exit()
    {
        var motion = AnimationsEnabled;
        var ease = new ExponentialEase { EasingMode = EasingMode.EaseOut, Exponent = 6 };
        var storyboard = new Storyboard();
        Add(storyboard, _card, "Opacity", 0, 150, ease);
        Add(storyboard, _close, "Opacity", 0, 120, ease);
        if (motion)
        {
            Add(storyboard, _offset, "Y", -10, 150, ease);
            Add(storyboard, _scale, "ScaleX", 0.96, 150, ease);
            Add(storyboard, _scale, "ScaleY", 0.96, 150, ease);
        }
        storyboard.Completed += (_, _) => Close();
        storyboard.Begin();
    }

    private static void Add(Storyboard storyboard, DependencyObject target, string property, double to, int ms, EasingFunctionBase ease)
    {
        var animation = new DoubleAnimation { To = to, Duration = TimeSpan.FromMilliseconds(ms), EasingFunction = ease, EnableDependentAnimation = false };
        Storyboard.SetTarget(animation, target);
        Storyboard.SetTargetProperty(animation, property);
        storyboard.Children.Add(animation);
    }

    private static void Fade(UIElement element, double to, int ms)
    {
        var storyboard = new Storyboard();
        Add(storyboard, element, "Opacity", to, ms, new ExponentialEase { EasingMode = EasingMode.EaseOut, Exponent = 6 });
        storyboard.Begin();
    }

    private static MeetingDetectedPromptWindow? _current;

    public static void Show(CoreDetectedMeeting meeting, Action onStart, Action onDismiss)
    {
        _current?.Close();
        _current = new MeetingDetectedPromptWindow(meeting, onStart, onDismiss);
        _current.AppWindow.Show(activateWindow: false);
        WindowHelper.SetTopmost(_current, true);
    }

    public static void Dismiss()
    {
        var window = _current;
        _current = null;
        window?.Exit();
    }
}
