using System;

namespace MeetingFlow.WinUI.ViewModels;

public sealed record ProfileChoice(Guid Id, string ProfileName, bool IsActive)
{
    public bool ShowActiveCheck => IsActive;
    public bool ShowInactiveCircle => !IsActive;
    public Windows.UI.Text.FontWeight NameWeight => IsActive ? Microsoft.UI.Text.FontWeights.SemiBold : Microsoft.UI.Text.FontWeights.Medium;
    public Microsoft.UI.Xaml.Media.Brush? NameBrush => SafeBrush(IsActive ? Windows.UI.Color.FromArgb(255, 241, 245, 249) : Windows.UI.Color.FromArgb(255, 154, 154, 154));
    public Microsoft.UI.Xaml.Media.Brush? RowBackground => SafeBrush(IsActiveColor(IsActive));
    private static Windows.UI.Color IsActiveColor(bool active) =>
        active ? Windows.UI.Color.FromArgb(40, 91, 155, 255) : Windows.UI.Color.FromArgb(0, 0, 0, 0);

    private static Microsoft.UI.Xaml.Media.Brush? SafeBrush(Windows.UI.Color color)
    {
        try { return new Microsoft.UI.Xaml.Media.SolidColorBrush(color); }
        catch { return null; }
    }
}
