using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OverlayWindow
{

    /// <summary>
    /// Settings you change mid-meeting, one click from the composer (macOS QuickSettingsPanel).
    /// The overlay sits right behind the flyout, so opacity and text size preview live.
    /// </summary>
    /// <summary>
    /// The few settings worth changing mid-meeting (macOS QuickSettingsPanel): when to
    /// answer, which AI model answers, opacity and text size. Screen-sharing visibility is a
    /// Settings choice, not a mid-meeting one.
    /// </summary>
    private void QuickSettingsFlyout_Opening(object sender, object e)
    {
        // Mirrors macOS QuickSettingsPanel row for row: same sections, dividers, icons,
        // sizes and colours, so the two apps' popovers read as one design.
        var prefs = AppPreferences.Shared;
        var orange = Color.FromArgb(0xFF, 0xFF, 0x55, 0x00);
        var info = Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC);
        var panel = new StackPanel { Spacing = 10, Width = 280 };
        TextBlock Caption(string text) => new() { Text = text.ToUpperInvariant(), FontSize = 10, FontWeight = Microsoft.UI.Text.FontWeights.Bold, CharacterSpacing = 80, Opacity = 0.6 };
        TextBlock Label(string text) => new() { Text = text, FontSize = 13, VerticalAlignment = VerticalAlignment.Center };
        FontIcon RowIcon(string glyph) => new() { Glyph = glyph, FontSize = 12, Width = 18, Opacity = 0.6, VerticalAlignment = VerticalAlignment.Center };
        StackPanel Section(string title, params UIElement[] content)
        {
            var section = new StackPanel { Spacing = 6 };
            section.Children.Add(Caption(title));
            foreach (var item in content) section.Children.Add(item);
            return section;
        }
        Border Divider() => new() { Height = 1, Background = new SolidColorBrush(Color.FromArgb(0x26, 0x80, 0x80, 0x80)) };

        // When to answer: check-circle rows with a soft orange fill on the selected one.
        var modeRows = new StackPanel { Spacing = 0 };
        var rowParts = new System.Collections.Generic.List<(string Option, Border Fill, FontIcon Check, TextBlock Title)>();
        void ShowMode()
        {
            var current = ReplyModePolicy.Key(ReplyModePolicy.Parse(prefs.ReplyMode));
            foreach (var row in rowParts)
            {
                var on = row.Option == current;
                row.Fill.Background = new SolidColorBrush(on ? Color.FromArgb(0x17, 0xFF, 0x55, 0x00) : Colors.Transparent);
                row.Check.Glyph = on ? "" : "";
                if (on) row.Check.Foreground = new SolidColorBrush(orange);
                else row.Check.ClearValue(IconElement.ForegroundProperty);
                row.Check.Opacity = on ? 1 : 0.6;
                row.Title.FontWeight = on ? Microsoft.UI.Text.FontWeights.Medium : Microsoft.UI.Text.FontWeights.Normal;
            }
        }
        foreach (var option in ReplyModePolicy.Modes)
        {
            var key = ReplyModePolicy.Key(option);
            var check = new FontIcon { FontSize = 13, VerticalAlignment = VerticalAlignment.Center };
            var title = Label(ReplyModePolicy.Title(option));
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 9 };
            content.Children.Add(check);
            content.Children.Add(title);
            var fill = new Border { CornerRadius = new CornerRadius(7), Padding = new Thickness(8, 4, 8, 4), Child = content };
            var button = new Button
            {
                Content = fill, Padding = new Thickness(0), BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Colors.Transparent),
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            };
            ToolTipService.SetToolTip(button, ReplyModePolicy.Detail(option));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, ReplyModePolicy.Title(option));
            button.Click += (_, _) => { prefs.ReplyMode = key; ShowMode(); };
            rowParts.Add((key, fill, check, title));
            modeRows.Children.Add(button);
        }
        ShowMode();
        panel.Children.Add(Section("When to answer", modeRows));
        panel.Children.Add(Divider());

        // The same list, labels and plan locks as Settings › AI Intelligence.
        var sub = SubscriptionService.Shared;
        bool Selectable(string raw) => sub.CurrentPlan is null || sub.IsModelAllowed(raw);
        var modelBox = new MeetingFlow.WinUI.Controls.RoundedComboBox { HorizontalAlignment = HorizontalAlignment.Stretch, FontSize = 13 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(modelBox, "Answer model");
        var currentModel = sub.EffectiveModel(prefs.SelectedModel);
        foreach (var raw in AppConfig.SelectableAnswerModels)
        {
            var suffix = Selectable(raw) ? "" : AppConfig.IsPremiumAnswerModel(raw) ? " (Premium)" : " (Locked)";
            var item = new ComboBoxItem { Content = AppConfig.AnswerModelDisplayName(raw) + suffix, Tag = raw, IsEnabled = Selectable(raw) };
            modelBox.Items.Add(item);
            if (raw == currentModel) modelBox.SelectedItem = item;
        }
        modelBox.SelectionChanged += (_, _) =>
        {
            if (modelBox.SelectedItem is ComboBoxItem { Tag: string raw }) prefs.SelectedModel = sub.EffectiveModel(raw);
        };
        panel.Children.Add(Section("AI model", modelBox));
        panel.Children.Add(Divider());

        // Opacity: one row of icon, label, slider, value. The slider's ends speak for themselves.
        var opacityValue = new TextBlock { FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center, MinWidth = 34, TextAlignment = TextAlignment.Right };
        var opacityRow = new Grid { ColumnSpacing = 10 };
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        opacityRow.Children.Add(RowIcon(""));
        var opacityLabel = Label("Opacity"); Grid.SetColumn(opacityLabel, 1); opacityRow.Children.Add(opacityLabel);
        var opacity = new Slider { Minimum = 0.2, Maximum = 1.0, StepFrequency = 0.05, Value = Math.Clamp(prefs.OverlayOpacity, 0.2, 1.0), VerticalAlignment = VerticalAlignment.Center };
        ToolTipService.SetToolTip(opacity, "Lower is more see-through");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(opacity, "Overlay opacity");
        Grid.SetColumn(opacity, 2); opacityRow.Children.Add(opacity);
        Grid.SetColumn(opacityValue, 3); opacityRow.Children.Add(opacityValue);
        opacityValue.Text = $"{(int)Math.Round(opacity.Value * 100)}%";
        opacity.ValueChanged += (_, args) => { prefs.OverlayOpacity = args.NewValue; opacityValue.Text = $"{(int)Math.Round(args.NewValue * 100)}%"; };

        // Text size: icon, label, then round − / + steppers around the value.
        var size = new TextBlock { FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center, MinWidth = 38, TextAlignment = TextAlignment.Center };
        Button? minus = null, plus = null;
        void ShowSize()
        {
            size.Text = $"{(int)prefs.TranscriptFontSize} pt";
            if (minus is not null) { minus.IsEnabled = prefs.TranscriptFontSize > 10; minus.Opacity = minus.IsEnabled ? 1 : 0.4; }
            if (plus is not null) { plus.IsEnabled = prefs.TranscriptFontSize < 24; plus.Opacity = plus.IsEnabled ? 1 : 0.4; }
        }
        Button Step(string glyph, string name, double delta)
        {
            var button = new Button
            {
                Content = new FontIcon { Glyph = glyph, FontSize = 10 },
                Width = 22, Height = 22, MinWidth = 0, MinHeight = 0, Padding = new Thickness(0),
                CornerRadius = new CornerRadius(11), BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Color.FromArgb(0x14, 0x80, 0x80, 0x80)),
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
            button.Click += (_, _) => { prefs.TranscriptFontSize = Math.Clamp(prefs.TranscriptFontSize + delta, 10, 24); ShowSize(); };
            return button;
        }
        var sizeRow = new Grid { ColumnSpacing = 10 };
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.Children.Add(RowIcon(""));
        var sizeLabel = Label("Text size"); Grid.SetColumn(sizeLabel, 1); sizeRow.Children.Add(sizeLabel);
        minus = Step("", "Smaller text", -1); Grid.SetColumn(minus, 2); sizeRow.Children.Add(minus);
        Grid.SetColumn(size, 3); sizeRow.Children.Add(size);
        plus = Step("", "Larger text", 1); Grid.SetColumn(plus, 4); sizeRow.Children.Add(plus);
        ShowSize();
        // Overlay size (Compact 600, Standard 640, Wide 760) and Overlay appearance (Dark, Match system): three-way and
        // two-way pickers, one segment each, the chosen one tinted. The same two settings are in Settings › Appearance.
        Grid Segmented(string title, string automationName, string[] labels, Func<int> current, Action<int> choose)
        {
            var row = new Grid { ColumnSpacing = 8 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var caption = Label(title); row.Children.Add(caption);
            var segments = new Grid { ColumnSpacing = 3 };
            Grid.SetColumn(segments, 1);
            var fills = new List<Border>();
            void Show()
            {
                for (var i = 0; i < fills.Count; i++)
                {
                    var on = i == current();
                    fills[i].Background = new SolidColorBrush(on ? Color.FromArgb(0x2E, 0xFF, 0x55, 0x00) : Color.FromArgb(0x14, 0x80, 0x80, 0x80));
                    ((TextBlock)fills[i].Child).FontWeight = on ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Normal;
                }
            }
            for (var i = 0; i < labels.Length; i++)
            {
                var index = i;
                segments.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                var fill = new Border
                {
                    CornerRadius = new CornerRadius(7), Padding = new Thickness(6, 4, 6, 4),
                    Child = new TextBlock { Text = labels[i], FontSize = 12, HorizontalAlignment = HorizontalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis },
                };
                fills.Add(fill);
                var button = new Button
                {
                    Content = fill, Padding = new Thickness(0), MinWidth = 0, MinHeight = 0, BorderThickness = new Thickness(0),
                    Background = new SolidColorBrush(Colors.Transparent), HorizontalAlignment = HorizontalAlignment.Stretch,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, $"{automationName}: {labels[i]}");
                button.Click += (_, _) => { choose(index); Show(); };
                Grid.SetColumn(button, i);
                segments.Children.Add(button);
            }
            row.Children.Add(segments);
            Show();
            return row;
        }
        string[] sizeLabels = ["Compact", "Standard", "Wide"];
        string[] sizePresets = [OverlayLayoutPolicy.CompactPreset, OverlayLayoutPolicy.StandardPreset, OverlayLayoutPolicy.WidePreset];
        var widthRow = Segmented("Size", "Overlay size", sizeLabels,
            () => Array.IndexOf(sizePresets, SizePreset),
            index => prefs.OverlaySizePreset = sizePresets[index]);
        string[] appearanceLabels = ["Dark", "Match system"];
        var appearanceRow = Segmented("Look", "Overlay appearance", appearanceLabels,
            () => prefs.OverlayAppearance == OverlayReadability.SystemAppearance ? 1 : 0,
            index => prefs.OverlayAppearance = index == 1 ? OverlayReadability.SystemAppearance : OverlayReadability.DarkAppearance);
        panel.Children.Add(Section("Overlay", opacityRow, sizeRow, widthRow, appearanceRow));

        // Gear + link in the info blue, no divider above it (macOS parity).
        var linkContent = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        linkContent.Children.Add(new FontIcon { Glyph = "", FontSize = 12, Foreground = new SolidColorBrush(info) });
        linkContent.Children.Add(new TextBlock { Text = "All settings and shortcuts", FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.Medium, Foreground = new SolidColorBrush(info) });
        var all = new HyperlinkButton { Content = linkContent, Padding = new Thickness(0) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(all, "All settings and shortcuts");
        all.Click += (_, _) => _ = Windows.System.Launcher.LaunchUriAsync(new Uri("meetingflow://settings/appearance"));
        panel.Children.Add(all);

        QuickSettingsFlyout.Content = BuildQuickSettingsCard(panel);
    }

    private void BarSettingsFlyout_Opening(object sender, object e)
    {
        ViewModel.NotifyPopoverRowsChanged();
    }

    // macOS closes the profile popover as soon as a row (or Manage Profiles) is chosen.
    private void ProfileChoice_Click(object sender, RoutedEventArgs e) => ProfileChipButton.Flyout?.Hide();

    private void SettingsActionRow_Loaded(object sender, RoutedEventArgs e)
    {
        if (sender is not Button button) return;
        button.ApplyTemplate();
        if (Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(button, 0) is not FrameworkElement templateRoot)
            return;

        var duration = new Duration(AnimationHelper.ReducedMotion
            ? TimeSpan.Zero
            : TimeSpan.FromMilliseconds(100));
        foreach (var group in VisualStateManager.GetVisualStateGroups(templateRoot))
        {
            foreach (var transition in group.Transitions)
                transition.GeneratedDuration = duration;
        }
    }
    private Border BuildQuickSettingsCard(StackPanel panel)
    {
        var dark = ThemeManager.OverlayIsDark;
        var stroke = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(1, 1) };
        stroke.GradientStops.Add(new GradientStop { Color = dark ? Color.FromArgb(0x30, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0xD9, 0xFF, 0xFF, 0xFF), Offset = 0.0 });
        stroke.GradientStops.Add(new GradientStop { Color = dark ? Color.FromArgb(0x08, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x1A, 0x11, 0x18, 0x27), Offset = 1.0 });
        var popoverBg = RootGrid.Resources.TryGetValue("GlassPopoverBg", out var bgObj) && bgObj is Brush b
            ? b
            : new SolidColorBrush(dark ? Color.FromArgb(0xFB, 0x11, 0x13, 0x18) : Color.FromArgb(0xFA, 0xFC, 0xFC, 0xFE));
        var card = new Border
        {
            CornerRadius = new CornerRadius(16),
            Padding = new Thickness(14, 12, 14, 12),
            BorderThickness = new Thickness(1),
            Background = popoverBg,
            BorderBrush = stroke,
            Child = new ScrollViewer { Content = panel, MaxHeight = 640, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }
        };
        return card;
    }

}
