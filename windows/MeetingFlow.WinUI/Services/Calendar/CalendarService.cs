using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

internal sealed record CloudCalendarConnection(string Id, string Provider, string AccountEmail, string Status)
{
    public bool NeedsReconnect => Status == "needs_reauth";

    public CalendarSource Source => CalendarSourceText.Parse(Provider);
}

/// <summary>The server's wire shapes, parsed in one place so a change on either side is a one-place edit.</summary>
internal static class CloudCalendarWire
{
    public static string String(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object && element.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString() ?? string.Empty
            : string.Empty;

    public static (List<CloudCalendarConnection> Connections, HashSet<string> Available) ParseList(JsonElement root)
    {
        var connections = new List<CloudCalendarConnection>();
        if (root.TryGetProperty("connections", out var rows) && rows.ValueKind == JsonValueKind.Array)
            foreach (var row in rows.EnumerateArray())
                connections.Add(new CloudCalendarConnection(
                    String(row, "id"), String(row, "provider"), String(row, "account_email"), String(row, "status")));

        var available = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        if (root.TryGetProperty("available", out var names) && names.ValueKind == JsonValueKind.Array)
            foreach (var name in names.EnumerateArray())
                if (name.ValueKind == JsonValueKind.String && name.GetString() is { } text) available.Add(text);
        return (connections, available);
    }

    public static List<CalendarMeeting> ParseEvents(JsonElement root)
    {
        var meetings = new List<CalendarMeeting>();
        if (!root.TryGetProperty("events", out var events) || events.ValueKind != JsonValueKind.Array) return meetings;
        foreach (var item in events.EnumerateArray())
        {
            if (!TryDate(String(item, "start"), out var start) || !TryDate(String(item, "end"), out var end)) continue;
            var attendees = new List<CalendarAttendee>();
            if (item.TryGetProperty("attendees", out var people) && people.ValueKind == JsonValueKind.Array)
                foreach (var person in people.EnumerateArray())
                    attendees.Add(new CalendarAttendee(
                        String(person, "name"), String(person, "email"),
                        person.TryGetProperty("self", out var self) && self.ValueKind == JsonValueKind.True));
            meetings.Add(new CalendarMeeting(
                String(item, "id"), String(item, "title"), start, end, attendees,
                String(item, "notes"), String(item, "location"), CalendarSourceText.Parse(String(item, "source"))));
        }
        return meetings;
    }

    public static bool TryDate(string text, out DateTimeOffset value) =>
        DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out value);

    public static string Iso(DateTimeOffset value) => value.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture);
}

/// <summary>
/// Google Calendar and Outlook accounts connected to the user's Meeting Flow account. Provider
/// tokens live on the server; this only asks the <c>calendar-oauth</c> and <c>calendar-events</c>
/// functions. macOS parity: <c>CloudCalendarService</c>.
/// </summary>
internal sealed class CloudCalendarService
{
    public static readonly CloudCalendarService Shared = new();

    public enum FetchKind { Skipped, Fetched, Throttled, Failed }

    public sealed record Fetch(FetchKind Kind, List<CalendarMeeting> Meetings);

    public event Action? Changed;

    public IReadOnlyList<CloudCalendarConnection> Connections { get; private set; } = [];
    public IReadOnlySet<string> Available { get; private set; } = new HashSet<string>();
    public bool IsBusy { get; private set; }
    public string? LastError { get; private set; }

    public bool HasConnections => Connections.Count > 0;
    public IEnumerable<CloudCalendarConnection> NeedingReconnect => Connections.Where(c => c.NeedsReconnect);

    private CloudCalendarService() { }

    public bool Offers(CalendarSource source) => Available.Contains(source == CalendarSource.Google ? "google" : "microsoft");

    public async Task RefreshConnectionsAsync()
    {
        if (RuntimeLaunchOptions.CalendarPreviewKind is not null) return; // sample accounts stay as seeded
        if (!SupabaseService.Shared.IsAuthenticated) { Reset(); return; }
        try
        {
            var root = await SupabaseService.Shared.CallEdgeFunctionAsync("calendar-oauth", new { action = "list" });
            var (connections, available) = CloudCalendarWire.ParseList(root);
            Connections = connections;
            Available = available;
            Changed?.Invoke();
        }
        catch (Exception ex)
        {
            // Offline, or the functions are not deployed yet: keep what was shown.
            AppLogger.Net.Warning($"Calendar connections unavailable: {ex.GetType().Name}");
        }
    }

    /// <summary>Review mode only: two connected accounts, so the strip draws as it does for a signed-in user.</summary>
    internal void SeedPreview(bool needsReconnect = false)
    {
        Connections = [new("dbg-g", "google", "me@mycorp.com", "active"), new("dbg-m", "microsoft", "me@globex.io", needsReconnect ? "needs_reauth" : "active")];
        Available = new HashSet<string>(["google", "microsoft"], StringComparer.OrdinalIgnoreCase);
        Changed?.Invoke();
    }

    /// <summary>The manage dialog clears a stale message when it closes (macOS <c>onDisappear</c>).</summary>
    public void ClearError()
    {
        if (LastError is null) return;
        LastError = null;
        Changed?.Invoke();
    }

    public void Reset()
    {
        Connections = [];
        Available = new HashSet<string>();
        LastError = null;
        Changed?.Invoke();
    }

    /// <summary>
    /// Opens the provider's sign-in in the default browser. The browser returns to
    /// <c>meetingflow://calendar?status=…</c>, which <see cref="HandleCallbackAsync"/> reads.
    /// </summary>
    public async Task ConnectAsync(CalendarSource source)
    {
        if (IsBusy) return;
        // The provider's sign-in page is a browser window that Stealth Mode cannot hide from a screen share.
        if (AppPreferences.Shared.StealthMode)
        {
            SetError("Turn Stealth Mode off to sign in, so the sign-in page isn't visible to others. You can turn it back on afterwards.");
            return;
        }
        IsBusy = true;
        LastError = null;
        Changed?.Invoke();
        try
        {
            var root = await SupabaseService.Shared.CallEdgeFunctionAsync(
                "calendar-oauth", new { action = "start", provider = source == CalendarSource.Google ? "google" : "microsoft", flow = 2 });
            var url = CloudCalendarWire.String(root, "url");
            if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps)
                throw new InvalidOperationException("The server returned no sign-in address.");
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo { FileName = uri.AbsoluteUri, UseShellExecute = true });
        }
        catch (Exception ex)
        {
            AppLogger.Net.Warning($"Calendar connect failed: {ex.GetType().Name}");
            SetError(FriendlyMessage(ex, source));
        }
        finally
        {
            IsBusy = false;
            Changed?.Invoke();
        }
    }

    /// <summary>Reads the result the server put on the return link and reloads the list.</summary>
    public async Task HandleCallbackAsync(Uri uri)
    {
        var query = uri.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries)
            .Select(pair => pair.Split('=', 2))
            .ToDictionary(p => Uri.UnescapeDataString(p[0]), p => p.Length > 1 ? Uri.UnescapeDataString(p[1].Replace('+', ' ')) : string.Empty);
        var status = query.GetValueOrDefault("status") ?? string.Empty;
        AppLogger.Net.Info($"Calendar callback status={status}");

        // The server parks the tokens under a one-time ticket. Only this signed-in app can
        // claim it, so a calendar approved for someone else's link is never attached to
        // this account by a third party.
        if (status == "ready")
        {
            var ticket = query.GetValueOrDefault("ticket") ?? string.Empty;
            try
            {
                if (ticket.Length == 0) throw new InvalidOperationException("The sign-in result had no ticket.");
                await SupabaseService.Shared.CallEdgeFunctionAsync("calendar-oauth", new { action = "complete", ticket });
                status = "connected";
            }
            catch (Exception ex)
            {
                AppLogger.Net.Warning($"Calendar claim failed: {ex.GetType().Name}");
                status = "error";
            }
        }

        if (status == "connected")
        {
            LastError = null;
            await RefreshConnectionsAsync();
            await CalendarService.Shared.RefreshNowAsync();
        }
        else if (status != "cancelled")
        {
            SetError("Couldn't connect that calendar. Try again.");
        }
        Changed?.Invoke();
    }

    public async Task DisconnectAsync(CloudCalendarConnection connection)
    {
        if (IsBusy) return;
        IsBusy = true;
        Changed?.Invoke();
        try
        {
            await SupabaseService.Shared.CallEdgeFunctionAsync("calendar-oauth", new { action = "disconnect", id = connection.Id });
            Connections = Connections.Where(c => c.Id != connection.Id).ToList();
            await CalendarService.Shared.RefreshNowAsync();
        }
        catch
        {
            SetError($"Couldn't disconnect {connection.AccountEmail}. Check your connection and try again.");
        }
        finally
        {
            IsBusy = false;
            Changed?.Invoke();
        }
    }

    /// <summary>Meetings in the window from every connected account. Never throws.</summary>
    public async Task<Fetch> FetchMeetingsAsync(DateTimeOffset from, DateTimeOffset to)
    {
        if (!SupabaseService.Shared.IsAuthenticated || !HasConnections) return new Fetch(FetchKind.Skipped, []);
        try
        {
            var root = await SupabaseService.Shared.CallEdgeFunctionAsync(
                "calendar-events", new { from = CloudCalendarWire.Iso(from), to = CloudCalendarWire.Iso(to) });
            // Accounts that stopped working show up as "reconnect" without another request.
            if (root.TryGetProperty("connections", out var states) && states.ValueKind == JsonValueKind.Array)
            {
                var status = states.EnumerateArray().ToDictionary(s => CloudCalendarWire.String(s, "id"), s => CloudCalendarWire.String(s, "status"));
                Connections = Connections.Select(c => status.TryGetValue(c.Id, out var next) ? c with { Status = next } : c).ToList();
                Changed?.Invoke();
            }
            return new Fetch(FetchKind.Fetched, CloudCalendarWire.ParseEvents(root));
        }
        catch (SupabaseException ex) when (ex.StatusCode == 429)
        {
            // One call per 5 s: the list we have is seconds old, so this is not a failure.
            return new Fetch(FetchKind.Throttled, []);
        }
        catch (Exception ex)
        {
            AppLogger.Net.Warning($"Calendar events failed: {ex.GetType().Name}");
            return new Fetch(FetchKind.Failed, []);
        }
    }

    internal static string FriendlyMessage(Exception ex, CalendarSource source)
    {
        var name = CalendarSourceText.Label(source);
        if (ex is SupabaseException { StatusCode: 404 or 503 }) return $"{name} isn't set up on the server yet.";
        if (ex is SupabaseException { StatusCode: 429 }) return "Please wait a moment and try again.";
        return $"Couldn't reach {name}. Check your connection and try again.";
    }

    private void SetError(string message)
    {
        LastError = message;
        Changed?.Invoke();
    }
}

/// <summary>
/// Today's meetings from every connected account: refreshes on launch, on a timer and on demand,
/// and keeps the last good list when a refresh fails. macOS parity: <c>CalendarService</c>
/// (Google and Outlook only; Windows has no on-device calendar source).
/// </summary>
internal sealed class CalendarService
{
    public static readonly CalendarService Shared = new();

    private static readonly TimeSpan PollInterval = TimeSpan.FromMinutes(5);

    private readonly SemaphoreSlim _gate = new(1, 1);
    private Timer? _timer;
    private List<CalendarMeeting> _cloud = [];
    private bool _started;

    public event Action? Changed;

    public IReadOnlyList<CalendarMeeting> Today { get; private set; } = [];
    public IReadOnlyList<CalendarMeeting> Tomorrow { get; private set; } = [];
    public bool IsRefreshing { get; private set; }
    public DateTimeOffset? LastUpdated { get; private set; }
    public bool LastRefreshFailed { get; private set; }

    /// <summary>True from Start to Stop. Start on a card is refused meanwhile, so a profile is never swapped under a live meeting.</summary>
    public bool IsMeetingActive { get; private set; }

    public bool HasLoaded => LastUpdated is not null;
    public TodayState Content => TodayContent.Resolve(Today, HasLoaded, LastRefreshFailed);

    private CalendarService() { }

    public bool IsEnabled => AppPreferences.Shared.CalendarTodayEnabled;

    /// <summary>"Stop showing today's meetings" and "Show". Off clears the list and stops reading; on reads again at once.</summary>
    public void SetEnabled(bool enabled)
    {
        AppPreferences.Shared.CalendarTodayEnabled = enabled;
        if (enabled) _ = RefreshNowAsync(reloadConnections: true);
        else Clear(keepConnections: true);
    }

    /// <summary>Loads connections and meetings, then keeps them fresh. Safe to call again.</summary>
    public void Start()
    {
        if (_started) return;
        _started = true;
        if (RuntimeLaunchOptions.CalendarPreviewKind is { } previewKind)
        {
            // Sample meetings in place of the real calendars; nothing signs in, polls or reads an account.
            SeedPreviewMeetings(previewKind);
            return;
        }
        SupabaseService.Shared.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName != nameof(SupabaseService.IsAuthenticated)) return;
            if (SupabaseService.Shared.IsAuthenticated) _ = RefreshNowAsync(reloadConnections: true);
            else Clear();
        };
        CloudCalendarService.Shared.Changed += () => Changed?.Invoke();
        // The plan arrives after launch; rows change from basic to smart prep when it does.
        SubscriptionService.Shared.PropertyChanged += (_, _) =>
        {
            Changed?.Invoke();
            _ = CalendarMeetingTypeResolver.Shared.ResolveAsync(Today.Concat(Tomorrow).ToList());
        };
        EventBus.Shared.OnSessionEvent += evt =>
        {
            IsMeetingActive = CaptureLifecyclePolicy.IsMeetingActive(IsMeetingActive, evt.Type);
            Changed?.Invoke();
        };
        _timer = new Timer(_ => _ = RefreshNowAsync(), null, PollInterval, PollInterval);
        _ = RefreshNowAsync(reloadConnections: true);
    }

    /// <summary>Review mode only (<c>--preview-calendar=kind</c>); the same samples macOS seeds for QA.</summary>
    private void SeedPreviewMeetings(string kind)
    {
        CloudCalendarService.Shared.SeedPreview(needsReconnect: kind == "reconnect");
        var now = DateTimeOffset.Now;
        CalendarAttendee Person(string name, string email, bool me = false) => new(name, email, me);
        var self = Person("Me", "me@mycorp.com", me: true);
        var tomorrow = new DateTimeOffset(now.Date.AddDays(1), now.Offset).AddHours(9.5);
        List<CalendarMeeting> meetings = kind switch
        {
            "tomorrow" =>
            [
                new("dbg-t1", "Technical interview: Staff Engineer", tomorrow, tomorrow.AddHours(1), [self, Person("Priya Nair", "priya@acme-corp.com")], "", "", CalendarSource.Google),
                new("dbg-t2", "Weekly team sync", tomorrow.AddHours(4), tomorrow.AddHours(4.5), [self, Person("Sam Lee", "sam@mycorp.com")], "", "", CalendarSource.Google),
            ],
            "unclear" =>
            [
                new("dbg-u1", "Chat with Sam", now.AddMinutes(40), now.AddMinutes(70), [self, Person("Sam Roe", "sam@globex.io")], "", "", CalendarSource.Google),
                new("dbg-u2", "সাপ্তাহিক বৈঠক", now.AddMinutes(95), now.AddMinutes(125), [self, Person("Kim", "kim@mycorp.com")], "", "", CalendarSource.Microsoft),
            ],
            "empty" or "loading" => [],
            _ =>
            [
                new("dbg-1", "Technical interview: Staff Engineer", now.AddMinutes(-12), now.AddMinutes(33),
                    [self, Person("Priya Nair", "priya@acme-corp.com"), Person("Tom Becker", "tom@acme-corp.com")], "", "https://acme.zoom.us/j/123", CalendarSource.Google),
                new("dbg-2", "Q4 scope review with the client", now.AddMinutes(4), now.AddMinutes(64),
                    [self, Person("Ana Ruiz", "ana@globex.io"), Person("Lee", "lee@globex.io"), Person("Sam", "sam@globex.io"), Person("Kim", "kim@globex.io")],
                    "https://meet.google.com/abc-defg-hij", "", CalendarSource.Microsoft),
                new("dbg-3", "Weekly team sync", now.AddMinutes(95), now.AddMinutes(125), [self, Person("Sam Lee", "sam@mycorp.com")], "", "https://teams.microsoft.com/l/meetup-join/x", CalendarSource.Google),
                new("dbg-4", "Focus: write the proposal and review all the open comments before sending it out", now.AddHours(3), now.AddHours(5), [], "", "", CalendarSource.Google),
                new("dbg-5", "Lunch", now.AddHours(6), now.AddHours(6.5), [], "", "", CalendarSource.Google),
            ],
        };
        if (kind == "loading")
        {
            // The first load never finishes: the skeleton stays up.
            IsRefreshing = true;
            Changed?.Invoke();
            return;
        }
        var (today, next) = CalendarDay.Partition(meetings, now);
        Today = today;
        Tomorrow = next;
        LastUpdated = now;
        Changed?.Invoke();
    }

    private void Clear(bool keepConnections = false)
    {
        _cloud = [];
        Today = [];
        Tomorrow = [];
        LastUpdated = null;
        LastRefreshFailed = false;
        if (!keepConnections) CloudCalendarService.Shared.Reset();
        CalendarMeetingTypeResolver.Shared.Reset();
        Changed?.Invoke();
    }

    /// <summary>The refresh button. Ignored while one is running.</summary>
    public async Task RefreshNowAsync(bool reloadConnections = false)
    {
        // Hidden by the user: read nothing, keep no events in memory.
        if (!IsEnabled) return;
        if (RuntimeLaunchOptions.CalendarPreviewKind is { } preview)
        {
            // Samples never touch the network; give the refresh the time a real one takes so its motion can be seen.
            if (preview == "loading" || IsRefreshing) return;
            IsRefreshing = true;
            Changed?.Invoke();
            await Task.Delay(450);
            IsRefreshing = false;
            LastUpdated = DateTimeOffset.Now;
            Changed?.Invoke();
            return;
        }
        if (!await _gate.WaitAsync(0)) return;
        try
        {
            IsRefreshing = true;
            Changed?.Invoke();
            if (reloadConnections || !CloudCalendarService.Shared.HasConnections)
                await CloudCalendarService.Shared.RefreshConnectionsAsync();

            var now = DateTimeOffset.Now;
            var (from, to) = CalendarDay.Window(now);
            var fetched = await CloudCalendarService.Shared.FetchMeetingsAsync(from, to);
            var failed = false;
            switch (fetched.Kind)
            {
                case CloudCalendarService.FetchKind.Fetched: _cloud = fetched.Meetings; break;
                case CloudCalendarService.FetchKind.Failed: failed = true; break;
            }

            // A failed or throttled fetch keeps the last good list, so a dropped connection doesn't empty the screen.
            IEnumerable<CalendarMeeting> live = CloudCalendarService.Shared.HasConnections
                ? _cloud.Where(m => m.End > now)
                : Array.Empty<CalendarMeeting>();
            var (today, tomorrow) = CalendarDay.Partition(CalendarMerge.Merge(live), now);
            Today = today;
            Tomorrow = tomorrow;
            LastRefreshFailed = failed;
            // A signed-out or unconnected user has nothing to load, which is a loaded, empty list.
            LastUpdated = now;
            // Unclear kinds get a second opinion when the user asked for one.
            _ = CalendarMeetingTypeResolver.Shared.ResolveAsync(Today.Concat(Tomorrow).ToList());
        }
        finally
        {
            IsRefreshing = false;
            _gate.Release();
            Changed?.Invoke();
        }
    }

    /// <summary>Put what the event tells us on the active profile, then start the meeting like the Start button.</summary>
    public void StartMeeting(CalendarMeeting meeting)
    {
        if (IsMeetingActive) return;
        var profiles = ProfileManager.Shared;
        // A half-typed edit would otherwise be overwritten by the saved copy.
        profiles.FlushPendingSave();
        // Filling the profile from the event is smart prep, for paid plans; a free plan still
        // starts the meeting, with the profile as it is.
        if (CalendarSmartPrep.IsUnlocked())
        {
            var profile = profiles.ActiveProfile;
            if (CalendarMeetingHeuristics.Apply(CalendarMeetingHeuristics.Prefill(meeting, CalendarMeetingTypeResolver.Shared.TypeFor(meeting)), profile))
                profiles.SaveProfile(profile);
        }
        EventBus.Shared.PublishCalendarMeetingStartRequested();
    }

    /// <summary>Meetings the reminder watches: today's and tomorrow's, so a 00:05 meeting still reminds at 23:59 (macOS <c>upcoming</c>).</summary>
    public IReadOnlyList<CalendarMeeting> Upcoming => Today.Concat(Tomorrow).ToList();
}
