using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class LightModeContrastTests
{
    [Fact]
    public void ActiveProfileTextUsesDarkInkInLightMode()
    {
        var lightActive = ProfileChoice.ResolveTextColor(active: true, isDark: false);
        var darkActive = ProfileChoice.ResolveTextColor(active: true, isDark: true);
        Assert.True(lightActive.R < 60 && lightActive.G < 60 && lightActive.B < 60);
        Assert.True(darkActive.R > 220 && darkActive.G > 220 && darkActive.B > 220);
    }

    [Fact]
    public void NeutralPlanCardsHaveVisibleBorderAndBrightSurfaceInLightMode()
    {
        var lightSurface = PlanCardModel.ResolveSurfaceColor(isCurrent: false, isRecommended: false, isDark: false);
        var lightBorder = PlanCardModel.ResolveNeutralBorderColor(isDark: false);
        var lightNeutralButtonInk = PlanCardModel.ResolveActionForegroundColor(canUpgrade: false, isCurrent: false, isDark: false);

        Assert.True(lightSurface.A >= 200 && lightSurface.R == 255 && lightSurface.G == 255 && lightSurface.B == 255);
        Assert.Equal(0, lightBorder.R);
        Assert.True(lightBorder.A >= 20);
        Assert.True(lightNeutralButtonInk.R < 60 && lightNeutralButtonInk.G < 60 && lightNeutralButtonInk.B < 60);
    }
}
