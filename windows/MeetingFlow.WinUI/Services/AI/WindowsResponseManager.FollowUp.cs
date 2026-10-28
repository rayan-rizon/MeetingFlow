using System.Net.Http;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    /// <summary>
    /// The follow-up email in the user's voice (macOS FollowUpEmailService): one
    /// metered openrouter_generate request through ai-proxy, under the same plan
    /// gate and credit hold as the notes (<see cref="MeetingInsightsCapability"/>).
    /// The prompt comes from the shared core.
    /// </summary>
    internal async Task<string> GenerateFollowUpEmailAsync(string prompt, CancellationToken cancellationToken)
    {
        var usageTicket = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            ProxyGenerationResult result = await GenerateViaProxyAsync(new ProxyRequestOptions(
                RequestTypeForModel(AppConfig.PrimaryGeminiModel, streaming: false),
                prompt,
                string.Empty,
                AppConfig.PrimaryGeminiModel,
                0.4,
                900,
                HttpCompletionOption.ResponseContentRead,
                cancellationToken)
            {
                Capability = MeetingInsightsCapability,
            });
            return result.Text;
        }
        finally
        {
            SubscriptionService.Shared.FinishMeteredAIRequest(usageTicket);
        }
    }
}
