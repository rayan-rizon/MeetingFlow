using System;
using System.Collections.Generic;
using MeetingFlow.WinUI.Models;
namespace MeetingFlow.WinUI.Services;
/// <summary>Current Mac STT policy: Smart Saver uploads only the speaker lane to Soniox.</summary>
public static class SpeechLaneRouting
{
    public static string Engine(string mode, string selected, bool interviewer) => mode switch
    {
        "smart_saver" => interviewer ? "soniox" : "whisper",
        "cloud_quality" => selected is "soniox" or "deepgram_flux" or "nova_3" or "assemblyai" or "assemblyai_english" ? selected : "soniox",
        _ => "whisper",
    };

    /// <summary>
    /// The engine a streaming lane connects with for a language. Flux accepts only its ten
    /// multilingual languages and Deepgram answers anything else with HTTP 400, so such a lane
    /// rides on Soniox (the relay applies the same rule). Settings still judges the picked
    /// engine through <see cref="Engine"/>, so a grayed-out language keeps saying why.
    /// </summary>
    public static string LiveEngine(string mode, string selected, bool interviewer, string language)
    {
        string engine = Engine(mode, selected, interviewer);
        return engine switch
        {
            "deepgram_flux" when !TranscriptionLanguageSupport.FluxSupports(language) => "soniox",
            "assemblyai" when !TranscriptionLanguageSupport.AssemblyAISupports(language) => "soniox",
            "assemblyai_english" when !string.Equals(BaseLanguage(language), "en", StringComparison.OrdinalIgnoreCase) => "soniox",
            _ => engine,
        };
    }

    public static bool IsStreaming(string mode, string selected, bool interviewer) => Engine(mode, selected, interviewer) is "soniox" or "deepgram_flux" or "nova_3" or "assemblyai" or "assemblyai_english";

    private static string BaseLanguage(string? language)
    {
        string code = language?.Trim() ?? "";
        int dash = code.IndexOfAny(['-', '_']);
        return dash < 0 ? code : code[..dash];
    }

    /// <summary>
    /// The lanes a meeting should open live sockets for. The speaker lane needs system
    /// audio to be capturing; the microphone lane never depends on it.
    /// </summary>
    public static IReadOnlyList<SpeakerLabel> StreamingLanes(string mode, string selected, bool systemAudioEnabled)
    {
        var lanes = new List<SpeakerLabel>(2);
        if (IsStreaming(mode, selected, interviewer: false)) lanes.Add(SpeakerLabel.Candidate);
        if (systemAudioEnabled && IsStreaming(mode, selected, interviewer: true)) lanes.Add(SpeakerLabel.Interviewer);
        return lanes;
    }
}
