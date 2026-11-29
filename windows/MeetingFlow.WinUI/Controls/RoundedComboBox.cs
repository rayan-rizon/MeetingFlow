using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// macOS <c>PillPicker</c>: a capsule-rounded ComboBox using the shared pill fill and hairline
/// stroke rather than WinUI's square grey box, plus rounded dropdown popup and item states.
/// </summary>
public sealed class RoundedComboBox : ComboBox
{
    public RoundedComboBox()
    {
        DefaultStyleKey = typeof(ComboBox);
        CornerRadius = new CornerRadius(14);
        MinHeight = 28;
        Height = 28;
        VerticalContentAlignment = VerticalAlignment.Center;
        UseLayoutRounding = true;
        Capsule.SetIsOn(this, true);
        Padding = new Thickness(11, 2, 26, 2);
        FontSize = 13;
        FontWeight = Microsoft.UI.Text.FontWeights.Medium;
        Resources["ComboBoxBorderThemeThickness"] = new Thickness(1);
        Loaded += (_, _) => ApplyChrome();
        ActualThemeChanged += (_, _) => ApplyChrome();
        DropDownOpened += (_, _) => { RoundPopup(); ApplyItemStates(); };
        ApplyChrome();
    }

    /// <summary>Rows that return false stay listed but grayed out and cannot be chosen.</summary>
    public Func<object, bool>? ItemEnabled { get; set; }

    /// <summary>Text shown for a row in the drop-down. The closed box still shows the selected item itself.</summary>
    public Func<object, string>? ItemLabel { get; set; }

    private void ApplyChrome()
    {
        bool dark = ActualTheme != ElementTheme.Light;
        var restFill = new SolidColorBrush(dark
            ? Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF)   // white @ 0.12
            : Color.FromArgb(0x12, 0x00, 0x00, 0x00)); // black @ 0.07
        var restBorder = new SolidColorBrush(dark
            ? Color.FromArgb(0x24, 0xFF, 0xFF, 0xFF)   // white @ 0.14
            : Color.FromArgb(0x1F, 0x00, 0x00, 0x00)); // black @ 0.12
        var hoverFill = new SolidColorBrush(dark
            ? Color.FromArgb(0x29, 0xFF, 0xFF, 0xFF)   // white @ 0.16
            : Color.FromArgb(0x1C, 0x00, 0x00, 0x00)); // black @ 0.11

        Background = restFill;
        BorderBrush = restBorder;
        BorderThickness = new Thickness(1);
        Resources["ComboBoxBackground"] = restFill;
        Resources["ComboBoxBackgroundPointerOver"] = hoverFill;
        Resources["ComboBoxBackgroundPressed"] = hoverFill;
        Resources["ComboBoxBackgroundFocused"] = hoverFill;
        Resources["ComboBoxBorderBrush"] = restBorder;
        Resources["ComboBoxBorderBrushPointerOver"] = restBorder;
        Resources["ComboBoxBorderBrushPressed"] = restBorder;
        Resources["ComboBoxBorderBrushFocused"] = new SolidColorBrush(Color.FromArgb(0x80, 0xFF, 0x55, 0x00));
        var transparent = new SolidColorBrush(Color.FromArgb(0, 0, 0, 0));
        Resources["ComboBoxElevationBorderBrush"] = transparent;
        Resources["ComboBoxElevationBorderFocusedBrush"] = transparent;
        Resources["ComboBoxElevationBorderPointerOverBrush"] = transparent;
        Resources["ComboBoxElevationBorderPressedBrush"] = transparent;
        Resources["ComboBoxElevationBorderThemeThickness"] = new Thickness(0);
        Resources["ComboBoxElevationBorderThemeThicknessFocused"] = new Thickness(0);
    }

    private void ApplyItemStates()
    {
        for (int i = 0; i < Items.Count; i++)
        {
            if (ContainerFromIndex(i) is ComboBoxItem option && Items[i] is { } item)
                ApplyItemState(option, item);
        }
    }

    private void ApplyItemState(ComboBoxItem option, object item)
    {
        option.IsEnabled = ItemEnabled?.Invoke(item) ?? true;
        if (ItemLabel is not null) option.Content = ItemLabel(item);
    }

    protected override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        RoundPopup();
        if (GetTemplateChild("ElevationBorder") is Border elevation)
        {
            elevation.Visibility = Visibility.Collapsed;
        }
        // The closed box's outline is a stroked shape, like the buttons beside it, not a Border ring.
        if (GetTemplateChild("Background") is Border chrome)
        {
            chrome.CornerRadius = CornerRadius;
            CrispBorder.SetIsOn(chrome, true);
        }
    }

    private void RoundPopup()
    {
        if (GetTemplateChild("PopupBorder") is Border border)
        {
            border.CornerRadius = new CornerRadius(12);
            border.BorderThickness = new Thickness(1);
            border.Padding = new Thickness(4);
        }
    }

    protected override void PrepareContainerForItemOverride(DependencyObject element, object item)
    {
        base.PrepareContainerForItemOverride(element, item);
        if (element is ComboBoxItem option)
        {
            option.CornerRadius = new CornerRadius(6);
            option.MinHeight = 28;
            option.Padding = new Thickness(10, 4, 10, 4);
            option.UseLayoutRounding = true;
            ApplyItemState(option, item);
        }
    }
}
