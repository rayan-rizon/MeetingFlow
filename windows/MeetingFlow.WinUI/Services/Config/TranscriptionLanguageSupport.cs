using System;
using System.Collections.Generic;

namespace MeetingFlow.WinUI.Services;

/// <summary>One line for Settings: whether the active model handles a language, and what to do if not.</summary>
public readonly record struct LanguageSupportNote(bool Supported, string Message);

/// <summary>
/// Which languages each transcription engine handles, from the providers'
/// documentation (checked 2026-10-14). macOS parity: <c>TranscriptionLanguageSupport</c>.
///
/// Deepgram's streaming models (Nova-3 <c>multi</c> and Flux multilingual) cover
/// ten languages; Soniox covers sixty, which includes every language Meeting Flow
/// lists. Picking a language an engine does not stream used to fall back to slower
/// transcription without saying so.
/// </summary>
public static class TranscriptionLanguageSupport
{
    public static readonly IReadOnlySet<string> DeepgramLiveLanguages = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        "en", "es", "fr", "de", "hi", "ru", "pt", "ja", "it", "nl",
    };

    private static readonly HashSet<string> NonLatin = new(StringComparer.OrdinalIgnoreCase)
    {
        "bn", "hi", "ar", "zh", "ja", "ko", "ru",
    };

    /// <summary>The stored display name ("Spanish", "Auto-detect") as a language code.</summary>
    public static string CodeForDisplayName(string? displayName)
    {
        if (string.IsNullOrWhiteSpace(displayName) ||
            string.Equals(displayName, "Auto-detect", StringComparison.OrdinalIgnoreCase)) return "auto";
        foreach (var code in new[] { "en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko", "it", "nl", "ru", "tr", "pl", "sv", "da", "no", "fi", "bn" })
        {
            if (string.Equals(SpokenText.LanguageName(code), displayName, StringComparison.OrdinalIgnoreCase)) return code;
        }
        return "en";
    }

    /// <param name="routingMode"><c>smart_saver</c>, <c>cloud_quality</c> or <c>local_privacy</c>.</param>
    /// <param name="engine"><c>soniox</c>, <c>nova_3</c>, <c>deepgram_flux</c> or <c>whisper</c>.</param>
    public static LanguageSupportNote Describe(string routingMode, string engine, string? audioLanguageDisplayName)
    {
        string code = CodeForDisplayName(audioLanguageDisplayName);
        bool auto = code == "auto";
        string name = auto ? "any language" : SpokenText.LanguageName(code) ?? code;

        // Smart Saver: the other party's audio streams through Soniox, your microphone stays on Whisper.
        string effective = routingMode switch
        {
            "smart_saver" => "soniox",
            "local_privacy" => "whisper",
            _ => string.IsNullOrWhiteSpace(engine) ? "nova_3" : engine,
        };

        switch (effective)
        {
            case "soniox":
            {
                string text = $"Soniox transcribes {name} live, one of 60 supported languages.";
                if (routingMode == "smart_saver")
                {
                    text += NonLatin.Contains(code)
                        ? $" Your microphone uses on-device Whisper, which needs its larger model for {name} and is slower."
                        : " Your microphone uses on-device Whisper.";
                }
                return new LanguageSupportNote(true, text);
            }
            case "nova_3":
            case "deepgram_flux":
            {
                string engineName = effective == "nova_3" ? "Deepgram Nova-3" : "Deepgram Flux";
                if (auto)
                    return new LanguageSupportNote(true, $"Auto-detect on {engineName} works across 10 languages only.");
                return DeepgramLiveLanguages.Contains(code)
                    ? new LanguageSupportNote(true, $"{engineName} transcribes {name} live, one of 10 supported languages.")
                    : new LanguageSupportNote(false, $"{engineName} can't stream {name} live. Switch the engine to Soniox for live captions in {name}.");
            }
            default:
                return NonLatin.Contains(code)
                    ? new LanguageSupportNote(true, $"{name} uses the larger on-device model, so it's slower and uses more memory.")
                    : new LanguageSupportNote(true, $"On-device Whisper transcribes {name} on this PC.");
        }
    }

    /// <summary>Caption under the Output Language picker.</summary>
    public static string AnswerCaption(string outputLanguageCode)
    {
        string name = SpokenText.LanguageName(outputLanguageCode) ?? outputLanguageCode;
        return $"GPT-6 Luna writes answers in {name} (DeepSeek V4 Flash only steps in if it is unavailable)." +
               " If a question is asked in another language, the answer follows it.";
    }
}
