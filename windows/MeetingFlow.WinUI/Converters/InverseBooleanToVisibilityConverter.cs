using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Data;

namespace MeetingFlow.WinUI.Converters;

/// <summary>Inverse bool to visibility converter (true → Collapsed, false → Visible).</summary>
public class InverseBooleanToVisibilityConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, string language)
        => value is true ? Visibility.Collapsed : Visibility.Visible;

    public object ConvertBack(object value, Type targetType, object parameter, string language)
        => value is Visibility.Collapsed;
}
