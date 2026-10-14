using System;
namespace MeetingFlow.WinUI.Services;
/// <summary>Current Mac STT policy: Smart Saver uploads only the speaker lane to Soniox.</summary>
public static class SpeechLaneRouting
{
    public static string Engine(string mode, string selected, bool interviewer) => mode switch
    {
        "smart_saver" => interviewer ? "soniox" : "whisper",
        "cloud_quality" => selected is "soniox" or "deepgram_flux" or "nova_3" ? selected : "nova_3",
        _ => "whisper",
    };
    public static bool IsStreaming(string mode, string selected, bool interviewer) => Engine(mode, selected, interviewer) is "soniox" or "deepgram_flux";
}
