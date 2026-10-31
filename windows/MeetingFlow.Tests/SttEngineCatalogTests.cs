using System.Globalization;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// What Settings says about each transcription engine: what it is for, how fast, how accurate,
/// where the audio goes and what a meeting minute costs. The rates come from <see cref="AppConfig"/>,
/// the same numbers the relay leases, so the screen cannot quote a price the bill does not charge.
/// </summary>
public sealed class SttEngineCatalogTests
{
    public SttEngineCatalogTests()
    {
        CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
    }

    [Theory]
    [InlineData("soniox", "Lowest cloud cost")]
    [InlineData("nova_3", "Highest accuracy")]
    [InlineData("deepgram_flux", "Fastest captions")]
    [InlineData("whisper", "Most private")]
    [InlineData("anything-else", "Most private")]
    public void EachEngineHasOneLineSayingWhatItIsFor(string engine, string expected) =>
        Assert.Equal(expected, SttEngineCatalog.Strength(engine));

    [Theory]
    [InlineData("nova_3", "98%", "300 ms")]
    [InlineData("deepgram_flux", "98%", "260 ms")]
    [InlineData("soniox", "97%", "750 ms")]
    [InlineData("whisper", "94%", "120 ms (local)")]
    public void AccuracyAndLatencyAreStatedPerEngine(string engine, string accuracy, string latency)
    {
        Assert.Equal(accuracy, SttEngineCatalog.Accuracy(engine));
        Assert.Equal(latency, SttEngineCatalog.Latency(engine));
    }

    [Fact]
    public void OnlyTheLocalEngineKeepsAudioOnThePc()
    {
        Assert.Equal("On this PC", SttEngineCatalog.AudioLocation("whisper"));
        Assert.Equal("Cloud processing", SttEngineCatalog.AudioLocation("soniox"));
        Assert.Equal("Cloud processing", SttEngineCatalog.AudioLocation("nova_3"));
    }

    [Fact]
    public void EveryEngineHasADescriptionAndTheyDiffer()
    {
        var all = new[] { "soniox", "nova_3", "deepgram_flux", "whisper" }.Select(SttEngineCatalog.Description).ToList();
        Assert.All(all, text => Assert.False(string.IsNullOrWhiteSpace(text)));
        Assert.Equal(all.Count, all.Distinct().Count());
    }

    [Fact]
    public void SmartSaverIsPricedAsOneSonioxLane()
    {
        Assert.Equal(AppConfig.CreditCostSonioxPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("soniox", "en"));
        Assert.Equal(AppConfig.CreditCostFluxMultilingualPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("deepgram_flux", "bn"));
        Assert.Equal(AppConfig.CreditCostFluxPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("deepgram_flux", "en"));
        Assert.Null(SttEngineCatalog.CreditsPerLaneMinute("whisper", "en"));
        Assert.Equal("2.4", SttEngineCatalog.SmartSaverPerMeetingMinute());
    }

    [Fact]
    public void NovaIsPricedByTheLanguageModeTheRelayLeases()
    {
        // `multi` at the multilingual rate, a pinned language at monolingual Nova-3.
        Assert.Equal(AppConfig.CreditCostNovaMultilingualStreamingPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("nova_3", "en"));
        Assert.Equal(AppConfig.CreditCostNovaStreamingPerLaneMinute, SttEngineCatalog.CreditsPerLaneMinute("nova_3", "bn"));
    }

    [Fact]
    public void ACloudEngineQuotesBothSidesOfTheMeetingAndOnDeviceIsFree()
    {
        Assert.Equal("≈4.8 credits/min · Lowest cloud cost", SttEngineCatalog.CostSummary("soniox", "en"));
        Assert.Equal("Free · Most private", SttEngineCatalog.CostSummary("whisper", "en"));
    }

    [Fact]
    public void CloudQualityQuotesThePickedCloudEngineOrSonioxWhichItSwitchesTo()
    {
        Assert.Equal("4.8", SttEngineCatalog.CloudQualityPerMeetingMinute("whisper", "en"));
        Assert.Equal("4.8", SttEngineCatalog.CloudQualityPerMeetingMinute("soniox", "en"));
        Assert.Equal($"{AppConfig.CreditCostNovaStreamingPerLaneMinute * 2:0.0}", SttEngineCatalog.CloudQualityPerMeetingMinute("nova_3", "bn"));
    }

    [Theory]
    [InlineData("tiny.en", "Lightweight · English (tiny.en)")]
    [InlineData("distil-small.en", "Lightweight · English (distil-small.en)")]
    [InlineData("base.en", "Balanced · English (base.en)")]
    [InlineData("base", "Balanced · Multilingual (base)")]
    [InlineData("small", "Higher detail · Multilingual (small)")]
    [InlineData("distil-large-v3", "Higher detail · Multilingual (distil-large-v3)")]
    public void AWhisperModelIsNamedByWhatTheChoiceMeansThenItsFileName(string model, string expected) =>
        Assert.Equal(expected, SttEngineCatalog.WhisperModelTitle(model));

    [Fact]
    public void NoModelHasNoTitle()
    {
        Assert.Equal(string.Empty, SttEngineCatalog.WhisperModelTitle(null));
        Assert.Equal(string.Empty, SttEngineCatalog.WhisperModelTitle(""));
    }
}
