using System;
using System.Runtime.InteropServices;

namespace MeetingFlow.WinUI.Services;

public enum OfflineModelPhase { Idle, Downloading, Loading, Ready, Failed, Paused, Cancelled }

/// Conservative working-space admission budgets; actual model loading is the final capability check.
public static class OfflineModelResources
{
    public const string MemoryMessage = "Offline transcription paused because memory is low. Close other apps, then retry in Audio & Models, or choose another transcription option.";
    public const string UnavailableMessage = "Offline transcription is unavailable. Open Audio & Models to retry setup or choose another transcription option.";
    public static string SetupDetail(OfflineModelPhase phase, string failure = "", bool smartSaver = false) => phase switch
    {
        OfflineModelPhase.Ready => smartSaver ? "Local microphone · Soniox speaker credits." : "On-device Whisper is ready · uses no credits.",
        OfflineModelPhase.Downloading => "Downloading the offline model. Transcription is not ready yet.",
        OfflineModelPhase.Loading => "Loading the offline model. Transcription is not ready yet.",
        OfflineModelPhase.Paused => MemoryMessage,
        OfflineModelPhase.Cancelled => "Offline model setup was cancelled. Retry in Audio & Models when you’re ready.",
        OfflineModelPhase.Failed => string.IsNullOrEmpty(failure) ? UnavailableMessage : failure,
        // Not started: the model is set up when the meeting starts, which is not a failure.
        OfflineModelPhase.Idle => "The offline model is set up when the meeting starts.",
        _ => UnavailableMessage
    };

    /// <summary>The model is on its way or about to be: neutral in the start check, not "limited" (macOS <c>isModelPreparing</c>).</summary>
    public static bool IsPreparing(OfflineModelPhase phase) =>
        phase is OfflineModelPhase.Idle or OfflineModelPhase.Downloading or OfflineModelPhase.Loading;
    public const string RepairDownloadHint = "Removes only the selected model’s cached download and downloads it again. Requires internet.";

    /// <summary>
    /// Whether "Download again" can help (macOS <c>canRepairDownload</c>): the model
    /// finished downloading and then would not open, so the file itself is the
    /// suspect. A cancelled setup, a resource/admission refusal, or a network or
    /// disk error is not cured by deleting the cache.
    /// </summary>
    public static bool CanRepairDownload(OfflineModelPhase phaseAtFailure, bool cancelled, Exception error) =>
        !cancelled
        && phaseAtFailure == OfflineModelPhase.Loading
        && error is not UserFacingException
        && error is not System.Net.Http.HttpRequestException
        && error is not System.IO.IOException
        && error is not UnauthorizedAccessException;

    /// <summary>The recovery notice is for the on-device model only; cloud transcription does not use it.</summary>
    public static bool ShowsRecoveryNotice(bool hasFailure, string routingMode) =>
        hasFailure && routingMode != "cloud_quality";

    public static long DiskBudget(string model) => model switch
    {
        "tiny.en" => 250_000_000,
        "base" or "base.en" => 450_000_000,
        "small" or "distil-small.en" => 1_200_000_000,
        "distil-large-v3" => 2_500_000_000,
        _ => throw new UserFacingException("Choose a supported offline model in Audio & Models.")
    };
    public static void Validate(string model, long physicalMemory, bool criticalPressure, long freeBytes, long cachedBytes = 0, Architecture architecture = Architecture.X64, bool cpuSupported = true)
    {
        if (criticalPressure) throw new UserFacingException(MemoryMessage);
        long minimum = model == "distil-large-v3" ? 8_000_000_000 : model == "tiny.en" ? 2_000_000_000 : 4_000_000_000;
        if (!cpuSupported || architecture is not (Architecture.X64 or Architecture.Arm64) || physicalMemory < minimum)
            throw new UserFacingException("This offline model cannot run on this device. Choose a smaller model that supports your language, or cloud transcription in Audio & Models (internet and credits required).");
        long required = Math.Max(128_000_000, DiskBudget(model) - Math.Max(0, cachedBytes));
        if (freeBytes < required)
            throw new UserFacingException($"Not enough storage for this offline model. Free about {Math.Ceiling(required / 1_000_000d)} MB, then retry in Audio & Models, or choose another transcription option.");
    }
}
