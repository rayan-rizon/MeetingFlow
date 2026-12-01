using System;

namespace MeetingFlow.WinUI.ViewModels;

public sealed record ProfileChoice(Guid Id, string ProfileName, bool IsActive)
{
    public bool ShowActiveCheck => IsActive;
    public bool ShowInactiveCircle => !IsActive;
    public Windows.UI.Text.FontWeight NameWeight => IsActive ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Medium;
    public Microsoft.UI.Xaml.Media.Brush? NameBrush => SafeBrush(ResolveTextColor(IsActive, Services.ThemeManager.OverlayIsDark));
    public Microsoft.UI.Xaml.Media.Brush? RowBackground => SafeBrush(IsActiveColor(IsActive, Services.ThemeManager.OverlayIsDark));

    internal static Windows.UI.Color ResolveTextColor(bool active, bool isDark) => active
        ? (isDark ? Windows.UI.Color.FromArgb(255, 241, 245, 249) : Windows.UI.Color.FromArgb(255, 17, 24, 39))
        : (isDark ? Windows.UI.Color.FromArgb(255, 154, 154, 154) : Windows.UI.Color.FromArgb(255, 107, 114, 128));

    internal static Windows.UI.Color IsActiveColor(bool active, bool isDark) => active
        ? (isDark ? Windows.UI.Color.FromArgb(40, 91, 155, 255) : Windows.UI.Color.FromArgb(28, 3, 105, 161))
        : Windows.UI.Color.FromArgb(0, 0, 0, 0);

    private static Microsoft.UI.Xaml.Media.Brush? SafeBrush(Windows.UI.Color color)
    {
        try { return new Microsoft.UI.Xaml.Media.SolidColorBrush(color); }
        catch { return null; }
    }
}
