using System;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class AuthWindow : Window
{
    public AuthViewModel ViewModel => AccountForm.ViewModel;
    public AuthWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        ViewModel.CloseRequested += Close;
        ViewModel.PropertyChanged += ModelChanged;
        ThemeManager.Initialize(this);
        RootGrid.ActualThemeChanged += (_, _) => ApplyTheme();
        Closed += (_, _) => { ViewModel.PropertyChanged -= ModelChanged; ThemeManager.Unregister(this); };
        ApplyTheme(); SetSizeAndCenter();
        RootGrid.Loaded += (_, _) =>
        {
            if (new Windows.UI.ViewManagement.UISettings().AnimationsEnabled && RootGrid.Resources["EntranceAnimation"] is Storyboard story) story.Begin();
            else HeaderPanel.Opacity = 1;
            AccountForm.FocusFirstField();
        };
    }
    private void ModelChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AuthViewModel.IsSignUp)) SetSizeAndCenter();
    }
    private void SetSizeAndCenter()
    {
        var scale = WindowHelper.GetRasterizationScale(this);
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea;
        int width = (int)Math.Min(460 * scale, area.Width - 40);
        int height = (int)Math.Min(620 * scale, area.Height - 40);
        AppWindow.ResizeClient(new Windows.Graphics.SizeInt32(width, height));
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X + (area.Width - AppWindow.Size.Width) / 2, area.Y + (area.Height - AppWindow.Size.Height) / 2));
    }
    private void ApplyTheme()
    {
        bool light = RootGrid.ActualTheme == ElementTheme.Light;
        WindowHelper.ApplyWindowChrome(this, !light);
        AccountForm.ApplyTheme(light);
        SetBrush("AuthTextPrimary", light ? Black(.9) : White(.94));
        SetBrush("TextDim", light ? Black(.52) : White(.45));
        SetBrush("PillBg", light ? Black(.04) : White(.05));
        SetBrush("Hairline", light ? Black(.10) : White(.10));
        SetBrush("FooterText", light ? Black(.38) : White(.28));
        var ramp = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(.5, 0), EndPoint = new Windows.Foundation.Point(.5, 1) };
        if (light)
        {
            ramp.GradientStops.Add(new GradientStop { Offset = 0, Color = Color.FromArgb(255, 245, 245, 247) });
            ramp.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb(255, 235, 235, 240) });
        }
        else
        {
            ramp.GradientStops.Add(new GradientStop { Offset = 0, Color = Color.FromArgb(255, 13, 13, 17) });
            ramp.GradientStops.Add(new GradientStop { Offset = .5, Color = Color.FromArgb(255, 7, 7, 10) });
            ramp.GradientStops.Add(new GradientStop { Offset = 1, Color = Color.FromArgb(255, 0, 0, 0) });
        }
        RootGrid.Background = ramp; BackgroundRamp.Fill = ramp;
    }
    private void SetBrush(string key, Color color) { if (RootGrid.Resources[key] is SolidColorBrush brush) brush.Color = color; }
    private static Color White(double alpha) => Color.FromArgb((byte)(alpha * 255), 255, 255, 255);
    private static Color Black(double alpha) => Color.FromArgb((byte)(alpha * 255), 0, 0, 0);
}
