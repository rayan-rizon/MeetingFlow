using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class WhatsNewPolicyTests
{
    private static ReleaseNotes Notes(string v) => new(v, "t", "s", []);

    [Fact]
    public void FreshInstallRecordsWithoutShowing()
    {
        var d = WhatsNewPolicy.Decide(null, "1.1.0", [Notes("1.1.0")]);
        Assert.Null(d.Show);
        Assert.True(d.Record);
    }

    [Fact]
    public void ExistingInstallWithoutStoredVersionSeesNotes()
    {
        var d = WhatsNewPolicy.Decide(null, "1.1.0", [Notes("1.1.0")], existingInstall: true);
        Assert.Equal("1.1.0", d.Show?.Version);
        Assert.True(d.Record);
    }

    [Fact]
    public void UpdateShowsNotesForTheNewVersion()
    {
        var d = WhatsNewPolicy.Decide("1.0.0", "1.1.0", [Notes("1.0.0"), Notes("1.1.0")]);
        Assert.Equal("1.1.0", d.Show?.Version);
        Assert.True(d.Record);
    }

    [Fact]
    public void SameVersionAndDowngradeStaySilentAndKeepStoredVersion()
    {
        Assert.Null(WhatsNewPolicy.Decide("1.1.0", "1.1.0", [Notes("1.1.0")]).Show);
        var d = WhatsNewPolicy.Decide("1.2.0", "1.1.0", [Notes("1.1.0")]);
        Assert.Null(d.Show);
        Assert.False(d.Record);
    }

    [Fact]
    public void VersionsCompareNumericallyAndMissingNotesStaySilent()
    {
        Assert.NotNull(WhatsNewPolicy.Decide("1.9.0", "1.10.0", [Notes("1.10.0")]).Show);
        var d = WhatsNewPolicy.Decide("1.0.0", "1.1.0", []);
        Assert.Null(d.Show);
        Assert.True(d.Record);
    }

    [Fact]
    public void ParsesTheSharedReleaseNotesFile()
    {
        string path = Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..",
            "Sources", "MeetingFlow", "Resources", "ReleaseNotes.json");
        var notes = ReleaseNotes.Parse(File.ReadAllText(path));
        Assert.NotEmpty(notes);
        Assert.All(notes, n => Assert.NotEmpty(n.Changes));
        Assert.Equal("New", notes[0].Changes[0].Label);
        Assert.Contains("Windows", notes[0].WindowsTitle, StringComparison.Ordinal);
        Assert.DoesNotContain("Mac", notes[0].WindowsTitle, StringComparison.OrdinalIgnoreCase);
        Assert.Empty(ReleaseNotes.Parse("not json"));
    }
}
