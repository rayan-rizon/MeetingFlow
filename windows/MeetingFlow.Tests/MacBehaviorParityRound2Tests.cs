using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Text.Json;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// Second behavior-parity round: unattributed-microphone provenance, the screen
/// reading cache, memory-pressure relief and the streaming preview channel.
/// </summary>
public sealed class MacBehaviorParityRound2Tests
{
    // ── Microphone provenance (TranscriptSource) ───────────────────────────

    [Theory]
    [InlineData(SpeakerLabel.Interviewer, true, TranscriptSource.SystemAudio)]
    [InlineData(SpeakerLabel.Interviewer, false, TranscriptSource.SystemAudio)]
    [InlineData(SpeakerLabel.Candidate, true, TranscriptSource.Microphone)]
    [InlineData(SpeakerLabel.Candidate, false, TranscriptSource.MicrophoneOnly)]
    public void TranscriptSource_FollowsWhetherSpeakerCaptureIsRunning(
        SpeakerLabel sourceSpeaker, bool systemAudioRunning, TranscriptSource expected) =>
        Assert.Equal(expected, WindowsSpeechPipeline.ResolveTranscriptSource(sourceSpeaker, systemAudioRunning));

    [Fact]
    public void TranscriptSource_RoundTripsThroughSavedSessions_AndOldSessionsReadAsMicrophone()
    {
        var turn = new ConversationTurn { Speaker = "candidate", Text = "hello there", Source = TranscriptSource.MicrophoneOnly };
        string json = JsonSerializer.Serialize(turn);
        Assert.Contains("\"MicrophoneOnly\"", json);

        var restored = JsonSerializer.Deserialize<ConversationTurn>(json)!;
        Assert.Equal(TranscriptSource.MicrophoneOnly, restored.Source);
        Assert.True(restored.IsUnattributedMicrophone);

        // A session saved before provenance existed has no Source property.
        var legacy = JsonSerializer.Deserialize<ConversationTurn>("{\"Speaker\":\"candidate\",\"Text\":\"an older turn\"}")!;
        Assert.Equal(TranscriptSource.Microphone, legacy.Source);
        Assert.False(legacy.IsUnattributedMicrophone);
    }

    [Fact]
    public void UnattributedMicrophone_SitsOnTheSpeakerSide_WithItsOwnName()
    {
        var micOnly = new TranscriptItem { Speaker = SpeakerLabel.Candidate, IsMicrophoneOnly = true };
        Assert.True(micOnly.IsSpeaker);
        Assert.Equal("Microphone", micOnly.SpeakerDisplayName);

        var candidate = new TranscriptItem { Speaker = SpeakerLabel.Candidate };
        Assert.False(candidate.IsSpeaker);

        var interviewer = new TranscriptItem { Speaker = SpeakerLabel.Interviewer, IsMicrophoneOnly = true };
        Assert.True(interviewer.IsSpeaker);
        Assert.NotEqual("Microphone", interviewer.SpeakerDisplayName);
    }

    // ── CaptureSignature (perceptual hash) ─────────────────────────────────

    private static byte[] Grid(Func<int, int, byte> sample)
    {
        var grid = new byte[CaptureSignature.GridWidth * CaptureSignature.GridHeight];
        for (int y = 0; y < CaptureSignature.GridHeight; y++)
            for (int x = 0; x < CaptureSignature.GridWidth; x++)
                grid[y * CaptureSignature.GridWidth + x] = sample(x, y);
        return grid;
    }

    [Fact]
    public void Signature_HasOneBitPerAdjacentPair()
    {
        Assert.Equal(256, CaptureSignature.BitCount);

        var ascending = new CaptureSignature(Grid((x, _) => (byte)(x * 15)));
        var descending = new CaptureSignature(Grid((x, _) => (byte)((CaptureSignature.GridWidth - 1 - x) * 15)));

        // Every pair rises: no bit set. Every pair falls: all set.
        Assert.Equal(0, ascending.Words.Sum(w => System.Numerics.BitOperations.PopCount(w)));
        Assert.Equal(CaptureSignature.BitCount, descending.Words.Sum(w => System.Numerics.BitOperations.PopCount(w)));
        Assert.Equal(CaptureSignature.BitCount, ascending.DistanceTo(descending));
        Assert.False(ascending.Matches(descending));
    }

    [Fact]
    public void Signature_RejectsAGridOfTheWrongSize() =>
        Assert.Throws<ArgumentException>(() => new CaptureSignature(new byte[10]));

    [Fact]
    public void Signature_ThresholdIsTolerantOfRedrawNoiseOnly()
    {
        var baseGrid = Grid((x, y) => (byte)((x * 13 + y * 7) % 200));
        var noisy = (byte[])baseGrid.Clone();
        // Two near-equal neighbours flip: the redraw-noise case.
        noisy[3] = (byte)(noisy[4] + 1);
        var baseline = new CaptureSignature(baseGrid);

        Assert.True(baseline.Matches(new CaptureSignature(noisy)));
        Assert.Equal(4, CaptureSignature.MatchThreshold);
    }

    [Fact]
    public void Signature_MalformedCaptureYieldsNoSignatureRatherThanAWrongOne()
    {
        Assert.Null(CaptureSignature.FromBase64Jpeg("not base64 at all !!!"));
        Assert.Null(CaptureSignature.FromBase64Jpeg(Convert.ToBase64String("not an image"u8.ToArray())));
    }

    /// <summary>A document-like capture, JPEG-encoded the way the capture pipeline does (quality 60).</summary>
    private static string DocumentCapture(int[]? lineWidths = null, bool caret = false, bool extraLine = false)
    {
        lineWidths ??= [520, 470, 610, 380, 545, 300];
        // Same synthetic window as the macOS CaptureSignatureTests: dark page, pale
        // 15 px bars standing in for text lines at a 46 px pitch, optional caret.
        using var bitmap = new Bitmap(1280, 800);
        using (var g = Graphics.FromImage(bitmap))
        {
            g.Clear(Color.FromArgb(23, 23, 26));
            using var ink = new SolidBrush(Color.FromArgb(219, 222, 227));
            int top = 105;
            foreach (int width in lineWidths)
            {
                g.FillRectangle(ink, 90, top, width, 15);
                top += 46;
            }
            if (extraLine) g.FillRectangle(ink, 90, top, 430, 15);
            if (caret) g.FillRectangle(ink, 90 + lineWidths[0] + 3, 105, 2, 15);
        }

        var codec = ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid);
        using var parameters = new EncoderParameters(1);
        parameters.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 60L);
        using var stream = new MemoryStream();
        bitmap.Save(stream, codec, parameters);
        return Convert.ToBase64String(stream.ToArray());
    }

    private static CaptureSignature Sign(string base64) =>
        CaptureSignature.FromBase64Jpeg(base64) ?? throw new InvalidOperationException("could not fingerprint capture");

    [Fact]
    public void ABlinkingCaret_DoesNotLookLikeADifferentScreen()
    {
        var withCaret = Sign(DocumentCapture(caret: true));
        var without = Sign(DocumentCapture(caret: false));
        Assert.True(withCaret.DistanceTo(without) <= CaptureSignature.MatchThreshold,
            $"a caret blink must not cost a second vision request (distance {withCaret.DistanceTo(without)})");
    }

    [Fact]
    public void AnIdenticalCapture_FingerprintsIdentically() =>
        Assert.Equal(Sign(DocumentCapture()), Sign(DocumentCapture()));

    [Fact]
    public void AChangedDocument_IsNotServedFromCache()
    {
        var original = Sign(DocumentCapture());
        Assert.False(original.Matches(Sign(DocumentCapture([300, 610, 470, 545, 380, 520]))));
        Assert.False(original.Matches(Sign(DocumentCapture(extraLine: true))));
        Assert.True(original.DistanceTo(Sign(DocumentCapture([120, 90]))) > CaptureSignature.MatchThreshold * 3);
    }

    // ── CaptureReadingCache ────────────────────────────────────────────────

    private static CaptureSignature DistinctSignature(int seed) =>
        new(Grid((x, y) => (byte)(((x + seed) * 31 + (y * seed * 17)) % 251)));

    [Fact]
    public void ReadingCache_ServesARecentSimilarScreen_AndNothingElse()
    {
        var cache = new CaptureReadingCache<string>();
        var signature = DistinctSignature(1);
        var start = DateTime.UtcNow;
        cache.Store("Q3 review", signature, start);

        Assert.Equal("Q3 review", cache.Reading(signature, start.AddSeconds(5)));
        Assert.Equal("Q3 review", cache.Reading(signature, start.AddSeconds(CaptureReadingCache<string>.MaxAgeSeconds - 1)));
        Assert.Null(cache.Reading(signature, start.AddSeconds(CaptureReadingCache<string>.MaxAgeSeconds + 1)));
        Assert.Null(cache.Reading(DistinctSignature(2), start));
    }

    [Fact]
    public void ReadingCache_PrefersTheNewestReading_AndStaysBounded()
    {
        var cache = new CaptureReadingCache<string>();
        var signature = DistinctSignature(3);
        cache.Store("older", signature);
        cache.Store("newer", signature);
        Assert.Equal("newer", cache.Reading(signature));

        for (int i = 0; i <= CaptureReadingCache<string>.Limit + 4; i++)
            cache.Store($"reading {i}", DistinctSignature(10 + i));
        Assert.Equal(CaptureReadingCache<string>.Limit, cache.Count);

        cache.RemoveAll();
        Assert.Equal(0, cache.Count);
        Assert.Null(cache.Reading(signature));
    }

    [Fact]
    public void CodeAnalysisService_ClearsItsReadings()
    {
        CodeAnalysisService.Shared.ClearAnalysisCache();
        Assert.Equal(0, CodeAnalysisService.Shared.CachedReadingCount);
    }

    // ── Memory-pressure relief policy ──────────────────────────────────────

    [Fact]
    public void Warning_GivesUpOnlyWhatIsCheapToRebuild()
    {
        var actions = MemoryPressureResponder.ActionsFor(MemoryPressureLevel.Warning);
        Assert.Contains(MemoryPressureReliefAction.PausePrefetching, actions);
        Assert.Contains(MemoryPressureReliefAction.DropScreenReadingCache, actions);
        Assert.DoesNotContain(MemoryPressureReliefAction.DropSuggestionCaches, actions);
    }

    [Fact]
    public void Critical_AlsoDropsTheCachesThatCostMoneyToRefill()
    {
        var actions = MemoryPressureResponder.ActionsFor(MemoryPressureLevel.Critical);
        Assert.Contains(MemoryPressureReliefAction.PausePrefetching, actions);
        Assert.Contains(MemoryPressureReliefAction.DropScreenReadingCache, actions);
        Assert.Contains(MemoryPressureReliefAction.DropSuggestionCaches, actions);
    }

    [Fact]
    public void Normal_OnlyLiftsTheRestraint() =>
        Assert.Equal([MemoryPressureReliefAction.ResumePrefetching], MemoryPressureResponder.ActionsFor(MemoryPressureLevel.Normal));

    [Fact]
    public void ReliefIsAppliedOncePerLevel_NotOnEveryRepeatedWarning()
    {
        var responder = MemoryPressureResponder.Shared;
        Assert.True(responder.Handle(MemoryPressureLevel.Warning));
        Assert.False(responder.Handle(MemoryPressureLevel.Warning));
        Assert.True(responder.Handle(MemoryPressureLevel.Critical));
        Assert.True(responder.Handle(MemoryPressureLevel.Normal));
        Assert.False(responder.Handle(MemoryPressureLevel.Normal));
    }

    // ── Follow-up recovery in the prompt ───────────────────────────────────

    private static ConversationTurn Line(string speaker, string text) => new()
    {
        Speaker = speaker,
        Text = text,
        Category = "unknown",
        UtteranceIntent = speaker == "interviewer" ? "question" : "statement",
        Timestamp = DateTime.UtcNow,
    };

    [Fact]
    public void FollowUpRecovery_TellsTheModelHowToHandleAnInterruption()
    {
        var instruction = ConversationContextManager.FollowUpRecoveryInstruction(
        [
            Line("interviewer", "Tell me about the payment migration."),
            Line("candidate", "I led a progressive migration away from the legacy gateway."),
            Line("interviewer", "Let me stop you there—what was the measurable result?"),
        ]);

        Assert.NotNull(instruction);
        Assert.Contains("answer only the follow-up", instruction);
    }

    [Fact]
    public void FollowUpRecovery_AddsNothingForAFirstQuestion()
    {
        Assert.Null(ConversationContextManager.FollowUpRecoveryInstruction([]));
        Assert.Null(ConversationContextManager.FollowUpRecoveryInstruction(
            [Line("interviewer", "Tell me about the payment migration.")]));
    }

    [Fact]
    public void Prompt_CarriesTheRecoverySection_OnlyForAFollowUp_AndDoesNotDuplicateTheQuestion()
    {
        var context = ConversationContextManager.Shared;
        context.Clear();
        try
        {
            context.AddTurn(Line("interviewer", "Tell me about the payment migration."));
            context.AddTurn(Line("candidate", "I led a progressive migration away from the legacy gateway."));

            var first = context.BuildPrompt("Tell me about the payment migration.");
            Assert.DoesNotContain("FOLLOW-UP RECOVERY:", first);

            var interruption = Line("interviewer", "Let me stop you there—what was the measurable result?");
            context.AddTurn(interruption);
            // The response manager builds from a copy of the stored turn (new id).
            var copy = Line("interviewer", interruption.Text);

            var prompt = context.BuildPrompt(copy);
            Assert.Contains("\n\nFOLLOW-UP RECOVERY:\n", prompt);
            Assert.Contains("answer only the follow-up", prompt);
            Assert.EndsWith(ConversationContextManager.FollowUpRecoveryInstruction(context.History)!, prompt);
        }
        finally
        {
            context.Clear();
        }
    }

    [Fact]
    public void APromptNeedsNoPolicyToCarryTheResponseMode()
    {
        var context = ConversationContextManager.Shared;
        context.Clear();
        try
        {
            var prompt = context.BuildPrompt(Line("interviewer", "How does a hash map work?"));
            Assert.Contains("CURRENT RESPONSE MODE:", prompt);
            Assert.Contains("How does a hash map work?", prompt);
        }
        finally
        {
            context.Clear();
        }
    }

    // ── Stored/speculative answers (needsMoreResponseDepth) ────────────────

    [Fact]
    public void ACachedFragment_IsTooShallowForATurnThatNeedsARealAnswer()
    {
        var policy = AdaptiveResponsePolicy.Resolve(
            "Tell me about a time you led a team through a difficult migration and what you learned.",
            "Question",
            "Behavioral",
            new UserProfileModel());

        Assert.True(policy.Band >= AdaptiveResponseBand.Short);
        Assert.True(WindowsResponseManager.NeedsMoreResponseDepth("Sure.", policy));

        string fullAnswer = string.Join(' ', Enumerable.Repeat("I led the migration and we shipped it safely.", 12));
        Assert.False(WindowsResponseManager.NeedsMoreResponseDepth(fullAnswer, policy));
    }

    [Fact]
    public void SystemAudioStateChanges_AreBroadcastToStatusViews()
    {
        int raised = 0;
        void Handler() => raised++;
        EventBus.Shared.OnSystemAudioStateChanged += Handler;
        try { EventBus.Shared.PublishSystemAudioStateChanged(); }
        finally { EventBus.Shared.OnSystemAudioStateChanged -= Handler; }
        Assert.Equal(1, raised);
    }

    // ── Streaming preview channel ──────────────────────────────────────────

    [Fact]
    public void StreamText_IsDeliveredAsTheWholePreview_NotADelta()
    {
        var received = new List<string>();
        void Handler(string text) => received.Add(text);
        EventBus.Shared.OnResponseStreamText += Handler;
        try
        {
            EventBus.Shared.PublishResponseStreamText("I led the migration");
            EventBus.Shared.PublishResponseStreamText("I led the migration to Postgres");
        }
        finally
        {
            EventBus.Shared.OnResponseStreamText -= Handler;
        }

        Assert.Equal(["I led the migration", "I led the migration to Postgres"], received);
    }
}
