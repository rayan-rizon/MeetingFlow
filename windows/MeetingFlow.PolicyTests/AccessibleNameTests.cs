using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// Every interactive control must expose a name to assistive technology.
///
/// SwiftUI gives macOS this for free: a <c>Button("Sign in")</c> is announced
/// from its label, and icon-only controls carry an explicit
/// <c>.accessibilityLabel</c>. WinUI has no equivalent fallback — a
/// <c>Button</c> whose content is a <c>FontIcon</c> is announced as "button"
/// with no name, and a <c>ToggleSwitch</c> whose label sits in a sibling
/// <c>TextBlock</c> is announced as "off"/"on" with no subject. A tooltip is
/// not a name either: Narrator reads <c>AutomationProperties.Name</c>.
///
/// A control satisfies this when it has an explicit
/// <c>AutomationProperties.Name</c>, or its own text (<c>Content</c>,
/// <c>Header</c>, <c>PlaceholderText</c>) that WinUI promotes to the name.
/// </summary>
public sealed class AccessibleNameTests
{
    private static readonly XNamespace Xaml =
        XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml/presentation");

    private static readonly XNamespace X =
        XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml");

    private static readonly string[] InteractiveControls =
    [
        "Button", "HyperlinkButton", "ToggleButton", "ToggleSwitch", "ComboBox",
        "CheckBox", "RadioButton", "Slider", "TextBox", "PasswordBox", "ListView",
        "GridView", "RepeatButton", "AutoSuggestBox", "NumberBox", "SplitButton",
        "DropDownButton", "CalendarDatePicker",
    ];

    public static IEnumerable<object[]> CheckedViews() =>
    [
        ["AuthWindow.xaml"],
        ["AuthFormView.xaml"],
        ["OverlayWindow.xaml"],
        ["SettingsWindow.xaml"],
        ["OnboardingWindow.xaml"],
        ["CodePanelView.xaml"],
        ["MeetingReportPanel.xaml"],
        ["TranscriptSearchBar.xaml"],
        ["StreamingResponseView.xaml"],
    ];

    [Theory]
    [MemberData(nameof(CheckedViews))]
    public void InteractiveControlsExposeAName(string fileName)
    {
        string path = Path.Combine(AppContext.BaseDirectory, fileName);
        Assert.True(File.Exists(path), $"{fileName} was not copied to the test output.");

        var unnamed = XDocument.Load(path).Descendants()
            .Where(element => element.Name.Namespace == Xaml)
            .Where(element => InteractiveControls.Contains(element.Name.LocalName))
            .Where(element =>
                element.Attribute("AutomationProperties.Name") is null &&
                element.Attribute("Content") is null &&
                element.Attribute("Header") is null &&
                element.Attribute("PlaceholderText") is null)
            .Select(element =>
                $"{element.Name.LocalName} x:Name={element.Attribute(X + "Name")?.Value ?? "<none>"}")
            .ToArray();

        Assert.True(
            unnamed.Length == 0,
            $"{fileName} has interactive controls with no accessible name:{Environment.NewLine}" +
            string.Join(Environment.NewLine, unnamed));
    }
}
