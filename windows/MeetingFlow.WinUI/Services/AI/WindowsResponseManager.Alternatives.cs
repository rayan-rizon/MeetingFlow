using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    private CancellationTokenSource? _alternativesCts;
    private Guid _latestCompletedResponseId;

    public void GenerateAlternatives(Guid responseId)
    {
        CancellationTokenSource cancellation;
        ConversationTurn? turn;
        lock (_requestLock)
        {
            if (responseId == Guid.Empty || responseId != _latestCompletedResponseId ||
                _activeGenerationCts is not null || _alternativesCts is not null) return;
            turn = SnapshotSessionTurns().LastOrDefault(t => t.Speaker == "interviewer" && !string.IsNullOrWhiteSpace(t.AiResponse));
            if (turn is null) return;
            cancellation = _alternativesCts = new CancellationTokenSource();
        }
        EventBus.Shared.PublishAlternativesUpdated(new(responseId, true, []));
        _ = LoadAlternativesAsync(responseId, turn.Text, turn.Category ?? "General", turn.AiResponse!, cancellation);
    }

    private async Task LoadAlternativesAsync(Guid responseId, string question, string category, string primary, CancellationTokenSource cancellation)
    {
        try
        {
            var profile = ProfileManager.Shared.ActiveProfile;
            var analysis = AnalyzeTurn(question, category);
            var policy = AdaptiveResponsePolicy.Resolve(question, analysis.Intent.ToString(), category, profile);
            var texts = await GenerateAlternativesAsync(BuildPrompt(question, category, profile.InterviewLanguage, profile, analysis, policy),
                ConversationContextManager.Shared.BuildSystemInstruction(profile), AppConfig.PrimaryGeminiModel,
                Math.Min(GetTemperatureForTurn(profile.MeetingType, analysis.Intent) + .1, 1), policy.AlternativeMaxOutputTokens,
                primary, cancellation.Token);
            cancellation.Token.ThrowIfCancellationRequested();
            EventBus.Shared.PublishAlternativesUpdated(new(responseId, false, texts,
                texts.Count == 0 ? "No distinct alternates were returned. Try again." : null));
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (Exception ex)
        {
            if (!cancellation.IsCancellationRequested)
                EventBus.Shared.PublishAlternativesUpdated(new(responseId, false, [], ErrorPresentation.Message(ex)));
        }
        finally
        {
            lock (_requestLock) { if (ReferenceEquals(_alternativesCts, cancellation)) _alternativesCts = null; }
            cancellation.Dispose();
        }
    }
}
