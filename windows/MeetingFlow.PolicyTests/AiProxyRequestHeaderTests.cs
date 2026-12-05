using Xunit;

namespace MeetingFlow.PolicyTests;

/// The system prompt goes in the request body (system_instruction), as macOS sends it. The Windows client
/// also sent it base64 in an x-system-instruction header the proxy never reads; once the prompt grew past
/// the gateway's header limit every live answer failed with an HTML "400 Bad Request" (2026-12-06).
public sealed class AiProxyRequestHeaderTests
{
    [Fact]
    public void SystemPromptIsNeverSentAsAHeader()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null && !Directory.Exists(Path.Combine(dir.FullName, "MeetingFlow.WinUI", "Services"))) dir = dir.Parent;
        var services = Path.Combine(dir!.FullName, "MeetingFlow.WinUI", "Services");
        var offenders = Directory.GetFiles(services, "*.cs", SearchOption.AllDirectories)
            .Where(f => File.ReadAllText(f).Contains("\"x-system-instruction\""))
            .Select(Path.GetFileName)
            .ToArray();
        Assert.Empty(offenders);
    }
}
