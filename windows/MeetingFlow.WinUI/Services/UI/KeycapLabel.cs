namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Splits a shortcut label such as "Ctrl+Alt+G" into the modifiers and the key, so the bar can draw them as two keys.
/// </summary>
public static class KeycapLabel
{
    public static (string Modifiers, string Key) Split(string? label)
    {
        label = label?.Trim() ?? "";
        if (label.Length == 0) return ("", "");
        // A trailing "+" is the key itself ("Ctrl++"), so the separator is the one before it.
        var search = label.Length - 1 - (label.EndsWith('+') ? 1 : 0);
        var cut = search >= 0 ? label.LastIndexOf('+', search) : -1;
        return cut <= 0 ? ("", label) : (label[..cut], label[(cut + 1)..]);
    }
}
