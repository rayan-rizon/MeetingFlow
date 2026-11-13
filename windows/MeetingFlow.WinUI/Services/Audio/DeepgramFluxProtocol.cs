using System.Text.Json;

namespace MeetingFlow.WinUI.Services;

internal enum FluxAudioLane
{
    Microphone,
    SystemAudio
}

internal static class FluxAudioLaneExtensions
{
    internal static string ToWireValue(this FluxAudioLane lane) =>
        lane == FluxAudioLane.SystemAudio ? "system-audio" : "microphone";
}

/// <summary>
/// Converts Deepgram Flux wire frames into the small set of lifecycle events
/// consumed by the speech pipeline. Keeping protocol parsing separate from the
/// socket makes captured-frame behavior deterministic and directly testable.
/// </summary>
internal static class DeepgramFluxProtocol
{
    /// <summary>
    /// Speaker labels only matter for other people, and diarization costs
    /// endpointed accuracy (Soniox docs), so the user's own microphone lane skips
    /// it unless it is the only lane.
    /// </summary>
    internal static string EngineQuery(string engine, bool diarizeSpeakers = true) => engine.ToLowerInvariant() switch
    {
        "soniox" => diarizeSpeakers ? "&engine=soniox&diarization=1" : "&engine=soniox",
        "nova_3" => "&engine=nova3",
        "assemblyai" => "&engine=assemblyai",
        "assemblyai_english" => "&engine=assemblyai-english",
        _ => ""
    };

    private static readonly IReadOnlyDictionary<string, DeepgramFluxEventType> LifecycleEvents =
        new Dictionary<string, DeepgramFluxEventType>(StringComparer.Ordinal)
        {
            ["StartOfTurn"] = DeepgramFluxEventType.TurnStarted,
            ["TurnResumed"] = DeepgramFluxEventType.TurnResumed
        };

    internal static DeepgramFluxEvent? Parse(string json)
    {
        try
        {
            using JsonDocument document = JsonDocument.Parse(json);
            JsonElement root = document.RootElement;
            if (!root.TryGetProperty("type", out JsonElement typeElement)) return null;
            return typeElement.GetString() switch
            {
                "Connected" => new DeepgramFluxEvent(DeepgramFluxEventType.Connected),
                "TurnInfo" => ParseTurnInfo(root),
                _ => null
            };
        }
        catch (JsonException)
        {
            return null;
        }
    }

    internal static string NormalizeLanguage(string language)
    {
        string trimmed = (language ?? string.Empty).Trim().ToLowerInvariant();
        if (trimmed.Length == 0) return "en";
        int separator = trimmed.IndexOfAny(['-', '_']);
        return separator > 0 ? trimmed[..separator] : trimmed;
    }

    private static DeepgramFluxEvent? ParseTurnInfo(JsonElement root)
    {
        if (!root.TryGetProperty("event", out JsonElement eventElement)) return null;
        string eventName = eventElement.GetString() ?? string.Empty;
        if (LifecycleEvents.TryGetValue(eventName, out DeepgramFluxEventType eventType))
        {
            return new DeepgramFluxEvent(eventType);
        }
        return ParseTranscriptEvent(eventName, root);
    }

    private static DeepgramFluxEvent? ParseTranscriptEvent(string eventName, JsonElement root)
    {
        return eventName switch
        {
            "Update" => TextEvent(DeepgramFluxEventType.Draft, root),
            "EagerEndOfTurn" => TextEvent(DeepgramFluxEventType.EagerEnd, root),
            "EndOfTurn" => FinalEvent(root),
            _ => null
        };
    }

    private static DeepgramFluxEvent? TextEvent(DeepgramFluxEventType type, JsonElement root)
    {
        string text = Transcript(root);
        // Flux times draft words too; the watchdog needs them to tell a second
        // identical reply from the hypothesis it already committed.
        return string.IsNullOrWhiteSpace(text)
            ? null
            : new DeepgramFluxEvent(type, Text: text,
                SpeechStart: Seconds(root, "speech_start") ?? WordSeconds(root, first: true),
                SpeechEnd: Seconds(root, "speech_end") ?? WordSeconds(root, first: false));
    }

    private static DeepgramFluxEvent? FinalEvent(JsonElement root)
    {
        string text = Transcript(root);
        return string.IsNullOrWhiteSpace(text)
            ? null
            : new DeepgramFluxEvent(
                DeepgramFluxEventType.TurnEnded,
                Text: text,
                Confidence: Confidence(root),
                SpeakerIdentityId: root.TryGetProperty("speaker_id", out var identity) && identity.ValueKind == JsonValueKind.String ? identity.GetString() : null,
                SpeechStart: Seconds(root, "speech_start") ?? WordSeconds(root, first: true),
                SpeechEnd: Seconds(root, "speech_end") ?? WordSeconds(root, first: false));
    }

    /// Flux times every word; the relay's translators send `speech_start`/`speech_end`
    /// instead. Without either the pause before the next turn is unknown, and a
    /// question split at a thinking pause was never rejoined.
    private static double? WordSeconds(JsonElement root, bool first)
    {
        if (!root.TryGetProperty("words", out JsonElement words) ||
            words.ValueKind != JsonValueKind.Array || words.GetArrayLength() == 0)
        {
            return null;
        }
        JsonElement word = first ? words[0] : words[words.GetArrayLength() - 1];
        return Seconds(word, first ? "start" : "end");
    }

    private static double? Seconds(JsonElement root, string name)
    {
        return root.TryGetProperty(name, out JsonElement element) && element.TryGetDouble(out double value)
            ? value
            : null;
    }

    private static string Transcript(JsonElement root)
    {
        string direct = DirectTranscript(root);
        return direct.Length > 0 ? direct : WordsTranscript(root);
    }

    private static string DirectTranscript(JsonElement root)
    {
        if (!root.TryGetProperty("transcript", out JsonElement transcriptElement))
        {
            return string.Empty;
        }
        return transcriptElement.GetString()?.Trim() ?? string.Empty;
    }

    private static string WordsTranscript(JsonElement root)
    {
        if (!root.TryGetProperty("words", out JsonElement wordsElement) ||
            wordsElement.ValueKind != JsonValueKind.Array)
        {
            return string.Empty;
        }
        return string.Join(' ', wordsElement.EnumerateArray()
            .Select(word => word.TryGetProperty("word", out JsonElement value)
                ? value.GetString()
                : null)
            .Where(word => !string.IsNullOrWhiteSpace(word)))
            .Trim();
    }

    private static float Confidence(JsonElement root)
    {
        if (TryAverageWordConfidence(root, out float wordConfidence)) return wordConfidence;
        if (TryRootConfidence(root, out float rootConfidence)) return rootConfidence;
        // End-of-turn confidence is deliberately not word confidence.
        return 0.95f;
    }

    private static bool TryRootConfidence(JsonElement root, out float confidence)
    {
        confidence = 0;
        if (!root.TryGetProperty("confidence", out JsonElement element)) return false;
        if (!element.TryGetDouble(out double value)) return false;
        confidence = (float)Math.Clamp(value, 0, 1);
        return true;
    }

    private static bool TryAverageWordConfidence(JsonElement root, out float confidence)
    {
        confidence = 0;
        if (!root.TryGetProperty("words", out JsonElement wordsElement) ||
            wordsElement.ValueKind != JsonValueKind.Array)
        {
            return false;
        }
        double sum = 0;
        int count = 0;
        foreach (JsonElement word in wordsElement.EnumerateArray())
        {
            if (!TryWordConfidence(word, out double parsed)) continue;
            sum += parsed;
            count++;
        }
        if (count == 0) return false;
        confidence = (float)Math.Clamp(sum / count, 0, 1);
        return true;
    }

    private static bool TryWordConfidence(JsonElement word, out double confidence)
    {
        confidence = 0;
        if (!word.TryGetProperty("confidence", out JsonElement value)) return false;
        return value.TryGetDouble(out confidence);
    }
}

internal enum DeepgramFluxEventType
{
    Connected,
    Disconnected,
    TurnStarted,
    Draft,
    EagerEnd,
    TurnResumed,
    TurnEnded
}

internal sealed record DeepgramFluxEvent(
    DeepgramFluxEventType Type,
    string Text = "",
    float Confidence = 0.95f,
    string Reason = "",
    string? SpeakerIdentityId = null,
    // First and last word of the ended turn on the stream's audio clock, in
    // seconds. Nova words and the Soniox relay report it; Flux's
    // `audio_window_*` include the silence, so consecutive Flux turns abut.
    double? SpeechStart = null,
    double? SpeechEnd = null);
