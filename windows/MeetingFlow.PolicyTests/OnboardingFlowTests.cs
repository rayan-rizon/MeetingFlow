using System.Xml.Linq;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// The five-screen setup flow. macOS parity: OnboardingFlowTests.swift, LaunchRoutingTests.swift.
/// </summary>
public sealed class OnboardingFlowTests
{
    [Fact]
    public void SetupIsFiveOrderedScreensStartingAtWelcome()
    {
        Assert.Equal(
            new[] { OnboardingStep.Welcome, OnboardingStep.UseCase, OnboardingStep.Access, OnboardingStep.Account, OnboardingStep.Ready },
            Enum.GetValues<OnboardingStep>());
        var state = new OnboardingState();
        Assert.Equal(OnboardingStep.Welcome, state.Step);
        Assert.False(state.Back());
        Assert.Equal("Get started", state.PrimaryLabel);
    }

    [Fact]
    public void OnlyTheUseCaseBlocksContinue()
    {
        var state = new OnboardingState();
        Assert.True(state.Advance());
        Assert.Equal(OnboardingStep.UseCase, state.Step);
        Assert.False(state.CanProceed);
        Assert.Equal("Pick one to continue", state.BlockedReason);
        Assert.False(state.Advance());
        state.UseCase = OnboardingUseCase.ClientCall;
        Assert.True(state.CanProceed);
        Assert.Null(state.BlockedReason);
        Assert.True(state.Advance());
        // Role, experience and language never block anything.
        Assert.Equal(OnboardingStep.Access, state.Step);
    }

    [Fact]
    public void PermissionRequestCannotBeNavigatedAwayFrom()
    {
        var state = AtAccess();
        state.CheckingMicrophone = true;
        Assert.False(state.Advance());
        Assert.Equal(OnboardingStep.Access, state.Step);
    }

    [Fact]
    public void AccessSaysWhatToDoNextAtEveryState()
    {
        var state = AtAccess();
        Assert.Equal("Allow microphone", state.PrimaryLabel);
        Assert.True(state.PrimaryIsPermissionAction);
        state.MicrophoneBlocked = true;
        Assert.Equal("Open Windows Settings", state.PrimaryLabel);
        state.MicrophoneBlocked = false; state.MicrophoneGranted = true;
        Assert.Equal("Continue", state.PrimaryLabel);
        Assert.False(state.PrimaryIsPermissionAction);
    }

    [Fact]
    public void MicrophoneAndAccountAreRequiredToAdvance()
    {
        var state = AtAccess();
        Assert.False(state.Advance());
        Assert.Equal(OnboardingStep.Access, state.Step);
        state.MicrophoneGranted = true;
        Assert.True(state.Advance());
        Assert.False(state.CanProceed);
        Assert.False(state.Advance());
        state.SignedIn = true;
        Assert.True(state.CanProceed);
        Assert.True(state.Advance());
        Assert.Equal(OnboardingStep.Ready, state.Step);
    }

    [Fact]
    public void AuthenticationCallbackOnlyAdvancesTheAccountStep()
    {
        var state = new OnboardingState();
        Assert.False(state.AdvancePastAccount(true));
        state.GoTo(OnboardingStep.Access);
        Assert.False(state.AdvancePastAccount(true));
        state.GoTo(OnboardingStep.Account);
        Assert.False(state.AdvancePastAccount(false));
        Assert.True(state.AdvancePastAccount(true));
        Assert.Equal(OnboardingStep.Ready, state.Step);
        Assert.False(state.AdvancePastAccount(true));
        Assert.Equal(OnboardingStep.Ready, state.Step);
    }

    [Fact]
    public void BackPreservesChoicesAndReadyCannotAdvance()
    {
        var state = AtAccess();
        state.Role = "Product Manager"; state.Experience = "5–8";
        Assert.True(state.Back());
        Assert.Equal(OnboardingUseCase.Interview, state.UseCase);
        Assert.Equal("Product Manager", state.Role);
        Assert.Equal("5–8", state.Experience);
        state.GoTo(OnboardingStep.Ready);
        Assert.False(state.Advance());
        Assert.Equal("Start first meeting", state.PrimaryLabel);
    }

    [Theory]
    [InlineData(null, false, OnboardingStep.Welcome)]
    [InlineData(99, false, OnboardingStep.Welcome)]
    [InlineData(-1, true, OnboardingStep.Welcome)]
    [InlineData(2, false, OnboardingStep.Access)]
    [InlineData(3, false, OnboardingStep.Account)]
    [InlineData(3, true, OnboardingStep.Ready)]
    public void ARelaunchedWizardResumesWhereItLeftOff(int? stored, bool signedIn, OnboardingStep expected) =>
        Assert.Equal(expected, OnboardingState.ResumeStep(stored, signedIn));

    [Fact]
    public void ASignedInMachineWithAccessStillNeedsSetupUntilAUseCaseIsChosen()
    {
        // A reinstall or restored session used to skip setup entirely, so the assistant answered
        // for the default profile forever.
        Assert.False(OnboardingState.IsReturningUser(signedIn: true, microphoneGranted: true, personalized: false));
        Assert.True(OnboardingState.IsReturningUser(signedIn: true, microphoneGranted: true, personalized: true));
        Assert.False(OnboardingState.IsReturningUser(signedIn: false, microphoneGranted: true, personalized: true));
        Assert.False(OnboardingState.IsReturningUser(signedIn: true, microphoneGranted: false, personalized: true));
    }

    [Fact]
    public void ClosingTheWizardOnlyCountsAsASkipOnceAUseCaseWasChosen()
    {
        Assert.False(OnboardingState.CloseCountsAsSkip(signedIn: true, personalized: false, microphoneGranted: true));
        Assert.True(OnboardingState.CloseCountsAsSkip(signedIn: true, personalized: true, microphoneGranted: true));
        Assert.False(OnboardingState.CloseCountsAsSkip(signedIn: true, personalized: true, microphoneGranted: false));
        Assert.False(OnboardingState.CloseCountsAsSkip(signedIn: false, personalized: true, microphoneGranted: true));
    }

    [Theory]
    [InlineData("Interview", true)]
    [InlineData("ClientCall", true)]
    [InlineData("", false)]
    [InlineData(null, false)]
    [InlineData("interview", false)]
    [InlineData("Karaoke", false)]
    [InlineData("42", false)]
    public void PersonalizedMeansAKnownUseCaseWasStored(string? stored, bool expected) =>
        Assert.Equal(expected, OnboardingState.IsPersonalized(stored));

    [Fact]
    public void EveryUseCaseWritesADistinctMeetingTypeAndHasASample()
    {
        var types = Enum.GetValues<OnboardingUseCase>().Select(OnboardingUseCases.MeetingType).ToList();
        Assert.Equal(types.Count, types.Distinct().Count());
        Assert.Equal("Interview", OnboardingUseCases.MeetingType(OnboardingUseCase.Interview));
        foreach (var useCase in Enum.GetValues<OnboardingUseCase>())
        {
            var sample = OnboardingUseCases.Sample(useCase);
            Assert.False(string.IsNullOrWhiteSpace(sample.Question));
            Assert.False(string.IsNullOrWhiteSpace(sample.Answer));
        }
        Assert.NotEqual(OnboardingUseCases.Sample(null).Question, OnboardingUseCases.Sample(OnboardingUseCase.Interview).Question);
    }

    [Theory]
    [InlineData("Ctrl+Alt+Space", new[] { "Ctrl", "Alt", "Space" })]
    [InlineData("Alt + Space", new[] { "Alt", "Space" })]
    [InlineData("F8", new[] { "F8" })]
    [InlineData("", new string[0])]
    public void ShortcutLabelSplitsIntoKeyCaps(string label, string[] expected) =>
        Assert.Equal(expected, OnboardingState.KeyCaps(label));

    [Fact]
    public void TheShortcutSignalReachesWhoeverIsListening()
    {
        var presses = 0;
        void Handler() => presses++;
        OnboardingSignals.ShortcutPressed += Handler;
        OnboardingSignals.RaiseShortcutPressed();
        OnboardingSignals.ShortcutPressed -= Handler;
        OnboardingSignals.RaiseShortcutPressed();
        Assert.Equal(1, presses);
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

    // ── The window itself ──

    private static readonly XNamespace Xaml = "http://schemas.microsoft.com/winfx/2006/xaml";

    [Fact]
    public void BothPalettesDefineEveryBrushTheWindowUses()
    {
        // The palette is app-level (Themes/OnboardingColors.xaml) so the stage controls can resolve it too.
        var root = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OnboardingColors.xaml"));
        var dictionaries = root.Descendants().Where(e => e.Name.LocalName == "ResourceDictionary" && e.Attribute(Xaml + "Key")?.Value is "Dark" or "Light").ToList();
        Assert.Equal(2, dictionaries.Count);
        var dark = BrushKeys(dictionaries.Single(d => d.Attribute(Xaml + "Key")!.Value == "Dark"));
        var light = BrushKeys(dictionaries.Single(d => d.Attribute(Xaml + "Key")!.Value == "Light"));
        Assert.Equal(dark.OrderBy(k => k), light.OrderBy(k => k));

        // Every palette brush the window references resolves in both palettes (or is the shared accent).
        var users = new[] { "OnboardingWindow.xaml", "OnboardingRefinedStage.xaml" }
            .Select(f => XDocument.Load(Path.Combine(AppContext.BaseDirectory, f)).Root!);
        var used = users.SelectMany(r => r.Descendants().Attributes()).Select(a => a.Value)
            .SelectMany(v => System.Text.RegularExpressions.Regex.Matches(v, @"\{ThemeResource (Ob\w+)\}").Select(m => m.Groups[1].Value))
            .Distinct().ToList();
        Assert.NotEmpty(used);
        foreach (var key in used) Assert.Contains(key, dark);
    }

    [Fact]
    public void ThePrimaryButtonIsOrangeOnEmberAndInkOnPaper()
    {
        var root = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "OnboardingColors.xaml"));
        string Primary(string theme) => root.Descendants()
            .Single(e => e.Attribute(Xaml + "Key")?.Value == theme)
            .Descendants().Single(e => e.Attribute(Xaml + "Key")?.Value == "ObPrimary").Attribute("Color")!.Value;
        Assert.Equal("#FFFF5500", Primary("Dark"));
        Assert.Equal("#FF111113", Primary("Light"));
    }

    [Fact]
    public void TheClipAndPosterShipWithTheWindowsBuild()
    {
        var project = File.ReadAllText(FindUp("MeetingFlow.WinUI/MeetingFlow.WinUI.csproj"));
        Assert.Contains(@"Resources\Media\onboarding-hero.mp4", project);
        Assert.Contains(@"Assets\Onboarding\onboarding-hero.mp4", project);
        Assert.Contains(@"Assets\Onboarding\onboarding-hero-poster.jpg", project);
        var clip = new FileInfo(FindUp("../Sources/MeetingFlow/Resources/Media/onboarding-hero.mp4"));
        Assert.True(clip.Exists, "the shared clip is missing");
        Assert.InRange(clip.Length, 100_000, 6_000_000);
    }

    [Fact]
    public void TheWindowHasAHeroPlayerAndAStagePerScreen()
    {
        var xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "OnboardingWindow.xaml"));
        foreach (var name in new[] { "WelcomePage", "UseCasePage", "AccessPage", "AccountPage", "ReadyPage", "WelcomeStage", "UseCaseStage", "AccessStage", "AccountStage", "ReadyStage", "HeroPlayer", "HeroPoster" })
            Assert.Contains($"x:Name=\"{name}\"", xaml);
    }

    private static HashSet<string> BrushKeys(XElement dictionary) =>
        dictionary.Elements().Select(e => e.Attribute(Xaml + "Key")?.Value).Where(k => k is not null && k.StartsWith("Ob")).Select(k => k!).ToHashSet();

    private static string FindUp(string relative)
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null)
        {
            var candidate = Path.Combine(dir.FullName, relative);
            if (File.Exists(candidate)) return Path.GetFullPath(candidate);
            dir = dir.Parent;
        }
        throw new FileNotFoundException(relative);
    }

    private static OnboardingState AtAccess()
    {
        var state = new OnboardingState();
        state.Advance();
        state.UseCase = OnboardingUseCase.Interview;
        state.Advance();
        return state;
    }
}
