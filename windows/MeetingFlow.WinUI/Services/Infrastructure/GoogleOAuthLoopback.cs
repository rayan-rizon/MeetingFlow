using System.Net;
using System.Security.Cryptography;
using System.Text;

namespace MeetingFlow.WinUI.Services;

/// <summary>Returns the result of a Windows Google sign-in to the system browser.</summary>
internal sealed class GoogleOAuthLoopback : IDisposable
{
    // Supabase allowlist: http://127.0.0.1:43851/auth/callback/*/
    private const string CallbackBase = "http://127.0.0.1:43851/auth/callback/";
    private static readonly string HandoffScript = """
        const acknowledgment = location.pathname + "opened";
        history.replaceState(null, "", "/");
        const openApp = document.querySelector("a");
        fetch(acknowledgment).then(response => {
            if (response.status !== 204) return;
            window.close();
            setTimeout(() => location.replace("about:blank"), 200);
        }).catch(() => {});
        location.assign(openApp.href);
        setTimeout(() => { openApp.hidden = false; }, 2000);
        """.ReplaceLineEndings("\n");
    private static readonly string HandoffScriptHash =
        Convert.ToBase64String(SHA256.HashData(Encoding.UTF8.GetBytes(HandoffScript)));
    private readonly HttpListener _listener = new();
    private readonly TaskCompletionSource _appOpened = new(TaskCreationOptions.RunContinuationsAsynchronously);

    internal GoogleOAuthLoopback(string nonce)
    {
        RedirectUri = new Uri($"{CallbackBase}{nonce}/");
        try
        {
            _listener.Prefixes.Add(RedirectUri.AbsoluteUri);
            _listener.Start();
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    internal Uri RedirectUri { get; }

    internal async Task<HttpListenerContext?> ReceiveAsync(string suffix = "")
    {
        try
        {
            while (true)
            {
                var context = await _listener.GetContextAsync();
                if (context.Request.HttpMethod == "GET" &&
                    context.Request.Url?.GetLeftPart(UriPartial.Path) == RedirectUri.AbsoluteUri + suffix)
                {
                    return context;
                }

                context.Response.StatusCode = (int)HttpStatusCode.NotFound;
                context.Response.Close();
            }
        }
        catch (HttpListenerException) when (!_listener.IsListening)
        {
            return null;
        }
        catch (ObjectDisposedException)
        {
            return null;
        }
    }

    internal void AcknowledgeAppOpened() => _appOpened.TrySetResult();

    internal async Task WaitForBrowserCleanupAsync()
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        try
        {
            var context = await ReceiveAsync("opened").WaitAsync(timeout.Token);
            if (context is null) return;

            using var response = context.Response;
            response.Headers["Cache-Control"] = "no-store";
            await _appOpened.Task.WaitAsync(timeout.Token);
            response.StatusCode = (int)HttpStatusCode.NoContent;
        }
        catch (OperationCanceledException) when (timeout.IsCancellationRequested)
        {
            // The sign-in has already completed if the browser never confirms the handoff.
        }
    }

    internal static async Task RespondAsync(HttpListenerResponse response, bool success)
    {
        using (response)
        {
            response.Headers["Cache-Control"] = "no-store";
            response.Headers["Referrer-Policy"] = "no-referrer";
            var page = Encoding.UTF8.GetBytes(success ? $"""
                <!doctype html>
                <html lang="en">
                <meta charset="utf-8">
                <title>Meeting Flow</title>
                <a href="{UrlSchemeRegistrar.OpenAppUri}" hidden>Open Meeting Flow</a>
                <script>{HandoffScript}</script>
                <noscript><a href="{UrlSchemeRegistrar.OpenAppUri}">Open Meeting Flow</a></noscript>
                </html>
                """ : """
                <!doctype html>
                <html lang="en">
                <meta charset="utf-8">
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <title>Sign-in could not be completed</title>
                <h1>Sign-in could not be completed</h1>
                <p>Close this tab and try signing in again from Meeting Flow.</p>
                </html>
                """);
            response.ContentType = "text/html; charset=utf-8";
            response.ContentLength64 = page.Length;
            const string policy = "default-src 'none'; frame-ancestors 'none'";
            response.Headers["Content-Security-Policy"] = success
                ? $"{policy}; connect-src 'self'; script-src 'sha256-{HandoffScriptHash}'"
                : policy;
            await response.OutputStream.WriteAsync(page);
        }
    }

    public void Dispose() => _listener.Close();
}
