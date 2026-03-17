using Microsoft.UI.Xaml;

namespace MeetingFlow.WinUI;

public class App : Application
{
    private MainWindow? _mainWindow;

    public App()
    {
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        _mainWindow = new MainWindow();
        _mainWindow.Activate();
    }
}
