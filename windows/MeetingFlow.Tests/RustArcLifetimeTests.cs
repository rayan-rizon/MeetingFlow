using System;
using Xunit;
using CorePromptCache = uniffi.meeting_flow_core.SystemPromptCache;

namespace MeetingFlow.Tests;

/// <summary>
/// Guards the reference counting of generated UniFFI object handles.
///
/// UniFFI's Rust method scaffolding consumes one strong reference per call,
/// which is why <c>uniffi-bindgen-cs</c> clones the Arc inside
/// <c>CallWithPointer</c>. A post-generation rewrite in
/// <c>windows/scripts/sync-rust-core.ps1</c> used to strip that clone and pass
/// the raw pointer instead; the first method call then released the object and
/// every later call read freed memory â€” silently wrong results while the block
/// happened to survive, and an access violation once it was reused.
///
/// These tests exercise a long-lived core object across a forced collection so
/// the failure is deterministic rather than allocator-dependent.
/// </summary>
public sealed class RustArcLifetimeTests
{
    [Fact]
    public void CoreObject_SurvivesRepeatedMethodCalls()
    {
        var cache = new CorePromptCache();

        for (int i = 0; i < 50; i++)
        {
            Assert.True(cache.Store($"cached-{i}", "prompt", null));
            Assert.Equal($"cached-{i}", cache.GetIfValid("prompt", null));
            Assert.True(cache.IsCached());
        }

        GC.KeepAlive(cache);
    }

    [Fact]
    public void CoreObject_SurvivesGarbageCollectionBetweenCalls()
    {
        var cache = new CorePromptCache();
        cache.Store("cached-content-1", "system prompt", null);

        // Forces the allocator to hand out the freed block if the handle was
        // released early, which turns a latent use-after-free into a failure
        // here instead of a random crash in a later, unrelated test.
        for (int i = 0; i < 3; i++)
        {
            GC.Collect();
            GC.WaitForPendingFinalizers();
        }

        Assert.Equal("cached-content-1", cache.GetIfValid("system prompt", null));
        Assert.Null(cache.GetIfValid("different prompt", null));

        cache.Invalidate();
        Assert.Null(cache.GetIfValid("system prompt", null));
        Assert.False(cache.IsCached());

        GC.KeepAlive(cache);
    }

    [Fact]
    public void DisposedCoreObject_ReportsObjectDisposedRatherThanCrashing()
    {
        var cache = new CorePromptCache();
        cache.Store("name", "prompt", null);
        cache.Dispose();

        Assert.Throws<ObjectDisposedException>(() => cache.GetIfValid("prompt", null));
    }
}
