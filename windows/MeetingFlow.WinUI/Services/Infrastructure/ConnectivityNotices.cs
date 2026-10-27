using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What the overlay says when the connection, not the user's settings, is the
/// problem. A lost network used to read as "choose another transcription model",
/// which sent people to Settings for something Settings cannot fix.
/// macOS parity: <c>STTService.offlineWarning</c> and <c>ResponseManager.userActionBlockReason</c>.
/// </summary>
public static class ConnectivityNotices
{
    public const string OfflineWarning =
        "You're offline. Live captions and answers resume automatically when you reconnect.";

    public const string OfflineLocalWarning =
        "You're offline. Captions continue on this PC; answers resume when you reconnect.";

    /// <summary>An answer that failed because the connection dropped.</summary>
    public const string OfflineAnswerFailure =
        "You're offline. It retries automatically when you reconnect.";

    /// <summary>A control the user pressed while offline.</summary>
    public const string OfflineActionBlocked =
        "You're offline. Reconnect, then try again.";

    public const string VisionNotIncluded =
        "Screenshot questions aren't included in your plan. Upgrade in Settings › Subscription.";

    /// <summary>A failed answer is retried on reconnect only while it is still current.</summary>
    public static readonly TimeSpan AutoRetryWindow = TimeSpan.FromSeconds(30);

    /// <summary>A notice that only holds while offline, so reconnecting takes it down.</summary>
    public static bool IsOfflineWarning(string? message) =>
        message is OfflineWarning or OfflineLocalWarning or OfflineActionBlocked;

    public static string OfflineWarningFor(bool usesCloudTranscription) =>
        usesCloudTranscription ? OfflineWarning : OfflineLocalWarning;

    public static bool ShouldAutoRetry(DateTimeOffset? failedAt, DateTimeOffset now) =>
        failedAt is { } at && now - at <= AutoRetryWindow;
}
