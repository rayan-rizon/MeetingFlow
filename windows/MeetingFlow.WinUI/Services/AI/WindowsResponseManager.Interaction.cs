using System;
using System.Linq;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

internal sealed partial class WindowsResponseManager
{
    private sealed record VisualAnswer(Guid ResponseId, ConversationTurn Turn, string ImageBase64);
    private VisualAnswer? _visualAnswer;

    /// <summary>
    /// Rewrites the latest answer using the same focused interaction controls as
    /// macOS. This replaces the displayed answer; it is not a second interviewer
    /// turn and must never be routed through the silence/follow-up suggestion path.
    /// </summary>
    public void GenerateIntentResponse(string intent, string? displayedAnswer = null, Guid responseId = default)
    {
        if (!SupabaseService.Shared.IsAuthenticated || ReportIfBlocked())
        {
            return;
        }
        if (intent.StartsWith(MeetingTaskPrefix, StringComparison.Ordinal))
        {
            RunMeetingTask(intent[MeetingTaskPrefix.Length..], displayedAnswer);
            return;
        }

        lock (_requestLock)
        {
            if (_activeGenerationCts is not null || (responseId != Guid.Empty && responseId != _latestCompletedResponseId))
            {
                return;
            }
        }

        if (!SubscriptionService.Shared.TryBeginIntentClassification())
        {
            EventBus.Shared.PublishWarning(new WarningEvent("AI", "Answer refinement is cooling down. Try again shortly."));
            return;
        }

        _ = GenerateIntentResponseAsync(intent, displayedAnswer, responseId);
    }

    private async Task GenerateIntentResponseAsync(string intent, string? displayedAnswer, Guid expectedResponseId)
    {
        if (!CanBeginFocusedTask(expectedResponseId)) return;
        var (latestTurn, visual) = CurrentFocusedTarget();
        if (latestTurn is null || string.IsNullOrWhiteSpace(latestTurn.AiResponse)) return;
        var request = BuildFocusedRequest(intent, displayedAnswer, latestTurn, visual);
        var generation = BeginPrimaryGeneration();
        var responseId = generation.ResponseId;
        CaptureAnswerEvidence(responseId, latestTurn.Text, latestTurn.Id);
        var startedAt = DateTime.UtcNow;
        var completed = false;

        EventBus.Shared.PublishIntentGenerationState(true);

        var usageTicket = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            var result = await GenerateFocusedAnswerAsync(request.Plan, request.Model, visual?.ImageBase64, generation.Token);
            generation.Token.ThrowIfCancellationRequested();
            completed = await DeliverFocusedResultAsync(request, generation, result, request.Previous, startedAt);
        }
        catch (OperationCanceledException) when (generation.Token.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            ReportFocusedTaskFailure(responseId, ex);
        }
        finally
        {
            SubscriptionService.Shared.FinishMeteredAIRequest(usageTicket);
            CompleteFocusedTask(generation, completed, expectedResponseId);
        }
    }

    /// <summary>"Catch me up" (<c>recap</c>) and "Your question" (<c>discovery</c>), sent as
    /// <c>meeting-task:recap</c>. They summarise the meeting itself, so unlike the refine chips
    /// they need no answer on screen, only something said (macOS ResponseManager.runMeetingTask).</summary>
    public const string MeetingTaskPrefix = "meeting-task:";

    /// <summary>The newest thing anyone said, question or not: a catch-up must reach the
    /// latest line, not stop at the last question.</summary>
    private ConversationTurn? MeetingTaskTurn() => SnapshotSessionTurns().LastOrDefault(turn =>
        !string.Equals(turn.Speaker, "ai", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(turn.Text));

    private void RunMeetingTask(string task, string? displayedAnswer)
    {
        if (!CanBeginFocusedTask(Guid.Empty) || MeetingTaskTurn() is not { } turn) return;
        if (!SubscriptionService.Shared.TryBeginIntentClassification())
        {
            EventBus.Shared.PublishWarning(new WarningEvent("AI", "Answer refinement is cooling down. Try again shortly."));
            return;
        }
        _ = RunMeetingTaskAsync(task, displayedAnswer ?? string.Empty, turn);
    }

    private async Task RunMeetingTaskAsync(string task, string previous, ConversationTurn turn)
    {
        if (!CanBeginFocusedTask(Guid.Empty)) return;
        // A failed task restores the answer that was on screen, so its refine chips still work.
        Guid answerOnScreen;
        lock (_requestLock) answerOnScreen = _latestCompletedResponseId;
        var plan = ConversationContextManager.Shared.BuildFocusedAnswer(new(task, string.Empty, false), turn, previous);
        var request = new FocusedRequest(turn, ProfileManager.Shared.ActiveProfile, plan,
            SubscriptionService.Shared.EffectiveModel(_preferences.SelectedModel), null, previous);
        var generation = BeginPrimaryGeneration();
        var responseId = generation.ResponseId;
        CaptureAnswerEvidence(responseId, turn.Text, turn.Id);
        var startedAt = DateTime.UtcNow;
        var completed = false;
        EventBus.Shared.PublishIntentGenerationState(true);
        var usageTicket = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            var result = await GenerateFocusedAnswerAsync(plan, request.Model, null, generation.Token);
            generation.Token.ThrowIfCancellationRequested();
            completed = await DeliverFocusedResultAsync(request, generation, result, previous, startedAt);
        }
        catch (OperationCanceledException) when (generation.Token.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            ReportFocusedTaskFailure(responseId, ex);
        }
        finally
        {
            SubscriptionService.Shared.FinishMeteredAIRequest(usageTicket);
            CompleteFocusedTask(generation, completed, answerOnScreen);
        }
    }

    private sealed record FocusedRequest(ConversationTurn Turn, UserProfileModel Profile,
        uniffi.meeting_flow_core.FocusedAnswerPlan Plan, string Model, VisualAnswer? Visual, string Previous);

    private bool CanBeginFocusedTask(Guid expectedResponseId)
    {
        lock (_requestLock)
            return _activeGenerationCts is null &&
                (expectedResponseId == Guid.Empty || expectedResponseId == _latestCompletedResponseId);
    }

    private FocusedRequest BuildFocusedRequest(string intent, string? displayedAnswer, ConversationTurn turn, VisualAnswer? visual)
    {
        var note = NoteFromIntent(intent);
        var previous = string.IsNullOrWhiteSpace(displayedAnswer) ? turn.AiResponse! : displayedAnswer;
        var plan = ConversationContextManager.Shared.BuildFocusedAnswer(new(note is null ? intent : "note", note ?? string.Empty,
            visual is not null), turn, previous);
        return new(turn, ProfileManager.Shared.ActiveProfile, plan,
            SubscriptionService.Shared.EffectiveModel(_preferences.SelectedModel), visual, previous);
    }

    /// <summary>One shared decision (Rust <c>output_contract</c>, the same one macOS uses): deliver
    /// the spoken result, keep the answer on screen with a one-line note, or reject an unusable
    /// result. Returns whether a new answer was published.</summary>
    private async Task<bool> DeliverFocusedResultAsync(FocusedRequest request, ActiveGeneration generation,
        ProxyGenerationResult result, string previous, DateTime startedAt)
    {
        var delivery = uniffi.meeting_flow_core.MeetingFlowCoreMethods.FinalizeFocusedAnswer(
            new(result.Text, request.Plan, request.Profile.ToCoreProfile(), request.Turn.Text), previous);
        switch (delivery)
        {
            case uniffi.meeting_flow_core.FocusedDelivery.Deliver deliver:
                await PublishFocusedAnswerAsync(request, generation, result with { Text = deliver.text }, startedAt);
                return true;
            case uniffi.meeting_flow_core.FocusedDelivery.Keep keep:
                AppLogger.AI.Info($"Answer control kept the answer: {keep.reason}");
                if (_answerLifecycle.IsCurrent(generation.ResponseId))
                    EventBus.Shared.PublishWarning(new WarningEvent("Answer control",
                        uniffi.meeting_flow_core.MeetingFlowCoreMethods.FocusedKeepNotice(keep.reason)));
                return false;
            default:
                throw new InvalidOperationException("The answer control returned an incomplete result.");
        }
    }

    private async Task PublishFocusedAnswerAsync(FocusedRequest request, ActiveGeneration generation,
        ProxyGenerationResult result, DateTime startedAt)
    {
        var language = request.Plan.answerLanguage;
        var outputTokens = result.Usage?.CandidateTokens ?? EstimateTokens(result.Text, language);
        var inputTokens = result.Usage?.PromptTokens ?? EstimateTokens(request.Plan.prompt, language);
        if (request.Visual is { } visual)
        {
            visual.Turn.AiResponse = result.Text.Trim();
            _visualAnswer = visual with { ResponseId = generation.ResponseId };
        }
        var category = string.IsNullOrWhiteSpace(request.Turn.Category) ? "General" : request.Turn.Category;
        await PublishCompletedResponseAsync(generation.ResponseId, result.Text.Trim(), category,
            (long)(DateTime.UtcNow - startedAt).TotalMilliseconds, inputTokens, outputTokens,
            alternativeTexts: [], followUpSuggestions: [], billingModel: request.Model, isRefinement: true);
    }

    private (ConversationTurn? Turn, VisualAnswer? Visual) CurrentFocusedTarget()
    {
        var visual = _visualAnswer?.ResponseId == _latestCompletedResponseId ? _visualAnswer : null;
        return (visual?.Turn ?? LatestAnsweredTurn(), visual);
    }

    private ConversationTurn? LatestAnsweredTurn() => SnapshotSessionTurns().LastOrDefault(turn =>
        string.Equals(turn.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase) &&
        !string.IsNullOrWhiteSpace(turn.AiResponse));

    private async Task<ProxyGenerationResult> GenerateFocusedAnswerAsync(
        uniffi.meeting_flow_core.FocusedAnswerPlan plan, string model, string? image, System.Threading.CancellationToken token)
    {
        if (image is not null)
        {
            var text = await CodeAnalysisService.AskAboutImageAsync(new(plan.prompt, plan.systemInstruction, image,
                plan.temperature, (int)plan.maxOutputTokens), token);
            return new ProxyGenerationResult(text, null);
        }
        return await GenerateViaProxyAsync(new ProxyRequestOptions(RequestTypeForModel(model, streaming: false),
            plan.prompt, plan.systemInstruction, model, plan.temperature, (int)plan.maxOutputTokens,
            System.Net.Http.HttpCompletionOption.ResponseContentRead, token));
    }

    private void ReportFocusedTaskFailure(Guid responseId, Exception ex)
    {
        AppLogger.AI.Warning($"Answer refinement failed: {ex.Message}");
        if (!_answerLifecycle.IsCurrent(responseId)) return;
        EventBus.Shared.PublishError(new ErrorEvent("Answer control", "Couldn't update the answer. Your previous answer is still available. Try the control again."));
    }

    private void CompleteFocusedTask(ActiveGeneration generation, bool completed, Guid expectedResponseId)
    {
        lock (_requestLock)
        {
            // The native task slot also covers a stopped answer, whose lifecycle
            // identity has already been retired. A newer task owns its own UI.
            if (generation.Sequence != _generationSequence) return;
            if (!completed) _latestCompletedResponseId = expectedResponseId;
            CompletePrimaryGeneration(generation.Sequence);
            EventBus.Shared.PublishIntentGenerationState(false);
        }
    }

    /// <summary>Intent key that carries a typed note instead of a refine chip.</summary>
    public const string NoteIntentPrefix = "note:";

    private static string? NoteFromIntent(string intent) =>
        intent.StartsWith(NoteIntentPrefix, StringComparison.Ordinal) ? intent[NoteIntentPrefix.Length..].Trim() : null;

    /// <summary>macOS ResponseManager.steeringInstruction: the note is quoted as the user's own words.</summary>
    /// <remarks><paramref name="noteLanguage"/> is set only when the note is in another language than the answer on screen under Auto-detect.</remarks>
    internal static string SteeringInstruction(string note, string? noteLanguage = null) =>
        $"The user typed this note (their own words, not something said in the meeting): \"{note}\"\n" +
        "Rewrite your previous response so it follows the note, keeping it natural to say aloud. If the note is a new question rather than an instruction, answer that question instead. Use only facts from the profile, the meeting context, the previous response or the note itself." +
        (noteLanguage is null ? "" : $"\nThe note is written in {noteLanguage}. If it is a new question, answer it in {noteLanguage}.");

    /// <summary>
    /// The transcription misheard a word in the question. Save the corrected words to
    /// the transcript and answer the question as it was really asked (macOS correctQuestion).
    /// </summary>
    public async Task CorrectQuestionAsync(string corrected)
    {
        var clean = corrected.Trim();
        var latest = SnapshotSessionTurns().LastOrDefault(turn =>
            string.Equals(turn.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(turn.AiResponse));
        if (latest is null || clean.Length == 0 || clean == latest.Text || ReportIfBlocked()) return;
        lock (_requestLock) { if (_activeGenerationCts is not null) return; }
        if (!SubscriptionService.Shared.TryBeginRegeneration()) return;

        lock (_sessionTurnsLock)
        {
            var index = _sessionTurns.FindLastIndex(turn => turn.Id == latest.Id);
            if (index >= 0) _sessionTurns[index] = _sessionTurns[index].WithText(clean);
        }
        ConversationContextManager.Shared.CorrectTurnText(latest.Text, clean);
        var category = string.IsNullOrWhiteSpace(latest.Category) ? "General" : latest.Category;
        await GenerateResponseAsync(clean, category, latest.DetectedLanguage, new TurnAnalysis(UtteranceIntent.Question, category));
    }

    internal static string ScreenshotInstruction => uniffi.meeting_flow_core.MeetingFlowCoreMethods.VisualAnswerPlan(new("", 1, "", null)).systemSuffix;

    /// <summary>
    /// A question about an area of the screen the user selected (macOS askAboutImage).
    /// With no typed question, the area itself is the question.
    /// </summary>
    public async Task AskAboutImageAsync(string question, string imageBase64)
    {
        if (ReportIfBlocked(needsVision: true)) return;
        lock (_requestLock) { if (_activeGenerationCts is not null) return; }
        CancelPauseAnswer();
        var typed = question.Trim();
        var recent = string.Join("\n", SnapshotSessionTurns().Where(t => t.Speaker != "ai").TakeLast(8)
            .Select(t => $"{(t.Speaker == "candidate" ? "You" : "Speaker")}: {t.Text[..Math.Min(600, t.Text.Length)]}"));
        var profile = ProfileManager.Shared.ActiveProfile;
        // A typed question in another language than the answer's is named, as macOS does; nothing typed adds nothing.
        var languageLine = SpokenText.TypedQuestionLanguageLine(typed, WhisperService.GetCurrentLanguageCode(), profile.InterviewLanguage);
        var visualPlan = uniffi.meeting_flow_core.MeetingFlowCoreMethods.VisualAnswerPlan(new(typed, 1, recent, languageLine));
        var asked = visualPlan.asked;
        var prompt = visualPlan.prompt;
        var system = ConversationContextManager.Shared.BuildSystemInstruction(profile) + "\n\n" + visualPlan.systemSuffix;

        var generation = BeginPrimaryGeneration();
        EventBus.Shared.PublishResponseStarted(generation.ResponseId);
        var startedAt = DateTime.UtcNow;
        var usageTicket = SubscriptionService.Shared.BeginMeteredAIRequest();
        try
        {
            var text = await CodeAnalysisService.AskAboutImageAsync(new(prompt, system, imageBase64), generation.Token);
            generation.Token.ThrowIfCancellationRequested();
            if (!uniffi.meeting_flow_core.MeetingFlowCoreMethods.FocusedResponseIsUsable(text)) throw new InvalidOperationException("The screenshot question returned an incomplete answer.");
            var turn = new ConversationTurn { Text = asked, AiResponse = text.Trim(),
                DetectedLanguage = SpokenText.TypedLanguage(asked, WhisperService.GetCurrentLanguageCode(), profile.InterviewLanguage) };
            _visualAnswer = new(generation.ResponseId, turn, imageBase64);
            await PublishCompletedResponseAsync(
                generation.ResponseId, text.Trim(), "General",
                (long)(DateTime.UtcNow - startedAt).TotalMilliseconds,
                EstimateTokens(prompt, profile.InterviewLanguage), EstimateTokens(text, profile.InterviewLanguage),
                alternativeTexts: [], followUpSuggestions: [], billable: false);
        }
        catch (OperationCanceledException) when (generation.Token.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            AppLogger.AI.Warning($"Screenshot question failed: {ex.Message}");
            EventBus.Shared.PublishError(new ErrorEvent("AI", ErrorPresentation.Message(ex, "Couldn't read that area. Select it again and retry.")));
        }
        finally
        {
            SubscriptionService.Shared.FinishMeteredAIRequest(usageTicket);
            CompletePrimaryGeneration(generation.Sequence);
        }
    }

    /// <summary>
    /// A question the user typed before any answer exists. It is answered but never
    /// added to the transcript: nobody said it.
    /// </summary>
    public async Task AnswerTypedQuestionAsync(string question)
    {
        var clean = question.Trim();
        if (clean.Length < 2 || !_networkMonitor.IsConnected || !SubscriptionService.Shared.CanStartBillableRequest) return;
        lock (_requestLock) { if (_activeGenerationCts is not null) return; }
        if (!SubscriptionService.Shared.TryBeginRegeneration()) return;
        var category = _contextManager.Classify(clean).ToDisplayCategory();
        var profile = ProfileManager.Shared.ActiveProfile;
        await GenerateResponseAsync(clean, category,
            SpokenText.TypedLanguage(clean, WhisperService.GetCurrentLanguageCode(), profile.InterviewLanguage),
            new TurnAnalysis(UtteranceIntent.Question, category));
    }

}
