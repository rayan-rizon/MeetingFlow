using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>Key presets (macOS ShortcutPresetTests): one click to function keys and back.</summary>
[Collection("ShortcutBindingStore")]
public sealed class ShortcutPresetTests : IDisposable
{
    private readonly ShortcutBindingStore _previous = ShortcutBindingStore.Current;

    public ShortcutPresetTests() => ShortcutBindingStore.Current = new ShortcutBindingStore();

    public void Dispose() => ShortcutBindingStore.Current = _previous;

    [Fact]
    public void AnUntouchedInstallIsTheDefaultPreset() =>
        Assert.Equal(ShortcutPreset.Standard, ShortcutPresets.Current());

    [Fact]
    public void FunctionKeysApplyInOneStepAndGoBack()
    {
        Assert.Empty(ShortcutPresets.Apply(ShortcutPreset.FunctionKeys));
        Assert.Equal(ShortcutPreset.FunctionKeys, ShortcutPresets.Current());
        Assert.Equal("F6", ShortcutCatalog.Label("answerNow"));
        Assert.Equal("F10", ShortcutCatalog.Label("pause"));
        Assert.Equal("Ctrl+Alt+C", ShortcutCatalog.Label("copy"));

        ShortcutPresets.Apply(ShortcutPreset.Standard);
        Assert.Equal(ShortcutPreset.Standard, ShortcutPresets.Current());
        Assert.Equal("Ctrl+Alt+Enter", ShortcutCatalog.Label("answerNow"));
    }

    [Fact]
    public void EveryPresetKeyIsAFunctionKeyAndUsedOnce()
    {
        foreach (var preset in Enum.GetValues<ShortcutPreset>())
        {
            var bindings = ShortcutPresets.Bindings(preset);
            Assert.All(bindings.Values, chord => Assert.Null(ShortcutRules.SystemError(chord)));
            Assert.All(bindings.Values, chord => Assert.True(KeyNames.IsFunctionKey(chord.Key)));
            Assert.Equal(bindings.Count, bindings.Values.Distinct().Count());
        }
    }

    [Fact]
    public void ScrollingIsAltAndAnArrow()
    {
        var scroll = ShortcutCatalog.All.Single(entry => entry.Id == "scroll");
        Assert.Equal("Alt+↓ ↑", scroll.Label);
        Assert.Equal(ShortcutChord.Alt, scroll.Modifiers);
    }
}

/// <summary>Ctrl+Alt+6 is the number after the refine chips (macOS ⌥⌘6).</summary>
public sealed class AlternatesShortcutTests
{
    [Fact]
    public void AlternatesIsCtrlAlt6() => Assert.Equal("Ctrl+Alt+6", ShortcutCatalog.Label("alternates"));
}
