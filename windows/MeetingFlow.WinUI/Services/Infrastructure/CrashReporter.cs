using Sentry;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Privacy-preserving Sentry bootstrap shared by all Windows entry paths.
/// Mirrors the macOS policy: opt in only when a DSN is supplied, 25% debug and
/// 5% release tracing by default, and no default personally identifiable data.
/// </summary>
public static class CrashReporter
{
    private static IDisposable? _sdk;

    public static void Initialize()
    {
        if (_sdk is not null)
            return;

        var dsn = Environment.GetEnvironmentVariable("MEETINGFLOW_SENTRY_DSN");
        if (string.IsNullOrWhiteSpace(dsn))
            return;

#if DEBUG
        const bool isDevelopmentBuild = true;
        const double defaultTraceSampleRate = 0.25;
#else
        const bool isDevelopmentBuild = false;
        const double defaultTraceSampleRate = 0.05;
#endif

        var debug = Environment.GetEnvironmentVariable("MEETINGFLOW_SENTRY_DEBUG") == "1" || isDevelopmentBuild;
        var traceSampleRate = double.TryParse(
            Environment.GetEnvironmentVariable("MEETINGFLOW_SENTRY_TRACE_SAMPLE_RATE"),
            System.Globalization.NumberStyles.Float,
            System.Globalization.CultureInfo.InvariantCulture,
            out var configuredRate)
            ? Math.Clamp(configuredRate, 0, 1)
            : defaultTraceSampleRate;

        _sdk = SentrySdk.Init(options =>
        {
            options.Dsn = dsn;
            options.Debug = debug;
            options.TracesSampleRate = traceSampleRate;
            options.Environment = isDevelopmentBuild ? "development" : "production";
            options.SendDefaultPii = false;
        });
    }

    public static void Capture(Exception exception) => SentrySdk.CaptureException(exception);
}
