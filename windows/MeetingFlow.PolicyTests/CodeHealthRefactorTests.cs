using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class CodeHealthRefactorTests
{
    [Fact]
    public void AllLanguageNamesKeepTheirExistingCaseSensitiveCodes()
    {
        var names = new[] { "Spanish", "French", "German", "Japanese", "Chinese (Simplified)", "Hindi", "Portuguese", "Arabic", "Korean", "Italian", "Dutch", "Russian", "Turkish", "Polish", "Swedish", "Danish", "Norwegian", "Finnish", "Bengali" };
        var codes = new[] { "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko", "it", "nl", "ru", "tr", "pl", "sv", "da", "no", "fi", "bn" };
        Assert.Equal(codes, names.Select(OverlayLanguageCodes.ForName));
        foreach (var unknown in new string?[] { null, "", "English", "Auto-detect", "spanish", " Bengali", "unknown" })
            Assert.Equal("en", OverlayLanguageCodes.ForName(unknown));
    }

    [Theory]
    [InlineData(false, false, false, false)]
    [InlineData(false, false, true, true)]
    [InlineData(false, true, false, false)]
    [InlineData(false, true, true, false)]
    [InlineData(true, false, false, true)]
    [InlineData(true, false, true, true)]
    [InlineData(true, true, false, false)]
    [InlineData(true, true, true, true)]
    public void TranscriptFilterPreservesSearchAndPinnedTruthTable(bool pinned, bool onlyPinned, bool matches, bool expected)
    {
        var item = new TranscriptItem { Text = "Architecture", IsPinned = pinned };
        Assert.Equal(expected, TranscriptFilterPolicy.Includes(item, matches ? "ARCH" : "unmatched", onlyPinned));
    }

    [Fact]
    public void EmptySearchAndPinnedVisibilityPreserveNewestFirstOrder()
    {
        var items = new[] {
            new TranscriptItem { Text = "Old pinned", IsPinned = true },
            new TranscriptItem { Text = "Middle" },
            new TranscriptItem { Text = "New pinned", IsPinned = true },
        };
        foreach (var query in new string?[] { null, "", "  \t" })
        {
            Assert.Equal(new[] { "New pinned", "Middle", "Old pinned" }, items.Reverse().Where(i => TranscriptFilterPolicy.Includes(i, query, false)).Select(i => i.Text));
            Assert.Equal(new[] { "New pinned", "Old pinned" }, items.Reverse().Where(i => TranscriptFilterPolicy.Includes(i, query, true)).Select(i => i.Text));
        }
    }

    [Fact]
    public void TranscriptModelStillNotifiesOnlyWhenTextOrPinChanges()
    {
        var item = new TranscriptItem();
        var events = new List<string?>();
        item.PropertyChanged += (_, change) => events.Add(change.PropertyName);
        item.Text = "Corrected";
        item.Text = "Corrected";
        item.IsPinned = true;
        item.IsPinned = true;
        item.SpeakerName = "Alex";
        // DisplayText is what the bubble shows (Text plus any live continuation).
        Assert.Equal(new[] { "Text", "DisplayText", "IsPinned", "SpeakerDisplayName" }, events);
        Assert.Equal("Alex", item.SpeakerDisplayName);
    }
}
