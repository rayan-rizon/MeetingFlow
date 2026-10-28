using System;
using System.Linq;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Saved notes for one meeting: a single status line, the one action that matters
/// (Create or Update notes), then the notes (macOS ReportMeetingNotesView). Shared by
/// the Meetings page and the post-meeting report.
/// </summary>
public sealed class MeetingNotesView : StackPanel
{
    private readonly MeetingReportModel _report;
    private bool _isLoading;
    private string? _error;
    private MeetingNotesEditor? _editor;

    public MeetingNotesView(MeetingReportModel report, bool isLoading = false, string? error = null)
    {
        _report = report; _isLoading = isLoading; _error = error;
        Spacing = 18;
        Loaded += (_, _) => { EventBus.Shared.OnMeetingInsightsChanged += OnInsights; Render(); };
        Unloaded += (_, _) => EventBus.Shared.OnMeetingInsightsChanged -= OnInsights;
        Render();
    }

    private void OnInsights(MeetingInsightsUpdate update)
    {
        if (update.Report.SessionId != _report.SessionId) return;
        _report.Recap = update.Report.Recap;
        _isLoading = update.IsLoading;
        _error = update.Error;
        Render();
    }

    private void Render()
    {
        var saved = SessionStore.Shared.Load(_report.SessionId);
        var turns = saved?.Turns ?? [];
        bool speech = turns.Any(t => t.Speaker != "ai" && !string.IsNullOrWhiteSpace(t.Text));
        var recap = saved?.Report?.Recap ?? _report.Recap;
        bool needsUpdate = recap?.NeedsUpdate(LiveMeetingNotesService.Sources(turns)) ?? true;
        var plan = SubscriptionService.Shared;
        bool canRun = needsUpdate && speech && !_isLoading && plan.CanUseAIInsights && plan.CanStartBillableRequest;

        Children.Clear();
        _editor = null;

        // Header: title, status tag, info; the action on the right.
        var header = new Grid { ColumnSpacing = 10 };
        header.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var titleBlock = new StackPanel { Spacing = 3 };
        var titleRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        titleRow.Children.Add(NotesUi.Text("Meeting notes", 17, bold: true));
        if (recap is not null && speech)
            titleRow.Children.Add(_isLoading ? NotesUi.Tag("Updating", NotesUi.Info)
                : needsUpdate ? NotesUi.Tag("Out of date", NotesUi.Warning) : NotesUi.Tag("Up to date", NotesUi.Success));
        titleRow.Children.Add(NotesUi.InfoButton(NotesUi.Basics.Append(NotesUi.Credits(plan.CanUseAIInsights))));
        titleBlock.Children.Add(titleRow);
        if (recap?.GeneratedAt is { } written)
            titleBlock.Children.Add(NotesUi.Text($"Written {written.ToLocalTime():MMM d, h:mm tt} · Review before sharing", 12, secondary: true));
        header.Children.Add(titleBlock);
        if (plan.CanUseAIInsights && speech && (needsUpdate || _isLoading))
        {
            var action = NotesUi.ProminentButton(_isLoading ? "Writing…" : recap is null ? "Create notes" : "Update notes");
            action.IsEnabled = canRun;
            action.VerticalAlignment = VerticalAlignment.Center;
            action.Click += (_, _) => EventBus.Shared.PublishFinalizeMeetingNotesRequested(_report);
            Grid.SetColumn(action, 1); header.Children.Add(action);
        }
        Children.Add(header);

        if (plan.CanUseAIInsights && !plan.CanStartBillableRequest && needsUpdate && speech)
            Children.Add(NotesUi.Notice(plan.OutOfCreditsMessage, NotesUi.Warning));
        if (_error is not null) Children.Add(NotesUi.Notice(_error, NotesUi.Warning));
        if (recap is not null && needsUpdate && speech && !_isLoading)
            Children.Add(NotesUi.Notice(recap.SourceFingerprint is null
                ? "These notes were saved before coverage was tracked. Update them to check against the full conversation."
                : "The conversation or speaker names changed after these notes were written. Update to include the changes.", NotesUi.Info));

        if (_isLoading && recap is null) { Children.Add(NotesUi.Skeleton()); return; }
        if (recap is not null)
        {
            string? account = SupabaseService.Shared.CurrentUser?.Id;
            _editor = new MeetingNotesEditor(recap, next =>
            {
                if (account != SupabaseService.Shared.CurrentUser?.Id) return;
                _report.Recap = next;
                SessionStore.Shared.UpdateRecap(_report.SessionId, next);
            });
            _editor.MeetingStartedAt = _report.StartedAt;
            _editor.MeetingDurationMinutes = _report.DurationSeconds / 60;
            if (_isLoading) _editor.Opacity = 0.5;
            Children.Add(_editor);
            return;
        }
        if (!plan.CanUseAIInsights) { Children.Add(NotesUi.PlanPrompt()); return; }
        if (!speech)
        {
            Children.Add(NotesUi.Text("No speech was captured in this meeting, so there is nothing to take notes from.", 13, secondary: true));
            return;
        }
        Children.Add(Prompt());
    }

    private static Border Prompt()
    {
        var body = new StackPanel { Spacing = 10 };
        body.Children.Add(NotesUi.Text("Turn this conversation into notes you can share.", 14, bold: true));
        foreach (var (glyph, text) in new[]
        {
            ("ph:list-bullets", "A short summary of what was discussed"),
            ("ph:check-circle", "Decisions that were actually agreed"),
            ("ph:check-circle", "Action items with owners and dates, ready to tick off"),
            ("ph:question", "Questions left open"),
        })
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            row.Children.Add(new AppIcon { Glyph = glyph, FontSize = 12, Foreground = NotesUi.Brush(NotesUi.BrandSoft), VerticalAlignment = VerticalAlignment.Center });
            row.Children.Add(NotesUi.Text(text, 13, secondary: true));
            body.Children.Add(row);
        }
        body.Children.Add(NotesUi.Text("Each point links back to the moment it was said.", 12, secondary: true));
        return new Border
        {
            Child = body, Padding = new Thickness(16), CornerRadius = new CornerRadius(12),
            Background = NotesUi.Brush(Windows.UI.Color.FromArgb(10, 128, 128, 128)),
        };
    }
}
