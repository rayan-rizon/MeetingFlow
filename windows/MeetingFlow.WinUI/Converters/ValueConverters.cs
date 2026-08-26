using System;
using System.Globalization;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Media;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Converters;

/// <summary>Converts bool IsListening → play/stop symbol string.</summary>
public class BoolToPlayStopConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, string language)
        => value is true ? "⏹" : "▶";

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}

/// <summary>Converts non-empty string → Visible, empty/null → Collapsed.</summary>
public class StringToVisibilityConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, string language)
        => string.IsNullOrWhiteSpace(value as string)
            ? Microsoft.UI.Xaml.Visibility.Collapsed
            : Microsoft.UI.Xaml.Visibility.Visible;

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}

/// <summary>Converts bool → Visibility (true=Visible, false=Collapsed).</summary>
public class BoolToVisibilityConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, string language)
        => value is true
            ? Microsoft.UI.Xaml.Visibility.Visible
            : Microsoft.UI.Xaml.Visibility.Collapsed;

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}

/// <summary>Converts SpeechConfidenceAnalyzer.ConfidenceScoreEnum → SolidColorBrush (green/amber/red).</summary>
public class ConfidenceScoreToForegroundConverter : IValueConverter
{
    private static readonly SolidColorBrush GreenBrush = new(Windows.UI.Color.FromArgb(0xFF, 0x62, 0xCF, 0x91));
    private static readonly SolidColorBrush AmberBrush = new(Windows.UI.Color.FromArgb(0xFF, 0xE5, 0xA8, 0x2D));
    private static readonly SolidColorBrush RedBrush   = new(Windows.UI.Color.FromArgb(0xFF, 0xE3, 0x6F, 0x6F));

    public object Convert(object value, Type targetType, object parameter, string language)
    {
        if (value is SpeechConfidenceAnalyzer.ConfidenceScoreEnum score)
        {
            return score switch
            {
                SpeechConfidenceAnalyzer.ConfidenceScoreEnum.Confident => AmberBrush,
                SpeechConfidenceAnalyzer.ConfidenceScoreEnum.NeedsImprovement => RedBrush,
                _ => GreenBrush
            };
        }
        return GreenBrush;
    }

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}

/// <summary>Converts SpeechConfidenceAnalyzer.ConfidenceScoreEnum → background brush for coach badge.</summary>
public class ConfidenceScoreToBackgroundConverter : IValueConverter
{
    private static readonly SolidColorBrush GreenBg = new(Windows.UI.Color.FromArgb(0x1F, 0x36, 0xC7, 0x7F));
    private static readonly SolidColorBrush AmberBg = new(Windows.UI.Color.FromArgb(0x1F, 0xE5, 0xA8, 0x2D));
    private static readonly SolidColorBrush RedBg   = new(Windows.UI.Color.FromArgb(0x1F, 0xE3, 0x6F, 0x6F));

    public object Convert(object value, Type targetType, object parameter, string language)
    {
        if (value is SpeechConfidenceAnalyzer.ConfidenceScoreEnum score)
        {
            return score switch
            {
                SpeechConfidenceAnalyzer.ConfidenceScoreEnum.Confident => AmberBg,
                SpeechConfidenceAnalyzer.ConfidenceScoreEnum.NeedsImprovement => RedBg,
                _ => GreenBg
            };
        }
        return GreenBg;
    }

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}

/// <summary>Converts SpeechConfidenceAnalyzer.ConfidenceScoreEnum → border brush for coach badge.</summary>
public class ConfidenceScoreToBorderConverter : IValueConverter
{
    private static readonly SolidColorBrush GreenBorder = new(Windows.UI.Color.FromArgb(0x40, 0x54, 0xDA, 0x94));
    private static readonly SolidColorBrush AmberBorder = new(Windows.UI.Color.FromArgb(0x40, 0xE5, 0xA8, 0x2D));
    private static readonly SolidColorBrush RedBorder   = new(Windows.UI.Color.FromArgb(0x40, 0xE3, 0x6F, 0x6F));

    public object Convert(object value, Type targetType, object parameter, string language)
    {
        if (value is SpeechConfidenceAnalyzer.ConfidenceScoreEnum score)
        {
            return score switch
            {
                SpeechConfidenceAnalyzer.ConfidenceScoreEnum.Confident => AmberBorder,
                SpeechConfidenceAnalyzer.ConfidenceScoreEnum.NeedsImprovement => RedBorder,
                _ => GreenBorder
            };
        }
        return GreenBorder;
    }

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}

/// <summary>Converts bool FocusMode → SolidColorBrush (blue when true, default when false).</summary>
public class BoolToFocusModeColorConverter : IValueConverter
{
    private static readonly SolidColorBrush BlueBrush    = new(Windows.UI.Color.FromArgb(0xFF, 0x5B, 0x9B, 0xFF));
    private static readonly SolidColorBrush DefaultBrush = new(Windows.UI.Color.FromArgb(0xFF, 0xF4, 0xF7, 0xFA));

    public object Convert(object value, Type targetType, object parameter, string language)
        => value is true ? BlueBrush : DefaultBrush;

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}

/// <summary>Converts (double fontSize, bool focusMode) → adjusted font size (adds 8pt when FocusMode=true).</summary>
/// <remarks>WinUI does not have a built-in IMultiValueConverter; use a helper or x:Bind function instead.</remarks>
public class FocusModeFontSizeConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, string language)
    {
        if (value is double fontSize)
            return fontSize;
        return 13.0;
    }

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => Microsoft.UI.Xaml.DependencyProperty.UnsetValue;
}
