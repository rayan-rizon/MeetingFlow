using System.Collections.Generic;

namespace MeetingFlow.WinUI.ViewModels;

internal static class OverlayLanguageCodes
{
    private static readonly IReadOnlyDictionary<string, string> Codes = new Dictionary<string, string>
    {
        ["Spanish"] = "es",
        ["French"] = "fr",
        ["German"] = "de",
        ["Japanese"] = "ja",
        ["Chinese (Simplified)"] = "zh",
        ["Hindi"] = "hi",
        ["Portuguese"] = "pt",
        ["Arabic"] = "ar",
        ["Korean"] = "ko",
        ["Italian"] = "it",
        ["Dutch"] = "nl",
        ["Russian"] = "ru",
        ["Turkish"] = "tr",
        ["Polish"] = "pl",
        ["Swedish"] = "sv",
        ["Danish"] = "da",
        ["Norwegian"] = "no",
        ["Finnish"] = "fi",
        ["Bengali"] = "bn",
    };

    internal static string ForName(string? name) =>
        name is not null && Codes.TryGetValue(name, out var code) ? code : "en";
}
