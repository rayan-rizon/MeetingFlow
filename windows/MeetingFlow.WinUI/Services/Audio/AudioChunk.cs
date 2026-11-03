using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// A chunk of audio with pre-computed metadata.
/// </summary>
public readonly record struct AudioChunk(
    float[] Samples,
    float RMSEnergy,
    SpeakerLabel Speaker,
    ulong CaptureEndMs = 0,
    bool EchoProcessed = false,
    bool EchoReferenceProvided = false);
