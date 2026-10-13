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
        DropDownOpened += (_, _) => RoundPopup();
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
        }
    }
}
