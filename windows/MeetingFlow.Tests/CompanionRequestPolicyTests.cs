using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public class CompanionRequestPolicyTests
{
    private static string Request(string? host, string? origin = null, string target = "/ws")
    {
        var lines = new System.Collections.Generic.List<string> { $"GET {target} HTTP/1.1" };
        if (host is not null) lines.Add($"Host: {host}");
        if (origin is not null) lines.Add($"Origin: {origin}");
        return string.Join("\r\n", lines) + "\r\n\r\n";
    }

    [Theory]
    [InlineData("192.168.1.20:49152")]
    [InlineData("10.0.0.5")]
    [InlineData("localhost:8080")]
    [InlineData("LOCALHOST")]
    [InlineData("[::1]:3000")]
    [InlineData("[fe80::1%en0]:49152")]
    public void numeric_and_local_hosts_are_served(string host) =>
        Assert.True(CompanionRequestPolicy.HasLocalHost(Request(host)), host);

    [Theory]
    [InlineData("evil.example.com")]
    [InlineData("evil.example.com:49152")]
    [InlineData("192.168.1.20.evil.com")]
    [InlineData("0x7f000001")]
    [InlineData("999.1.1.1")]
    [InlineData("192.168.1.20:")]
    [InlineData("192.168.1.20:abc")]
    [InlineData("[not-an-ip]")]
    [InlineData("")]
    [InlineData(null)]
    public void hostnames_and_missing_hosts_are_refused(string? host) =>
        Assert.False(CompanionRequestPolicy.HasLocalHost(Request(host)), host ?? "<none>");

    [Fact]
    public void browser_websockets_must_be_same_origin()
    {
        Assert.True(CompanionRequestPolicy.IsSameOriginIfPresent(Request("192.168.1.20:49152", "http://192.168.1.20:49152")));
        Assert.True(CompanionRequestPolicy.IsSameOriginIfPresent(Request("192.168.1.20:49152")), "native clients send no Origin");
        Assert.False(CompanionRequestPolicy.IsSameOriginIfPresent(Request("192.168.1.20:49152", "https://evil.example")));
        Assert.False(CompanionRequestPolicy.IsSameOriginIfPresent(Request("192.168.1.20:49152", "http://192.168.1.20:1")));
        Assert.False(CompanionRequestPolicy.IsSameOriginIfPresent(Request("192.168.1.20:49152", "null")));
    }

    [Fact]
    public void only_the_documented_page_is_served()
    {
        Assert.True(CompanionRequestPolicy.IsCompanionPageRequest(Request("localhost", target: "/")));
        Assert.False(CompanionRequestPolicy.IsCompanionPageRequest(Request("localhost", target: "/favicon.ico")));
        Assert.False(CompanionRequestPolicy.IsCompanionPageRequest(Request("localhost", target: "/internal")));
        Assert.False(CompanionRequestPolicy.IsCompanionPageRequest("POST / HTTP/1.1\r\nHost: localhost\r\n\r\n"));
    }

    [Fact]
    public void the_page_cannot_be_framed_or_load_remote_content()
    {
        Assert.Contains("frame-ancestors 'none'", CompanionRequestPolicy.ContentSecurityPolicy);
        Assert.Contains("default-src 'none'", CompanionRequestPolicy.ContentSecurityPolicy);
        Assert.DoesNotContain("http://", CompanionRequestPolicy.ContentSecurityPolicy);
        Assert.DoesNotContain("https://", CompanionRequestPolicy.ContentSecurityPolicy);
    }
}
