using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading.Tasks;

namespace MeetingFlow.WinUI.Services;

/// <summary>
/// What one tap would charge: the saved card and the pack's price, or why one
/// tap is unavailable (<c>Status == "use_checkout"</c>), in which case the pack
/// is bought through the normal Checkout page instead. macOS parity.
/// </summary>
public sealed record QuickTopUpPreview(
    string Status, string? Reason, string? PackId, string? PackName,
    int? Credits, int? AmountCents, string? CardBrand, string? CardLast4)
{
    public bool IsReady => Status == "ready" && CardLast4 is not null && AmountCents is not null;

    public string CardLabel => CardLast4 is null
        ? "your saved card"
        : $"{Capitalize(CardBrand ?? "card")} •••• {CardLast4}";

    private static string Capitalize(string value) =>
        value.Length == 0 ? value : char.ToUpperInvariant(value[0]) + value[1..];
}

/// <summary><c>Status</c> is <c>succeeded</c>, <c>processing</c>, <c>declined</c> or <c>use_checkout</c>.</summary>
public sealed record QuickTopUpResult(string Status, int? Credits, string? Message, string? Reason);

/// <summary>
/// One-tap credit packs (<c>quick-top-up</c>) and the cancellation page with the
/// win-back offer (<c>create-portal</c>, <c>flow: "cancel"</c>).
/// </summary>
public static class BillingActions
{
    public static async Task<QuickTopUpPreview> PreviewTopUpAsync(string packId)
    {
        var json = await SupabaseService.Shared.CallEdgeFunctionAsync("quick-top-up",
            new Dictionary<string, object> { ["pack_id"] = packId, ["mode"] = "preview" });
        JsonElement card = default;
        var hasCard = json.TryGetProperty("card", out card) && card.ValueKind == JsonValueKind.Object;
        return new QuickTopUpPreview(
            Str(json, "status") ?? "use_checkout",
            Str(json, "reason"),
            Str(json, "pack_id"),
            Str(json, "pack_name"),
            Int(json, "credits"),
            Int(json, "amount_cents"),
            hasCard ? Str(card, "brand") : null,
            hasCard ? Str(card, "last4") : null);
    }

    /// <summary>Charges the saved card. <paramref name="requestId"/> makes a repeated tap the same charge.</summary>
    public static async Task<QuickTopUpResult> ChargeTopUpAsync(string packId, Guid requestId)
    {
        var json = await SupabaseService.Shared.CallEdgeFunctionAsync("quick-top-up",
            new Dictionary<string, object>
            {
                ["pack_id"] = packId,
                ["mode"] = "charge",
                ["request_id"] = requestId.ToString("D"),
            });
        var result = new QuickTopUpResult(
            Str(json, "status") ?? "declined", Int(json, "credits"), Str(json, "message"), Str(json, "reason"));
        if (result.Status is "succeeded" or "processing")
        {
            try { await SubscriptionService.Shared.RefreshAsync(); }
            catch (Exception ex) { AppLogger.Net.Warning($"Refresh after top-up failed: {ex.Message}"); }
        }
        return result;
    }

    /// <summary>
    /// The cancellation page, carrying the one-time win-back offer when the
    /// subscription qualifies. Cancelling lives only here: the billing portal
    /// does not offer it, so no cancellation skips the offer.
    /// </summary>
    public static async Task<string> CreateCancellationPortalUrlAsync()
    {
        var json = await SupabaseService.Shared.CallEdgeFunctionAsync("create-portal",
            new Dictionary<string, object> { ["return_url"] = "meetingflow://settings", ["flow"] = "cancel" });
        return Str(json, "url") ?? throw new SupabaseException("No portal URL");
    }

    private static string? Str(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object
        && element.TryGetProperty(name, out var value)
        && value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : null;

    private static int? Int(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object
        && element.TryGetProperty(name, out var value)
        && value.ValueKind == JsonValueKind.Number
        && value.TryGetInt32(out var number)
            ? number
            : null;
}
