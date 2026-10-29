using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// On AltGr layouts Ctrl+Alt + a letter types a character. A fake Polish layout stands in for the real probe.
/// Same collection as the catalog tests: the guard is static and the catalog reads it.
/// </summary>
[Collection("ShortcutBindingStore")]
public sealed class AltGrGuardTests : IDisposable
{
    private readonly Func<uint, bool, string?>? _previous = AltGrGuard.Probe;

    public AltGrGuardTests() =>
        // Polish (programmer's): AltGr+S = ś, AltGr+A = ą, AltGr+C = ć, AltGr+L = ł, AltGr+N = ń; Shift gives capitals.
        AltGrGuard.Probe = (vk, shift) => vk switch
        {
            0x53 => shift ? "Ś" : "ś",
            0x41 => shift ? "Ą" : "ą",
            0x43 => shift ? "Ć" : "ć",
            0x4C => shift ? "Ł" : "ł",
            0x4E => shift ? "Ń" : "ń",
            _ => null,
        };

    public void Dispose() => AltGrGuard.Probe = _previous;

    [Fact]
    public void OnlyCtrlAltChordsThatTypeSomethingAreCaught()
    {
        Assert.Equal("ś", AltGrGuard.TypedCharacter(new(ShortcutChord.CtrlAlt, 0x53)));
        Assert.Equal("Ś", AltGrGuard.TypedCharacter(new(ShortcutChord.CtrlAlt | ShortcutChord.Shift, 0x53)));
        // Ctrl+Alt+G types nothing in Polish, so it stays a shortcut.
        Assert.Null(AltGrGuard.TypedCharacter(new(ShortcutChord.CtrlAlt, 0x47)));
        // Not AltGr: Win, plain Alt, and keys that type nothing are never caught.
        Assert.Null(AltGrGuard.TypedCharacter(new(ShortcutChord.CtrlAlt | ShortcutChord.Win, 0x53)));
        Assert.Null(AltGrGuard.TypedCharacter(new(ShortcutChord.Alt, 0x53)));
        Assert.Null(AltGrGuard.TypedCharacter(new(ShortcutChord.CtrlAlt, 0x0D)));
        Assert.Null(AltGrGuard.TypedCharacter(new(0, 0x75)));
    }

    [Fact]
    public void SettingsRefusesAKeyThatTypesACharacterButNotItsDefault()
    {
        var error = ShortcutRules.SystemError(new(ShortcutChord.CtrlAlt, 0x4C));
        Assert.Equal(ShortcutErrorKind.TypesCharacter, error?.Kind);
        Assert.Contains("ł", error?.Message);
        // Putting a shortcut back on its default is always allowed; the hotkey service leaves it free instead.
        Assert.Null(ShortcutCatalog.Validate("capture", ShortcutCatalog.DefaultChord("capture")!));
        Assert.Equal(ShortcutErrorKind.TypesCharacter, ShortcutCatalog.Validate("copy", new(ShortcutChord.CtrlAlt, 0x4E))?.Kind);
    }

    [Fact]
    public void WithoutAProbeNothingIsBlocked()
    {
        AltGrGuard.Probe = null;
        Assert.Null(AltGrGuard.TypedCharacter(new(ShortcutChord.CtrlAlt, 0x53)));
    }

    [Fact]
    public void EveryRegistrationAsksTheGuardFirst()
    {
        var source = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "ControlSources/HotkeyService.cs.txt"));
        var register = source[source.IndexOf("private bool RegisterOrWarn(", StringComparison.Ordinal)..];
        Assert.True(register.IndexOf("AltGrGuard.TypedCharacter", StringComparison.Ordinal)
                    < register.IndexOf("if (Register(id", StringComparison.Ordinal));
        // RegisterBound goes through RegisterOrWarn, so rebound keys are checked too.
        Assert.Contains("return RegisterOrWarn(chord.Label", source);
    }
}
