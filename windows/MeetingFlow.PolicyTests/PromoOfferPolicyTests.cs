using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

public class PromoOfferPolicyTests
{
    private static readonly DateTimeOffset Now = new(2026, 11, 22, 12, 0, 0, TimeSpan.Zero);

    private static PromoOffer Offer(
        string id = "offer-1",
        PromoOfferStyle style = PromoOfferStyle.Strip,
        string title = "25% off Pro",
        string? body = "Limited-time launch offer.",
        string? ctaLabel = "Upgrade",
        string? ctaUrl = "https://www.meetingflowapp.com/pricing",
        DateTimeOffset? startsAt = null,
        DateTimeOffset? endsAt = null,
        int priority = 0,
        bool dismissible = true,
        string? minAppVersion = null) =>
        new(
            id,
            style,
            title,
            body,
            ctaLabel,
            ctaUrl,
            startsAt ?? Now.AddHours(-1),
            endsAt ?? Now.AddDays(3),
            priority,
            dismissible,
            minAppVersion);

    [Fact]
    public void DecodeListParsesValidRowsAndSkipsMalformedOnes()
    {
        const string json = """
        [
          {
            "id": "11111111-1111-1111-1111-111111111111",
            "style": "strip",
            "title": "Save 25%",
            "body": "Ends Friday",
            "cta_label": "See plans",
            "cta_url": "https://meetingflowapp.com/pricing",
            "starts_at": "2026-11-21T00:00:00Z",
            "ends_at": "2026-11-28T00:00:00.500Z",
            "priority": 10,
            "dismissible": false,
            "min_app_version": "1.0.0"
          },
          {
            "id": "22222222-2222-2222-2222-222222222222",
            "style": "future_modal",
            "title": "Unknown style",
            "starts_at": "2026-11-21T00:00:00Z",
            "ends_at": "2026-11-28T00:00:00Z"
          },
          {
            "id": "",
            "style": "toast",
            "title": "Missing id",
            "starts_at": "2026-11-21T00:00:00Z",
            "ends_at": "2026-11-28T00:00:00Z"
          }
        ]
        """;

        var list = PromoOffer.DecodeList(json);
        Assert.Single(list);
        Assert.Equal("11111111-1111-1111-1111-111111111111", list[0].Id);
        Assert.Equal(PromoOfferStyle.Strip, list[0].Style);
        Assert.Equal(10, list[0].Priority);
        Assert.False(list[0].Dismissible);
        Assert.Equal("1.0.0", list[0].MinAppVersion);
        Assert.Empty(PromoOffer.DecodeList("not json"));
    }

    [Fact]
    public void SafeUrlAllowsOwnHttpsHostsOnly()
    {
        Assert.NotNull(PromoOfferPolicy.SafeUrl("https://meetingflowapp.com/pricing"));
        Assert.NotNull(PromoOfferPolicy.SafeUrl("https://www.meetingflowapp.com/app?plan=pro"));
        Assert.NotNull(PromoOfferPolicy.SafeUrl("https://meetingflowapp.com:443/pricing"));

        Assert.Null(PromoOfferPolicy.SafeUrl(null));
        Assert.Null(PromoOfferPolicy.SafeUrl(""));
        Assert.Null(PromoOfferPolicy.SafeUrl("http://www.meetingflowapp.com/pricing"));
        Assert.Null(PromoOfferPolicy.SafeUrl("https://evil.example.com/pricing"));
        Assert.Null(PromoOfferPolicy.SafeUrl("https://user:pass@meetingflowapp.com/pricing"));
        Assert.Null(PromoOfferPolicy.SafeUrl("https://meetingflowapp.com:8443/pricing"));
        Assert.Null(PromoOfferPolicy.SafeUrl("meetingflow://settings/billing"));
        Assert.Null(PromoOfferPolicy.SafeUrl("file:///C:/Windows/System32/calc.exe"));
        Assert.Null(PromoOfferPolicy.SafeUrl(@"\\server\share\file.exe"));
    }

    [Fact]
    public void SanitizedClampsFieldsAndRejectsBadLinksOrBlankTitle()
    {
        Assert.Null(PromoOfferPolicy.Sanitized(Offer(title: "   ")));
        Assert.Null(PromoOfferPolicy.Sanitized(Offer(ctaUrl: "http://evil.com")));

        var longOffer = Offer(
            title: new string('A', 120),
            body: new string('B', 260),
            ctaLabel: "   ",
            ctaUrl: "https://www.meetingflowapp.com/pricing");
        var clean = PromoOfferPolicy.Sanitized(longOffer);
        Assert.NotNull(clean);
        Assert.Equal(PromoOfferPolicy.MaxTitleLength, clean!.Title.Length);
        Assert.Equal(PromoOfferPolicy.MaxBodyLength, clean.Body!.Length);
        Assert.Equal("View offer", clean.CtaLabel);

        var noUrl = PromoOfferPolicy.Sanitized(Offer(ctaLabel: "Click", ctaUrl: null));
        Assert.NotNull(noUrl);
        Assert.Null(noUrl!.CtaLabel);
    }

    [Fact]
    public void SelectRespectsMeetingWindowDismissalsVersionAndPriorityOrder()
    {
        var offers = new[]
        {
            Offer(id: "b", priority: 5, endsAt: Now.AddDays(5)),
            Offer(id: "a", priority: 5, endsAt: Now.AddDays(5)),
            Offer(id: "sooner", priority: 5, endsAt: Now.AddDays(2)),
            Offer(id: "higher", priority: 10, endsAt: Now.AddDays(10)),
            Offer(id: "future", startsAt: Now.AddHours(2), priority: 99),
            Offer(id: "expired", endsAt: Now, priority: 99),
            Offer(id: "too-new", minAppVersion: "2.0.0", priority: 99),
            Offer(id: "toast-only", style: PromoOfferStyle.Toast, priority: 99),
        };

        Assert.Null(PromoOfferPolicy.Select(offers, PromoOfferStyle.Strip, Now, new HashSet<string>(), meetingActive: true, appVersion: "1.0.0"));

        var picked = PromoOfferPolicy.Select(offers, PromoOfferStyle.Strip, Now, new HashSet<string>(), meetingActive: false, appVersion: "1.0.0");
        Assert.Equal("higher", picked?.Id);

        var dismissed = new HashSet<string> { "higher" };
        var next = PromoOfferPolicy.Select(offers, PromoOfferStyle.Strip, Now, dismissed, meetingActive: false, appVersion: "1.0.0");
        Assert.Equal("sooner", next?.Id);

        dismissed.Add("sooner");
        var tieBreak = PromoOfferPolicy.Select(offers, PromoOfferStyle.Strip, Now, dismissed, meetingActive: false, appVersion: "1.0.0");
        Assert.Equal("a", tieBreak?.Id);
    }

    [Fact]
    public void RemainingTextFormatsDaysHoursSoonAndEnded()
    {
        Assert.Equal("Ended", PromoOfferPolicy.RemainingText(Now, Now));
        Assert.Equal("Ends soon", PromoOfferPolicy.RemainingText(Now.AddMinutes(45), Now));
        Assert.Equal("1 hour left", PromoOfferPolicy.RemainingText(Now.AddHours(1.5), Now));
        Assert.Equal("5 hours left", PromoOfferPolicy.RemainingText(Now.AddHours(5), Now));
        Assert.Equal("1 day left", PromoOfferPolicy.RemainingText(Now.AddDays(1.2), Now));
        Assert.Equal("4 days left", PromoOfferPolicy.RemainingText(Now.AddDays(4), Now));
    }

    [Fact]
    public void DismissalsDeduplicateAndCapAtFifty()
    {
        IReadOnlyList<string> saved = Array.Empty<string>();
        var dismissals = new PromoDismissals(persist: ids => saved = ids);
        for (int i = 0; i < 60; i++) dismissals.Dismiss($"id-{i}");

        Assert.Equal(PromoDismissals.Limit, dismissals.All.Count);
        Assert.False(dismissals.Contains("id-0"));
        Assert.True(dismissals.Contains("id-59"));
        Assert.Equal(PromoDismissals.Limit, saved.Count);
    }

    [Fact]
    public async Task CoordinatorHandlesSignOutOfflineExpiryAndNonDismissibleOffers()
    {
        bool signedIn = true;
        bool meetingActive = false;
        var current = Now;
        IReadOnlyList<PromoOffer> serverOffers = [Offer(id: "live", endsAt: Now.AddHours(2), dismissible: false)];
        bool shouldFail = false;

        var coordinator = new PromoOfferCoordinator(
            fetch: _ => shouldFail ? throw new InvalidOperationException("offline") : Task.FromResult(serverOffers),
            isSignedIn: () => signedIn,
            isMeetingActive: () => meetingActive,
            appVersion: "1.0.0",
            clock: () => current,
            dismissals: new PromoDismissals());

        await coordinator.RefreshAsync();
        Assert.Equal("live", coordinator.OfferFor(PromoOfferStyle.Strip)?.Id);

        // Non-dismissible offer stays visible
        coordinator.Dismiss(coordinator.OfferFor(PromoOfferStyle.Strip)!);
        Assert.Equal("live", coordinator.OfferFor(PromoOfferStyle.Strip)?.Id);

        // Offline refresh preserves current offers
        shouldFail = true;
        await coordinator.RefreshAsync();
        Assert.Equal("live", coordinator.OfferFor(PromoOfferStyle.Strip)?.Id);

        // Meeting active hides offer
        meetingActive = true;
        Assert.Null(coordinator.OfferFor(PromoOfferStyle.Strip));
        meetingActive = false;

        // Clock expiry retires offer automatically
        current = Now.AddHours(3);
        Assert.Null(coordinator.OfferFor(PromoOfferStyle.Strip));

        // Sign out clears offers
        signedIn = false;
        await coordinator.RefreshAsync();
        Assert.Empty(coordinator.Offers);
    }
}
