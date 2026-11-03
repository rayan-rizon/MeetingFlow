using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// UI copy and asset rules lifted from the macOS views. Layout is checked by eye;
/// these pin the decisions that are plain data.
/// </summary>
public sealed class MacUiParityTests : IClassFixture<WindowsAppRuntimeFixture>
{
    // SubscriptionView.planGridCard
    [Theory]
    [InlineData(false, true, false, "Get Started")]
    [InlineData(false, false, true, "Get Started")]
    [InlineData(true, true, false, "Upgrade")]
    [InlineData(true, false, true, "Downgrade")]
    [InlineData(true, false, false, "Change plan")]
    public void PlanActionLabel_MatchesMac(bool signedIn, bool canUpgrade, bool lowerTier, string expected) =>
        Assert.Equal(expected, PlanCardModel.ActionLabel(signedIn, canUpgrade, lowerTier));

    [Fact]
    public void CurrentPlan_NeverAlsoShowsBestValue()
    {
        var current = new PlanCardModel { Id = "unlimited", Name = "Premium", IsCurrent = true };
        var other = new PlanCardModel { Id = "unlimited", Name = "Premium", IsCurrent = false };
        var pro = new PlanCardModel { Id = "pro", Name = "Pro" };

        Assert.Equal(Visibility.Collapsed, current.ShowBestValue);
        Assert.Equal(Visibility.Visible, other.ShowBestValue);
        Assert.Equal(Visibility.Collapsed, pro.ShowBestValue);
    }

    // The .ico is rebuilt from the macOS AppIcon.png: every size Windows asks for
    // (taskbar 16–32, jump list 40/48, Alt-Tab and Explorer 96–256) must be present
    // so the shell never rescales a neighbouring entry.
    [Fact]
    public void AppIcon_CarriesEverySizeAsPng()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
        var bytes = File.ReadAllBytes(path);

        Assert.Equal(0, BitConverter.ToUInt16(bytes, 0));
        Assert.Equal(1, BitConverter.ToUInt16(bytes, 2));
        int count = BitConverter.ToUInt16(bytes, 4);

        var sizes = new List<int>();
        for (int i = 0; i < count; i++)
        {
            int entry = 6 + 16 * i;
            int size = bytes[entry] == 0 ? 256 : bytes[entry];
            int offset = (int)BitConverter.ToUInt32(bytes, entry + 12);
            Assert.Equal(0x89, bytes[offset]); // PNG signature
            sizes.Add(size);
        }

        foreach (var required in new[] { 16, 20, 24, 32, 40, 48, 64, 96, 128, 256 })
            Assert.Contains(required, sizes);
    }
}
