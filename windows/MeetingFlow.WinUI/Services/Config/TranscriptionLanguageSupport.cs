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

    /// <summary>AssemblyAI Universal-3.6 Pro Realtime, restricted to the picker's languages
    /// (assemblyai.com/docs/streaming, checked 2026-11-01). Bengali, Polish and Simplified Chinese
    /// are not on its list; the relay moves such a lane to Soniox.</summary>
    public static readonly IReadOnlySet<string> AssemblyAILiveLanguages = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
    {
        "en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko", "it", "nl", "ru", "tr", "sv", "da", "no", "fi",
    };

    /// <summary>Whether AssemblyAI's Pro model takes the language. <c>auto</c> sends no hint.</summary>
    public static bool AssemblyAISupports(string? language)
    {
        if (string.IsNullOrWhiteSpace(language)) return true;
        string code = language.Trim();
        if (string.Equals(code, "auto", StringComparison.OrdinalIgnoreCase)) return true;
        int dash = code.IndexOfAny(['-', '_']);
        return AssemblyAILiveLanguages.Contains(dash < 0 ? code : code[..dash]);
    }

    /// <summary>Whether <c>flux-general-multi</c> accepts the language as a hint. <c>auto</c> sends no hint.</summary>
    public static bool FluxSupports(string? language)
    {
        if (string.IsNullOrWhiteSpace(language)) return true;
        string code = language.Trim();
        if (string.Equals(code, "auto", StringComparison.OrdinalIgnoreCase)) return true;
        int dash = code.IndexOfAny(['-', '_']);
        return DeepgramLiveLanguages.Contains(dash < 0 ? code : code[..dash]);
    }

    private static readonly HashSet<string> NonLatin = new(StringComparer.OrdinalIgnoreCase)
    {
        "bn", "hi", "ar", "zh", "ja", "ko", "ru",
    };

    /// <summary>Languages where on-device Whisper is measurably poor rather than merely heavy: it garbles
    /// Bengali words and loops after a few seconds. macOS parity: <c>WhisperEngine.lowAccuracyLanguages</c>.</summary>
    public static readonly IReadOnlySet<string> LowAccuracyOnDevice = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "bn" };

    /// <summary>The 20 picker languages. Nova-3 pins every one outside <c>multi</c> to its own monolingual
    /// model (the relay's <c>nova-language.ts</c>), so it streams all of them; Flux has only the multilingual ten.</summary>
    private static readonly string[] PickerLanguageCodes =
        ["en", "es", "fr", "de", "ja", "zh", "hi", "pt", "ar", "ko", "it", "nl", "ru", "tr", "pl", "sv", "da", "no", "fi", "bn"];

    /// <summary>What a grayed-out row tells the user to switch to when everything runs on this PC.</summary>
    public const string CloudQualityName = "Cloud Quality";

    /// <summary>The stored display name ("Spanish", "Auto-detect") as a language code.</summary>
    public static string CodeForDisplayName(string? displayName)
    {
        if (string.IsNullOrWhiteSpace(displayName) ||
            string.Equals(displayName, "Auto-detect", StringComparison.OrdinalIgnoreCase)) return "auto";
        foreach (var code in PickerLanguageCodes)
        {
            if (string.Equals(SpokenText.LanguageName(code), displayName, StringComparison.OrdinalIgnoreCase)) return code;
        }
        return displayName.Trim();
    }

    /// <summary>The engine to point someone at when the current one can't stream a language.
    /// Named in one place so the wording can change in one place when engine names leave the UI.</summary>
    public const string SuggestedEngineName = "Soniox";

    /// <param name="routingMode"><c>smart_saver</c>, <c>cloud_quality</c> or <c>local_privacy</c>.</param>
    /// <param name="engine"><c>soniox</c>, <c>nova_3</c>, <c>deepgram_flux</c> or <c>whisper</c>.</param>
    /// <remarks>Judged on every audio lane the mode runs. Smart Saver streams the other side through Soniox
    /// while your own voice stays on Whisper on this PC, so a language has to work on both. Mirrors macOS
    /// <c>TranscriptionLanguageSupport.summary(routing:selected:languageCode:)</c>.</remarks>
    public static LanguageSupportNote Describe(string routingMode, string engine, string? audioLanguageDisplayName)
    {
        string code = CodeForDisplayName(audioLanguageDisplayName);
        bool auto = code == "auto";
        string name = auto ? "any language" : SpokenText.LanguageName(code) ?? code;

        string microphone = SpeechLaneRouting.Engine(routingMode, engine, interviewer: false);
        string speaker = SpeechLaneRouting.Engine(routingMode, engine, interviewer: true);

        // Everything stays on this PC in Local Privacy, so a language Whisper cannot transcribe
        // accurately has no accurate option here at all.
        if (routingMode == "local_privacy" && !auto && LowAccuracyOnDevice.Contains(code))
            return new LanguageSupportNote(false, $"{name} isn't accurate on this PC. Use {CloudQualityName} for accurate {name}.");

        var speakerNote = DescribeEngine(speaker, code, name, auto);
        if (microphone == speaker) return speakerNote;

        var microphoneNote = DescribeEngine(microphone, code, name, auto);
        if (!speakerNote.Supported) return speakerNote;
        if (!microphoneNote.Supported) return microphoneNote;

        // Smart Saver: your own voice is the lane with a caveat, so say so plainly.
        return HasOnDeviceCaveat(code)
            ? new LanguageSupportNote(true, "Your voice runs on this PC. " + microphoneNote.Message)
            : speakerNote;
    }

    private static bool HasOnDeviceCaveat(string code) =>
        LowAccuracyOnDevice.Contains(code) || NonLatin.Contains(code);

    private static LanguageSupportNote DescribeEngine(string effective, string code, string name, bool auto)
    {
        switch (effective)
        {
            case "soniox":
                return new LanguageSupportNote(true, auto
                    ? "Auto-detect follows every language on this list."
                    : $"Live captions work in {name}, and in every other language on this list.");
            case "assemblyai":
                if (auto) return new LanguageSupportNote(true, "Auto-detect follows the languages this setting supports.");
                return AssemblyAILiveLanguages.Contains(code)
                    ? new LanguageSupportNote(true, $"Live captions work in {name}. Grayed-out languages need {SuggestedEngineName}.")
                    : new LanguageSupportNote(false, $"{name} isn't available with this setting. Choose {SuggestedEngineName} as the speech engine to use it.");
            case "assemblyai_english":
                return code == "en"
                    ? new LanguageSupportNote(true, "Live captions work in English. Every other language needs " + SuggestedEngineName + ".")
                    : new LanguageSupportNote(false, $"{(auto ? "Auto-detect" : name)} isn't available with this setting. Choose {SuggestedEngineName} as the speech engine to use it.");
            case "nova_3":
            case "deepgram_flux":
            {
                if (auto)
                    return new LanguageSupportNote(true, $"Auto-detect follows 10 of the 20 languages with this setting. Choose {SuggestedEngineName} to follow all of them.");
                bool pinned = effective == "nova_3" && Array.IndexOf(PickerLanguageCodes, code) >= 0;
                return DeepgramLiveLanguages.Contains(code) || pinned
                    ? new LanguageSupportNote(true, $"Live captions work in {name}. Grayed-out languages need {SuggestedEngineName}.")
                    : new LanguageSupportNote(false, $"{name} isn't available with this setting. Choose {SuggestedEngineName} as the speech engine to use it.");
            }
            default:
                if (!auto && LowAccuracyOnDevice.Contains(code))
                    return new LanguageSupportNote(true, $"{name} is less accurate on this PC than with {CloudQualityName}.");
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

    /// <summary>Dropdown row text: unsupported rows say what to switch to (a setting when everything runs
    /// on this PC, else an engine), so a grayed-out row explains itself.</summary>
    public static string PickerLabel(string displayName, string routingMode, string engine) =>
        IsSupported(routingMode, engine, displayName)
            ? displayName
            : $"{displayName} · needs {(routingMode == "local_privacy" ? CloudQualityName : SuggestedEngineName)}";

    /// <summary>Caption under the Output Language picker. Every listed language is supported, so nothing is grayed out.</summary>
    public static string AnswerCaption(string outputLanguageCode, bool followsQuestion = false)
    {
        string name = SpokenText.LanguageName(outputLanguageCode) ?? outputLanguageCode;
        return followsQuestion
            ? $"Answers are written in {name}, or in the language of the question when it differs."
            : $"Answers are always written in {name}.";
    }
}
