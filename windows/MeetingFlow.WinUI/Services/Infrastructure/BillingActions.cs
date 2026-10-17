using System;
using System.Collections.Generic;
using System.IO;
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
    int? Credits, int? AmountCents, string? CardBrand, string? CardLast4, string? RequestId = null)
{
    public bool IsReady => Status == "ready" && CardLast4 is not null && AmountCents is not null && Guid.TryParse(RequestId, out _);

    public string CardLabel => CardLast4 is null
        ? "your saved card"
        : $"{Capitalize(CardBrand ?? "card")} •••• {CardLast4}";

    private static string Capitalize(string value) =>
        value.Length == 0 ? value : char.ToUpperInvariant(value[0]) + value[1..];
}

/// <summary>What <c>change-subscription</c> reports before a plan change is confirmed.</summary>
public sealed record PlanChangePreview(
    string Version, string CurrentPlan, int? CurrentAmount, string? CurrentInterval, string? EndsAt,
    bool Cancelling, bool HasSchedule, string? PendingPlan, string? TargetPlan, int? TargetAmount,
    string? TargetInterval, bool CanSchedule);

/// <summary><c>Status</c> is <c>succeeded</c>, <c>processing</c>, <c>declined</c> or <c>use_checkout</c>.</summary>
public sealed record QuickTopUpResult(string Status, int? Credits, string? Message, string? Reason, string? RequestId = null);

/// <summary>
/// One-tap credit packs (<c>quick-top-up</c>) and the cancellation page with the
/// win-back offer (<c>create-portal</c>, <c>flow: "cancel"</c>).
/// </summary>
public static class BillingActions
{
    private static string PendingPath => Path.Combine(LocalDataScope.ScopedDirectory(
        SupabaseService.Shared.CurrentUser?.Id ?? throw new SupabaseException("Not authenticated")), "pending-top-up.txt");

    private static Guid? ReadPending(string path)
    {
        if (!File.Exists(path)) return null;
        return Guid.TryParse(File.ReadAllText(path), out var id) ? id : throw new InvalidDataException("Purchase recovery data is unavailable");
    }

    public static void AcknowledgeTopUp(Guid requestId)
    {
        var path = PendingPath;
        if (ReadPending(path) == requestId) File.Delete(path);
    }

    public static async Task<QuickTopUpPreview> PreviewTopUpAsync(string packId)
    {
        if (ReadPending(PendingPath) is { } pendingId)
        {
            var result = await TopUpStatusAsync(pendingId);
            if (result.Status is not ("declined" or "use_checkout" or "ready"))
                return new QuickTopUpPreview(result.Status == "succeeded" ? "succeeded" : "processing", result.Reason, null, null, result.Credits, null, null, null, pendingId.ToString("D"));
            AcknowledgeTopUp(pendingId);
        }
        var json = await SupabaseService.Shared.CallEdgeFunctionAsync("quick-top-up",
            new Dictionary<string, object> { ["pack_id"] = packId, ["mode"] = "preview", ["protocol_version"] = 2 });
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
            hasCard ? Str(card, "last4") : null, Str(json, "request_id"));
    }

    /// <summary>Charges the saved card. <paramref name="requestId"/> makes a repeated tap the same charge.</summary>
    public static async Task<QuickTopUpResult> ChargeTopUpAsync(string packId, Guid requestId)
    {
        var path = PendingPath;
        if (ReadPending(path) is { } pendingId && pendingId != requestId) return await TopUpStatusAsync(pendingId);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temporary, requestId.ToString("D"));
            File.Move(temporary, path, overwrite: true);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
        var json = await SupabaseService.Shared.CallEdgeFunctionAsync("quick-top-up",
            new Dictionary<string, object>
            {
                ["pack_id"] = packId,
                ["mode"] = "charge",
                ["request_id"] = requestId.ToString("D"),
                ["protocol_version"] = 2,
            });
        var result = new QuickTopUpResult(
            Str(json, "status") ?? "processing", Int(json, "credits"), Str(json, "message"), Str(json, "reason"), Str(json, "request_id"));
        if (result.Status is "succeeded" or "processing")
        {
            try { await SubscriptionService.Shared.RefreshAsync(); }
            catch (Exception ex) { AppLogger.Net.Warning($"Refresh after top-up failed: {ex.Message}"); }
        }
        else if (result.Status is "declined" or "use_checkout" && ReadPending(path) == requestId) File.Delete(path);
        return result;
    }

    public static async Task<QuickTopUpResult> TopUpStatusAsync(Guid requestId)
    {
        var json = await SupabaseService.Shared.CallEdgeFunctionAsync("quick-top-up",
            new Dictionary<string, object> { ["mode"] = "status", ["request_id"] = requestId.ToString("D"), ["protocol_version"] = 2 });
        var result = new QuickTopUpResult(Str(json, "status") ?? "processing", Int(json, "credits"), Str(json, "message"), Str(json, "reason"), Str(json, "request_id"));
        if (result.Status == "succeeded") await SubscriptionService.Shared.RefreshAsync();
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

    /// <summary>
    /// Reviews moving the current Stripe subscription to <paramref name="planId"/>
    /// (<c>interval</c> is <c>monthly</c> or <c>annual</c>). Same edge function the
    /// website's billing page uses, so a lower plan no longer needs the browser.
    /// macOS parity: <c>SubscriptionService.previewPlanChange</c>.
    /// </summary>
    public static async Task<PlanChangePreview> PreviewPlanChangeAsync(string planId, string interval)
    {
        var json = await SupabaseService.Shared.CallEdgeFunctionAsync("change-subscription",
            new Dictionary<string, object> { ["action"] = "preview", ["plan_id"] = planId, ["interval"] = interval });
        return new PlanChangePreview(
            Version: Str(json, "version") ?? throw new SupabaseException("No preview version"),
            CurrentPlan: Str(json, "current_plan") ?? "your plan",
            CurrentAmount: Int(json, "current_amount"),
            CurrentInterval: Str(json, "current_interval"),
            EndsAt: Str(json, "ends_at"),
            Cancelling: Bool(json, "cancelling"),
            HasSchedule: Bool(json, "has_schedule"),
            PendingPlan: Str(json, "pending_plan"),
            TargetPlan: Str(json, "target_plan"),
            TargetAmount: Int(json, "target_amount"),
            TargetInterval: Str(json, "target_interval"),
            CanSchedule: Bool(json, "can_schedule"));
    }

    /// <summary>
    /// Schedules the reviewed change for the end of the paid period.
    /// <paramref name="version"/> must be the one the user saw; the server rejects stale ones.
    /// </summary>
    public static async Task SchedulePlanChangeAsync(string planId, string interval, string version)
    {
        await SupabaseService.Shared.CallEdgeFunctionAsync("change-subscription",
            new Dictionary<string, object>
            {
                ["action"] = "schedule", ["plan_id"] = planId, ["interval"] = interval,
                ["version"] = version, ["request_id"] = Guid.NewGuid().ToString("D"),
            });
        await SubscriptionService.Shared.RefreshAsync();
    }

    /// <summary>The <c>{"error": "..."}</c> text an edge function returned, when there is one.</summary>
    public static string? ServerMessage(Exception error)
    {
        if (error is not SupabaseException { StatusCode: not null } failure) return null;
        int start = failure.Message.IndexOf('{');
        if (start < 0) return null;
        try
        {
            using var doc = JsonDocument.Parse(failure.Message[start..]);
            var message = Str(doc.RootElement, "error");
            return string.IsNullOrWhiteSpace(message) ? null : message;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary>HTTP status of an edge-function failure, when known.</summary>
    public static int? ServerStatus(Exception error) => (error as SupabaseException)?.StatusCode;

    private static bool Bool(JsonElement element, string name) =>
        element.ValueKind == JsonValueKind.Object
        && element.TryGetProperty(name, out var value)
        && value.ValueKind == JsonValueKind.True;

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
