using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class AppSupportTests
{
    [Fact]
    public void DiagnosticsNameVersionSystemAndTranscriptionWithoutPersonalData()
    {
        string text = AppSupport.Diagnostics("1.2.3", "Windows 11", "x64", "cloud_quality", "soniox", updatesEnabled: true);
        Assert.Equal("Meeting Flow 1.2.3\nWindows 11 · x64\nTranscription: cloud_quality / soniox\nUpdates: on", text);
    }

    [Fact]
    public void SupportEmailCarriesDiagnosticsInAMailtoLink()
    {
        var uri = AppSupport.SupportEmailUri("Meeting Flow 1.0.0");
        Assert.Equal("mailto", uri.Scheme);
        Assert.StartsWith("mailto:" + AppSupport.SupportEmail, uri.OriginalString);
        Assert.Contains(Uri.EscapeDataString("Meeting Flow 1.0.0"), uri.OriginalString);
    }

    [Fact]
    public void CurrentVersionIsNeverEmpty() => Assert.False(string.IsNullOrWhiteSpace(AppSupport.CurrentVersion()));
}
