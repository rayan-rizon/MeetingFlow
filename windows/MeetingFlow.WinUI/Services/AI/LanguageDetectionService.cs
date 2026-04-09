using System.Text.RegularExpressions;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Simple heuristic language detection for transcription routing.
/// </summary>
public static class LanguageDetectionService
{
    public static string DetectLanguage(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return "en";

        // CJK characters
        if (Regex.IsMatch(text, @"[\u4e00-\u9fff]")) return "zh";
        if (Regex.IsMatch(text, @"[\u3040-\u309f\u30a0-\u30ff]")) return "ja";
        if (Regex.IsMatch(text, @"[\uac00-\ud7af]")) return "ko";

        // Arabic
        if (Regex.IsMatch(text, @"[\u0600-\u06ff]")) return "ar";

        // Devanagari (Hindi)
        if (Regex.IsMatch(text, @"[\u0900-\u097f]")) return "hi";

        // Bengali
        if (Regex.IsMatch(text, @"[\u0980-\u09ff]")) return "bn";

        // Cyrillic
        if (Regex.IsMatch(text, @"[\u0400-\u04ff]")) return "ru";

        // Thai
        if (Regex.IsMatch(text, @"[\u0e00-\u0e7f]")) return "th";

        // Latin-script heuristics
        if (Regex.IsMatch(text, @"\b(der|die|das|und|ist|ein|nicht)\b", RegexOptions.IgnoreCase)) return "de";
        if (Regex.IsMatch(text, @"\b(le|la|les|de|des|est|et|un|une)\b", RegexOptions.IgnoreCase)) return "fr";
        if (Regex.IsMatch(text, @"\b(el|la|los|las|de|es|en|un|una)\b", RegexOptions.IgnoreCase)) return "es";
        if (Regex.IsMatch(text, @"\b(il|la|di|che|è|un|una|non)\b", RegexOptions.IgnoreCase)) return "it";
        if (Regex.IsMatch(text, @"\b(o|a|de|do|da|em|um|uma|não)\b", RegexOptions.IgnoreCase)) return "pt";
        if (Regex.IsMatch(text, @"\b(en|ett|det|är|och|av|för)\b", RegexOptions.IgnoreCase)) return "sv";
        if (Regex.IsMatch(text, @"\b(het|de|een|van|en|is|dat)\b", RegexOptions.IgnoreCase)) return "nl";
        if (Regex.IsMatch(text, @"\b(ve|bir|bu|ile|da|de|için)\b", RegexOptions.IgnoreCase)) return "tr";

        return "en";
    }
}
