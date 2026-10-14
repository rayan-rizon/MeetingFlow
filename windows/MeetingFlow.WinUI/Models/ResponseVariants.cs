using System;
using System.Collections.Generic;
using System.Linq;

namespace MeetingFlow.WinUI.Models;

/// <summary>Variants belong to exactly one primary answer, never another question's history.</summary>
public sealed class ResponseVariants
{
    public Guid ResponseId { get; private set; }
    public string Primary { get; private set; } = "";
    public IReadOnlyList<string> Alternatives { get; private set; } = Array.Empty<string>();
    public int SelectedIndex { get; private set; }
    public string Displayed => SelectedIndex == 0 ? Primary : Alternatives[SelectedIndex - 1];
    public void Reset(Guid id, string primary, IEnumerable<string>? alternatives = null)
    {
        ResponseId = id; Primary = primary; SelectedIndex = 0;
        Alternatives = (alternatives ?? []).Where(t => !string.IsNullOrWhiteSpace(t) && t.Trim() != primary.Trim()).Distinct().Take(2).ToArray();
    }
    public bool Apply(Guid id, IEnumerable<string> alternatives)
    {
        if (id == Guid.Empty || id != ResponseId) return false;
        Reset(id, Primary, alternatives); return true;
    }
    public void Cycle() => SelectedIndex = (SelectedIndex + 1) % (Alternatives.Count + 1);
}
