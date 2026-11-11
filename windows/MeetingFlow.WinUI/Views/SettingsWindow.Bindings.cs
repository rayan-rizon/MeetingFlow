using System.Threading;
using System.Threading.Tasks;
using System;
using System.ComponentModel;
using System.Linq;
using System.Text;
using UglyToad.PdfPig;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage.Pickers;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{

    /// <summary>
    /// x:Bind function helper — returns Visible when tabIndex == expected.
    /// </summary>
    public Visibility IsTabVisible(int tabIndex, int expected)
        => tabIndex == expected ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>x:Bind helper — Collapsed when tabIndex == expected (the page scroll steps aside for Meetings).</summary>
    public Visibility IsTabHidden(int tabIndex, int expected)
        => tabIndex == expected ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>x:Bind helper — returns Collapsed when value is true, Visible when false.</summary>
    public Visibility InverseVisibility(bool value) =>
        value ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>x:Bind helper for a bool-backed visibility gate.</summary>
    public Visibility VisibilityFor(bool value) =>
        value ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// x:Bind function helper — collapses element when text is null or empty.
    /// </summary>
    public Visibility IsTextVisible(string? text)
        => string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>x:Bind helper — green dot when a companion device is connected, dim otherwise.</summary>
    public Microsoft.UI.Xaml.Media.Brush DeviceDotBrush(bool connected)
        => new Microsoft.UI.Xaml.Media.SolidColorBrush(connected
            ? Color.FromArgb(0xFF, 0x22, 0xC5, 0x5E)
            : ThemeManager.IsDark
                ? Color.FromArgb(0x66, 0xFF, 0xFF, 0xFF)
                : Color.FromArgb(0x66, 0x11, 0x18, 0x27));

    public Visibility IsVisible(bool value) => value ? Visibility.Visible : Visibility.Collapsed;
}
