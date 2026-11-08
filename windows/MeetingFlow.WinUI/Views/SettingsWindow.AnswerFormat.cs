using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Views;

public sealed partial class SettingsWindow
{
    private static bool IsKeyPoints(string format) => format == "Talking points";

    private void AnswerFormat_Checked(object sender, RoutedEventArgs e)
    {
        if (sender is RadioButton { Tag: string choice } && ViewModel.SelectedAnswerFormat != choice)
            ViewModel.SelectedAnswerFormat = choice;
    }
}
