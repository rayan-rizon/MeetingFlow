using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// The server's refusals from <c>delete_own_account</c> must reach the user as
/// actionable messages, never as raw PostgREST JSON.
/// </summary>
public sealed class AccountDeletionTests
{
    [Fact]
    public void RecentAuthenticationRefusal_AsksForSignInWithoutSupport()
    {
        var ex = AccountDeletionException.FromResponse(403,
            "{\"code\":\"PT403\",\"message\":\"recent authentication required\"}");
        Assert.Contains("Sign in again", ex.Message);
        Assert.False(ex.CanContactSupport);
    }
    [Fact]
    public void ActiveSubscription_IsRecognisedByItsErrorCode()
    {
        var ex = AccountDeletionException.FromResponse(400,
            "{\"code\":\"P0004\",\"message\":\"cancel your subscription before deleting this account\"}");
        Assert.Equal(AccountDeletionFailure.ActiveSubscription, ex.Failure);
        Assert.Contains("Cancel your subscription", ex.Message);
    }

    [Fact]
    public void AdminAccount_IsRefusedWithItsOwnMessage()
    {
        var ex = AccountDeletionException.FromResponse(403,
            "{\"code\":\"42501\",\"message\":\"remove your admin role before deleting this account\"}");
        Assert.Equal(AccountDeletionFailure.AdminAccount, ex.Failure);
    }

    [Fact]
    public void ExpiredSession_AsksTheUserToSignInAgain()
    {
        var ex = AccountDeletionException.FromResponse(401, "{\"message\":\"JWT expired\"}");
        Assert.Equal(AccountDeletionFailure.NotAuthenticated, ex.Failure);
    }

    [Fact]
    public void UnexpectedFailure_DoesNotClaimTheOutcome_AndNeverEchoesRawJson()
    {
        // macOS (NativeRecoveryTests): a failed request cannot prove the account is intact,
        // so the copy asks the user to check rather than promising "Nothing was removed".
        var ex = AccountDeletionException.FromResponse(500, "<html>gateway</html>");
        Assert.Equal(AccountDeletionFailure.Failed, ex.Failure);
        Assert.Contains("Couldn’t confirm account deletion", ex.Message);
        Assert.DoesNotContain("Nothing was removed", ex.Message);
        Assert.DoesNotContain("<html>", ex.Message);
    }
}
