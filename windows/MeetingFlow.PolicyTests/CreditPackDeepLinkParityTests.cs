using System.IO;
using System.Text.RegularExpressions;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// macOS passes <c>success_url</c> = <c>meetingflow://subscription/success?purchase=pack</c>
/// for credit pack checkout and uses the query parameter to differentiate pack vs plan
/// returns, then polls <c>packCreditsAvailable</c> with backoff [1, 2, 3, 4, 5].
///
/// Windows must pass the same <c>?purchase=pack</c> query parameter and parse it in
/// <c>HandleSubscriptionActivation</c> to use targeted credit-pack polling.
/// </summary>
public sealed class CreditPackDeepLinkParityTests
{
    private static readonly string WinUIRoot = Path.GetFullPath(
        Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "MeetingFlow.WinUI"));

    private static string ReadSource(string relativePath)
    {
        var path = Path.Combine(WinUIRoot, relativePath);
        Assert.True(File.Exists(path), $"Source file not found: {path}");
        return File.ReadAllText(path);
    }

    [Fact]
    public void SubscriptionService_CreditPackCheckoutUrl_IncludesPurchasePackParameter()
    {
        var source = ReadSource("Services/Infrastructure/SubscriptionService.cs");
        // macOS L961: "success_url": "meetingflow://subscription/success?purchase=pack"
        Assert.Contains("success?purchase=pack", source);
    }

    [Fact]
    public void AppActivation_ParsesPurchasePackQueryParameter()
    {
        var source = ReadSource("App.Activation.cs");
        // Must parse the query to detect purchase=pack
        Assert.Contains("purchase", source);
        Assert.Matches(new Regex(@"purchase.*pack|pack.*purchase"), source);
    }

    [Fact]
    public void AppActivation_UsesCreditPackPollingBackoff()
    {
        var source = ReadSource("App.Activation.cs");
        // macOS uses [1, 2, 3, 4, 5] delays for credit pack polling
        // Must have the pack-specific delays rather than generic [3, 6]
        Assert.Matches(new Regex(@"\b1\b.*\b2\b.*\b3\b.*\b4\b.*\b5\b"), source);
    }

    [Fact]
    public void AppActivation_SurfacesPrimaryUiWhenRelaunchedWithoutUri()
    {
        var activation = ReadSource("App.Activation.cs");
        Assert.Contains("RevealPrimaryUiFromReactivation", activation);
        Assert.Contains("ClearHiddenByUser()", activation);
        Assert.Contains("RevealOverlay()", activation);
        Assert.Contains("SetCloaked", activation);

        var program = ReadSource("Program.cs");
        Assert.Contains("AllowSetForegroundWindow(mainInstance.ProcessId);", program);

        var shell = ReadSource("App.Shell.cs");
        Assert.Contains("SetCloaked(_overlayWindow, false)", shell);
    }
}
