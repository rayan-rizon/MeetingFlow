using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class OverlayBindingContractTests
{
    [Fact]
    public void RuntimeBooleanBindingsHaveExplicitVisibilityConverters()
    {
        // Window-root x:Bind was replaced with Binding. Its implicit bool to
        // Visibility conversion does not carry over to runtime bindings.
        var xaml = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        var visibility = xaml.Descendants().Attributes("Visibility")
            .Select(attribute => attribute.Value)
            .Where(value => value.StartsWith("{Binding ", StringComparison.Ordinal)).ToArray();
        Assert.NotEmpty(visibility);
        Assert.All(visibility, value => Assert.Contains("Converter=", value));
        XNamespace x = "http://schemas.microsoft.com/winfx/2006/xaml";
        Assert.Contains(xaml.Descendants(), element => element.Attribute(x + "Key")?.Value == "BoolToVisibilityConverter");
    }
}
