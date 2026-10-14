using MeetingFlow.WinUI.Models;
using Xunit;
namespace MeetingFlow.Tests;
public sealed class ResponseVariantsTests
{
    [Fact] public void CarouselWrapsBackToPrimaryAndRejectsEarlierQuestionResults()
    {
        var state = new ResponseVariants(); var first = Guid.NewGuid(); var next = Guid.NewGuid();
        state.Reset(first, "First answer"); Assert.True(state.Apply(first, ["Different angle", "Another angle"]));
        state.Cycle(); Assert.Equal("Different angle", state.Displayed);
        state.Cycle(); Assert.Equal("Another angle", state.Displayed);
        state.Cycle(); Assert.Equal("First answer", state.Displayed);
        state.Reset(next, "New question answer");
        Assert.False(state.Apply(first, ["Stale result"])); Assert.Empty(state.Alternatives);
        Assert.Equal("New question answer", state.Displayed);
    }
    [Fact] public void EmptyAndDuplicateVariantsCannotBecomeHistoryEntries()
    {
        var state = new ResponseVariants(); state.Reset(Guid.NewGuid(), "Primary", ["", "Primary", "Variant", "Variant", "Other", "Excess"]);
        Assert.Equal(new[] { "Variant", "Other" }, state.Alternatives);
    }
}
