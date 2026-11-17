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
            selectedHighlight.GradientStops[0].Color = palette.Choose(Color.FromArgb(10, 255, 255, 255), Color.FromArgb(18, 255, 255, 255));
            selectedHighlight.GradientStops[1].Color = palette.Choose(Color.FromArgb(0, 255, 255, 255), Color.FromArgb(3, 255, 255, 255));
        }
        if (RootGrid.Resources["SidebarSelectedEdge"] is LinearGradientBrush selectedEdge
            && selectedEdge.GradientStops.Count >= 3)
        {
            // Light scheme: macOS shows no rim on the selected row (measured #F6F6F6 on #F7F7F7).
            selectedEdge.GradientStops[0].Color = palette.Choose(Color.FromArgb(0, 0, 0, 0), Color.FromArgb(56, 255, 255, 255));
            selectedEdge.GradientStops[1].Color = palette.Choose(Color.FromArgb(0, 0, 0, 0), Color.FromArgb(10, 255, 255, 255));
            selectedEdge.GradientStops[2].Color = palette.Choose(Color.FromArgb(0, 0, 0, 0), Color.FromArgb(20, 255, 255, 255));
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
