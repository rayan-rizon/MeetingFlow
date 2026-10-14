using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

public sealed class RoundedComboBox : ComboBox
{
    public RoundedComboBox()
    {
        DefaultStyleKey = typeof(ComboBox);
        CornerRadius = new CornerRadius(14);
        MinHeight = 28;
        Padding = new Thickness(10, 3, 26, 3);
        DropDownOpened += (_, _) => { RoundPopup(); ApplyItemStates(); };
    }

    /// <summary>Rows that return false stay listed but grayed out and cannot be chosen.</summary>
    public Func<object, bool>? ItemEnabled { get; set; }

    /// <summary>Text shown for a row in the drop-down. The closed box still shows the selected item itself.</summary>
    public Func<object, string>? ItemLabel { get; set; }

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
    }

    private void RoundPopup()
    {
        if (GetTemplateChild("PopupBorder") is Border border)
        {
            border.CornerRadius = new CornerRadius(12);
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
            ApplyItemState(option, item);
        }
    }
}
