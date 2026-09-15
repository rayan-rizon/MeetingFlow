using System.Xml.Linq;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// Structural contract for the Windows sign-in screen against macOS
/// <c>UI/Auth/AuthGateView.swift</c> + <c>UI/Auth/AuthFormCard.swift</c>.
///
/// These are layout assertions, not rendering proof: they pin the pieces macOS
/// has so a future edit cannot quietly drop them again.
/// </summary>
public sealed class AuthWindowLayoutTests
{
    private static XDocument LoadAuthWindow() =>
        XDocument.Load(Path.Combine(AppContext.BaseDirectory, "AuthWindow.xaml"));

    private static string[] NamedElements(XDocument doc)
    {
        var x = XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml");
        return doc.Descendants()
            .Select(element => element.Attribute(x + "Name")?.Value)
            .Where(name => !string.IsNullOrEmpty(name))
            .Select(name => name!)
            .ToArray();
    }

    [Fact]
    public void HeroCarriesTheThreeFeaturePills()
    {
        var names = NamedElements(LoadAuthWindow());

        // macOS AuthGateView: featurePill(waveform, "Live transcription"),
        // (sparkles, "AI answers"), (eye.slash, "Invisible").
        Assert.Contains("PillTranscription", names);
        Assert.Contains("PillAnswers", names);
        Assert.Contains("PillInvisible", names);

        string xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "AuthWindow.xaml"));
        Assert.Contains("Live transcription", xaml, StringComparison.Ordinal);
        Assert.Contains("AI answers", xaml, StringComparison.Ordinal);
        Assert.Contains("Invisible", xaml, StringComparison.Ordinal);
    }

    [Fact]
    public void FormUsesTheSharedAuthFieldAndStrengthMeter()
    {
        var names = NamedElements(LoadAuthWindow());

        // Icon fields with a reveal toggle, not bare TextBox/PasswordBox.
        Assert.Contains("FullNameField", names);
        Assert.Contains("EmailField", names);
        Assert.Contains("PasswordField", names);
        Assert.Contains("ConfirmPasswordField", names);
        // Sign-up strength meter (macOS passwordStrengthBar).
        Assert.Contains("StrengthBar", names);

        string xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "AuthWindow.xaml"));
        Assert.Contains("controls:AuthTextField", xaml, StringComparison.Ordinal);
        Assert.Contains("controls:PasswordStrengthBar", xaml, StringComparison.Ordinal);
        // Real multi-colour Google mark, not a gradient-filled letter "G".
        Assert.Contains("controls:GoogleLogoView", xaml, StringComparison.Ordinal);
    }

    [Fact]
    public void ForgotPasswordLinkIsBoundToANotifyingSignInFlag()
    {
        string xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "AuthWindow.xaml"));

        // Was bound to a non-notifying code-behind `IsNotSignUp` getter, which
        // the XAML compiler flagged as WMC1506 and which left the link visible
        // after switching to sign-up.
        Assert.Contains("ViewModel.IsSignIn, Mode=OneWay", xaml, StringComparison.Ordinal);
        Assert.DoesNotContain("IsNotSignUp", xaml, StringComparison.Ordinal);
    }

    [Fact]
    public void BackgroundKeepsOneWarmBrandGlowAndNoCoolBlobs()
    {
        string xaml = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "AuthWindow.xaml"));
        var names = NamedElements(LoadAuthWindow());

        Assert.Contains("BrandGlow", names);
        Assert.Contains("BackgroundRamp", names);

        // macOS deliberately replaced the blue-leaning near-black and the
        // multi-colour blobs with one #FF5500 source over a warm ramp.
        Assert.DoesNotContain("7DD3FC", xaml, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("BlueGlow", names);
        Assert.DoesNotContain("TealGlow", names);
        Assert.DoesNotContain("PurpleGlow", names);
    }

    [Fact]
    public void EveryInteractiveControlIsNamedForAssistiveTechnology()
    {
        var doc = LoadAuthWindow();
        var ns = XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml/presentation");
        string[] interactive = ["Button", "HyperlinkButton", "ToggleButton", "ComboBox", "CheckBox"];

        var unnamed = doc.Descendants()
            .Where(element => element.Name.Namespace == ns && interactive.Contains(element.Name.LocalName))
            .Where(element =>
                element.Attribute("AutomationProperties.Name") is null &&
                element.Attribute("Content") is null)
            .Select(element => element.Attribute(XNamespace.Get("http://schemas.microsoft.com/winfx/2006/xaml") + "Name")?.Value ?? element.Name.LocalName)
            .ToArray();

        Assert.Empty(unnamed);
    }
}
