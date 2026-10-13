using System.Xml.Linq;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class OnboardingFlowTests
{
    [Fact]
    public void MissingPermissionsCanBeDeferred()
    {
        var state = new OnboardingState();
        Assert.Equal(OnboardingStep.Permissions, state.Step);
        Assert.Equal("Continue anyway", state.PrimaryLabel);
        Assert.True(state.Advance());
        Assert.Equal(OnboardingStep.Account, state.Step);
    }
    [Fact]
    public void PermissionRequestCannotBeNavigatedAwayFrom()
    {
        var state = new OnboardingState { CheckingMicrophone = true };
        Assert.False(state.Advance());
        Assert.Equal(OnboardingStep.Permissions, state.Step);
    }
    [Fact]
    public void AuthenticationCallbackOnlyAdvancesTheAccountStep()
    {
        var state = new OnboardingState();
        Assert.False(state.AdvancePastAccount(true));
        state.Advance();
        Assert.False(state.AdvancePastAccount(false));
        Assert.True(state.AdvancePastAccount(true));
        Assert.Equal(OnboardingStep.Personalize, state.Step);
        Assert.False(state.AdvancePastAccount(true));
        Assert.Equal(OnboardingStep.Personalize, state.Step);
    }
    [Fact]
    public void PersonalizationRequiresRoleAndExperience()
    {
        var state = Personalize();
        Assert.False(state.Advance());
        state.Role = "Software Engineer";
        Assert.False(state.Advance());
        state.Experience = "3-5 years";
        Assert.True(state.Advance());
        Assert.Equal(OnboardingStep.Hotkey, state.Step);
    }
    [Fact]
    public void CustomRoleMustContainNonWhitespaceText()
    {
        var state = Personalize();
        state.Role = "Other"; state.Experience = "8-12 years"; state.CustomRole = "  ";
        Assert.False(state.Advance());
        state.CustomRole = "Researcher";
        Assert.True(state.Advance());
    }
    [Fact]
    public void BackPreservesPersonalizationAndDoneCannotAdvance()
    {
        var state = Personalize(); state.Role = "Product Manager"; state.Experience = "5-8 years";
        state.Advance(); state.Back();
        Assert.Equal("Product Manager", state.Role);
        Assert.Equal("5-8 years", state.Experience);
        state.Advance(); state.Advance(); state.Advance();
        Assert.Equal(OnboardingStep.Done, state.Step);
        Assert.False(state.Advance()); Assert.False(state.Back());
    }
    [Theory]
    [InlineData("Dark.xaml")]
    [InlineData("Light.xaml")]
    public void ScreenInsightResourcesExistInBothThemes(string theme)
    {
        var x = XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml");
        var keys = XDocument.Load(Path.Combine(AppContext.BaseDirectory, theme)).Descendants()
            .Select(e => e.Attribute(x + "Key")?.Value).Where(v => v is not null).ToHashSet();
        var references = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "CodePanelView.xaml")).Descendants()
            .Attributes().Select(a => a.Value).Where(v => v.StartsWith("{ThemeResource "))
            .Select(v => v[15..^1]);
        foreach (var key in references) Assert.Contains(key, keys);
    }
    private static OnboardingState Personalize()
    {
        var state = new OnboardingState(); state.Advance(); state.Advance(); return state;
    }
}
