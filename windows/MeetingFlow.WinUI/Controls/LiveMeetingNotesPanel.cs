using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using System;
using System.Linq;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Live notes during a (non-interview) meeting: a compact header with the one action and
/// an info button, then the notes (macOS LiveMeetingNotesView).
/// </summary>
public sealed class LiveMeetingNotesPanel : UserControl
{
    private readonly StackPanel _body = new() { Spacing = 12, Padding = new Thickness(14) };
    private readonly TextBlock _status = NotesUi.Text("", 12, secondary: true);
    private readonly TextBlock _warning = NotesUi.Text("", 12);
    private readonly Button _update = NotesUi.ProminentButton("Create notes");
    private readonly ProgressRing _busy = new() { Width = 16, Height = 16, IsActive = false, Visibility = Visibility.Collapsed };
    private readonly Button _info = NotesUi.InfoButton(NotesUi.Basics.Append("Live notes update when you ask, not on every sentence. Stopping the meeting saves them with the transcript."));
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(1) };
    private MeetingNotesEditor? _editor;
    private bool _showsPrompt;
    public event Action? ReviewSpeakersRequested;

    public LiveMeetingNotesPanel()
    {
        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var header = new StackPanel { Spacing = 6, Padding = new Thickness(14, 12, 14, 12) };
        var titleRow = new Grid { ColumnSpacing = 8 };
        titleRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        titleRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        titleRow.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        titleRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        titleRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var title = NotesUi.Text("Live notes", 15, bold: true); title.VerticalAlignment = VerticalAlignment.Center;
        titleRow.Children.Add(title);
        Grid.SetColumn(_info, 1); titleRow.Children.Add(_info);
        _busy.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_busy, 3); titleRow.Children.Add(_busy);
        _update.Click += async (_, _) => await LiveMeetingNotesService.Shared.UpdateAsync();
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_update, "Create or update live notes");
        Grid.SetColumn(_update, 4); titleRow.Children.Add(_update);
        header.Children.Add(titleRow);
        header.Children.Add(_status);
        _warning.Foreground = NotesUi.Brush(NotesUi.Warning);
        header.Children.Add(_warning);
        root.Children.Add(header);

        var divider = new Border { Height = 1, Background = NotesUi.Brush(Windows.UI.Color.FromArgb(30, 128, 128, 128)) };
        Grid.SetRow(divider, 1); root.Children.Add(divider);

        var scroll = new ScrollViewer { Content = _body, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 2); root.Children.Add(scroll);
        Content = root;

        Loaded += (_, _) => { LiveMeetingNotesService.Shared.Changed += Refresh; ConversationContextManager.Shared.HistoryChanged += RefreshStatus; _timer.Start(); Refresh(); };
        Unloaded += (_, _) => { LiveMeetingNotesService.Shared.Changed -= Refresh; ConversationContextManager.Shared.HistoryChanged -= RefreshStatus; _timer.Stop(); };
        _timer.Tick += (_, _) => RefreshStatus();
    }

    private void RefreshStatus()
    {
        var n = LiveMeetingNotesService.Shared;
        var plan = SubscriptionService.Shared;
        _update.Visibility = plan.CanUseAIInsights ? Visibility.Visible : Visibility.Collapsed;
        _update.IsEnabled = n.CanUpdate && n.HasChanges && n.NewTurnCount > 0;
        // A corrected speaker name changes evidence without adding a new turn.
        if (n.Recap != null && n.HasChanges) _update.IsEnabled = n.CanUpdate;
        _update.Content = n.IsUpdating ? "Updating…" : !n.HasChanges && n.Recap != null ? "Up to date" : n.WaitSeconds > 0 ? $"Update in {n.WaitSeconds}s" : n.Recap == null ? "Create notes" : "Update notes";
        _busy.IsActive = n.IsUpdating;
        _busy.Visibility = n.IsUpdating ? Visibility.Visible : Visibility.Collapsed;

        int fresh = n.NewTurnCount;
        _status.Text = n.UpdatedAt is { } time
            ? $"Updated {time.ToLocalTime():t}" + (fresh > 0 ? $" · {fresh} new line{(fresh == 1 ? "" : "s")} since" : " · up to date")
            : fresh == 0 ? "Waiting for conversation" : $"{fresh} line{(fresh == 1 ? "" : "s")} of conversation so far";

        string? warning = n.Error;
        if (warning is null && plan.CanUseAIInsights && !plan.CanStartBillableRequest) warning = plan.OutOfCreditsMessage;
        _warning.Text = warning ?? string.Empty;
        _warning.Visibility = warning is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Refresh()
    {
        RefreshStatus();
        var plan = SubscriptionService.Shared;
        if (!plan.CanUseAIInsights)
        {
            _editor = null; _showsPrompt = false;
            _body.Children.Clear();
            _body.Children.Add(NotesUi.PlanPrompt());
            return;
        }
        if (LiveMeetingNotesService.Shared.Recap is { } recap)
        {
            _showsPrompt = false;
            if (_editor is null) { _body.Children.Clear(); _editor = new MeetingNotesEditor(recap, LiveMeetingNotesService.Shared.Edit); _body.Children.Add(_editor); }
            else _editor.UpdateRecap(recap);
            return;
        }
        _editor = null;
        if (LiveMeetingNotesService.Shared.IsUpdating)
        {
            _showsPrompt = false;
            _body.Children.Clear();
            _body.Children.Add(NotesUi.Skeleton());
            return;
        }
        if (_showsPrompt) return;
        _showsPrompt = true;
        _body.Children.Clear();
        _body.Children.Add(NotesUi.Text("Catch up without breaking focus", 14, bold: true));
        _body.Children.Add(NotesUi.Text("When there is something to capture, choose Create notes for a summary, decisions, action items and open questions so far.", 13, secondary: true));
        var speakers = NotesUi.LinkButton("Check speakers in the transcript", "Check speakers in the transcript");
        speakers.Click += (_, _) => ReviewSpeakersRequested?.Invoke();
        _body.Children.Add(speakers);
    }
}
