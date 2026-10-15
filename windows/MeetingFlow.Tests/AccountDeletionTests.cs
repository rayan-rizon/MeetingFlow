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
    public void UnexpectedFailure_SaysNothingWasRemoved_AndNeverEchoesRawJson()
    {
        var ex = AccountDeletionException.FromResponse(500, "<html>gateway</html>");
        Assert.Equal(AccountDeletionFailure.Failed, ex.Failure);
        Assert.Contains("Nothing was removed", ex.Message);
        Assert.DoesNotContain("<html>", ex.Message);
    }
}
