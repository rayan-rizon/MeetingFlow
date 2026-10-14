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
/// Exceptions the app throws on purpose with a user-facing sentence
/// (<see cref="InvalidOperationException"/> from the proxy mapping: credits,
/// plan limits, email confirmation) are passed through. Anything else that is
/// not a recognised network failure is deliberately not echoed.
/// </summary>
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

            case IOException { InnerException: { } inner }:
                return Message(inner, fallback);

            case InvalidOperationException invalid when !string.IsNullOrWhiteSpace(invalid.Message):
                return invalid.Message;

            default:
                return fallback;
        }
    }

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
        SocketError.ConnectionRefused or SocketError.HostUnreachable
            => "Couldn't reach the server. Check your connection and try again.",
        SocketError.TimedOut
            => "The request timed out. Check your connection and try again.",
        SocketError.NetworkDown or SocketError.NetworkUnreachable or SocketError.ConnectionReset or SocketError.ConnectionAborted
            => "No internet connection. Check your network and try again.",
        _ => fallback,
    };
}
