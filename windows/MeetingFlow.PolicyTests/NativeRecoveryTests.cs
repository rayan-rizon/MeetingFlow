using System.Runtime.InteropServices;
using MeetingFlow.WinUI.Services;
using Xunit;
namespace MeetingFlow.PolicyTests;
public class NativeRecoveryTests
{
    [Fact]
    public void FailedOrIdleSetupNeverPretendsItIsLoading()
    {
        foreach (var phase in new[] { OfflineModelPhase.Idle, OfflineModelPhase.Failed, OfflineModelPhase.Paused, OfflineModelPhase.Cancelled })
            Assert.DoesNotContain("loading", OfflineModelResources.SetupDetail(phase), StringComparison.OrdinalIgnoreCase);
        Assert.Contains("Loading", OfflineModelResources.SetupDetail(OfflineModelPhase.Loading));
        Assert.Contains("Downloading", OfflineModelResources.SetupDetail(OfflineModelPhase.Downloading));
        Assert.Contains("uses no credits", OfflineModelResources.SetupDetail(OfflineModelPhase.Ready));
    }
    [Fact]
    public void UnknownExceptionsNeverBecomeUserCopy()
    {
        foreach (var error in new Exception[] { new InvalidOperationException("provider_secret"), new System.Text.Json.JsonException("private json path"), new Exception("private table") })
            Assert.Equal(ErrorPresentation.DefaultFallback, ErrorPresentation.Message(error));
        Assert.Equal("Sign in again.", ErrorPresentation.Message(new UserFacingException("Sign in again.")));
    }
    [Fact]
    public void BillingSupportRequiresTraceableServerFailure()
    {
        Assert.True(ErrorPresentation.ShouldContactBillingSupport(new StatusFailure(503)));
        Assert.False(ErrorPresentation.ShouldContactBillingSupport(new StatusFailure(429)));
        Assert.False(ErrorPresentation.ShouldContactBillingSupport(new StatusFailure(null)));
        Assert.False(ErrorPresentation.ShouldContactBillingSupport(new HttpRequestException("offline")));
        Assert.False(ErrorPresentation.ShouldContactBillingSupport(new InvalidOperationException("browser failed")));
        Assert.True(ErrorPresentation.ShouldContactAccountDeletionSupport(new DeletionStatusFailure(true)));
        Assert.False(ErrorPresentation.ShouldContactAccountDeletionSupport(new DeletionStatusFailure(false)));
    }
    [Theory]
    [InlineData(112)]
    [InlineData(39)]
    public void FullDiskExplainsStorage(int code) => Assert.Contains("storage", ErrorPresentation.Message(new IOException("secret path", unchecked((int)0x80070000) | code)));
    [Fact]
    public void ResourcesHaveActionableMessages()
    {
        Assert.Contains("permission", ErrorPresentation.Message(new UnauthorizedAccessException("private path")));
        Assert.Contains("Memory", ErrorPresentation.Message(new OutOfMemoryException("private allocation")));
        Assert.Contains("device", ErrorPresentation.Message(new DllNotFoundException("whisper.dll")));
        Assert.Contains("device", ErrorPresentation.Message(new BadImageFormatException("private loader")));
    }
    [Theory]
    [InlineData("tiny.en")][InlineData("base.en")][InlineData("base")][InlineData("small")][InlineData("distil-small.en")][InlineData("distil-large-v3")]
    public void AllModelsReserveWorkingSpace(string model)
    {
        long budget = OfflineModelResources.DiskBudget(model);
        var ex = Assert.Throws<UserFacingException>(() => OfflineModelResources.Validate(model, 32_000_000_000, false, budget - 1));
        Assert.Contains("storage", ErrorPresentation.Message(ex));
        OfflineModelResources.Validate(model, 32_000_000_000, false, budget);
        OfflineModelResources.Validate(model, 32_000_000_000, false, 128_000_000, budget);
    }
    [Fact]
    public void CachedModelCannotBypassMemoryOrArchitectureGate()
    {
        Assert.Throws<UserFacingException>(() => OfflineModelResources.Validate("base", 32_000_000_000, true, long.MaxValue, long.MaxValue));
        Assert.Throws<UserFacingException>(() => OfflineModelResources.Validate("distil-large-v3", 4_000_000_000, false, long.MaxValue));
        Assert.Throws<UserFacingException>(() => OfflineModelResources.Validate("tiny.en", 32_000_000_000, false, long.MaxValue, architecture: Architecture.X86));
        Assert.Throws<UserFacingException>(() => OfflineModelResources.Validate("base", 32_000_000_000, false, long.MaxValue, cpuSupported: false));
        Assert.Throws<UserFacingException>(() => OfflineModelResources.Validate("unknown", 32_000_000_000, false, long.MaxValue));
    }

    private sealed class StatusFailure(int? statusCode) : Exception, IServiceStatusFailure
    {
        public int? StatusCode { get; } = statusCode;
    }
    private sealed class DeletionStatusFailure(bool canContactSupport) : Exception, IAccountDeletionStatusFailure
    {
        public bool CanContactSupport { get; } = canContactSupport;
    }
}
