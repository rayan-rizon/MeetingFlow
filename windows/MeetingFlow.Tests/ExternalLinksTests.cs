using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public class ExternalLinksTests
{
    [Theory]
    [InlineData("https://checkout.stripe.com/c/pay/cs_test_123#fid")]
    [InlineData("https://billing.stripe.com/p/session/abc")]
    [InlineData("  https://www.notion.so/Page-1f2e3d4c5b6a7980a1b2c3d4e5f60718  ")]
    public void ordinary_https_links_open(string value)
    {
        Assert.True(ExternalLinks.TryGetHttps(value, out var uri));
        Assert.Equal("https", uri.Scheme);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("http://example.com/")]
    [InlineData("file:///C:/Windows/System32/calc.exe")]
    [InlineData("\\\\evil\\share\\payload.exe")]
    [InlineData("C:\\Windows\\System32\\calc.exe")]
    [InlineData("calc.exe")]
    [InlineData("ms-msdt:/id PCWDiagnostic")]
    [InlineData("search-ms:query=x")]
    [InlineData("javascript:alert(1)")]
    [InlineData("https://user:pass@example.com/")]
    [InlineData("https:///nohost")]
    public void anything_that_could_run_local_code_is_refused(string? value)
    {
        Assert.False(ExternalLinks.TryGetHttps(value, out _));
        Assert.Throws<System.InvalidOperationException>(() => ExternalLinks.OpenInBrowser(value));
    }
}
