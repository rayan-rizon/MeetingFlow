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
        "cloud_quality" => selected is "soniox" or "deepgram_flux" or "nova_3" ? selected : "soniox",
        _ => "whisper",
    };
    public static bool IsStreaming(string mode, string selected, bool interviewer) => Engine(mode, selected, interviewer) is "soniox" or "deepgram_flux" or "nova_3";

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
