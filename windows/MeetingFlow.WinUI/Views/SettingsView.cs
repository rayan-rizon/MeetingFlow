using MeetingFlow.WinUI.Controls;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using WinColor = Windows.UI.Color;

namespace MeetingFlow.WinUI.Views;

public sealed class SettingsView : Grid
{
    public SettingsView(AppStateViewModel vm)
    {
        ArgumentNullException.ThrowIfNull(vm);

        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var header = new StackPanel { Spacing = 4, Margin = new Thickness(0, 0, 0, 12) };
        header.Children.Add(new TextBlock
        {
            Text = "Settings",
            Foreground = new SolidColorBrush(Colors.White),
            FontWeight = FontWeights.Bold,
            FontSize = 22
        });
        header.Children.Add(new TextBlock
        {
            Text = "Tune appearance, behavior, AI model, and privacy defaults.",
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });
        SetRow(header, 0);
        Children.Add(header);

        var contentStack = new StackPanel { Spacing = 12 };
        contentStack.Children.Add(BuildRuntimeStateCard(vm));
        contentStack.Children.Add(BuildAppearanceCard());
        contentStack.Children.Add(BuildBehaviorCard());
        contentStack.Children.Add(BuildAiCard(vm));
        contentStack.Children.Add(BuildPrivacyCard());

        var scroll = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Content = contentStack
        };

        SetRow(scroll, 1);
        Children.Add(scroll);
    }

    private static UIElement BuildRuntimeStateCard(AppStateViewModel vm)
    {
        var stack = new StackPanel { Spacing = 8 };
        stack.Children.Add(SectionTitle("Runtime State"));

        stack.Children.Add(new TextBlock
        {
            Text = "Active model: " + vm.ActiveModel,
            Foreground = new SolidColorBrush(Colors.White)
        });
        stack.Children.Add(new TextBlock
        {
            Text = "Question bank count: " + vm.QuestionBankCount,
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });
        stack.Children.Add(new TextBlock
        {
            Text = "Question bank loaded: " + (vm.LocalQuestionBankLoaded ? "Yes" : "No"),
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });
        stack.Children.Add(new TextBlock
        {
            Text = "Data source: " + vm.DataSourcePath,
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA)),
            TextWrapping = TextWrapping.Wrap
        });

        return GlassCard.Create(stack);
    }

    private static UIElement BuildAppearanceCard()
    {
        var stack = new StackPanel { Spacing = 10 };
        stack.Children.Add(SectionTitle("Appearance"));

        stack.Children.Add(new ToggleSwitch
        {
            Header = "Compact overlay mode",
            IsOn = false
        });

        stack.Children.Add(new ToggleSwitch
        {
            Header = "Always on top",
            IsOn = true
        });

        var accentRow = new StackPanel { Spacing = 4 };
        accentRow.Children.Add(new TextBlock
        {
            Text = "Accent intensity",
            Foreground = new SolidColorBrush(Colors.White)
        });
        accentRow.Children.Add(new Slider
        {
            Minimum = 0,
            Maximum = 100,
            Value = 62
        });
        stack.Children.Add(accentRow);

        return GlassCard.Create(stack);
    }

    private static UIElement BuildBehaviorCard()
    {
        var stack = new StackPanel { Spacing = 10 };
        stack.Children.Add(SectionTitle("Behavior"));

        stack.Children.Add(new ToggleSwitch
        {
            Header = "Auto-start capture when call is detected",
            IsOn = true
        });

        stack.Children.Add(new ToggleSwitch
        {
            Header = "Show follow-up hints",
            IsOn = true
        });

        var delayRow = new StackPanel { Spacing = 4 };
        delayRow.Children.Add(new TextBlock
        {
            Text = "Response reveal delay (ms)",
            Foreground = new SolidColorBrush(Colors.White)
        });
        delayRow.Children.Add(new Slider
        {
            Minimum = 0,
            Maximum = 2000,
            StepFrequency = 100,
            Value = 400
        });
        stack.Children.Add(delayRow);

        return GlassCard.Create(stack);
    }

    private static UIElement BuildAiCard(AppStateViewModel vm)
    {
        var stack = new StackPanel { Spacing = 10 };
        stack.Children.Add(SectionTitle("AI Model"));

        var modelPicker = new ComboBox
        {
            Header = "Active model",
            SelectedIndex = 0
        };
        modelPicker.Items.Add("Gemini 2.0 Flash");
        modelPicker.Items.Add("Gemini 1.5 Pro");
        modelPicker.Items.Add("Local fallback");
        stack.Children.Add(modelPicker);

        stack.Children.Add(new TextBlock
        {
            Text = "Latest prompt",
            Foreground = new SolidColorBrush(WinColor.FromArgb(0xCC, 0xD6, 0xE0, 0xEA))
        });

        stack.Children.Add(new TextBlock
        {
            Text = vm.LatestPrompt,
            TextWrapping = TextWrapping.Wrap,
            Foreground = new SolidColorBrush(Colors.White)
        });

        return GlassCard.Create(stack);
    }

    private static UIElement BuildPrivacyCard()
    {
        var stack = new StackPanel { Spacing = 10 };
        stack.Children.Add(SectionTitle("Privacy"));

        stack.Children.Add(new ToggleSwitch
        {
            Header = "Redact names before sending to cloud",
            IsOn = true
        });

        stack.Children.Add(new ToggleSwitch
        {
            Header = "Store transcripts locally only",
            IsOn = true
        });

        stack.Children.Add(new Button
        {
            Content = "Clear local cache",
            HorizontalAlignment = HorizontalAlignment.Left,
            Padding = new Thickness(12, 6, 12, 6)
        });

        return GlassCard.Create(stack);
    }

    private static TextBlock SectionTitle(string text)
    {
        return new TextBlock
        {
            Text = text,
            Foreground = new SolidColorBrush(Colors.White),
            FontSize = 18,
            FontWeight = FontWeights.SemiBold
        };
    }
}
