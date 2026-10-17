using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Models;

namespace MeetingFlow.WinUI.Services;

internal sealed class LiveMeetingNotesService
{
    public static LiveMeetingNotesService Shared { get; } = new();
    internal Func<string, CancellationToken, Task<string>>? Generate { get; set; }
    public MeetingRecap? Recap { get; private set; }
    public bool IsUpdating { get; private set; }
    public DateTime? UpdatedAt { get; private set; }
    public string? Error { get; private set; }
    private HashSet<Guid> _capturedIds = [];
    internal static RecapSource[] Sources(IEnumerable<ConversationTurn> turns) => turns.Select(t => new RecapSource(t.Text, t.Speaker, t.Timestamp, t.Id.ToString(), t.DisplaySpeaker)).ToArray();
    public bool HasChanges => Recap?.NeedsUpdate(Sources(ConversationContextManager.Shared.History)) ?? ConversationContextManager.Shared.History.Any(t => t.Speaker != "ai" && !string.IsNullOrWhiteSpace(t.Text));
    public int NewTurnCount => ConversationContextManager.Shared.History.Count(t => t.Speaker != "ai" && !_capturedIds.Contains(t.Id));
    private DateTime _lastAttempt = DateTime.MinValue;
    private CancellationTokenSource? _cts;
    public event Action? Changed;
    public int WaitSeconds => Math.Max(0, (int)Math.Ceiling(15 - (DateTime.UtcNow - _lastAttempt).TotalSeconds));
    private void NotifyChanged() => EventBus.DispatchUI(() => Changed?.Invoke());
    public bool CanUpdate => !IsUpdating && DateTime.UtcNow - _lastAttempt >= TimeSpan.FromSeconds(15)
        && Generate != null && SubscriptionService.Shared.CanUseAIInsights && SubscriptionService.Shared.CanStartBillableRequest;
    public void Edit(MeetingRecap recap) { Recap = recap; NotifyChanged(); }
    public void Reset() { _cts?.Cancel(); _cts?.Dispose(); _cts = null; Recap = null; IsUpdating = false; UpdatedAt = null; Error = null; _capturedIds.Clear(); _lastAttempt = DateTime.MinValue; NotifyChanged(); }
    public async Task UpdateAsync() {
        if (!CanUpdate || Generate is null) return;
        var turns = ConversationContextManager.Shared.History.ToArray();
        var spoken = turns.Where(t => t.Speaker != "ai").ToArray();
        if (spoken.Length == 0) { Error = "Capture some conversation first."; NotifyChanged(); return; }
        if (!HasChanges) { Error = "Notes are already up to date."; NotifyChanged(); return; }
        string? account = SupabaseService.Shared.CurrentUser?.Id;
        if (account is null) return;
        var cts = new CancellationTokenSource(); _cts = cts;
        _lastAttempt = DateTime.UtcNow; IsUpdating = true; Error = null; NotifyChanged();
        var ticket = SubscriptionService.Shared.BeginMeteredAIRequest();
        try {
            var sources = turns.Select(t => new RecapSource(t.Text, t.Speaker, t.Timestamp, t.Id.ToString(), t.DisplaySpeaker)).ToArray();
            string text = await Generate(MeetingRecapBuilder.Prompt(sources, ProfileManager.Shared.ActiveProfile.InterviewLanguage), cts.Token);
            if (cts.IsCancellationRequested || _cts != cts || account != SupabaseService.Shared.CurrentUser?.Id) return;
            var next = MeetingRecapBuilder.Parse(text, sources, turns.First().Timestamp);
            next = next.PreservingReviews(Recap);
            Recap = next; _capturedIds = spoken.Select(t => t.Id).ToHashSet(); UpdatedAt = DateTime.Now;
        } catch (Exception) { if (_cts == cts && account == SupabaseService.Shared.CurrentUser?.Id) Error = "Couldn't update notes. Your previous notes are still available."; }
        finally { SubscriptionService.Shared.FinishMeteredAIRequest(ticket); if (_cts == cts) { IsUpdating = false; NotifyChanged(); } }
    }
}
