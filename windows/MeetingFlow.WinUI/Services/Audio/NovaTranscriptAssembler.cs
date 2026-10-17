using System.Text.Json;

namespace MeetingFlow.WinUI.Services;

/// <summary>Nova stable segments accumulate until speech_final, including empty boundary frames.</summary>
internal sealed class NovaTranscriptAssembler
{
    private readonly List<string> _stable = [];
    internal void Reset() => _stable.Clear();
    internal DeepgramFluxEvent? Parse(string json) {
        try {
            using var document = JsonDocument.Parse(json);
            var root = document.RootElement;
            if (!root.TryGetProperty("type", out var type)) return null;
            switch (type.GetString()) {
                case "Connected": case "Metadata": return new(DeepgramFluxEventType.Connected);
                case "SpeechStarted": return new(DeepgramFluxEventType.TurnStarted);
                case "UtteranceEnd": return End();
                case "Results":
                    if (!root.TryGetProperty("channel", out var channel) || !channel.TryGetProperty("alternatives", out var alternatives) || alternatives.GetArrayLength() == 0) return null;
                    var alternative = alternatives[0];
                    string text = alternative.TryGetProperty("transcript", out var transcript) ? transcript.GetString()?.Trim() ?? "" : "";
                    bool final = root.TryGetProperty("is_final", out var isFinal) && isFinal.ValueKind == JsonValueKind.True;
                    bool end = root.TryGetProperty("speech_final", out var speechFinal) && speechFinal.ValueKind == JsonValueKind.True;
                    if (final && text.Length > 0) _stable.Add(text);
                    string assembled = string.Join(" ", final || text.Length == 0 ? _stable : _stable.Append(text));
                    float confidence = alternative.TryGetProperty("confidence", out var c) && c.TryGetDouble(out var value) ? (float)Math.Clamp(value, 0, 1) : .95f;
                    if (end) { _stable.Clear(); return assembled.Length == 0 ? null : new(DeepgramFluxEventType.TurnEnded, assembled, confidence); }
                    return assembled.Length == 0 ? null : new(DeepgramFluxEventType.Draft, assembled, confidence);
                default: return null;
            }
        } catch (JsonException) { return null; }
    }
    private DeepgramFluxEvent? End() {
        string text = string.Join(" ", _stable); _stable.Clear();
        return text.Length == 0 ? null : new(DeepgramFluxEventType.TurnEnded, text);
    }
}
