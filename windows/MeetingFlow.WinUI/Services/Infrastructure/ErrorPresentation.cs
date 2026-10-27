using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// The single place an exception becomes text a person reads (macOS
/// <c>ErrorPresentation</c>). Windows used to surface <c>ex.Message</c>, which is
/// the technical tier written for logs: "Response status code does not indicate
/// success: 503 (Service Unavailable)." or "A task was canceled." reached the
/// answer panel.
///
/// Only typed, authored failures implementing <see cref="IUserFacingFailure"/>
/// can provide copy (credits, plan limits, email confirmation). Anything else that is
/// not a recognised network failure is deliberately not echoed.
/// </summary>
public interface IUserFacingFailure { string UserMessage { get; } }
public interface IServiceStatusFailure { int? StatusCode { get; } }
public interface IAccountDeletionStatusFailure { bool CanContactSupport { get; } }

public sealed class UserFacingException : InvalidOperationException, IUserFacingFailure
{
    public UserFacingException(string message) : base(message) { }
    public string UserMessage => Message;
}

public static class ErrorPresentation
{
    public const string DefaultFallback = "Something went wrong. Please try again.";

    public static string Message(Exception? error, string fallback = DefaultFallback)
    {
        if (error is null) return fallback;

        switch (error)
        {
            case OperationCanceledException and not TaskCanceledException:
                return fallback;

            // HttpClient reports its own timeout as a TaskCanceledException.
            case TaskCanceledException:
                return "The request timed out. Check your connection and try again.";

            case HttpRequestException http:
                return ForHttp(http, fallback);

            case AuthenticationException:
                return SecureConnection;

            case SocketException socket:
                return ForSocket(socket, fallback);

            case IOException io when (io.HResult & 0xffff) is 112 or 39:
                return "Not enough storage to complete this action. Free some space, then try again.";
            case UnauthorizedAccessException:
                return "Meeting Flow cannot access this file or device. Check its permissions in Windows Settings, then try again.";
            case OutOfMemoryException:
                return "Memory is low. Close other apps, then try again, or choose a smaller offline model in Audio & Models.";
            case DllNotFoundException or BadImageFormatException or PlatformNotSupportedException:
                return "This feature cannot run on this device or installation. Install the correct version of Meeting Flow, or choose cloud transcription in Audio & Models (internet and credits required).";
            case TimeoutException:
                return "The request timed out. Check your connection and try again.";
            case IOException { InnerException: { } inner }:
                return Message(inner, fallback);

            case IUserFacingFailure safe when !string.IsNullOrWhiteSpace(safe.UserMessage):
                return safe.UserMessage;

            default:
                return fallback;
        }
    }

    public static bool ShouldContactBillingSupport(Exception? error) =>
        error is IServiceStatusFailure { StatusCode: >= 500 };

    public static bool ShouldContactAccountDeletionSupport(Exception? error) =>
        error is IAccountDeletionStatusFailure { CanContactSupport: true };

    public const string ServersNotResponding =
        "Meeting Flow's servers aren't responding. Your data is safe — try again in a moment.";

    private const string SecureConnection =
        "Couldn't establish a secure connection. If you're on a work or public network, it may be blocking the app.";

    private static string ForHttp(HttpRequestException error, string fallback)
    {
        if (error.StatusCode is { } status)
        {
            int code = (int)status;
            if (code == 429) return "Too many requests. Wait a moment before trying again.";
            if (code == 402) return "The AI service is temporarily out of capacity. This is on our side — please try again shortly.";
            if (code >= 500) return "AI service temporarily unavailable. Try again in a few seconds.";
            return "The AI service returned an unexpected response. Try again in a few seconds.";
        }

        // No status: the request never completed. Look for the cause underneath.
        for (Exception? inner = error.InnerException; inner is not null; inner = inner.InnerException)
        {
            switch (inner)
            {
                case AuthenticationException:
                    return SecureConnection;
                case SocketException socket:
                    return ForSocket(socket, fallback);
                case TaskCanceledException:
                    return "The request timed out. Check your connection and try again.";
            }
        }

        return "No internet connection. Check your network and try again.";
    }

    private static string ForSocket(SocketException error, string fallback) => error.SocketErrorCode switch
    {
        SocketError.HostNotFound or SocketError.TryAgain or SocketError.NoData
            => "Couldn't reach the server. Check your connection and try again.",
        // A refused connection means the network works and our server is down;
        // telling the user to check their connection sends them the wrong way.
        SocketError.ConnectionRefused
            => ServersNotResponding,
        SocketError.HostUnreachable
            => "Couldn't reach the server. Check your connection and try again.",
        SocketError.TimedOut
            => "The request timed out. Check your connection and try again.",
        SocketError.NetworkDown or SocketError.NetworkUnreachable or SocketError.ConnectionReset or SocketError.ConnectionAborted
            => "No internet connection. Check your network and try again.",
        _ => fallback,
    };
}
