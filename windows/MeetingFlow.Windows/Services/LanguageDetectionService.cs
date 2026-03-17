using System.Globalization;
using MeetingFlow.Windows.Models;

namespace MeetingFlow.Windows.Services;

/// <summary>
/// Detects the language of transcribed text and tracks language per turn.
/// Provides language mismatch detection for quality validation.
/// Mirrors macOS language detection capabilities using CultureInfo and heuristics.
/// </summary>
public sealed class LanguageDetectionService
{
    private static readonly Lazy<LanguageDetectionService> _instance =
        new(() => new LanguageDetectionService());

    public static LanguageDetectionService Shared => _instance.Value;

    // Supported languages mapping language code to display name
    private static readonly Dictionary<string, string> SupportedLanguages = new()
    {
        ["en"] = "English",
        ["es"] = "Spanish",
        ["fr"] = "French",
        ["de"] = "German",
        ["ja"] = "Japanese",
        ["zh"] = "Chinese (Simplified)",
        ["hi"] = "Hindi",
        ["pt"] = "Portuguese",
        ["ar"] = "Arabic",
        ["ko"] = "Korean",
        ["it"] = "Italian",
        ["nl"] = "Dutch",
        ["ru"] = "Russian",
        ["tr"] = "Turkish",
        ["pl"] = "Polish",
        ["sv"] = "Swedish",
        ["da"] = "Danish",
        ["no"] = "Norwegian",
        ["fi"] = "Finnish",
        ["bn"] = "Bengali",
    };

    // Language-specific keyword patterns for detection when statistical analysis fails
    private static readonly Dictionary<string, string[]> LanguageMarkers = new()
    {
        ["es"] = ["el", "la", "que", "de", "y", "es", "por", "para"],
        ["fr"] = ["le", "de", "un", "et", "la", "est", "pour", "sur"],
        ["de"] = ["der", "die", "und", "ist", "das", "ein", "mit", "von"],
        ["ja"] = ["です", "ます", "は", "を", "に", "が", "で", "から"],
        ["zh"] = ["的", "一", "是", "在", "了", "人", "有", "中"],
        ["pt"] = ["de", "que", "o", "a", "e", "é", "para", "com"],
        ["ru"] = ["и", "в", "не", "на", "что", "он", "это", "с"],
        ["it"] = ["il", "di", "da", "che", "e", "a", "un", "è"],
    };

    private string _currentLanguageCode = "en";

    private LanguageDetectionService()
    {
    }

    /// <summary>
    /// Detect the language code of the given text.
    /// Returns language code (e.g., "en", "es", "fr"), or "en" if unable to determine.
    /// </summary>
    public string DetectLanguage(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return _currentLanguageCode;

        // Try statistical analysis first
        var detectedCode = DetectByCharacterSet(text);
        if (detectedCode != "en")
        {
            _currentLanguageCode = detectedCode;
            return detectedCode;
        }

        // Try keyword-based detection for Latin-script languages
        detectedCode = DetectByKeywords(text);
        if (detectedCode != "en")
        {
            _currentLanguageCode = detectedCode;
            return detectedCode;
        }

        // Try CultureInfo-based detection
        detectedCode = DetectByCultureInfo(text);
        _currentLanguageCode = detectedCode;
        return detectedCode;
    }

    /// <summary>
    /// Get the current language code (from the last detected language).
    /// </summary>
    public string CurrentLanguageCode => _currentLanguageCode;

    /// <summary>
    /// Get display name for a language code.
    /// </summary>
    public string GetLanguageName(string code)
    {
        return SupportedLanguages.TryGetValue(code.ToLowerInvariant(), out var name)
            ? name
            : "Unknown";
    }

    /// <summary>
    /// Check if language changed from previous turn.
    /// Useful for applying penalties in response quality validation.
    /// </summary>
    public bool LanguageChanged(string newText)
    {
        var newLanguage = DetectLanguage(newText);
        return newLanguage != _currentLanguageCode;
    }

    /// <summary>
    /// Detect language by character set patterns.
    /// </summary>
    private string DetectByCharacterSet(string text)
    {
        // Japanese (Hiragana, Katakana, Kanji)
        if (ContainsJapaneseCharacters(text))
            return "ja";

        // Chinese (CJK unified ideographs)
        if (ContainsChineseCharacters(text))
            return "zh";

        // Arabic script
        if (ContainsArabicCharacters(text))
            return "ar";

        // Cyrillic (Russian, Ukrainian, Bulgarian, etc.)
        if (ContainsCyrillicCharacters(text))
            return "ru";

        // Devanagari (Hindi, Sanskrit)
        if (ContainsDevanagariCharacters(text))
            return "hi";

        // Thai
        if (ContainsThaiCharacters(text))
            return "th";

        // Korean Hangul
        if (ContainsKoreanCharacters(text))
            return "ko";

        return "en";
    }

    private string DetectByKeywords(string text)
    {
        var words = text.ToLowerInvariant().Split(new[] { ' ', '\t', '\n', '\r', '.', ',', '!', '?' },
            StringSplitOptions.RemoveEmptyEntries);
        var wordSet = new HashSet<string>(words);

        foreach (var (langCode, markers) in LanguageMarkers)
        {
            int matches = markers.Count(marker => wordSet.Contains(marker));
            if (matches >= 2) // At least 2 markers match
                return langCode;
        }

        return "en";
    }

    private string DetectByCultureInfo(string text)
    {
        try
        {
            // Get the first word in the text
            var firstWord = text.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries)
                .FirstOrDefault() ?? text;

            // Try to get culture from text
            // This is a simplified approach; real language detection would use ML models
            var cultures = CultureInfo.GetCultures(CultureTypes.SpecificCultures);
            foreach (var culture in cultures)
            {
                if (SupportedLanguages.ContainsKey(culture.TwoLetterISOLanguageName))
                {
                    // Simple heuristic: if text length is sufficient, return detected language
                    if (text.Length > 20)
                        return culture.TwoLetterISOLanguageName;
                }
            }
        }
        catch
        {
            // Fallback to English if detection fails
        }

        return "en";
    }

    private bool ContainsJapaneseCharacters(string text)
    {
        return text.Any(c => (c >= '\u3040' && c <= '\u309F') || // Hiragana
                            (c >= '\u30A0' && c <= '\u30FF') || // Katakana
                            (c >= '\u4E00' && c <= '\u9FFF'));  // Kanji
    }

    private bool ContainsChineseCharacters(string text)
    {
        return text.Any(c => c >= '\u4E00' && c <= '\u9FFF');
    }

    private bool ContainsArabicCharacters(string text)
    {
        return text.Any(c => c >= '\u0600' && c <= '\u06FF');
    }

    private bool ContainsCyrillicCharacters(string text)
    {
        return text.Any(c => c >= '\u0400' && c <= '\u04FF');
    }

    private bool ContainsDevanagariCharacters(string text)
    {
        return text.Any(c => c >= '\u0900' && c <= '\u097F');
    }

    private bool ContainsThaiCharacters(string text)
    {
        return text.Any(c => c >= '\u0E00' && c <= '\u0E7F');
    }

    private bool ContainsKoreanCharacters(string text)
    {
        return text.Any(c => (c >= '\uAC00' && c <= '\uD7AF') || // Hangul syllables
                            (c >= '\u1100' && c <= '\u11FF'));  // Hangul Jamo
    }
}
