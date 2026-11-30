using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Services;

/// <summary>Why a configured global shortcut cannot currently fire.</summary>
public enum ShortcutConflictKind
{
    ClaimedByOtherApp,
    TypesCharacter,
    SystemFailure,
}

/// <summary>Result of probing a single chord against the OS and active keyboard layout.</summary>
public sealed record ShortcutProbeResult(ShortcutConflictKind Kind, string Reason);

/// <summary>One conflicting key combination tied back to its <see cref="ShortcutCatalog"/> entry.</summary>
public sealed record ShortcutConflict(
    string EntryId,
    string Title,
    ShortcutScope Scope,
    ShortcutChord Chord,
    bool Rebindable,
    bool IsCustom,
    ShortcutConflictKind Kind,
    string Reason);

/// <summary>
/// Point-in-time snapshot of all global shortcut conflicts across all scopes (including
/// meeting-scoped shortcuts checked before a meeting or live test starts).
/// </summary>
public sealed record ShortcutConflictSnapshot(IReadOnlyList<ShortcutConflict> Conflicts, bool ShortcutsEnabled)
{
    public static ShortcutConflictSnapshot Empty { get; } = new([], true);

    public bool HasConflicts => ShortcutsEnabled && Conflicts.Count > 0;

    public int AffectedEntryCount => ShortcutsEnabled
        ? Conflicts.Select(conflict => conflict.EntryId).Distinct(StringComparer.Ordinal).Count()
        : 0;

    /// <summary>Highest-priority conflict (Anytime/catalog order, preferring rebindable entries).</summary>
    public ShortcutConflict? PrimaryConflict => HasConflicts
        ? Conflicts.OrderBy(conflict => ScopePriority(conflict.Scope)).ThenBy(conflict => conflict.Rebindable || conflict.IsCustom ? 0 : 1).FirstOrDefault()
        : null;

    /// <summary>First conflict the user can directly rebind in Settings.</summary>
    public ShortcutConflict? PrimaryRebindableConflict => HasConflicts
        ? Conflicts.Where(conflict => conflict.Rebindable || conflict.IsCustom)
            .OrderBy(conflict => ScopePriority(conflict.Scope))
            .FirstOrDefault()
        : null;

    public bool HasConflict(string entryId) =>
        ShortcutsEnabled && Conflicts.Any(conflict => string.Equals(conflict.EntryId, entryId, StringComparison.Ordinal));

    public IReadOnlyList<ShortcutConflict> ForEntry(string entryId) =>
        ShortcutsEnabled
            ? [.. Conflicts.Where(conflict => string.Equals(conflict.EntryId, entryId, StringComparison.Ordinal))]
            : [];

    /// <summary>Stable key representing the exact active conflict set for banner dismissal tracking.</summary>
    public string Signature => !HasConflicts
        ? string.Empty
        : string.Join("|", Conflicts.Select(conflict =>
            $"{conflict.EntryId}:{conflict.Chord.Modifiers}:{conflict.Chord.Key}:{(int)conflict.Kind}"));

    public string BannerPrefix()
    {
        if (PrimaryConflict is not { } primary) return string.Empty;
        return $"{primary.Title} hotkey";
    }

    public string BannerSuffix()
    {
        if (PrimaryConflict is not { } primary) return string.Empty;
        var extra = AffectedEntryCount > 1 ? $" · +{AffectedEntryCount - 1} more" : string.Empty;
        var cause = primary.Kind == ShortcutConflictKind.TypesCharacter
            ? "types a character"
            : "is in use";
        return $"{cause}{extra}";
    }

    public string BannerTooltip()
    {
        if (!HasConflicts) return string.Empty;
        return string.Join(Environment.NewLine, Conflicts.Select(conflict =>
            $"• {conflict.Title} ({conflict.Chord.Label}): {conflict.Reason}"));
    }

    public string PreflightDetail()
    {
        if (PrimaryConflict is not { } primary) return "All global shortcuts available";
        var count = AffectedEntryCount;
        if (count == 1)
        {
            return primary.Kind == ShortcutConflictKind.TypesCharacter
                ? $"{primary.Title} ({primary.Chord.Label}) types a character on this keyboard"
                : $"{primary.Title} ({primary.Chord.Label}) is in use by another app and won't fire";
        }
        return $"{count} shortcuts (including {primary.Chord.Label}) are in use by another app and won't fire";
    }

    public string SettingsSummaryText()
    {
        if (!HasConflicts) return "All global shortcuts are available.";
        var count = AffectedEntryCount;
        if (Conflicts.All(conflict => conflict.Kind == ShortcutConflictKind.TypesCharacter))
        {
            return count == 1
                ? "1 shortcut below types a character on your current keyboard layout and was left free for typing. Record a new key combo (or choose Function keys) to fix it."
                : $"{count} shortcuts below type a character on your current keyboard layout and were left free for typing. Record a new key combo (or choose Function keys) to fix them.";
        }
        return count == 1
            ? "1 shortcut below (marked \"In use\") is claimed by another app on your system and won't fire. Record a new key combo to fix it."
            : $"{count} shortcuts below (marked \"In use\") are claimed by another app on your system and won't fire. Record a new key combo for each to fix it.";
    }

    public string? EntryGuidance(string entryId)
    {
        var entryConflicts = ForEntry(entryId);
        if (entryConflicts.Count == 0) return null;

        var first = entryConflicts[0];
        var keys = string.Join(", ", entryConflicts.Select(conflict => conflict.Chord.Label).Distinct(StringComparer.Ordinal));
        var canRebind = first.Rebindable || first.IsCustom;

        if (first.Kind == ShortcutConflictKind.TypesCharacter)
        {
            return canRebind
                ? $"{keys} · {first.Reason} Click the key to choose another combo."
                : $"{keys} · {first.Reason} Switch Key style or turn off Global shortcuts.";
        }

        var prefix = entryConflicts.Count == 1
            ? $"{keys} is claimed by another app or Windows."
            : $"{keys} are claimed by another app or Windows.";

        return canRebind
            ? $"{prefix} Click the key to record a new combo."
            : $"{prefix} Unbind it in that app, or turn off Global shortcuts.";
    }

    private static int ScopePriority(ShortcutScope scope) => scope switch
    {
        ShortcutScope.Anytime => 0,
        ShortcutScope.OnScreen => 1,
        ShortcutScope.Meeting => 2,
        ShortcutScope.AnswerWriting => 3,
        _ => 4,
    };
}

/// <summary>
/// Scans every configured shortcut in <see cref="ShortcutCatalog"/> — including meeting-only and
/// on-screen scopes — so conflicts with other active apps are surfaced before a session begins.
/// </summary>
public static class ShortcutConflictDetector
{
    public static ShortcutConflictSnapshot Scan(
        Func<ShortcutChord, ShortcutProbeResult?>? probe,
        bool shortcutsEnabled,
        bool isRecording,
        string? overlayShortcutId = null)
    {
        if (!shortcutsEnabled || isRecording || probe is null)
            return new ShortcutConflictSnapshot([], shortcutsEnabled);

        var conflicts = new List<ShortcutConflict>();
        foreach (var entry in ShortcutCatalog.For(overlayShortcutId))
        {
            if (entry.VirtualKeys.Count == 0) continue;
            foreach (var vk in entry.VirtualKeys)
            {
                var chord = new ShortcutChord(entry.Modifiers, vk);
                var result = AltGrGuard.TypedCharacter(chord) is { } typed
                    ? new ShortcutProbeResult(ShortcutConflictKind.TypesCharacter, $"Types “{typed}” on the current keyboard layout.")
                    : probe(chord);
                if (result is null) continue;

                conflicts.Add(new ShortcutConflict(
                    entry.Id,
                    entry.Title,
                    entry.Scope,
                    chord,
                    entry.Rebindable,
                    entry.IsCustom,
                    result.Kind,
                    result.Reason));
            }
        }

        return new ShortcutConflictSnapshot(conflicts, shortcutsEnabled);
    }
}

/// <summary>
/// Shared live conflict state observed by the overlay banner, pre-start preflight check, and Settings.
/// </summary>
public sealed class ShortcutConflictService
{
    public static ShortcutConflictService Shared { get; } = new();

    private string _dismissedSignature = string.Empty;

    public ShortcutConflictSnapshot Current { get; private set; } = ShortcutConflictSnapshot.Empty;

    public bool IsBannerVisible => Current.HasConflicts && !string.Equals(_dismissedSignature, Current.Signature, StringComparison.Ordinal);

    public event Action? Changed;

    public ShortcutConflictSnapshot Refresh(
        Func<ShortcutChord, ShortcutProbeResult?>? probe,
        bool isRecording,
        string? overlayShortcutId = null)
    {
        if (isRecording) return Current;

        var enabled = ShortcutBindingStore.Current.IsEnabled;
        var next = ShortcutConflictDetector.Scan(probe, enabled, isRecording: false, overlayShortcutId);
        var signatureChanged = !string.Equals(Current.Signature, next.Signature, StringComparison.Ordinal)
            || Current.ShortcutsEnabled != next.ShortcutsEnabled
            || !Current.Conflicts.SequenceEqual(next.Conflicts);

        if (!next.HasConflicts || !string.Equals(_dismissedSignature, next.Signature, StringComparison.Ordinal))
            _dismissedSignature = string.Empty;

        Current = next;
        if (signatureChanged) Changed?.Invoke();
        return Current;
    }

    public void DismissBanner()
    {
        if (!Current.HasConflicts) return;
        var sig = Current.Signature;
        if (string.Equals(_dismissedSignature, sig, StringComparison.Ordinal)) return;
        _dismissedSignature = sig;
        Changed?.Invoke();
    }

    /// <summary>Test helper to clear cached snapshot and dismissal state between runs.</summary>
    public void Reset()
    {
        _dismissedSignature = string.Empty;
        Current = ShortcutConflictSnapshot.Empty;
        Changed?.Invoke();
    }
}
