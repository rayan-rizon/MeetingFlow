using System;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What Settings says about each transcription engine: what it is for, how fast and accurate it
/// is, where the audio goes and what a meeting minute costs (macOS <c>TranscriptionEngine</c>).
/// Prices come from <see cref="AppConfig"/>, the numbers the relay leases, so the screen cannot
/// quote a rate the bill does not charge.
/// </summary>
internal static class SttEngineCatalog
{
    public static string Strength(string engine) => engine switch
    {
        "soniox" => "Lowest cloud cost",
        "assemblyai" => "Cleanest punctuation",
        "assemblyai_english" => "English, low cost",
        "nova_3" => "Highest accuracy",
        "deepgram_flux" => "Fastest captions",
        _ => "Most private",
    };

    public static string Accuracy(string engine) => engine switch
    {
        "nova_3" or "deepgram_flux" => "98%",
        "soniox" or "assemblyai" => "97%",
        "assemblyai_english" => "95%",
        _ => "94%",
    };

    public static string Latency(string engine) => engine switch
    {
        "nova_3" => "300 ms",
        "deepgram_flux" => "260 ms",
        "soniox" => "750 ms",
        "assemblyai" => "700 ms",
        "assemblyai_english" => "700 ms",
        _ => "120 ms (local)",
    };

    public static string AudioLocation(string engine) => engine == "whisper" ? "On this PC" : "Cloud processing";

    public static string Description(string engine) => engine switch
    {
        "nova_3" => "Fast cloud transcription through OpenRouter using Deepgram Nova-3.",
        "deepgram_flux" => "Streaming transcription with built-in end-of-turn detection for the fastest question-to-answer handoff.",
        "assemblyai" => "Live cloud transcription with punctuation and technical terms right in 18 languages. Uses credits and sends audio for processing.",
        "assemblyai_english" => "Live cloud transcription for English only, at a third of the Pro model's credit cost. Sends audio for processing.",
        "soniox" => "Live cloud transcription in 60+ languages at the lowest cloud credit cost, with estimated voice labels. Labels can split or merge people; use Name speaker to correct them during or after a meeting.",
        _ => "Local high-accuracy AI transcription. Runs entirely on your device.",
    };

    /// <summary>Buffered credits per meeting minute for one audio lane (macOS
    /// <c>TranscriptionEngine.creditsPerLaneMinute</c>); null for on-device engines.</summary>
    public static double? CreditsPerLaneMinute(string engine, string languageCode) => engine switch
    {
        "soniox" => AppConfig.CreditCostSonioxPerLaneMinute,
        "assemblyai" => AppConfig.CreditCostAssemblyAIPerLaneMinute,
        "assemblyai_english" => AppConfig.CreditCostAssemblyAIEnglishPerLaneMinute,
        "nova_3" => AppConfig.NovaMonolingualLanguages.Contains(languageCode)
            ? AppConfig.CreditCostNovaStreamingPerLaneMinute
            : AppConfig.CreditCostNovaMultilingualStreamingPerLaneMinute,
        "deepgram_flux" => languageCode == "en"
            ? AppConfig.CreditCostFluxPerLaneMinute
            : AppConfig.CreditCostFluxMultilingualPerLaneMinute,
        _ => null,
    };

    /// <summary>"≈4.8 credits/min · Lowest cloud cost": price per meeting minute (both sides
    /// stream in Cloud Quality), then what the engine is for (macOS <c>engineSummary</c>).</summary>
    public static string CostSummary(string engine, string languageCode) =>
        CreditsPerLaneMinute(engine, languageCode) is double perLane
            ? $"≈{perLane * 2:0.0} credits/min · {Strength(engine)}"
            : $"Free · {Strength(engine)}";

    /// <summary>Cloud Quality's price per meeting minute on the card: the picked cloud engine, or
    /// Soniox, which choosing the mode switches to.</summary>
    public static string CloudQualityPerMeetingMinute(string selectedEngine, string languageCode)
    {
        var perLane = CreditsPerLaneMinute(selectedEngine, languageCode)
            ?? CreditsPerLaneMinute("soniox", languageCode)!.Value;
        return $"{perLane * 2:0.0}";
    }

    /// <summary>Smart Saver streams only the other side, through Soniox; the microphone stays on
    /// this PC for free (see <see cref="SpeechLaneRouting"/>), so one lane is billed.</summary>
    public static string SmartSaverPerMeetingMinute() =>
        $"{CreditsPerLaneMinute(SpeechLaneRouting.Engine("smart_saver", "soniox", interviewer: true), "en"):0.0}";

    /// <summary>"Balanced · Multilingual (base)": what the choice means, model name last (macOS parity).</summary>
    public static string WhisperModelTitle(string? model)
    {
        if (string.IsNullOrEmpty(model)) return string.Empty;
        var speed = model switch
        {
            "tiny.en" or "distil-small.en" => "Lightweight",
            "base.en" or "base" => "Balanced",
            _ => "Higher detail",
        };
        var language = model.EndsWith(".en", StringComparison.Ordinal) ? "English" : "Multilingual";
        return $"{speed} · {language} ({model})";
    }
}
