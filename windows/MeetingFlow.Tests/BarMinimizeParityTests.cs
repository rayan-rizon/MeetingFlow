using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Xunit;

namespace MeetingFlow.Tests;

/// <summary>
/// macOS UnifiedWindowController: minimizing the bar collapses the transcript and remembers it
/// (transcriptHiddenByMinimize); expanding the pill brings it back; an automatic reveal while minimized
/// is deferred until the user expands the pill.
/// </summary>
[Collection("ProfileState")]
public sealed class BarMinimizeParityTests : IDisposable
{
    private readonly bool _minimized = AppPreferences.Shared.ControlBarMinimized;
    private readonly bool _expanded = AppPreferences.Shared.OverlayExpanded;

    public void Dispose()
    {
        AppPreferences.Shared.ControlBarMinimized = _minimized;
        AppPreferences.Shared.OverlayExpanded = _expanded;
    }

    private static OverlayViewModel Fresh(bool expanded)
    {
        var vm = new OverlayViewModel();
        vm.IsBarMinimized = false;
        vm.IsExpanded = expanded;
        return vm;
    }

    [Fact]
    public void MinimizingCollapsesTheTranscript_AndExpandingTheBarBringsItBack()
    {
        using var vm = Fresh(expanded: true);
        vm.ToggleBarMinimizedCommand.Execute(null);
        Assert.True(vm.IsBarMinimized);
        Assert.False(vm.IsExpanded);

        vm.ToggleBarMinimizedCommand.Execute(null);
        Assert.False(vm.IsBarMinimized);
        Assert.True(vm.IsExpanded);
        Assert.True(vm.ShowExpandedBar);
    }

    [Fact]
    public void MinimizingAnAlreadyCollapsedBar_ExpandsBackToTheBarOnly()
    {
        using var vm = Fresh(expanded: false);
        vm.ToggleBarMinimizedCommand.Execute(null);
        Assert.True(vm.IsBarMinimized);

        vm.ToggleBarMinimizedCommand.Execute(null);
        Assert.False(vm.IsBarMinimized);
        Assert.False(vm.IsExpanded);
    }

    [Fact]
    public void AutomaticRevealWhileMinimized_StaysAPill_UntilTheUserExpands()
    {
        using var vm = Fresh(expanded: false);
        vm.IsBarMinimized = true;

        vm.RevealTranscriptAutomatically();
        Assert.True(vm.IsBarMinimized);
        Assert.False(vm.IsExpanded);

        vm.ToggleBarMinimizedCommand.Execute(null);
        Assert.False(vm.IsBarMinimized);
        Assert.True(vm.IsExpanded);
    }

    [Fact]
    public void AutomaticRevealOnAnUnminimizedBar_ExpandsAtOnce()
    {
        using var vm = Fresh(expanded: false);
        vm.RevealTranscriptAutomatically();
        Assert.True(vm.IsExpanded);
    }

    [Fact]
    public void ExpandingDirectly_ForgetsTheDeferredReveal()
    {
        using var vm = Fresh(expanded: false);
        vm.IsBarMinimized = true;
        vm.RevealTranscriptAutomatically();
        vm.IsExpanded = true; // the transcript hotkey
        Assert.False(vm.IsBarMinimized);

        // Minimizing again and expanding must not resurrect a stale flag.
        vm.IsExpanded = false;
        vm.IsBarMinimized = true;
        vm.ToggleBarMinimizedCommand.Execute(null);
        Assert.False(vm.IsExpanded);
    }
}
