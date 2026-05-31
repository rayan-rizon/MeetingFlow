using System.Collections.Generic;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Output / interview language option. Mirrors the macOS <c>SupportedLanguage</c>
/// list (code + display name) used by the Interview Setup language pickers.
/// </summary>
public sealed class SupportedLanguageOption
{
    public string Code { get; }
    public string DisplayName { get; }

    public SupportedLanguageOption(string code, string displayName)
    {
        Code = code;
        DisplayName = displayName;
    }

    public override string ToString() => DisplayName;

    /// <summary>Full language list — byte-for-byte parity with macOS SupportedLanguage.all.</summary>
    public static List<SupportedLanguageOption> All { get; } =
    [
        new("en", "English"),
        new("es", "Spanish"),
        new("fr", "French"),
        new("de", "German"),
        new("ja", "Japanese"),
        new("zh", "Chinese (Simplified)"),
        new("hi", "Hindi"),
        new("pt", "Portuguese"),
        new("ar", "Arabic"),
        new("ko", "Korean"),
        new("it", "Italian"),
        new("nl", "Dutch"),
        new("ru", "Russian"),
        new("tr", "Turkish"),
        new("pl", "Polish"),
        new("sv", "Swedish"),
        new("da", "Danish"),
        new("no", "Norwegian"),
        new("fi", "Finnish"),
        new("bn", "Bengali"),
    ];
}
