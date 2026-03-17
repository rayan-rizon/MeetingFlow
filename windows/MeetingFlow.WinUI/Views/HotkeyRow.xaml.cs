using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Views;

public sealed partial class HotkeyRow : UserControl
{
    public string Description
    {
        get => DescriptionText.Text;
        set => DescriptionText.Text = value;
    }

    public string Shortcut
    {
        get => ShortcutText.Text;
        set => ShortcutText.Text = value;
    }

    public HotkeyRow()
    {
        this.InitializeComponent();
    }
}
