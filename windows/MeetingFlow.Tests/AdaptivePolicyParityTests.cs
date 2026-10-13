using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public sealed class AdaptivePolicyParityTests
{
    [Fact]
    public void Resolve_CheckIn_ReturnsMicroBand()
    {
        var profile = UserProfileModel.CreateDefault();
        profile.ResponseLength = "Detailed";

        var policy = AdaptiveResponsePolicy.Resolve(
            "Can you hear me?",
            "CheckIn",
            "Small Talk",
            profile);

        Assert.Equal(AdaptiveResponseBand.Micro, policy.Band);
        Assert.Equal(1, policy.MinSentences);
        // Shared-core micro budget is (1, 1, 4, 24) — the old C# copy's
        // (1, 2, 4, 24) was drift from macOS.
        Assert.Equal(1, policy.MaxSentences);
    }

    [Theory]
    [InlineData("Detailed", AdaptiveResponseBand.Standard)]
    [InlineData("Comprehensive", AdaptiveResponseBand.Expanded)]
    public void Resolve_SystemDesign_HonorsSelectedInterviewStyle(string length, AdaptiveResponseBand expected)
    {
        var profile = UserProfileModel.CreateDefault();
        profile.ResponseLength = length;

        var policy = AdaptiveResponsePolicy.Resolve(
            "How would you design an eventually consistent order service with idempotency and retry safety?",
            "Question",
            "System Design",
            profile);

        Assert.Equal(expected, policy.Band);
        Assert.True(policy.MaxSentences >= 3);
        Assert.True(policy.MaxOutputTokens >= 320);
    }

    [Fact]
    public void Resolve_ConciseTechnical_IsCappedAtShortOrStandard()
    {
        var profile = UserProfileModel.CreateDefault();
        profile.ResponseLength = "Concise";

        var policy = AdaptiveResponsePolicy.Resolve(
            "Walk me through how you would debug a production latency regression.",
            "Question",
            "Technical",
            profile);

        Assert.True(policy.Band is AdaptiveResponseBand.Short or AdaptiveResponseBand.Standard);
        Assert.True(policy.MaxOutputTokens <= 256);
    }

    [Fact]
    public void Resolve_StatementIntent_StaysBrief()
    {
        var profile = UserProfileModel.CreateDefault();
        profile.ResponseLength = "Comprehensive";

        var policy = AdaptiveResponsePolicy.Resolve(
            "We already deployed the cache warming fix and p95 dropped this morning.",
            "Statement",
            "Technical",
            profile);

        Assert.True(policy.Band is AdaptiveResponseBand.Micro or AdaptiveResponseBand.Short or AdaptiveResponseBand.Standard);
        Assert.True(policy.MaxSentences <= 4);
        Assert.Contains("Respond to the point", policy.SpeakabilityHint);
    }

    [Fact]
    public void Resolve_NonEnglishProfile_IncreasesTokenBudget()
    {
        var enProfile = UserProfileModel.CreateDefault();
        enProfile.ResponseLength = "Detailed";
        enProfile.InterviewLanguage = "en";

        var jaProfile = UserProfileModel.CreateDefault();
        jaProfile.ResponseLength = "Detailed";
        jaProfile.InterviewLanguage = "ja";

        var enPolicy = AdaptiveResponsePolicy.Resolve(
            "How would you improve observability in this system?",
            "Question",
            "Technical",
            enProfile);

        var jaPolicy = AdaptiveResponsePolicy.Resolve(
            "How would you improve observability in this system?",
            "Question",
            "Technical",
            jaProfile);

        Assert.True(jaPolicy.MaxOutputTokens >= enPolicy.MaxOutputTokens);
    }
}
