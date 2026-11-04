using System;
using System.Text.Json;

namespace MeetingFlow.WinUI.Services;

public class SupabaseException : Exception, IUserFacingFailure, IServiceStatusFailure
{
    public int? StatusCode { get; }
    public SupabaseException(string message, int? statusCode = null) : base(message) => StatusCode = statusCode;
    public virtual string UserMessage => Message is "Not authenticated" or "No refresh token" or "Refresh failed"
        ? "Your session expired. Sign in again, then try again."
        : "Couldn’t complete this request. Try again in a moment.";
}

public enum AccountDeletionFailure { ActiveSubscription, AdminAccount, NotAuthenticated, ReauthenticationRequired, Failed }

public sealed class AccountDeletionException : SupabaseException, IAccountDeletionStatusFailure
{
    public AccountDeletionFailure Failure { get; }
    public bool CanContactSupport => Failure == AccountDeletionFailure.Failed && StatusCode is >= 500;
    public override string UserMessage => Message;

    public AccountDeletionException(AccountDeletionFailure failure, string detail = "", int? statusCode = null)
        : base(Describe(failure, detail), statusCode) => Failure = failure;

    public static AccountDeletionException FromResponse(int statusCode, string body)
    {
        var (code, message) = ReadErrorBody(body);

        if (code == "PT403")
            return new(AccountDeletionFailure.ReauthenticationRequired);
        if (code == "P0004" || message.Contains("cancel your subscription", StringComparison.Ordinal))
            return new(AccountDeletionFailure.ActiveSubscription);
        if (message.Contains("admin role", StringComparison.Ordinal))
            return new(AccountDeletionFailure.AdminAccount);
        if (statusCode == 401 || message == "not authenticated")
            return new(AccountDeletionFailure.NotAuthenticated);
        return new(AccountDeletionFailure.Failed, statusCode: statusCode);
    }

    private static (string Code, string Message) ReadErrorBody(string body)
    {
        try
        {
            using var doc = JsonDocument.Parse(body);
            return (ReadString(doc.RootElement, "code"), ReadString(doc.RootElement, "message"));
        }
        catch (JsonException) { return ("", ""); }
    }

    private static string ReadString(JsonElement root, string key) =>
        root.ValueKind == JsonValueKind.Object && root.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.String
            ? value.GetString() ?? "" : "";

    private static string Describe(AccountDeletionFailure failure, string detail) => failure switch
    {
        AccountDeletionFailure.ActiveSubscription =>
            "Cancel your subscription first (Subscription → Manage), then delete the account.",
        AccountDeletionFailure.AdminAccount =>
            "Admin accounts can't be deleted from the app. Remove the admin role first.",
        AccountDeletionFailure.ReauthenticationRequired =>
            "Sign in again before deleting your account. Sign out and sign back in, then retry.",
        AccountDeletionFailure.NotAuthenticated =>
            "Your session expired. Sign in again, then delete the account.",
        _ => "Couldn’t confirm account deletion. Check your account before trying again.",
    };
}
