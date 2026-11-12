using System;
using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Color = Windows.UI.Color;

namespace MeetingFlow.WinUI.Views;

// "Hold the slider to preview" (macOS AppearancePreviewController / OverlayAppearanceDemo).
//
// While the opacity or text-size slider in Settings is held, Settings steps out of the way and the
// overlay shows a sample conversation on its real glass, at the live opacity and text size. The real
// overlay was used for this first, but outside a meeting it is an empty bar, so there was nothing to
// judge the opacity or the text size on. The demo covers the live content without touching it.
public sealed partial class OverlayWindow
{
    private const int AppearanceDemoHeight = 360;

    private Grid? _demoLayer;
    private TextBlock? _demoReadout;
    private Border? _demoSpeakerCard, _demoAnswerCard;
    private TextBlock? _demoSpeakerLine, _demoYouLine;
    private FormattedResponseText? _demoAnswer;
    private bool _appearanceDemoActive;
    private Visibility _demoContentVisibility, _demoReportVisibility;
    private (int Width, int Height) _demoRestoreSize;

    /// <summary>True while the sample is up. The shape of the window follows it, not the live content.</summary>
    internal bool IsShowingAppearanceDemo => _appearanceDemoActive;

    internal void BeginAppearanceDemo()
    {
        if (_appearanceDemoActive) { UpdateAppearanceDemo(); return; }
        _appearanceDemoActive = true;

        _demoRestoreSize = ((int)Math.Round(AppWindow.Size.Width / RasterizationScale), (int)Math.Round(AppWindow.Size.Height / RasterizationScale));
        _demoContentVisibility = OverlayContentBorder.Visibility;
        _demoReportVisibility = ReportPanel.Visibility;
        OverlayContentBorder.Visibility = Visibility.Collapsed;
        ReportPanel.Visibility = Visibility.Collapsed;

        if (_demoLayer is null)
        {
            _demoLayer = BuildAppearanceDemo();
            Grid.SetRow(_demoLayer, 2);
            OverlayContentGrid.Children.Add(_demoLayer);
        }
        _demoLayer.Visibility = Visibility.Visible;
        UpdateAppearanceDemo();

        // The standard overlay width, tall enough for two columns of cards.
        SetLogicalWindowSize(OverlayLayoutPolicy.PreferredWidth(AppPreferences.Shared.OverlayWidth), AppearanceDemoHeight);
        UpdateContainerShape(ExpandedRadius, showBorder: true);
    }

    internal void EndAppearanceDemo()
    {
        if (!_appearanceDemoActive) return;
        _appearanceDemoActive = false;
        if (_demoLayer is not null) _demoLayer.Visibility = Visibility.Collapsed;
        OverlayContentBorder.Visibility = _demoContentVisibility;
        ReportPanel.Visibility = _demoReportVisibility;
        SetLogicalWindowSize(_demoRestoreSize.Width, _demoRestoreSize.Height);
        UpdateContainerShape(CurrentCornerRadius, showBorder: ViewModel.IsExpanded);
    }

    /// <summary>
    /// Redraws the sample at the given values (the slider's own, since the preference can trail a
    /// frame behind the binding). The panel glass itself follows <see cref="AppPreferences"/>.
    /// </summary>
    internal void UpdateAppearanceDemo(double? opacity = null, double? fontSize = null)
    {
        if (!_appearanceDemoActive || _demoReadout is null) return;
        var o = Math.Clamp(opacity ?? AppPreferences.Shared.OverlayOpacity, 0.2, 1.0);
        var size = Math.Clamp(fontSize ?? AppPreferences.Shared.TranscriptFontSize, 10, 24);
        var isDark = ThemeManager.OverlayIsDark;

        _demoReadout.Text = $"{(int)Math.Round(o * 100)}% · {(int)size} pt";

        // The reading cards keep a floor that stays legible over a busy page; the slider mostly
        // changes the panel around them (macOS OverlaySurface.readingSurfaceAlpha).
        var alpha = OverlaySurface.ReadingSurfaceAlpha(o, isDark);
        var fill = isDark ? Color.FromArgb((byte)Math.Round(alpha * 255), 0, 0, 0) : Color.FromArgb((byte)Math.Round(alpha * 255), 255, 255, 255);
        _demoSpeakerCard!.Background = new SolidColorBrush(fill);
        _demoAnswerCard!.Background = new SolidColorBrush(fill);

        _demoSpeakerLine!.FontSize = size;
        _demoYouLine!.FontSize = size;
        _demoAnswer!.ResponseFontSize = size;
    }

    private Brush DemoInk(string key) =>
        RootGrid.Resources.TryGetValue(key, out var value) && value is Brush brush ? brush : new SolidColorBrush(Microsoft.UI.Colors.Gray);

    private Grid BuildAppearanceDemo()
    {
        var root = new Grid { Margin = new Thickness(12, 2, 12, 12), RowSpacing = 10, IsHitTestVisible = false, Visibility = Visibility.Collapsed };
        root.RowDefinitions.Add(new() { Height = GridLength.Auto });
        root.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });

        // "PREVIEW" and the live values.
        var header = new Grid { Margin = new Thickness(6, 0, 6, 0) };
        header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        var title = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        title.Children.Add(new AppIcon { Glyph = "ph:eye", FontSize = 12, Foreground = DemoInk("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
        title.Children.Add(new TextBlock
        {
            Text = "PREVIEW", FontSize = 11, FontWeight = FontWeights.Bold, CharacterSpacing = 60,
            Foreground = DemoInk("TextSecondary"), VerticalAlignment = VerticalAlignment.Center,
        });
        header.Children.Add(title);
        _demoReadout = new TextBlock
        {
            FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = DemoInk("TextSecondary"),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(_demoReadout, 1);
        header.Children.Add(_demoReadout);
        root.Children.Add(header);

        var body = new Grid { ColumnSpacing = 10 };
        body.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        body.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(body, 1);
        root.Children.Add(body);

        // Left: the conversation.
        var conversation = new StackPanel { Spacing = 10 };
        conversation.Children.Add(Bubble("Speaker", "Tell me about a time you met a tight deadline.",
            Color.FromArgb(255, 0x7D, 0xD3, 0xFC), trailing: false, out _demoSpeakerLine));
        conversation.Children.Add(Bubble("You", "Sure, let me think about that.",
            Color.FromArgb(255, 0x34, 0xD3, 0x99), trailing: true, out _demoYouLine));
        _demoSpeakerCard = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(12), Child = conversation };
        body.Children.Add(_demoSpeakerCard);

        // Right: the answer, with its key lines tinted as they are in a finished answer.
        var answer = new StackPanel { Spacing = 8 };
        answer.Children.Add(new TextBlock
        {
            Text = "AI ANSWER", FontSize = 10, FontWeight = FontWeights.Bold, CharacterSpacing = 80,
            Foreground = DemoInk("TextSecondary"),
        });
        _demoAnswer = new FormattedResponseText
        {
            MarkdownText = "The clearest one is a billing release we had three weeks to ship. I agreed the first version with stakeholders. For example, we moved reporting to a later release so payments could be tested properly.",
            HighlightsKeyLines = true,
        };
        answer.Children.Add(_demoAnswer);
        _demoAnswerCard = new Border { CornerRadius = new CornerRadius(12), Padding = new Thickness(14), Child = answer };
        Grid.SetColumn(_demoAnswerCard, 1);
        body.Children.Add(_demoAnswerCard);
        return root;
    }

    private StackPanel Bubble(string who, string text, Color color, bool trailing, out TextBlock line)
    {
        var align = trailing ? HorizontalAlignment.Right : HorizontalAlignment.Left;
        var stack = new StackPanel { Spacing = 4, HorizontalAlignment = HorizontalAlignment.Stretch };
        stack.Children.Add(new TextBlock { Text = who, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(color), HorizontalAlignment = align });
        line = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, Foreground = DemoInk("TextPrimary") };
        stack.Children.Add(new Border
        {
            CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 8, 12, 8), HorizontalAlignment = align,
            Background = new SolidColorBrush(Color.FromArgb(ThemeManager.OverlayIsDark ? (byte)41 : (byte)28, color.R, color.G, color.B)),
            Child = line,
        });
        return stack;
    }
}
