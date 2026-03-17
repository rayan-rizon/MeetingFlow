using CommunityToolkit.Mvvm.ComponentModel;

namespace MeetingFlow.WinUI.ViewModels;

public partial class MainShellViewModel : ObservableObject
{
    [ObservableProperty]
    private string headline = "Live interview copilot is ready";

    [ObservableProperty]
    private string status = "Listening";

    [ObservableProperty]
    private string latestPrompt = "Tell me about a time you improved reliability in production.";

    [ObservableProperty]
    private string latestResponse = "I improved reliability by adding circuit breakers and rolling health checks, which reduced failed requests by 37% while keeping latency stable.";

    [ObservableProperty]
    private string sessionTimer = "00:08:14";
}
