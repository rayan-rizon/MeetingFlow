using System.Text.RegularExpressions;
using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// Every <c>GetTemplateChild("PART_…")</c> lookup must find a matching
/// <c>x:Name</c> in that control's Generic.xaml template.
///
/// This pairing is invisible to the compiler and silent at runtime: the lookup
/// simply returns null, the control keeps its default appearance, and nothing
/// is logged. <c>InstantText</c> shipped with the template part named
/// <c>PART_Text</c> while the code asked for <c>PART_TextBlock</c>, so every
/// live partial transcript rendered as an empty bubble — which read as the
/// transcript only appearing once the speaker had finished talking.
/// </summary>
public sealed class TemplatePartContractTests
{
    private static readonly XNamespace X =
        XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml");

    public static IEnumerable<object[]> TemplatedControls() =>
    [
        ["InstantText"],
        ["AudioLevelBars"],
    ];

    [Theory]
    [MemberData(nameof(TemplatedControls))]
    public void EveryRequestedTemplatePartExistsInGenericXaml(string controlName)
    {
        string source = Path.Combine(
            AppContext.BaseDirectory, "ControlSources", $"{controlName}.cs.txt");
        Assert.True(File.Exists(source), $"{controlName} source was not copied to the test output.");

        var requested = Regex
            .Matches(File.ReadAllText(source), @"GetTemplateChild\(""(?<part>[^""]+)""\)")
            .Select(match => match.Groups["part"].Value)
            .Distinct()
            .ToArray();
        Assert.NotEmpty(requested);

        var declared = TemplateNamesFor(controlName);
        var missing = requested.Where(part => !declared.Contains(part)).ToArray();

        Assert.True(
            missing.Length == 0,
            $"{controlName} asks for template part(s) {string.Join(", ", missing)} but its " +
            $"Generic.xaml template declares {string.Join(", ", declared)}. The lookup returns " +
            "null and the control silently renders nothing.");
    }

    private static HashSet<string> TemplateNamesFor(string controlName)
    {
        string themePath = Path.Combine(AppContext.BaseDirectory, "Generic.xaml");
        Assert.True(File.Exists(themePath), "Generic.xaml was not copied to the test output.");

        var style = XDocument.Load(themePath).Descendants()
            .Where(element => element.Name.LocalName == "Style")
            .FirstOrDefault(element =>
                (element.Attribute("TargetType")?.Value ?? string.Empty)
                    .EndsWith(controlName, StringComparison.Ordinal));
        Assert.True(style is not null, $"Generic.xaml has no Style for {controlName}.");

        return style!.Descendants()
            .Select(element => element.Attribute(X + "Name")?.Value)
            .Where(name => !string.IsNullOrEmpty(name))
            .Select(name => name!)
            .ToHashSet(StringComparer.Ordinal);
    }
}
