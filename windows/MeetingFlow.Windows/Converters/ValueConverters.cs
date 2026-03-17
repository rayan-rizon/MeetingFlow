using System;
using System.Globalization;
using System.Windows;
using System.Windows.Data;
using System.Windows.Media;
using MeetingFlow.Windows.Services;

namespace MeetingFlow.Windows.Converters;

/// <summary>Converts bool IsListening → play/stop symbol string.</summary>
[ValueConversion(typeof(bool), typeof(string))]
public class BoolToPlayStopConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
        => value is true ? "⏹" : "▶";

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => DependencyProperty.UnsetValue;
}

/// <summary>Converts non-empty string → Visible, empty/null → Collapsed.</summary>
[ValueConversion(typeof(string), typeof(Visibility))]
public class StringToVisibilityConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
        => string.IsNullOrWhiteSpace(value as string) ? Visibility.Collapsed : Visibility.Visible;

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => DependencyProperty.UnsetValue;
}

/// <summary>Converts bool → Visibility (true=Visible, false=Collapsed).</summary>
[ValueConversion(typeof(bool), typeof(Visibility))]
public class BoolToVisibilityConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
        => value is true ? Visibility.Visible : Visibility.Collapsed;

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => DependencyProperty.UnsetValue;
}

/// <summary>Converts SpeechConfidenceAnalyzer.ConfidenceScoreEnum → SolidColorBrush (green/amber/red).</summary>
[ValueConversion(typeof(SpeechConfidenceAnalyzer.ConfidenceScoreEnum), typeof(SolidColorBrush))]
public class ConfidenceScoreToForegroundConverter : IValueConverter
{
    private static readonly SolidColorBrush GreenBrush = new(Color.FromRgb(0x62, 0xCF, 0x91));
    private static readonly SolidColorBrush AmberBrush = new(Color.FromRgb(0xE5, 0xA8, 0x2D));
    private static readonly SolidColorBrush RedBrush   = new(Color.FromRgb(0xE3, 0x6F, 0x6F));

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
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

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => DependencyProperty.UnsetValue;
}

/// <summary>Converts SpeechConfidenceAnalyzer.ConfidenceScoreEnum → background brush for coach badge.</summary>
[ValueConversion(typeof(SpeechConfidenceAnalyzer.ConfidenceScoreEnum), typeof(SolidColorBrush))]
public class ConfidenceScoreToBackgroundConverter : IValueConverter
{
    private static readonly SolidColorBrush GreenBg = new(Color.FromArgb(0x1F, 0x36, 0xC7, 0x7F));
    private static readonly SolidColorBrush AmberBg = new(Color.FromArgb(0x1F, 0xE5, 0xA8, 0x2D));
    private static readonly SolidColorBrush RedBg   = new(Color.FromArgb(0x1F, 0xE3, 0x6F, 0x6F));

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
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

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => DependencyProperty.UnsetValue;
}

/// <summary>Converts SpeechConfidenceAnalyzer.ConfidenceScoreEnum → border brush for coach badge.</summary>
[ValueConversion(typeof(SpeechConfidenceAnalyzer.ConfidenceScoreEnum), typeof(SolidColorBrush))]
public class ConfidenceScoreToBorderConverter : IValueConverter
{
    private static readonly SolidColorBrush GreenBorder = new(Color.FromArgb(0x40, 0x54, 0xDA, 0x94));
    private static readonly SolidColorBrush AmberBorder = new(Color.FromArgb(0x40, 0xE5, 0xA8, 0x2D));
    private static readonly SolidColorBrush RedBorder   = new(Color.FromArgb(0x40, 0xE3, 0x6F, 0x6F));

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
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

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => DependencyProperty.UnsetValue;
}

/// <summary>Converts bool FocusMode → SolidColorBrush (blue when true, default when false).</summary>
[ValueConversion(typeof(bool), typeof(SolidColorBrush))]
public class BoolToFocusModeColorConverter : IValueConverter
{
    private static readonly SolidColorBrush BlueBrush = new(Color.FromRgb(0x5B, 0x9B, 0xFF));
    private static readonly SolidColorBrush DefaultBrush = new(Color.FromRgb(0xF4, 0xF7, 0xFA));

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
        => value is true ? BlueBrush : DefaultBrush;

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => DependencyProperty.UnsetValue;
}

/// <summary>Converts (double fontSize, bool focusMode) → adjusted font size (adds 8pt when FocusMode=true).</summary>
[ValueConversion(typeof(object[]), typeof(double))]
public class FocusModeFontSizeConverter : IMultiValueConverter
{
    public object Convert(object[] values, Type targetType, object parameter, CultureInfo culture)
    {
        if (values.Length == 2 && values[0] is double fontSize && values[1] is bool focusMode)
        {
            return focusMode ? fontSize + 8.0 : fontSize;
        }
        return values.Length > 0 && values[0] is double fs ? fs : 13.0;
    }

    public object[] ConvertBack(object value, Type[] targetTypes, object parameter, CultureInfo culture)
        => [DependencyProperty.UnsetValue, DependencyProperty.UnsetValue];
}
