using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Models;

/// <summary>
/// Hand-written example answers for the Tone / Length preview in Interview Setup
/// (macOS ResponseStyleSample). Real answers are written for each question; these
/// only show what the settings change. Keep the text identical to macOS.
/// </summary>
public static class ResponseStyleSample
{
    private enum Tone { Formal, Casual, Technical, Executive, Balanced }

    public const string InterviewQuestion = "Tell me about a time you met a tight deadline.";
    public const string MeetingQuestion = "Can you give us a quick update on the launch?";

    /// <summary>Concise 2 sentences, Detailed 3, Comprehensive 5.</summary>
    public static int SentenceCount(string? length) =>
        length is null ? 3
        : length.Contains("Concise", StringComparison.OrdinalIgnoreCase) ? 2
        : length.Contains("Comprehensive", StringComparison.OrdinalIgnoreCase) ? 5
        : 3;

    public static (string Question, string Answer) Make(string? tone, string? length, bool bullets, bool isInterview)
    {
        var parsed = ParseTone(tone);
        var sentences = (isInterview ? Interview(parsed) : Meeting(parsed)).Take(SentenceCount(length)).ToArray();
        var answer = bullets && sentences.Length > 1
            ? string.Join("\n", new[] { sentences[0] }.Concat(sentences.Skip(1).Select(sentence => "• " + sentence)))
            : string.Join(" ", sentences);
        return (isInterview ? InterviewQuestion : MeetingQuestion, answer);
    }

    private static Tone ParseTone(string? tone) => (tone ?? string.Empty) switch
    {
        var t when t.Contains("Formal", StringComparison.OrdinalIgnoreCase) => Tone.Formal,
        var t when t.Contains("Casual", StringComparison.OrdinalIgnoreCase) => Tone.Casual,
        var t when t.Contains("Technical", StringComparison.OrdinalIgnoreCase) => Tone.Technical,
        var t when t.Contains("Executive", StringComparison.OrdinalIgnoreCase) => Tone.Executive,
        _ => Tone.Balanced,
    };

    private static string[] Interview(Tone tone) => tone switch
    {
        Tone.Formal => [
            "I would point to the release of our billing system, which had to ship within three weeks.",
            "I first agreed with stakeholders on the features that were truly required for launch.",
            "For example, reporting was deferred so the payment flows could be finished and tested properly.",
            "When an integration issue appeared, I escalated it early rather than absorbing the delay.",
            "We delivered on schedule, and the deferred features followed two weeks later.",
        ],
        Tone.Casual => [
            "Sure, the one that comes to mind is a billing release we had three weeks to ship.",
            "First thing I did was sit down with the team and agree what really had to be in it.",
            "For example, we pushed reporting back so we could nail the payment flows.",
            "When an integration broke, I flagged it straight away instead of hoping it'd sort itself out.",
            "We shipped on time, and the nice-to-haves landed a couple of weeks later.",
        ],
        Tone.Technical => [
            "A billing service rewrite with a three-week deadline and a fixed cut-over date.",
            "I scoped it to the payment flows on the critical path and deferred the reporting endpoints.",
            "For example, we ran the old and new services side by side behind a feature flag to compare every charge.",
            "When the tax provider rate-limited us, I added request batching and a retry queue.",
            "We cut over on schedule with zero failed charges, then shipped the deferred endpoints.",
        ],
        Tone.Executive => [
            "The billing launch: three weeks, revenue on the line, no room to slip.",
            "I cut scope to what protected revenue and made the trade-offs explicit to leadership.",
            "For example, reporting moved to a second release so payments shipped fully tested.",
            "One vendor issue threatened the date; escalating early kept us on track.",
            "We launched on time with no lost revenue, and the deferred scope followed shortly after.",
        ],
        _ => [
            "One example is a billing release we had three weeks to ship.",
            "I started by agreeing with stakeholders on what had to be in the first version.",
            "For example, we moved reporting to a later release so payments could be tested properly.",
            "When an integration problem came up, I raised it early so we could adjust.",
            "We shipped on time, and the remaining features followed two weeks later.",
        ],
    };

    private static string[] Meeting(Tone tone) => tone switch
    {
        Tone.Formal => [
            "The launch remains on schedule for the fifteenth.",
            "Testing is complete for the core features, and the remaining defects are minor.",
            "The one open risk is the partner integration, which we are reviewing on Thursday.",
            "Should that review raise concerns, we would move the partner feature to a follow-up release.",
            "I will circulate a written status after Thursday's review.",
        ],
        Tone.Casual => [
            "Yep, we're still on track for the fifteenth.",
            "Testing's done on the main features, and what's left is small stuff.",
            "The one thing I'm watching is the partner integration; we look at it Thursday.",
            "If that's shaky, we'll just ship it in a follow-up.",
            "I'll send a quick note after Thursday so everyone's in the loop.",
        ],
        Tone.Technical => [
            "We're on track for the fifteenth; the release branch is cut.",
            "All core test suites pass, with three low-severity bugs left open.",
            "The risk is the partner API: their sandbox still returns intermittent timeouts.",
            "If it isn't stable by Thursday, we'll ship behind a feature flag and enable it later.",
            "I'll post the test report and the go/no-go decision after Thursday.",
        ],
        Tone.Executive => [
            "We're on track for the fifteenth.",
            "Core features are done; nothing left blocks the launch.",
            "One risk: the partner integration, which we decide on Thursday.",
            "Worst case, that feature ships a week later with no impact on the launch date.",
            "You'll get a one-line go/no-go after Thursday.",
        ],
        _ => [
            "We're on track for the fifteenth.",
            "Testing is done on the core features, and only minor bugs are left.",
            "The open risk is the partner integration, which we review on Thursday.",
            "If it isn't ready, we'll release it shortly after the launch.",
            "I'll share an update after Thursday's review.",
        ],
    };
}
