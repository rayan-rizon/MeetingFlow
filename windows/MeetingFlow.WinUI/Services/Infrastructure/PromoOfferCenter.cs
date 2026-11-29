using System;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// Process-wide host for <see cref="PromoOfferCoordinator"/>.
/// macOS parity: <c>PromoOfferCenter.shared</c>.
/// </summary>
internal static class PromoOfferCenter
{
    public static readonly PromoOfferCoordinator Shared = new(
        fetch: ct => SupabaseService.Shared.GetActivePromotionsAsync("windows", AppSupport.CurrentVersion(), ct),
        isSignedIn: () => SupabaseService.Shared.IsAuthenticated,
        isMeetingActive: () => App.Current?.IsSessionRunning == true,
        appVersion: AppSupport.CurrentVersion(),
        clock: () => DateTimeOffset.UtcNow,
        dismissals: new PromoDismissals(
            initial: AppPreferences.Shared.DismissedPromoOffers,
            persist: ids => AppPreferences.Shared.DismissedPromoOffers = ids),
        logError: message => AppLogger.Net.Warning(message),
        openUrl: uri => ExternalLinks.OpenInBrowser(uri.AbsoluteUri));
}
