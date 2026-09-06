using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class SessionCaptureStoreTests
{
    [Fact]
    public void CapturesSurviveWithoutSpeechAndSolutionUpdatesTheSameEntry()
    {
        var store = new SessionCaptureStore();
        store.Begin();
        var capture = new ReportCapture(Guid.NewGuid(), DateTime.UtcNow, "A code problem", "Algorithm", "C#", "Find a path", true);
        store.Record(store.Generation, capture);
        store.Record(store.Generation, capture with { SolutionCode = "return path;" });
        var saved = store.Finish();
        Assert.Equal("return path;", Assert.Single(saved).SolutionCode);
        Assert.Empty(store.Finish());
    }

    [Fact]
    public void CompletionAfterStopCannotLeakIntoAnotherSession()
    {
        var store = new SessionCaptureStore();
        store.Begin();
        long oldSession = store.Generation;
        store.Finish();
        store.Begin();
        store.Record(oldSession, new ReportCapture(Guid.NewGuid(), DateTime.UtcNow, "Private slide", "Unknown", "", "", false));
        Assert.Empty(store.Finish());
    }
}
