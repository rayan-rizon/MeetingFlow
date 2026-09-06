using System.Runtime.InteropServices;
using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class LiveAnswerCoachingParityTests
{
    static LiveAnswerCoachingParityTests()
    {
        // Optional macOS/Linux core path for portable contract tests. Windows
        // uses the freshly built DLL copied beside the test assembly.
        var library = Environment.GetEnvironmentVariable("MEETING_FLOW_CORE_LIBRARY");
        if (!string.IsNullOrWhiteSpace(library))
            NativeLibrary.SetDllImportResolver(typeof(MeetingFlowCoreMethods).Assembly,
                (name, _, _) => name == "meeting_flow_core" ? NativeLibrary.Load(library) : IntPtr.Zero);
    }

    [Fact]
    public void CoachingCrossesTheGeneratedFfiBoundary()
    {
        var cue = MeetingFlowCoreMethods.LiveAnswerCoaching("Design a notification system", QuestionCategory.SystemDesign, "");
        Assert.Equal("STATE ASSUMPTION", cue.clarificationLabel);
        Assert.Equal("State scale before the design", cue.clarificationPrompt);
        Assert.Empty(cue.coverageItems);

        var answer = MeetingFlowCoreMethods.LiveAnswerCoaching("Tell me about a time", QuestionCategory.Behavioral,
            "At my company I built a service that reduced errors");
        Assert.Equal("ANSWER", answer.coverageLabel);
        Assert.Equal(3, answer.coverageItems.Count);
        Assert.All(answer.coverageItems, item => Assert.True(item.isCovered));
        Assert.Empty(answer.clarificationPrompt);
    }

    [Theory]
    [InlineData("base.en", "auto", "base")]
    [InlineData("base.en", "Spanish", "small")]
    [InlineData("tiny.en", "Bengali", "distil-large-v3")]
    [InlineData("small", "auto", "small")]
    public void LanguageSelectionUsesMacModelCompatibility(string selected, string language, string expected)
        => Assert.Equal(expected, MeetingFlowCoreMethods.CompatibleWhisperModel(selected, language));

    [Theory]
    [InlineData("local_privacy", false, false)]
    [InlineData("local_privacy", true, false)]
    [InlineData("smart_saver", false, false)]
    [InlineData("smart_saver", true, true)]
    [InlineData("cloud_quality", false, true)]
    [InlineData("invalid", false, false)]
    public void AudioUploadRequiresACloudLane(string mode, bool interviewer, bool expected)
        => Assert.Equal(expected, MeetingFlowCoreMethods.TranscriptionUsesCloud(mode, interviewer));

    [Fact]
    public void PinnedHallucinationIsRejectedButExplicitAutoPreservesTheLanguage()
    {
        Assert.Equal(TranscriptLanguageDecision.Reject,
            MeetingFlowCoreMethods.DecideTranscriptLanguage("en", "en", "谢谢大家", true, false));
        Assert.Equal(TranscriptLanguageDecision.Accept,
            MeetingFlowCoreMethods.DecideTranscriptLanguage("auto", "zh", "谢谢大家", true, false));
        Assert.Equal(TranscriptLanguageDecision.Translate,
            MeetingFlowCoreMethods.DecideTranscriptLanguage("en", "es", "hola mundo", false, false));
    }
}
