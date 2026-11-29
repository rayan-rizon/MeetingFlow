using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{
    private void ApplySidebarGradients(SettingsThemePalette palette)
    {
        if (RootGrid.Resources["SidebarSelectedHighlight"] is LinearGradientBrush selectedHighlight
            && selectedHighlight.GradientStops.Count >= 2)
        {
            selectedHighlight.GradientStops[0].Color = palette.Choose(Color.FromArgb(60, 255, 255, 255), Color.FromArgb(24, 255, 255, 255));
            selectedHighlight.GradientStops[1].Color = palette.Choose(Color.FromArgb(0, 255, 255, 255), Color.FromArgb(4, 255, 255, 255));
        }
        if (RootGrid.Resources["SidebarSelectedEdge"] is LinearGradientBrush selectedEdge
            && selectedEdge.GradientStops.Count >= 3)
        {
            selectedEdge.GradientStops[0].Color = palette.Choose(Color.FromArgb(26, 0, 0, 0), Color.FromArgb(64, 255, 255, 255));
            selectedEdge.GradientStops[1].Color = palette.Choose(Color.FromArgb(12, 0, 0, 0), Color.FromArgb(14, 255, 255, 255));
            selectedEdge.GradientStops[2].Color = palette.Choose(Color.FromArgb(20, 0, 0, 0), Color.FromArgb(26, 255, 255, 255));
        }
    }

    private readonly struct SettingsThemePalette
    {
        private readonly ElementTheme _theme;
        public SettingsThemePalette(ElementTheme theme) => _theme = theme;
        public bool IsLight => _theme == ElementTheme.Light;
        public Color Choose(Color light, Color dark) => IsLight ? light : dark;
    }
}
