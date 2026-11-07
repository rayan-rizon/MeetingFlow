using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class OverlaySearchUpdateTests
{
    [Fact]
    public void TranscriptSearchUpdatesWhileTypingWithoutLosingKeyboardFocus()
    {
        var document = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OverlayWindow.xaml"));
        XNamespace xaml = "http://schemas.microsoft.com/winfx/2006/xaml";
        var search = document.Descendants().Single(element => element.Attribute(xaml + "Name")?.Value == "SearchBox");
        // TextBox.Text otherwise waits for focus loss. macOS filters its bound
        // search text immediately; opening Windows search must behave the same.
        var binding = search.Attribute("Text")!.Value;
        Assert.Contains("SearchQuery", binding);
        Assert.Contains("Mode=TwoWay", binding);
        Assert.Contains("UpdateSourceTrigger=PropertyChanged", binding);
    }
}
