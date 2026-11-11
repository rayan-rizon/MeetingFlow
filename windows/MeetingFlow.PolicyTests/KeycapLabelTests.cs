using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

// The bar draws a shortcut as two keys, modifiers then key (macOS draws one rounded cap per shortcut; Windows
// names are longer, so two short caps read better than one long "Ctrl+Alt+G").
public sealed class KeycapLabelTests
{
    [Theory]
    [InlineData("Ctrl+Alt+G", "Ctrl+Alt", "G")]
    [InlineData("Ctrl+Shift+Space", "Ctrl+Shift", "Space")]
    [InlineData("Ctrl+Alt+/", "Ctrl+Alt", "/")]
    [InlineData("Alt+Left", "Alt", "Left")]
    public void ModifiersAndKeyAreSeparated(string label, string modifiers, string key) =>
        Assert.Equal((modifiers, key), KeycapLabel.Split(label));

    [Theory]
    [InlineData("Esc")]
    [InlineData("Alt ←→")]
    public void ALoneKeyStaysOneCap(string label) =>
        Assert.Equal(("", label), KeycapLabel.Split(label));

    [Fact]
    public void APlusKeyIsTheKeyNotASeparator() =>
        Assert.Equal(("Ctrl", "+"), KeycapLabel.Split("Ctrl++"));

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("  ")]
    public void NothingToShowGivesNoCaps(string? label) =>
        Assert.Equal(("", ""), KeycapLabel.Split(label));
}
