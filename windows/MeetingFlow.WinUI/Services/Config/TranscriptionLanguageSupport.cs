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

    /// <summary>The engine to point someone at when the current one can't stream a language.
    /// Named in one place so the wording can change in one place when engine names leave the UI.</summary>
    public const string SuggestedEngineName = "Soniox";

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
                string text = auto
                    ? "Auto-detect follows every language on this list."
                    : $"Live captions work in {name}, and in every other language on this list.";
                if (routingMode == "smart_saver" && NonLatin.Contains(code))
                    text += $" Your own microphone is processed on this PC, which is slower for {name}.";
                return new LanguageSupportNote(true, text);
            }
            case "nova_3":
            case "deepgram_flux":
            {
                if (auto)
                    return new LanguageSupportNote(true, $"Auto-detect follows 10 of the 20 languages with this setting. Choose {SuggestedEngineName} to follow all of them.");
                return DeepgramLiveLanguages.Contains(code)
                    ? new LanguageSupportNote(true, $"Live captions work in {name}. Grayed-out languages need {SuggestedEngineName}.")
                    : new LanguageSupportNote(false, $"{name} isn't available with this setting. Choose {SuggestedEngineName} as the speech engine to use it.");
            }
            default:
                return NonLatin.Contains(code)
                    ? new LanguageSupportNote(true, $"{name} uses the larger on-device model, so it's slower and uses more memory.")
                    : new LanguageSupportNote(true, auto
                        ? "Auto-detect works on this PC."
                        : $"Live captions work in {name}, processed on this PC.");
        }
    }

    /// <summary>Whether the language can be picked with the current speech setting.</summary>
    public static bool IsSupported(string routingMode, string engine, string? audioLanguageDisplayName) =>
        Describe(routingMode, engine, audioLanguageDisplayName).Supported;

    /// <summary>Dropdown row text: unsupported rows say what to choose instead, so a grayed-out row explains itself.</summary>
    public static string PickerLabel(string displayName, string routingMode, string engine) =>
        IsSupported(routingMode, engine, displayName)
            ? displayName
            : $"{displayName} · needs {SuggestedEngineName}";

    /// <summary>Caption under the Output Language picker. Every listed language is supported, so nothing is grayed out.</summary>
    public static string AnswerCaption(string outputLanguageCode)
    {
        string name = SpokenText.LanguageName(outputLanguageCode) ?? outputLanguageCode;
        return $"Answers are written in {name}. If someone asks in another language, the answer follows it.";
    }
}
