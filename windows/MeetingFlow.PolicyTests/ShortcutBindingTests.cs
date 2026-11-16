using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.PolicyTests;

/// <summary>
/// Your own keys and your own shortcuts (macOS ShortcutCatalogTests › Rebinding / Your own shortcuts). The same
/// collection as <see cref="ShortcutCatalogTests"/>: the catalog reads one shared store, so they must not overlap.
/// </summary>
[Collection("ShortcutBindingStore")]
public sealed class ShortcutBindingTests : IDisposable
{
    private readonly ShortcutBindingStore _previous = ShortcutBindingStore.Current;
    private readonly ShortcutBindingStore _store = new();

    private const uint CtrlAlt = ShortcutChord.CtrlAlt;

    public ShortcutBindingTests() => ShortcutBindingStore.Current = _store;

    public void Dispose() => ShortcutBindingStore.Current = _previous;

    private static ShortcutChord Chord(uint modifiers, char key) => new(modifiers, key);

    // ── Rules ────────────────────────────────────────────────

    [Fact]
    public void KeyCapsFollowTheOrderCtrlAltShiftWin()
    {
        Assert.Equal("Ctrl+Alt+Shift+Win+K", new ShortcutChord(0xF, 'K').Label);
        Assert.Equal(new[] { "Ctrl", "Alt", "G" }, Chord(CtrlAlt, 'G').Keys.ToArray());
    }

    [Fact]
    public void AKeyWithNoModifierIsRefusedBecauseItWouldBeTypedIntoOtherApps()
    {
        Assert.Equal(ShortcutErrorKind.NeedsModifier, ShortcutRules.SystemError(Chord(0, 'S'))!.Kind);
        Assert.Equal(ShortcutErrorKind.NeedsModifier, ShortcutRules.SystemError(new ShortcutChord(ShortcutChord.Shift, 'S'))!.Kind);
    }

    [Fact]
    public void ALetterOnASingleModifierIsRefusedBecauseItWouldTakeTheKeyFromAnApp()
    {
        // Ctrl+S saves, Alt+S opens a menu.
        Assert.Equal(ShortcutErrorKind.BlocksTyping, ShortcutRules.SystemError(Chord(ShortcutChord.Ctrl, 'S'))!.Kind);
        Assert.Equal(ShortcutErrorKind.BlocksTyping, ShortcutRules.SystemError(Chord(ShortcutChord.Alt, 'S'))!.Kind);
        Assert.Null(ShortcutRules.SystemError(Chord(CtrlAlt, 'S')));
        Assert.Null(ShortcutRules.SystemError(Chord(ShortcutChord.Win, 'S')));
    }

    [Fact]
    public void FunctionKeysNeedNoModifierAndCtrlEnterIsRefused()
    {
        Assert.Null(ShortcutRules.SystemError(new ShortcutChord(0, 0x77)));      // F8
        Assert.Equal(ShortcutErrorKind.BlocksTyping, ShortcutRules.SystemError(new ShortcutChord(ShortcutChord.Ctrl, 0x0D))!.Kind);
        Assert.Null(ShortcutRules.SystemError(new ShortcutChord(CtrlAlt, 0x0D)));
    }

    [Fact]
    public void KeysWindowsOwnsAreRefused()
    {
        Assert.Equal(ShortcutErrorKind.ReservedBySystem, ShortcutRules.SystemError(new ShortcutChord(CtrlAlt, 0x2E))!.Kind);
        Assert.Equal(ShortcutErrorKind.ReservedBySystem, ShortcutRules.SystemError(new ShortcutChord(ShortcutChord.Alt, 0x73))!.Kind);
        Assert.Equal(ShortcutErrorKind.ReservedBySystem, ShortcutRules.SystemError(Chord(ShortcutChord.Win, 'L'))!.Kind);
    }

    [Fact]
    public void EveryRefusalReadsAsAnExplanation()
    {
        foreach (var kind in Enum.GetValues<ShortcutErrorKind>())
            Assert.False(string.IsNullOrWhiteSpace(new ShortcutError(kind, "X").Message), kind.ToString());
    }

    // ── Built-in keys ────────────────────────────────────────

    [Fact]
    public void YouCanMoveAShortcutToAnotherKeyAndLabelsFollow()
    {
        var chord = Chord(CtrlAlt | ShortcutChord.Shift, 'Y');
        Assert.Null(ShortcutCatalog.TrySetChord("capture", chord));
        Assert.Equal(chord, ShortcutCatalog.BoundChord("capture"));
        Assert.Equal("Ctrl+Alt+Shift+Y", ShortcutCatalog.Label("capture"));
        _store.Reset("capture");
        Assert.Equal("Ctrl+K", ShortcutCatalog.Label("capture"));
    }

    [Fact]
    public void StartShortcutCanBeAssignedAndRestoredToUnbound()
    {
        Assert.Empty(ShortcutCatalog.Label("startStop"));
        var chord = Chord(CtrlAlt, 'G');
        Assert.Null(ShortcutCatalog.TrySetChord("startStop", chord));
        Assert.Equal(chord, ShortcutCatalog.BoundChord("startStop"));
        _store.Reset("startStop");
        Assert.Null(ShortcutCatalog.BoundChord("startStop"));
    }

    [Fact]
    public void ShowHideCanBeRecordedLikeAnyOtherShortcut()
    {
        var chord = Chord(CtrlAlt, 'Y');
        Assert.Null(ShortcutCatalog.TrySetChord("toggle", chord));
        Assert.Equal("Ctrl+Alt+Y", ShortcutCatalog.Label("toggle"));
        _store.Reset("toggle");
        Assert.Equal("Ctrl+Shift+Space", ShortcutCatalog.Label("toggle"));
    }

    [Fact]
    public void SettingTheDefaultBackClearsTheOverride()
    {
        ShortcutCatalog.TrySetChord("capture", Chord(CtrlAlt, 'Y'));
        Assert.True(_store.IsCustomized("capture"));
        Assert.Null(ShortcutCatalog.TrySetChord("capture", ShortcutCatalog.DefaultChord("capture")!));
        Assert.False(_store.IsCustomized("capture"));
    }

    [Fact]
    public void AKeyAnotherShortcutAlreadyUsesIsRefusedAndNotSaved()
    {
        // The Screen key already belongs to a different action.
        var error = ShortcutCatalog.TrySetChord("copy", ShortcutCatalog.DefaultChord("capture")!);
        Assert.Equal(ShortcutErrorKind.Taken, error!.Kind);
        Assert.Equal("Read the screen", error.Detail);
        Assert.False(_store.IsCustomized("copy"));
    }

    [Fact]
    public void ARefusedKeyIsNotSaved()
    {
        Assert.NotNull(ShortcutCatalog.TrySetChord("capture", Chord(0, 'S')));
        Assert.False(_store.IsCustomized("capture"));
    }

    [Fact]
    public void RestoreDefaultsPutsEveryBuiltInBackButLeavesYourShortcuts()
    {
        var made = _store.Add("Mine", "Do it.")!;
        ShortcutCatalog.TrySetChord("capture", Chord(CtrlAlt, 'Y'));
        _store.ResetAll();
        Assert.False(_store.HasAnyOverride);
        Assert.NotNull(_store.Find(made.Id));
    }

    // ── Master switch ────────────────────────────────────────

    [Fact]
    public void ShortcutsAreOnUntilTheUserTurnsThemOff()
    {
        Assert.True(_store.IsEnabled);
        var raised = 0;
        _store.Changed += () => raised++;
        _store.SetEnabled(false);
        Assert.False(_store.IsEnabled);
        _store.SetEnabled(false);
        Assert.Equal(1, raised);
        _store.SetEnabled(true);
        Assert.True(_store.IsEnabled);
    }

    // ── Your own shortcuts ───────────────────────────────────

    [Fact]
    public void YouCanCreateAShortcutAndItAppearsInTheMeetingGroupWhenItHasAKey()
    {
        var made = _store.Add("Shorter", "Make it shorter.")!;
        var entry = ShortcutCatalog.EntriesIn(ShortcutScope.Meeting, includeUnbound: true).Single(e => e.Id == made.Id);
        Assert.True(entry.IsCustom);
        Assert.False(entry.HasKey);
        Assert.False(entry.Rebindable);
        Assert.DoesNotContain(ShortcutCatalog.EntriesIn(ShortcutScope.Meeting), e => e.Id == made.Id);   // the cheat sheet lists keys only

        Assert.Null(ShortcutCatalog.TrySetChord(made.Id, Chord(CtrlAlt, 'Q')));
        Assert.Contains(ShortcutCatalog.EntriesIn(ShortcutScope.Meeting), e => e.Id == made.Id && e.Label == "Ctrl+Alt+Q");
    }

    [Fact]
    public void AnUnnamedShortcutIsNamedFromItsPrompt()
    {
        Assert.Equal("Add one concrete example", _store.Add("  ", "Add one concrete example I can say aloud")!.Name);
    }

    [Fact]
    public void AnEmptyPromptCannotBeSavedAndALongOneIsClipped()
    {
        Assert.Null(_store.Add("Empty", "  \n "));
        var made = _store.Add("Long", new string('a', ShortcutBindingStore.MaxPromptLength + 50))!;
        Assert.Equal(ShortcutBindingStore.MaxPromptLength, made.Prompt.Length);
    }

    [Fact]
    public void ThereIsAFixedLimitOnHowManyYouCanMake()
    {
        for (var index = 0; index < ShortcutBindingStore.MaxCustom; index++)
            Assert.NotNull(_store.Add($"S{index}", $"Prompt {index}"));
        Assert.Null(_store.Add("One more", "Too many"));
    }

    [Fact]
    public void YouCanEditAShortcutWithoutLosingItsKeyAndDeleteIt()
    {
        var made = _store.Add("Shorter", "Make it shorter.")!;
        var chord = Chord(CtrlAlt, 'Q');
        Assert.Null(ShortcutCatalog.TrySetChord(made.Id, chord));
        Assert.True(_store.Update(made.Id, "Brief", "Cut it in half."));
        Assert.Equal("Brief", _store.Find(made.Id)!.Name);
        Assert.Equal(chord, _store.Find(made.Id)!.Chord);
        Assert.False(_store.Update(made.Id, "Brief", " "));

        _store.Delete(made.Id);
        Assert.Null(_store.Find(made.Id));
        Assert.DoesNotContain(ShortcutCatalog.All, e => e.Id == made.Id);
    }

    [Fact]
    public void YourShortcutCannotTakeAKeyABuiltInUsesAndFollowsTheSameRules()
    {
        var made = _store.Add("Mine", "Do it.")!;
        var taken = ShortcutCatalog.TrySetChord(made.Id, ShortcutCatalog.DefaultChord("capture")!);
        Assert.Equal(ShortcutErrorKind.Taken, taken!.Kind);
        Assert.Null(_store.Find(made.Id)!.Chord);
        Assert.Equal(ShortcutErrorKind.NeedsModifier, ShortcutCatalog.TrySetChord(made.Id, Chord(0, 'S'))!.Kind);
        Assert.Equal(ShortcutErrorKind.BlocksTyping, ShortcutCatalog.TrySetChord(made.Id, Chord(ShortcutChord.Alt, 'S'))!.Kind);
    }

    [Fact]
    public void ABuiltInCannotTakeTheKeyOfYourShortcut()
    {
        var made = _store.Add("Mine", "Do it.")!;
        var chord = Chord(CtrlAlt, 'Q');
        Assert.Null(ShortcutCatalog.TrySetChord(made.Id, chord));
        var error = ShortcutCatalog.TrySetChord("copy", chord);
        Assert.Equal(ShortcutErrorKind.Taken, error!.Kind);
        Assert.Equal("Mine", error.Detail);
    }

    [Fact]
    public void SlotsMatchTheHotkeyIdsTheServiceRegisters()
    {
        var first = _store.Add("A", "a")!;
        var second = _store.Add("B", "b")!;
        Assert.Equal(0, _store.SlotOf(first.Id));
        Assert.Equal(1, _store.SlotOf(second.Id));
        Assert.Equal(-1, _store.SlotOf("custom.missing"));
    }

    // ── Persistence ──────────────────────────────────────────

    [Fact]
    public void EverythingSurvivesARestart()
    {
        string? saved = null;
        var first = new ShortcutBindingStore(() => saved, json => saved = json);
        var made = first.Add("Shorter", "Make it shorter.")!;
        first.SetCustomChord(made.Id, Chord(CtrlAlt, 'Q'));
        first.SetOverride("capture", Chord(CtrlAlt, 'Y'), ShortcutCatalog.DefaultChord("capture"));
        first.SetEnabled(false);

        var second = new ShortcutBindingStore(() => saved, json => saved = json);
        Assert.False(second.IsEnabled);
        Assert.Equal(Chord(CtrlAlt, 'Y'), second.Override("capture"));
        var back = second.Find(made.Id)!;
        Assert.Equal("Shorter", back.Name);
        Assert.Equal("Make it shorter.", back.Prompt);
        Assert.Equal(Chord(CtrlAlt, 'Q'), back.Chord);
    }

    [Fact]
    public void UnreadableSavedDataFallsBackToDefaults()
    {
        var store = new ShortcutBindingStore(() => "{ not json", _ => { });
        Assert.True(store.IsEnabled);
        Assert.Empty(store.Custom);
        Assert.False(store.HasAnyOverride);
    }
}
