using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using CoreContextManager = uniffi.meeting_flow_core.ContextManager;
using CoreConversationTurn = uniffi.meeting_flow_core.ConversationTurn;
using CoreSpeakerLabel = uniffi.meeting_flow_core.SpeakerLabel;

namespace MeetingFlow.WinUI.Services;

// ── Conversation Turn ─────────────────────────────────────────────────────────

/// <summary>
/// Where an utterance was captured. A microphone-only turn is never proof of who
/// spoke: remote call audio can leak into a mic when direct system-audio capture
/// is off. Mirrors macOS <c>TranscriptSource</c>.
/// </summary>
[System.Text.Json.Serialization.JsonConverter(typeof(System.Text.Json.Serialization.JsonStringEnumConverter))]
public enum TranscriptSource
{
    Microphone,
    SystemAudio,
    MicrophoneOnly,
    Generated,
}

/// <summary>
/// Represents a single turn in the conversation (interviewer, candidate, or AI).
/// </summary>
public sealed class ConversationTurn
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string? SpeakerIdentityId { get; init; }
    public int? VoiceNumber { get; set; }
    public string? SpeakerName { get; set; }
    public bool? SpeakerNameAppliesToVoice { get; set; }
    public string DisplaySpeaker => !string.IsNullOrWhiteSpace(SpeakerName) ? SpeakerName : SpeakerIdentityId is { } identity ? "Voice " + (VoiceNumber?.ToString() ?? identity.Split(':').Last()) : IsUnattributedMicrophone ? "Microphone" : Speaker == "candidate" ? "You" : Speaker == "ai" ? "AI" : "Speaker";
    public string Speaker { get; init; } = "interviewer";   // "interviewer" | "candidate" | "ai"
    public string Text { get; init; } = string.Empty;
    public DateTime Timestamp { get; init; } = DateTime.UtcNow;
    public float Confidence { get; init; } = 1f;
    public string DetectedLanguage { get; init; } = "en";

    /// <summary>Capture provenance. Sessions saved before this field existed read as <see cref="TranscriptSource.Microphone"/>.</summary>
    public TranscriptSource Source { get; init; } = TranscriptSource.Microphone;

    /// <summary>True for microphone audio captured while speaker capture was not running.</summary>
    public bool IsUnattributedMicrophone => Source == TranscriptSource.MicrophoneOnly;

    /// <summary>Primary mutable category — set by WindowsResponseManager, ResponseAnalyzer, etc.</summary>
    public string? Category { get; set; } = "unknown";

    /// <summary>macOS-parity name for Category — read-only alias.</summary>
    public string QuestionCategory => Category ?? "unknown";

    public string UtteranceIntent { get; set; } = "question";
    public string? AiResponse { get; set; }

    /// <summary>
    /// Silence before this turn as the live provider measured it (macOS
    /// <c>pauseBefore</c>). Live only, never saved: unlike the local onset, a
    /// lagging lane does not skew it.
    /// </summary>
    [System.Text.Json.Serialization.JsonIgnore]
    public double? PauseBefore { get; init; }

    public bool IsUsable => !string.IsNullOrWhiteSpace(Text) && Text.Trim().Length > 2;

    /// <summary>The same turn with words the user corrected (a misheard term); everything else stays as captured.</summary>
    public ConversationTurn WithText(string text) => new()
    {
        Id = Id, SpeakerIdentityId = SpeakerIdentityId, VoiceNumber = VoiceNumber, SpeakerName = SpeakerName,
        SpeakerNameAppliesToVoice = SpeakerNameAppliesToVoice, Speaker = Speaker, Text = text, Timestamp = Timestamp,
        Confidence = Confidence, DetectedLanguage = DetectedLanguage, Source = Source, Category = Category,
        UtteranceIntent = UtteranceIntent, AiResponse = AiResponse,
    };
}

// ── Context Manager ───────────────────────────────────────────────────────────

/// <summary>
/// Maintains rolling conversation history, builds system prompts, and assembles
/// per-turn prompts for Gemini.
/// Full port of ConversationContextManager.swift (macOS) — all prompt templates
/// are character-for-character faithful to the macOS source of truth.
/// </summary>
public sealed class ConversationContextManager
{
    public static readonly ConversationContextManager Shared = new();
    private ConversationContextManager() { }

    // Shared Rust core that owns the byte-exact prompt assembly. This class keeps
    // its history/dedup/observable/UI state; prompt strings come from here.
    // Mirrors macOS 07300c99.
    private readonly CoreContextManager _core = new CoreContextManager();

    // ── State ─────────────────────────────────────────────────────────────

    private readonly List<ConversationTurn> _history = new();
    private readonly HashSet<Guid> _pinnedTurnIds = new();
    private string? _screenContext;
    private int? _previousScreenContextHash;

    // System prompt cache
    private string? _cachedSystemPrompt;
    private int _cachedProfileHash;

    // History section cache
    private string? _cachedHistorySection;
    private int _cachedHistoryHash;

    private string? _historicalSummary;
    private string _detectedLanguage = "en";

    private readonly object _lock = new();

    // Matches the STT source-reconciliation window: a system-audio final can
    // arrive several seconds after the mic-bleed final on a slow engine.
    private const double CrossSpeakerDeduplicationWindow = 8.0; // seconds
    private const double CrossSpeakerSimilarityThreshold = 0.65;
    private const double CrossSpeakerSequenceThreshold = 0.60;
    private const int ShortTurnTokenCount = 4;
    private const double ShortTurnDeduplicationWindow = 1.5; // seconds

    // The human turn added last and when. Not the last history entry: history
    // is in spoken order, so a fragment's answer can sort after a continuation
    // that began before the answer arrived.
    // Kept per speaker: the candidate's long line, begun before the speaker's
    // question and committed between its two halves, made the second half look
    // like a new turn and it was answered on its own.
    private readonly Dictionary<string, (Guid Id, DateTime AddedAt)> _lastHumanTurn = new();

    /// Negation words that flip a sentence's meaning while leaving its
    /// vocabulary almost untouched — invisible to any set-based similarity.
    private static readonly HashSet<string> NegationTokens = new(StringComparer.OrdinalIgnoreCase)
    {
        "not", "no", "never", "dont", "doesnt", "didnt", "cant", "cannot", "wont", "shouldnt",
        "wouldnt", "isnt", "arent", "wasnt", "werent", "nothing", "nobody", "neither", "nor",
        "without"
    };

    // ── Public API ────────────────────────────────────────────────────────

    /// <summary>Raised on the UI dispatcher after the authoritative history changes.</summary>
    public event Action? HistoryChanged;

    public IReadOnlyList<ConversationTurn> History
    {
        get { lock (_lock) { return _history.ToList().AsReadOnly(); } }
    }

    public int TurnCount { get { lock (_lock) { return _history.Count; } } }
    public string DetectedLanguage { get { lock (_lock) { return _detectedLanguage; } } }

    /// <summary>
    /// Everything the model was shown that counts as something a person said —
    /// transcript, rolled-up summary and shared screen. Used to check that
    /// figures in an answer were actually mentioned; deliberately excludes the
    /// prompt scaffolding, whose own numbers are instructions, not meeting facts.
    /// Mirrors macOS <c>ConversationContextManager.groundingContext</c>.
    /// </summary>
    public string GroundingContext => GroundingText(includeAnswers: true);

    /// <summary>
    /// What people said and showed, without our own answers: a figure an answer
    /// got wrong must not vouch for itself in the next one.
    /// </summary>
    public string HumanGroundingContext => GroundingText(includeAnswers: false);

    private string GroundingText(bool includeAnswers)
    {
        lock (_lock)
        {
            var parts = new List<string>();
            if (!string.IsNullOrEmpty(_historicalSummary))
            {
                parts.Add(_historicalSummary);
            }
            parts.AddRange(_history.Where(turn => includeAnswers || turn.Speaker != "ai").Select(turn => turn.Text));
            if (!string.IsNullOrWhiteSpace(_screenContext))
            {
                parts.Add(_screenContext);
            }
            // Figures quoted from the user's reference documents are grounded too.
            parts.AddRange(ReferenceDocumentStore.Shared.Documents.Select(d => d.Text));
            return string.Join("\n", parts);
        }
    }

    public IReadOnlyList<ConversationTurn> PinnedTurns
    {
        get
        {
            lock (_lock)
            {
                return _history.Where(t => _pinnedTurnIds.Contains(t.Id)).ToList().AsReadOnly();
            }
        }
    }

    private readonly Dictionary<string, int> _voiceNumbers = new();

    /// <summary>
    /// Returns the turn as stored: <paramref name="turn"/>, or the earlier turn
    /// it continued (same id as that turn), which is what the AI should answer.
    /// A dropped repeat comes back as passed in and is not in the history.
    /// </summary>
    public ConversationTurn AddTurn(ConversationTurn turn, DateTime? now = null)
    {
        var addedAt = now ?? DateTime.UtcNow;
        ConversationTurn stored = turn;
        lock (_lock)
        {
            // Before the continuation check, which would join the repeat onto
            // the line it repeats. Asked again after someone answered, it is a new turn.
            if (turn.Speaker == "interviewer" && _history.Any(t => t.Speaker == "interviewer"
                    && Math.Abs((t.Timestamp - turn.Timestamp).TotalSeconds) <= TurnContinuationPolicy.RepeatedCaptureWindow
                    && !_history.Any(c => c.Speaker == "candidate" && c.Timestamp > t.Timestamp && c.Timestamp < turn.Timestamp)
                    && IsRepeatedCapture(t.Text, turn.Text)))
            {
                AppLogger.Core.Info("Context: dropped a repeat of the speaker's last line");
                var droppedId = turn.Id;
                EventBus.DispatchUI(() => TurnDropped?.Invoke(droppedId));
                return turn;
            }
            if (turn.SpeakerIdentityId is { } voice) {
                if (!_voiceNumbers.ContainsKey(voice)) _voiceNumbers[voice] = _voiceNumbers.Values.DefaultIfEmpty().Max() + 1;
                turn.VoiceNumber = _voiceNumbers[voice];
            }
            if (_lastHumanTurn.TryGetValue(turn.Speaker, out var last)
                && _history.FindLastIndex(t => t.Id == last.Id) is var index and >= 0
                && !SomeoneElseSpokeSince(_history[index], _history)
                && ContinuedTurn(_history[index], turn, last.AddedAt, addedAt) is { } continued)
            {
                _history[index] = continued;
                _lastHumanTurn[turn.Speaker] = (continued.Id, addedAt);
                InvalidatePromptCache();
                AppLogger.Core.Info($"Context: continued previous turn (+{SpokenText.WordCount(turn.Text)} words)");
                stored = continued;
                var (continuedId, incomingId, text) = (continued.Id, turn.Id, continued.Text);
                EventBus.DispatchUI(() => TurnContinued?.Invoke(continuedId, incomingId, text));
            }
            else
            {
                stored = AddResolvedTurn(turn, addedAt);
            }
        }
        EventBus.DispatchUI(() => HistoryChanged?.Invoke());
        return stored;
    }

    private ConversationTurn AddResolvedTurn(ConversationTurn turn, DateTime addedAt)
    {
        // Cross-speaker deduplication: drop or replace near-duplicate turns
        // within the 3-second window (macOS parity)
        var decision = ResolveIncomingTurn(turn);
        ConversationTurn stored = turn;
        switch (decision.Action)
        {
            case TurnAction.Drop:
                AppLogger.Core.Info("Context: dropped cross-speaker duplicate turn");
                return turn;
            case TurnAction.Replace when decision.Index.HasValue:
                _history.RemoveAt(decision.Index.Value);
                InsertChronologically(decision.ReplacedTurn!);
                stored = decision.ReplacedTurn!;
                break;
            case TurnAction.Append:
            default:
                InsertChronologically(turn);
                break;
        }
        if (stored.Speaker is "interviewer" or "candidate")
            _lastHumanTurn[stored.Speaker] = (stored.Id, addedAt);

        if (turn.Confidence > 0.7f)
            _detectedLanguage = turn.DetectedLanguage;

        if (turn.SpeakerIdentityId != null) {
            var previous = _history.LastOrDefault(t => t.Id != turn.Id && t.SpeakerIdentityId == turn.SpeakerIdentityId && t.SpeakerNameAppliesToVoice == true);
            if (previous != null) { turn.SpeakerName = previous.SpeakerName; turn.SpeakerNameAppliesToVoice = true; }
        }
        PruneHistoryIfNeeded();
        InvalidatePromptCache();
        return stored;
    }

    /// <summary>
    /// <paramref name="previous"/> continued by <paramref name="incoming"/>, or
    /// null when <paramref name="incoming"/> is a turn of its own. Only the
    /// streamed lanes qualify: a <see cref="TranscriptSource.Microphone"/> turn
    /// may still be reclaimed whole as speaker bleed, taking anything merged
    /// into it along.
    /// </summary>
    internal static ConversationTurn? ContinuedTurn(
        ConversationTurn previous, ConversationTurn incoming, DateTime? previousAddedAt, DateTime now)
    {
        if (previousAddedAt is not { } addedAt
            || previous.Speaker != incoming.Speaker
            || previous.Speaker is not ("interviewer" or "candidate")
            || previous.Source != incoming.Source
            || incoming.Source is not (TranscriptSource.SystemAudio or TranscriptSource.MicrophoneOnly))
            return null;
        // Soniox's speaker label flips sentence to sentence: a question that
        // follows a question this closely joins it whatever its label.
        if (previous.SpeakerIdentityId != incoming.SpeakerIdentityId
            && !TurnContinuationPolicy.JoinsAcrossVoices(
                incoming.PauseBefore,
                TurnContinuationPolicy.IsShortReply(SpokenText.WordCount(incoming.Text), incoming.UtteranceIntent == "question")))
            return null;
        var addition = incoming.Text.Trim();
        if (addition.Length == 0
            || !TurnContinuationPolicy.Continues(
                incoming.PauseBefore,
                (incoming.Timestamp - addedAt).TotalSeconds,
                (now - addedAt).TotalSeconds,
                SpokenText.WordCount(previous.Text) + SpokenText.WordCount(addition)))
            return null;

        return new ConversationTurn
        {
            Id = previous.Id, SpeakerIdentityId = previous.SpeakerIdentityId, VoiceNumber = previous.VoiceNumber,
            SpeakerName = previous.SpeakerName, SpeakerNameAppliesToVoice = previous.SpeakerNameAppliesToVoice,
            Speaker = previous.Speaker, Text = TurnContinuationPolicy.JoinedText(previous.Text, addition), Timestamp = previous.Timestamp,
            Confidence = Math.Min(previous.Confidence, incoming.Confidence), DetectedLanguage = incoming.DetectedLanguage,
            Source = previous.Source, Category = previous.Category, UtteranceIntent = previous.UtteranceIntent,
        };
    }

    /// <summary>
    /// The turn a new line from <paramref name="speaker"/> would continue and when
    /// it was added, or null when someone else has spoken since. The transcript
    /// streams the continuing words inside that turn's bubble.
    /// </summary>
    /// <summary>
    /// A turn joined the earlier one (continued id, incoming id, merged text). The
    /// transcript folds the incoming line into the earlier bubble.
    /// </summary>
    public event Action<Guid, Guid, string>? TurnContinued;

    /// <summary>A repeat of the speaker's last line was dropped (its id); the transcript removes its bubble.</summary>
    public event Action<Guid>? TurnDropped;

    private static bool IsRepeatedCapture(string existing, string incoming)
        => !PolarityDiffers(existing, incoming) && !AddsNewFigure(existing, incoming)
            && TurnContinuationPolicy.IsRepeatedCapture(NormalizedTokenSequence(existing), NormalizedTokenSequence(incoming));

    public (Guid Id, DateTime AddedAt)? ContinuableTurn(string speaker)
    {
        lock (_lock)
        {
            if (!_lastHumanTurn.TryGetValue(speaker, out var last)) return null;
            var turn = _history.LastOrDefault(t => t.Id == last.Id);
            return turn is null || SomeoneElseSpokeSince(turn, _history) ? null : last;
        }
    }

    /// <summary>Another person began speaking after <paramref name="turn"/> began.</summary>
    internal static bool SomeoneElseSpokeSince(ConversationTurn turn, IEnumerable<ConversationTurn> history)
        => history.Any(t => t.Speaker != turn.Speaker && t.Speaker != "ai" && t.Timestamp > turn.Timestamp);

    /// <summary>
    /// Remove an answer the AI gave to half a question once the whole question
    /// has been answered.
    /// </summary>
    public void RemoveAnswer(Guid id)
    {
        lock (_lock)
        {
            int index = _history.FindIndex(t => t.Id == id && t.Speaker == "ai");
            if (index < 0) return;
            _history.RemoveAt(index);
            InvalidatePromptCache();
        }
        EventBus.DispatchUI(() => HistoryChanged?.Invoke());
    }

    public void TogglePin(Guid turnId)
    {
        lock (_lock)
        {
            if (!_pinnedTurnIds.Add(turnId))
                _pinnedTurnIds.Remove(turnId);
        }
    }

    public void SetScreenContext(string? context)
    {
        lock (_lock)
        {
            _screenContext = context;
            // Invalidate history cache — screen context is part of the user prompt
            _cachedHistorySection = null;
        }
    }

    public void InvalidateSystemPromptCache()
    {
        lock (_lock)
        {
            _cachedSystemPrompt = null;
            _cachedProfileHash = 0;
        }
    }

    public void NameSpeaker(Guid id, string name, bool allVoice) {
        lock (_lock) {
            var selected = _history.FirstOrDefault(t => t.Id == id);
            if (selected is null) return;
            foreach (var turn in _history.Where(t => t.Id == id || (allVoice && selected.SpeakerIdentityId != null && t.SpeakerIdentityId == selected.SpeakerIdentityId))) { turn.SpeakerName = string.IsNullOrWhiteSpace(name) ? null : name; turn.SpeakerNameAppliesToVoice = allVoice; }
            _cachedHistorySection = null;
        }
    }

    public void Clear()
    {
        lock (_lock)
        {
            _history.Clear();
            _voiceNumbers.Clear();
            _lastHumanTurn.Clear();
            _pinnedTurnIds.Clear();
            _screenContext = null;
            _historicalSummary = null;
            _cachedSystemPrompt = null;
            _cachedHistorySection = null;
            AppLogger.Core.Info("Conversation context cleared for new session");
        }
        EventBus.DispatchUI(() => HistoryChanged?.Invoke());
    }

    /// <summary>
    /// The user corrected words the transcription misheard (macOS correctTurnText).
    /// The transcript, saved meeting and later prompts all read the corrected text.
    /// </summary>
    public void CorrectTurnText(string originalText, string correctedText)
    {
        var clean = correctedText.Trim();
        if (clean.Length == 0 || clean == originalText) return;
        lock (_lock)
        {
            var index = _history.FindLastIndex(t => t.Speaker != "ai" && t.Text == originalText);
            if (index < 0) return;
            _history[index] = _history[index].WithText(clean);
            InvalidatePromptCache();
        }
        EventBus.DispatchUI(() => HistoryChanged?.Invoke());
    }

    /// <summary>
    /// Takes a turn out of the conversation: the mic's copy of the speaker's words,
    /// recognised only once their own lane caught up (macOS removeTurn). The
    /// transcript removes its bubble.
    /// </summary>
    public bool RemoveTurn(Guid id)
    {
        lock (_lock)
        {
            var index = _history.FindIndex(t => t.Id == id && t.Speaker != "ai");
            if (index < 0) return false;
            var removed = _history[index];
            _history.RemoveAt(index);
            if (_lastHumanTurn.TryGetValue(removed.Speaker, out var last) && last.Id == id) _lastHumanTurn.Remove(removed.Speaker);
            _pinnedTurnIds.Remove(id);
            InvalidatePromptCache();
        }
        EventBus.DispatchUI(() => TurnDropped?.Invoke(id));
        EventBus.DispatchUI(() => HistoryChanged?.Invoke());
        return true;
    }

    /// <summary>
    /// A turn's words changed after it was committed: the speaker's echo was cut
    /// from the user's line (macOS correctTurnText by id). The transcript updates its bubble.
    /// </summary>
    public bool ReplaceTurnText(Guid id, string text)
    {
        var clean = text.Trim();
        if (clean.Length == 0) return false;
        lock (_lock)
        {
            var index = _history.FindIndex(t => t.Id == id && t.Speaker != "ai");
            if (index < 0 || _history[index].Text == clean) return false;
            _history[index] = _history[index].WithText(clean);
            InvalidatePromptCache();
        }
        EventBus.DispatchUI(() => TurnTextReplaced?.Invoke(id, clean));
        EventBus.DispatchUI(() => HistoryChanged?.Invoke());
        return true;
    }

    /// <summary>A committed turn's text changed (id, new text); the transcript updates its bubble.</summary>
    public event Action<Guid, string>? TurnTextReplaced;

    public void RestoreHistory(IEnumerable<ConversationTurn> turns)
    {
        lock (_lock)
        {
            _history.Clear();
            _voiceNumbers.Clear();
            _lastHumanTurn.Clear();
            _history.AddRange(turns);
            foreach (var turn in _history.Where(t => t.SpeakerIdentityId != null))
                _voiceNumbers[turn.SpeakerIdentityId!] = turn.VoiceNumber ?? (_voiceNumbers.Values.DefaultIfEmpty().Max() + 1);
            InvalidatePromptCache();
            AppLogger.Core.Info($"Conversation context restored ({_history.Count} turns)");
        }
        EventBus.DispatchUI(() => HistoryChanged?.Invoke());
    }

    public List<ConversationTurn> GetRecentTurns(int count = 5)
    {
        lock (_lock) { return _history.TakeLast(count).ToList(); }
    }

    // ── System Instruction ────────────────────────────────────────────────

    /// <summary>
    /// Build the system instruction for Gemini's system_instruction field.
    /// Cached until the active profile changes.
    ///
    /// The prompt assembly is delegated to the shared Rust core (byte-exact,
    /// golden-verified on macOS); the cache + observable state stay native.
    /// Mirrors macOS 07300c99, and macOS now asks the same core module.
    /// </summary>
    public string BuildSystemInstruction(UserProfileModel profile)
    {
        int profileHash = ComputeProfileHash(profile);
        lock (_lock)
        {
            if (_cachedSystemPrompt != null && _cachedProfileHash == profileHash)
                return _cachedSystemPrompt;
        }

        var prompt = _core.BuildSystemInstruction(profile.ToCoreProfile());
        lock (_lock)
        {
            _cachedSystemPrompt = prompt;
            _cachedProfileHash = profileHash;
        }
        return prompt;
    }

    // ── User Prompt ───────────────────────────────────────────────────────

    /// <summary>
    /// Build the full user-side prompt for the current turn.
    ///
    /// When a policy is supplied the assembly is delegated to the shared Rust core:
    /// the platform feeds its already-deduped/pruned history + summary via
    /// <c>SetHistorySnapshot</c> (no re-dedup → no timing dependence), then the
    /// core assembles the user prompt (re-resolving the policy identically,
    /// golden-verified on macOS). The policy==null convenience path (no live
    /// caller) stays native. Mirrors macOS 07300c99. The full native assembler is
    /// retained as <see cref="BuildPromptNative"/> for parity tests / fallback.
    /// </summary>
    /// <summary>
    /// The text <paramref name="turn"/> searches the reference documents with,
    /// or null when the profile has no indexed documents (nothing to embed it for).
    /// </summary>
    private string? ReferenceQuery(ConversationTurn turn)
    {
        if (!ReferenceDocumentStore.Shared.IsSemanticallyIndexed) return null;
        lock (_lock)
        {
            _core.SetHistorySnapshot(_history.Select(ToCoreTurn).ToList(), _historicalSummary);
            return _core.ReferenceQueryForTurn(ToCoreTurn(turn));
        }
    }

    /// <summary>Starts embedding the turn's reference query, to run beside the Jev decision.</summary>
    public void PrefetchReferenceVector(ConversationTurn turn)
    {
        if (ReferenceQuery(turn) is { } query) ReferenceQueryEmbedder.Shared.Prefetch(query);
    }

    /// <summary>Waits a bounded time for the turn's reference-query vector before the prompt is built.</summary>
    public async Task AwaitReferenceVectorAsync(ConversationTurn turn)
    {
        if (ReferenceQuery(turn) is { } query) await ReferenceQueryEmbedder.Shared.VectorAsync(query);
    }

    public string BuildPrompt(ConversationTurn turn, AdaptiveResponsePolicy? policy = null)
    {
        if (policy is not null)
        {
            lock (_lock)
            {
                _core.SetHistorySnapshot(
                    _history.Select(ToCoreTurn).ToList(),
                    _historicalSummary);

                var references = ReferenceDocumentStore.Shared.Library;
                string? queryVector = references is null
                    ? null
                    : ReferenceQueryEmbedder.Shared.CachedVector(_core.ReferenceQueryForTurn(ToCoreTurn(turn)));
                if (references is not null)
                    AppLogger.AI.Info($"RETRIEVAL rank={(queryVector is null ? "words" : "hybrid")}");
                var prompt = _core.BuildPromptForTurnWithReferences(
                    ToCoreTurn(turn),
                    ProfileManager.Shared.ActiveProfile.ToCoreProfile(),
                    _history.Where(t => _pinnedTurnIds.Contains(t.Id)).Select(ToCoreTurn).ToList(),
                    _screenContext ?? string.Empty,
                    references,
                    queryVector);

                // The core prompt already ends with the per-question language line.
                return prompt + BuildLiveRecoverySection(turn);
            }
        }

        return BuildPromptNative(turn, policy);
    }

    /// <summary>
    /// Deterministic follow-up handling appended to both the shared-core and native
    /// prompt paths (macOS <c>buildLiveRecoverySection</c>): when the question
    /// continues, narrows, corrects or interrupts the previous exchange, the model
    /// is told how to treat it. A fresh question adds nothing. Caller holds <c>_lock</c>.
    /// </summary>
    private string BuildLiveRecoverySection(ConversationTurn turn)
    {
        // The turn being answered is normally already the newest history entry. On
        // Windows the manager builds the prompt from a copy of that turn (new id),
        // so an identical interviewer line also counts as already present;
        // appending it again would make a question its own "previous question".
        bool alreadyLast = _history.Count > 0 && (_history[^1].Id == turn.Id ||
            (IsSameInterviewerLine(_history[^1], turn)));
        var guidanceHistory = alreadyLast ? _history : _history.Append(turn).ToList();
        var instruction = FollowUpRecoveryInstruction(guidanceHistory);
        return instruction is null ? string.Empty : $"\n\nFOLLOW-UP RECOVERY:\n{instruction}";
    }

    private static bool IsSameInterviewerLine(ConversationTurn a, ConversationTurn b) =>
        string.Equals(a.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase) &&
        string.Equals(b.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase) &&
        string.Equals(a.Text.Trim(), b.Text.Trim(), StringComparison.OrdinalIgnoreCase);

    /// <summary>
    /// The recovery instruction for the latest interviewer question, or null for a
    /// fresh question or when there is no earlier question. Mirrors
    /// <c>LiveInterviewGuidanceEngine.snapshot(for:).recovery</c>.
    /// </summary>
    internal static string? FollowUpRecoveryInstruction(IReadOnlyList<ConversationTurn> history)
    {
        static bool IsInterviewer(ConversationTurn t) => string.Equals(t.Speaker, "interviewer", StringComparison.OrdinalIgnoreCase);
        static bool IsCandidate(ConversationTurn t) => string.Equals(t.Speaker, "candidate", StringComparison.OrdinalIgnoreCase);

        int currentIndex = -1;
        for (int i = history.Count - 1; i >= 0; i--)
        {
            if (IsInterviewer(history[i])) { currentIndex = i; break; }
        }
        if (currentIndex < 0) return null;

        int previousIndex = -1;
        for (int i = currentIndex - 1; i >= 0; i--)
        {
            if (IsInterviewer(history[i])) { previousIndex = i; break; }
        }
        if (previousIndex < 0) return null;

        string priorCandidateAnswer = string.Join(" ", history
            .Skip(previousIndex + 1)
            .Take(currentIndex - previousIndex - 1)
            .Where(IsCandidate)
            .Select(t => t.Text));

        var suggestion = uniffi.meeting_flow_core.MeetingFlowCoreMethods.ClassifyFollowUpRecovery(
            history[previousIndex].Text, priorCandidateAnswer, history[currentIndex].Text);
        return suggestion.mode == uniffi.meeting_flow_core.FollowUpRecoveryMode.FreshQuestion
            ? null
            : suggestion.promptInstruction;
    }

    /// <summary>Convert an app-local conversation turn to a shared-core turn.</summary>
    internal static CoreConversationTurn ToCoreTurn(ConversationTurn turn) =>
        new CoreConversationTurn(
            id: turn.Id.ToString(),
            speaker: ToCoreSpeaker(turn.Speaker),
            text: turn.Text,
            timestampMs: new DateTimeOffset(turn.Timestamp.ToUniversalTime()).ToUnixTimeMilliseconds(),
            confidence: turn.Confidence,
            detectedLanguage: string.IsNullOrWhiteSpace(turn.DetectedLanguage) ? "en" : turn.DetectedLanguage,
            questionCategory: CoreMappings.ParseQuestionCategory(turn.QuestionCategory),
            utteranceIntent: CoreMappings.ParseUtteranceIntent(turn.UtteranceIntent));

    private static CoreSpeakerLabel ToCoreSpeaker(string speaker) => speaker switch
    {
        "interviewer" => CoreSpeakerLabel.Interviewer,
        "candidate" => CoreSpeakerLabel.Candidate,
        "ai" => CoreSpeakerLabel.Ai,
        _ => CoreSpeakerLabel.Unknown,
    };

    /// <summary>
    /// Native (pre-Rust) user-prompt assembler. Retained for WinUIParityTests
    /// comparison and as a fallback if the core is unavailable.
    /// </summary>
    private string BuildPromptNative(ConversationTurn turn, AdaptiveResponsePolicy? policy = null)
    {
        lock (_lock)
        {
            var historySection = BuildHistorySection();

            var adaptiveSection = policy is not null
                ? "CURRENT RESPONSE MODE:\n" + BuildAdaptiveResponseGuidance(turn, policy) + "\n\n"
                : string.Empty;

            // Pinned turns
            string pinnedSection = string.Empty;
            if (_pinnedTurnIds.Count > 0)
            {
                var pinnedText = _history
                    .Where(t => _pinnedTurnIds.Contains(t.Id))
                    .Select(t =>
                    {
                        var role = t.Speaker == "interviewer" ? "Interviewer" : "You";
                        return $"[{role}] {t.Text}";
                    });
                pinnedSection = $"\nPINNED KEY MOMENTS (reference these when relevant):\n<pinned_context>\n{EscapePromptData(string.Join("\n", pinnedText))}\n</pinned_context>\n";
            }

            var screenSection = BuildScreenContextSection();

            // Pad with punctuation if missing
            var cleanText = turn.Text.Trim();
            var hasTerminal = cleanText.EndsWith('.') || cleanText.EndsWith('?') || cleanText.EndsWith('!');
            var punctuatedText = hasTerminal ? cleanText : cleanText + ".";

            // Names the language of THIS question (identical to the shared core's text).
            var languageDirective = SpokenText.LanguageDirective(
                turn.DetectedLanguage, ProfileManager.Shared.ActiveProfile.InterviewLanguage,
                followsQuestion: string.Equals(AppPreferences.Shared.MeetingAudioLanguage, "Auto-detect", StringComparison.OrdinalIgnoreCase));
            var languageSection = languageDirective is null ? string.Empty : $"\n\nLANGUAGE: {languageDirective}";

            return $"{adaptiveSection}{historySection}\n{pinnedSection}{screenSection}\n{PromptLeadIn(turn)}: <user_speech>{EscapePromptData(punctuatedText)}</user_speech>\n{PromptReplyCue(turn)}{languageSection}{BuildLiveRecoverySection(turn)}";
        }
    }

    /// <summary>Convenience overload — wraps a raw question string into an interviewer turn.</summary>
    public string BuildPrompt(string question, AdaptiveResponsePolicy? policy = null) =>
        BuildPrompt(new ConversationTurn
        {
            Speaker = "interviewer",
            Text = question,
            Confidence = 1.0f,
            Category = "unknown",
            UtteranceIntent = "question"
        }, policy);

    // ── Adaptive Response Guidance (per-turn) ─────────────────────────────

    /// <summary>
    /// Build the per-turn adaptive response guidance section.
    /// Port of buildAdaptiveResponseGuidance(for:policy:) (macOS).
    /// </summary>
    public string BuildAdaptiveResponseGuidance(ConversationTurn turn, AdaptiveResponsePolicy policy)
    {
        var profile = ProfileManager.Shared.ActiveProfile;
        var leadInstruction = policy.ShouldLeadWithDirectAnswer
            ? "Lead with the direct answer in the first sentence, then add context if it helps."
            : "Answer naturally, but surface the main point early and clearly.";
        var structureInstruction = policy.PrefersBullets
            ? "The speech asks for several distinct points: give one direct opening line, then 2–4 short bullets, one point each."
            : "Keep the answer in prose unless structure would clearly improve clarity.";
        // "One compact paragraph" beside a bullet instruction reads as "use prose".
        var paragraphInstruction = policy.AllowsMultipleParagraphs
            ? "Use at most two short paragraphs if the answer genuinely shifts ideas."
            : policy.PrefersBullets
                ? "Keep the opening line and each bullet short."
                : "Keep it to one compact paragraph.";

        var lower = turn.Text.ToLowerInvariant();
        var turnWordCount = turn.Text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length;

        var isFollowUp = turn.UtteranceIntent == "question"
            && turnWordCount <= 16
            && FollowUpPatterns.Any(lower.Contains);

        var isAmbiguousFollowUp = turn.UtteranceIntent == "question"
            && turn.QuestionCategory == "unknown"
            && turnWordCount <= 8
            && (lower.Contains("other thing") || lower.Contains("what about")
                || lower.Contains("and what") || lower == "and?" || lower == "so?");

        string intentInstruction;

        if (turnWordCount <= 2 && turn.UtteranceIntent == "question")
        {
            var lastSubstantiveText = _history
                .Where(t => t.Speaker == "ai" && t.Text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length > 50)
                .LastOrDefault()?.Text;
            var lastSubstantive = lastSubstantiveText is null
                ? null
                : lastSubstantiveText[..Math.Min(200, lastSubstantiveText.Length)];

            if (lastSubstantive is not null)
                intentInstruction = $"The speaker said '{turn.Text}' — this is a brief continuation prompt. Add ONE more specific detail or outcome to your previous answer about: \"{lastSubstantive}\". Keep it to 1-3 sentences. Do NOT explain what you are assuming or expose any reasoning process.";
            else
                intentInstruction = $"The speaker said '{turn.Text}' — a very brief prompt. If you have context from the conversation, add one more relevant detail naturally. If you truly have no context, ask a single short clarifying question like 'Could you clarify what you'd like me to expand on?'. NEVER explain your assumptions or reasoning process in the response.";
        }
        else if (isFollowUp || isAmbiguousFollowUp)
        {
            var previousSubstantialText = _history
                .Where(t => t.Speaker == "ai" && t.Text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length > 50)
                .LastOrDefault()?.Text ?? string.Empty;
            if (previousSubstantialText.Length > 350) previousSubstantialText = previousSubstantialText[..350];

            var anchor = string.IsNullOrEmpty(previousSubstantialText)
                ? "your previous answer"
                : $"your previous answer — specifically: \"{previousSubstantialText}{(previousSubstantialText.Length >= 350 ? "..." : "")}\"";

            intentInstruction = $"The speaker wants you to expand on {anchor}. Stay with the same situation and story — add one or two more specific details, the exact challenge you faced, the precise outcome, or what you learned. Do not introduce a new example or story. If the prompt is vague (like 'what about the other thing'), infer the most likely missing piece from the immediately prior answer and continue naturally.";
        }
        else
        {
            intentInstruction = IntentGuidance(turn.UtteranceIntent);
        }

        var categoryInstruction = CategoryGuidance(turn, profile);

        return $"""
        This turn is a **{policy.Band.ToDisplayName()}** for a live spoken conversation.
        - Target about {policy.MinSentences}-{policy.MaxSentences} sentences and roughly {policy.MinWords}-{policy.MaxWords} words.
        - Treat the latest turn as a **{IntentDisplayName(turn.UtteranceIntent)}**.
        - {intentInstruction}
        - {leadInstruction}
        - {policy.SpeakabilityHint}
        - {structureInstruction}
        - {paragraphInstruction}
        - {categoryInstruction}
        - Keep truly small talk, acknowledgements, and scheduling replies brief.
        - For substantive questions, answer fully instead of returning a fragment or placeholder.
        - Stay focused on helping the user reply to the actual speech in this meeting.
        """;
    }







    // ── Intent and Category Guidance ──────────────────────────────────────

    private static string IntentGuidance(string intent) => intent.ToLowerInvariant() switch
    {
        "question" =>
            "Answer the actual question directly and do not drift into unrelated background.",
        "checkin" or "check-in" =>
            "Reply with a quick confirmation, correction, or very short clarification.",
        "acknowledgement" =>
            "Respond naturally based on the tone of what was said. " +
            "CRITICAL: NEVER mirror their exact words back. NEVER give the same acknowledgement twice — every acknowledgement must be UNIQUELY PHRASED with no repeated sentence stems. " +
            "• SIMPLE acknowledgement (\"Got it\", \"Okay\", \"Sure\", \"Hmm interesting\"): Reply with 1-3 varied words. " +
            "Rotate through these — pick the one you have NOT used in this conversation: " +
            "'Sounds good.', 'Got it.', 'Makes sense.', 'Noted.', 'Understood.', 'Appreciate that.', 'Fair enough.', 'Perfect.' " +
            "• POSITIVE FEEDBACK or warmth (\"That's interesting\", \"Thanks for sharing\", \"Great point\", " +
            "\"That's exactly what we're looking for\"): Respond with 1-2 warm sentences. " +
            "You MUST reference ONE SPECIFIC noun, event, or outcome from the immediately prior substantive answer — " +
            "identify the most important thing you just said and connect to it directly. " +
            "BANNED PHRASES — never use these: \"Glad that came through\", \"Happy to go deeper\", \"turning point\", " +
            "\"that really resonated\", \"I appreciate that\", \"Thanks for noticing\". " +
            "BANNED PATTERNS — never use any sentence structure you already used this session. " +
            "If you referenced 'the migration' before, reference something else entirely from the answer. " +
            "Each acknowledgement must feel genuinely different — different topic reference, different phrasing, different sentence structure.",
        "instruction" =>
            "Signal readiness only — do NOT start answering the topic they named. Give a brief, varied response (1 sentence max). FORBIDDEN: Never say 'Fire away' — this phrase is BANNED. Vary your phrasing each time from these options (pick one you haven't used): 'Absolutely — go ahead.', 'Ready when you are.', 'Sure, let's do it.', 'Happy to — ask away.', 'I'm all yours.', 'Of course.', 'Go right ahead.', 'Let's dig in.', 'I'm with you — go for it.' Naturally reference what they just mentioned if possible: e.g., 'Happy to talk through the technical side — go ahead.' Never repeat a phrase you used earlier in the session.",
        "scheduling" =>
            "Confirm the timing, availability, or next step in one short reply.",
        "statement" =>
            "Reply to the point they made, not as if it were an interview question.",
        _ =>
            "Keep the reply minimal and grounded in the immediate moment. Vary your phrasing — do not repeat the same phrase twice in a conversation. Options: 'Got it.', 'Makes sense.', 'Noted.', 'Understood.', 'Sure thing.'"
    };

    private static string CategoryGuidance(ConversationTurn turn, UserProfileModel profile)
    {
        return turn.QuestionCategory.ToLowerInvariant() switch
        {
            "behavioral" => turn.UtteranceIntent == "question"
                ? "If depth is needed, answer with a real story and one concrete outcome. Vary your outcome metrics — use a mix of: latency reduction, adoption rate, NPS improvement, revenue impact, headcount saved, deployment frequency, error rate, customer retention, cost reduction, time-to-market. Vary the magnitude too — not every result is '30%'. Use specific numbers that fit the story: 12%, 2x, 3 weeks saved, 40% fewer incidents, $200K in savings. IMPORTANT: Never use round multiples of 5 as outcome percentages (20%, 25%, 30%, 35%, 40%, 50%) — these feel generic and formulaic. Use irregular values: 23%, 37%, 2.4x, 11 minutes, $180K, 6 fewer incidents per sprint."
                : "Do not force a behavioral story unless the speaker clearly asked for one.",
            "technical" => "If the speaker is asking for explanation, stay concrete and practical. If they ask you to write, implement, solve or design something, do that task yourself: state the approach in plain spoken sentences (data structure, steps, time and space cost) and add a short code snippet only when they ask for code. Never hand it to another team or describe project-management steps.",
            "system design" or "systemdesign" => "If depth is needed, focus on high-level architecture, constraints, and trade-offs. If asked about metrics or success criteria, reference the specific system you just described — not generic career metrics. For outcome metrics, use specific non-round numbers (e.g. 'reduced P99 latency from 1.2s to 340ms', '99.97% uptime', '2.3x throughput improvement') — avoid round multiples of 5 (30%, 40%, 50%).",
            "small talk" or "smalltalk" => "Keep it light and short.",
            "competency" or "culture fit" or "culturefit" =>
                (profile.ResponseLength?.StartsWith("Detailed", StringComparison.OrdinalIgnoreCase) == true
                 || profile.ResponseLength?.StartsWith("Comprehensive", StringComparison.OrdinalIgnoreCase) == true)
                    ? "Stay grounded and natural. Include at least one specific example, outcome, or concrete evidence — minimum ~100 words. Do not give a vague one-liner."
                    : "Stay grounded and natural rather than sounding rehearsed.",
            "situational" or "case study" or "casestudy" or "role-play" or "roleplay" =>
                "Focus on the immediate scenario and the practical reply that fits it.",
            _ => "Follow the wording and tone of the latest speech rather than inventing a bigger question."
        };
    }

    // ── History Section ───────────────────────────────────────────────────

    private string BuildHistorySection()
    {
        var hash = ComputeHistoryHash();
        if (_cachedHistorySection != null && _cachedHistoryHash == hash)
            return _cachedHistorySection;

        var sb = new StringBuilder();
        var verbatimTurns = _history
            .TakeLast(AppConfig.VerbatimHistoryTurns)
            .ToList();

        var compressedTurns = _history
            .SkipLast(AppConfig.VerbatimHistoryTurns)
            .TakeLast(AppConfig.CompressedHistoryMaxSentences * 3)
            .ToList();

        // Historical summary (if exists)
        if (!string.IsNullOrEmpty(_historicalSummary))
            sb.AppendLine($"[Conversation context from earlier in the session]\n{_historicalSummary}\n");

        // Compressed turns (condensed)
        if (compressedTurns.Count > 0)
        {
            sb.AppendLine("Earlier in this conversation:");
            foreach (var t in compressedTurns)
            {
                var role = t.Speaker == "interviewer" ? "Interviewer" : (t.Speaker == "ai" ? "You" : "Candidate");
                var truncated = t.Text.Length > 120 ? t.Text[..117] + "..." : t.Text;
                sb.AppendLine($"[{role}]: {truncated}");
            }
            sb.AppendLine();
        }

        // Verbatim recent turns
        if (verbatimTurns.Count > 0)
        {
            sb.AppendLine("Recent conversation:");
            foreach (var t in verbatimTurns)
            {
                var role = t.Speaker == "interviewer" ? "Interviewer" : (t.Speaker == "ai" ? "You" : "Candidate");
                sb.AppendLine($"[{role}]: {t.Text}");
            }
        }

        var result = sb.ToString().TrimEnd();
        _cachedHistorySection = result;
        _cachedHistoryHash = hash;
        return result;
    }

    // ── Screen Context ────────────────────────────────────────────────────

    private string BuildScreenContextSection()
    {
        if (string.IsNullOrEmpty(_screenContext))
        {
            _previousScreenContextHash = null;
            return string.Empty;
        }

        int currentHash = _screenContext.GetHashCode();
        int prevHash = _previousScreenContextHash ?? 0;
        _previousScreenContextHash = currentHash;

        if (prevHash == currentHash && _previousScreenContextHash.HasValue)
            return "\n[Screen context unchanged from previous turn]\n";

        string screenText = _screenContext.Length > 4000 ? _screenContext[..4000] : _screenContext;
        return $"\n[SHARED SCREEN — someone in this meeting is showing the following. Ground your answer in it, and quote its numbers and names exactly rather than paraphrasing them:]\n<screen_content>\n{EscapePromptData(screenText)}\n</screen_content>\n";
    }

    private static string EscapePromptData(string value) => value
        .Replace("&", "&amp;", StringComparison.Ordinal)
        .Replace("<", "&lt;", StringComparison.Ordinal)
        .Replace(">", "&gt;", StringComparison.Ordinal)
        .Replace("\"", "&quot;", StringComparison.Ordinal);

    // ── Prompt cues ───────────────────────────────────────────────────────

    private static string PromptLeadIn(ConversationTurn turn) => turn.UtteranceIntent.ToLowerInvariant() switch
    {
        "question"       => "Other speaker asked",
        "checkin"        => "Other speaker checked in",
        "acknowledgement"=> "Other speaker acknowledged or reacted",
        "instruction"    => "Other speaker gave an instruction",
        "scheduling"     => "Other speaker made a scheduling remark",
        _                => "Other speaker said"
    };

    private static string PromptReplyCue(ConversationTurn turn) => turn.UtteranceIntent.ToLowerInvariant() switch
    {
        "question"  => "Your answer:",
        "statement" => "Your natural reply:",
        _           => "Your brief reply:"
    };

    // ── Deduplication ─────────────────────────────────────────────────────

    private enum TurnAction { Append, Replace, Drop }
    private sealed record TurnDecision(TurnAction Action, int? Index = null, ConversationTurn? ReplacedTurn = null);

    private TurnDecision ResolveIncomingTurn(ConversationTurn turn)
    {
        if (turn.Speaker != "candidate" && turn.Speaker != "interviewer")
            return new TurnDecision(TurnAction.Append);

        for (int i = _history.Count - 1; i >= 0; i--)
        {
            var existing = _history[i];
            if (existing.Speaker != "candidate" && existing.Speaker != "interviewer") continue;
            if (existing.Speaker == turn.Speaker) continue;
            if ((turn.Timestamp - existing.Timestamp).TotalSeconds > CrossSpeakerDeduplicationWindow) break;

            if (!IsMicBleed(existing, turn)) continue;

            // Interviewer replaces candidate duplicate of same content
            if (existing.Speaker == "candidate" && turn.Speaker == "interviewer")
            {
                var longer = turn.Text.Length >= existing.Text.Length ? turn.Text : existing.Text;
                var replacement = new ConversationTurn
                {
                    Id = existing.Id,
                    Speaker = "interviewer",
                    Text = longer,
                    Timestamp = existing.Timestamp <= turn.Timestamp ? existing.Timestamp : turn.Timestamp,
                    Confidence = Math.Max(existing.Confidence, turn.Confidence),
                    DetectedLanguage = turn.DetectedLanguage,
                    Category = turn.Category,
                    UtteranceIntent = turn.UtteranceIntent,
                    Source = turn.Source, SpeakerIdentityId = turn.SpeakerIdentityId, SpeakerName = turn.SpeakerName, SpeakerNameAppliesToVoice = turn.SpeakerNameAppliesToVoice
                };
                return new TurnDecision(TurnAction.Replace, i, replacement);
            }

            // Candidate duplicate of interviewer speech → drop
            if (existing.Speaker == "interviewer" && turn.Speaker == "candidate")
                return new TurnDecision(TurnAction.Drop);
        }

        return new TurnDecision(TurnAction.Append);
    }

    private void InsertChronologically(ConversationTurn turn)
    {
        var index = _history.FindIndex(existing => existing.Timestamp > turn.Timestamp);
        _history.Insert(index < 0 ? _history.Count : index, turn);
    }

    // ── Pruning ───────────────────────────────────────────────────────────

    private void PruneHistoryIfNeeded()
    {
        while (_history.Count > AppConfig.MaxHistoryTurns)
            SummarizeAndDropOldestTurn();

        PruneToTokenBudget();
    }

    /// Prefix of the summary's first line, which carries the recall-worthy items
    /// pulled out of turns that have scrolled out of verbatim history.
    private const string SummaryFactsPrefix = "Key facts mentioned earlier: ";
    /// Prefix of each verbatim fact-bearing sentence (macOS/Rust parity). A bare
    /// facts line ("Vantage, $2.4 million, November 30") loses which date was
    /// the renewal, and a model told not to guess then declines to answer.
    private const string SummaryStatementPrefix = "Said earlier — ";

    private void SummarizeAndDropOldestTurn()
    {
        if (_history.Count == 0) return;

        var oldest = _history[0];
        if (!string.IsNullOrWhiteSpace(oldest.Text))
        {
            var (facts, statements, lines) = SplitSummary(_historicalSummary);

            // Figures, dates, names and terms are what a recall question asks
            // about once the sentence containing them is gone. Use the shared
            // Rust extractor so macOS and Windows retain the same facts.
            var extractedFacts = uniffi.meeting_flow_core.MeetingFlowCoreMethods
                .ExtractLiveFacts(oldest.Text, (uint)AppConfig.HistorySummaryMaxFacts)
                .Select(fact => fact.text)
                .ToList();
            facts = CapFacts(MergeUnique(facts, extractedFacts), AppConfig.HistorySummaryMaxFacts);

            // The sentence each fact came from, with its speaker — same Rust
            // extractor and labels as macOS (`summary_speaker` in the core).
            var extractedStatements = uniffi.meeting_flow_core.MeetingFlowCoreMethods
                .ExtractFactStatements(
                    oldest.Text,
                    SummarySpeaker(oldest.Speaker),
                    (uint)AppConfig.HistorySummaryMaxStatements)
                .ToList();
            statements = CapFacts(MergeUnique(statements, extractedStatements), AppConfig.HistorySummaryMaxStatements);

            if (oldest.Speaker == "interviewer")
            {
                var summary = oldest.Text.Length > 80 ? oldest.Text[..77] + "..." : oldest.Text;
                if (!lines.Contains(summary)) lines.Add(summary);
            }

            _historicalSummary = RenderSummary(
                facts,
                statements,
                lines.Skip(Math.Max(0, lines.Count - AppConfig.HistorySummaryMaxItems)).ToList());
        }
        _history.RemoveAt(0);
    }

    /// Must match `summary_speaker` in the Rust core's context_history.rs.
    private static string SummarySpeaker(string speaker) => speaker switch
    {
        "interviewer" => "Other speaker",
        "candidate" or "ai" => "You",
        _ => "Unknown speaker",
    };

    private static (List<string> Facts, List<string> Statements, List<string> Lines) SplitSummary(string? existing)
    {
        var facts = new List<string>();
        var statements = new List<string>();
        var lines = new List<string>();
        if (string.IsNullOrEmpty(existing)) return (facts, statements, lines);

        foreach (var raw in existing.Split('\n'))
        {
            var line = raw.Trim();
            if (line.Length == 0) continue;
            if (line.StartsWith(SummaryFactsPrefix, StringComparison.Ordinal))
            {
                facts.AddRange(line[SummaryFactsPrefix.Length..]
                    .Split(", ", StringSplitOptions.RemoveEmptyEntries)
                    .Select(f => f.Trim())
                    .Where(f => f.Length > 0));
            }
            else if (line.StartsWith(SummaryStatementPrefix, StringComparison.Ordinal))
            {
                statements.Add(line[SummaryStatementPrefix.Length..].Trim());
            }
            else
            {
                lines.Add(line);
            }
        }
        return (facts, statements, lines);
    }

    private static string RenderSummary(List<string> facts, List<string> statements, List<string> lines)
    {
        var parts = new List<string>();
        if (facts.Count > 0) parts.Add(SummaryFactsPrefix + string.Join(", ", facts));
        parts.AddRange(statements.Select(s => SummaryStatementPrefix + s));
        parts.AddRange(lines);
        return string.Join("\n", parts);
    }

    private static List<string> MergeUnique(List<string> existing, List<string> incoming)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = new List<string>();
        foreach (var value in existing.Concat(incoming))
        {
            var trimmed = value.Trim();
            if (trimmed.Length == 0 || !seen.Add(trimmed)) continue;
            result.Add(trimmed);
        }
        return result;
    }

    /// Keep both ends of the meeting: the opening is the most likely thing to be
    /// asked about and the least likely to still be in verbatim history, but
    /// recent facts matter too, so a full list is trimmed from the middle.
    private static List<string> CapFacts(List<string> facts, int max)
    {
        if (facts.Count <= max) return facts;
        var head = max / 2;
        return facts.Take(head).Concat(facts.Skip(facts.Count - (max - head))).ToList();
    }

    private void PruneToTokenBudget()
    {
        while (_history.Count > 2)
        {
            var totalChars = _history.Sum(t => t.Text.Length + (t.AiResponse?.Length ?? 0));
            var estimatedTokens = totalChars / 4; // ~4 chars per token
            if (estimatedTokens <= AppConfig.MaxContextTokens) break;
            SummarizeAndDropOldestTurn();
        }
    }

    private void InvalidatePromptCache()
    {
        _cachedHistorySection = null;
    }

    // ── Helpers ───────────────────────────────────────────────────────────

    private static int ComputeProfileHash(UserProfileModel profile) =>
        HashCode.Combine(profile.Id, profile.Role, profile.MeetingType, profile.Tone,
            profile.ResponseLength, profile.ExperienceLevel, profile.InterviewLanguage);

    private int ComputeHistoryHash()
    {
        var hash = new HashCode();
        foreach (var t in _history)
            hash.Add(HashCode.Combine(t.Id, t.Speaker, t.Text));
        return hash.ToHashCode();
    }

    /// Is this pair one utterance captured twice (mic + system audio), rather
    /// than two people who happened to say similar things?
    ///
    /// Word overlap alone cannot tell those apart: it is a set intersection, so
    /// it sees neither negation nor word order, and it scored "I don't think we
    /// should delay the launch" against "I think we should delay the launch"
    /// high enough to delete the speaker's actual disagreement. Overlap is now
    /// necessary but not sufficient.
    private static bool IsMicBleed(ConversationTurn existing, ConversationTurn incoming)
    {
        if (TextSimilarity(existing.Text, incoming.Text) < CrossSpeakerSimilarityThreshold)
            return false;

        // A disagreement is the most important thing in the meeting to keep.
        if (PolarityDiffers(existing.Text, incoming.Text)) return false;

        // A figure the first turn did not have means information was added.
        if (AddsNewFigure(existing.Text, incoming.Text)) return false;

        // "…delay the launch" and "…delay the launch too" differ by exactly the
        // word that makes the second one agreement rather than an echo. A generic
        // new-vocabulary threshold cannot serve here: real bleed regularly adds
        // words, because one engine hears "Can you explain…" where the other
        // caught only "Explain…".
        if (AddsConcurrenceMarker(existing.Text, incoming.Text)) return false;

        // Rust owns this rule, including REPLY_OPENERS: echo repeats what was
        // said, so a line opening with a reply word the other person never used
        // is someone answering them.
        if (uniffi.meeting_flow_core.MeetingFlowCoreMethods.AddsOwnMeaning(existing.Text, incoming.Text)) return false;

        // The same audio transcribed twice comes back in the same order.
        if (SequenceSimilarity(existing.Text, incoming.Text) < CrossSpeakerSequenceThreshold)
            return false;

        // Two people saying "yeah, exactly" in the same breath is real bleed;
        // seconds apart it is two people agreeing, and must be kept.
        if (NormalizedTokenSequence(incoming.Text).Count < ShortTurnTokenCount)
            return Math.Abs((existing.Timestamp - incoming.Timestamp).TotalSeconds) <= ShortTurnDeduplicationWindow;

        return true;
    }

    private static bool PolarityDiffers(string a, string b) =>
        !NegationsIn(a).SetEquals(NegationsIn(b));

    // Apostrophes must go before splitting, or "don't" tokenizes to "don" + "t"
    // and every contracted negation — the common way people disagree out loud —
    // slips past the guard.
    private static HashSet<string> NegationsIn(string text) =>
        new(NormalizedTokenSequence(text.Replace("'", "").Replace("\u2019", "").Replace("\u02BC", ""))
                .Where(NegationTokens.Contains),
            StringComparer.OrdinalIgnoreCase);

    /// Words a speaker adds when agreeing with what was just said. Their presence
    /// in the second turn but not the first means someone is responding, not
    /// being transcribed twice.
    private static readonly HashSet<string> ConcurrenceMarkers = new(StringComparer.OrdinalIgnoreCase)
    {
        "too", "also", "likewise", "agreed", "same", "seconded", "ditto", "similarly"
    };

    private static bool AddsConcurrenceMarker(string existing, string incoming)
    {
        var known = new HashSet<string>(NormalizedTokenSequence(existing), StringComparer.OrdinalIgnoreCase);
        return NormalizedTokenSequence(incoming)
            .Any(token => ConcurrenceMarkers.Contains(token) && !known.Contains(token));
    }

    private static bool AddsNewFigure(string existing, string incoming) =>
        FigureTokens(incoming).Except(FigureTokens(existing)).Any();

    private static HashSet<string> FigureTokens(string text) =>
        new(NormalizedTokenSequence(text).Where(token => token.Any(char.IsDigit)));

    /// Longest-common-subsequence ratio over the token sequence, which unlike a
    /// set intersection is sensitive to order.
    private static double SequenceSimilarity(string a, string b)
    {
        var left = NormalizedTokenSequence(a);
        var right = NormalizedTokenSequence(b);
        if (left.Count == 0 || right.Count == 0) return 0;

        var previous = new int[right.Count + 1];
        var current = new int[right.Count + 1];
        for (int i = 1; i <= left.Count; i++)
        {
            for (int j = 1; j <= right.Count; j++)
            {
                current[j] = left[i - 1] == right[j - 1]
                    ? previous[j - 1] + 1
                    : Math.Max(previous[j], current[j - 1]);
            }
            (previous, current) = (current, previous);
        }
        return (double)previous[right.Count] / Math.Max(left.Count, right.Count);
    }

    private static List<string> NormalizedTokenSequence(string text) =>
        text.ToLowerInvariant()
            .Split(text.Where(c => !char.IsLetterOrDigit(c)).Distinct().ToArray(),
                StringSplitOptions.RemoveEmptyEntries)
            .ToList();

    private static double TextSimilarity(string a, string b)
    {
        if (string.IsNullOrEmpty(a) || string.IsNullOrEmpty(b)) return 0;
        var wordsA = new HashSet<string>(a.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries));
        var wordsB = new HashSet<string>(b.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries));
        int intersection = wordsA.Intersect(wordsB).Count();
        int union = wordsA.Union(wordsB).Count();
        return union == 0 ? 0 : (double)intersection / union;
    }

    private static string IntentDisplayName(string intent) => intent.ToLowerInvariant() switch
    {
        "question"       => "Question",
        "checkin"        => "Check-in",
        "acknowledgement"=> "Acknowledgement",
        "instruction"    => "Instruction",
        "scheduling"     => "Scheduling",
        "statement"      => "Statement",
        "filler"         => "Filler",
        _                => "Unknown"
    };

    // ── Follow-up patterns ────────────────────────────────────────────────

    private static readonly string[] FollowUpPatterns =
    [
        "elaborate", "tell me more", "expand on", "more about that", "more detail", "go deeper",
        "can you explain that", "what do you mean", "what happened next", "and then what",
        "what about the other thing", "what about the other", "and the other thing"
    ];
}

// ── Band display name extension ───────────────────────────────────────────────

internal static class AdaptiveResponseBandExtensions
{
    public static string ToDisplayName(this AdaptiveResponseBand band) => band switch
    {
        AdaptiveResponseBand.Micro    => "Micro reply",
        AdaptiveResponseBand.Short    => "Short reply",
        AdaptiveResponseBand.Standard => "Standard reply",
        AdaptiveResponseBand.Expanded => "Expanded reply",
        _ => "Standard reply"
    };
}
