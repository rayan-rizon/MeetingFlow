using uniffi.meeting_flow_core;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class NativeObjectOwnershipTests
{
    [Fact]
    public void LoweringTransfersAnIndependentOwnedReference()
    {
        using var original = new SystemPromptCache();
        original.Store("cached", "prompt", null);
        var converter = FfiConverterTypeSystemPromptCache.INSTANCE;
        using (var transferred = converter.Lift(converter.Lower(original)))
            Assert.Equal("cached", transferred.GetIfValid("prompt", null));

        Assert.Equal("cached", original.GetIfValid("prompt", null));
    }

    [Fact]
    public void LoweringADisposedObjectIsRejectedBeforeNativeAccess()
    {
        var original = new SystemPromptCache();
        original.Dispose();

        Assert.Throws<ObjectDisposedException>(() => FfiConverterTypeSystemPromptCache.INSTANCE.Lower(original));
    }
}
