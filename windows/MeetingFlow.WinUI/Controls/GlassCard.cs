using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace MeetingFlow.WinUI.Controls;

public static class GlassCard
{
    public static Border Create(UIElement child, Thickness? padding = null)
    {
        return new Border
        {
            CornerRadius = new CornerRadius(16),
            Padding = padding ?? new Thickness(16),
            BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(ThemePalette.GlassBorder),
            Background = new AcrylicBrush
            {
                TintColor = ThemePalette.GlassTint,
                TintOpacity = 0.64,
                FallbackColor = ThemePalette.GlassFallback
            },
            Child = child
        };
    }
}
