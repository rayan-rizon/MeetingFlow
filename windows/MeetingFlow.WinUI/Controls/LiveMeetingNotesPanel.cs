using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using System;

namespace MeetingFlow.WinUI.Controls;
public sealed class LiveMeetingNotesPanel : UserControl
{
    private readonly StackPanel _body = new() { Spacing = 12, Padding = new Thickness(8) };
    private readonly TextBlock _status = new() { FontSize = 11, TextWrapping = TextWrapping.Wrap };
    private readonly TextBlock _access = new() { FontSize = 12, TextWrapping = TextWrapping.Wrap };
    private readonly Button _update = new();
    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromSeconds(1) };
    private MeetingNotesEditor? _editor;
    public event Action? ReviewSpeakersRequested;

    public LiveMeetingNotesPanel() {
        var root = new Grid { RowSpacing = 8 };
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var header = new StackPanel { Spacing = 8, Padding = new Thickness(8) };
        header.Children.Add(new TextBlock { Text = "Live notes", FontSize = 16 });
        header.Children.Add(new TextBlock { Text = "Draft during the meeting. Finalize after stopping to include the latest conversation.", FontSize = 11, TextWrapping = TextWrapping.Wrap });
        var controls = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        _update.Click += async (_, _) => await LiveMeetingNotesService.Shared.UpdateAsync(); controls.Children.Add(_update);
        var speakers = new Button { Content = "Review speakers" }; speakers.Click += (_, _) => ReviewSpeakersRequested?.Invoke(); controls.Children.Add(speakers);
        header.Children.Add(controls); header.Children.Add(_access); header.Children.Add(_status); root.Children.Add(header);
        var scroll = new ScrollViewer { Content = _body, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1); root.Children.Add(scroll); Content = root;
        Loaded += (_, _) => { LiveMeetingNotesService.Shared.Changed += Refresh; ConversationContextManager.Shared.HistoryChanged += RefreshStatus; _timer.Start(); Refresh(); };
        Unloaded += (_, _) => { LiveMeetingNotesService.Shared.Changed -= Refresh; ConversationContextManager.Shared.HistoryChanged -= RefreshStatus; _timer.Stop(); };
        _timer.Tick += (_, _) => RefreshStatus();
    }
    private void RefreshStatus() {
        var n = LiveMeetingNotesService.Shared;
        _update.IsEnabled = n.CanUpdate && n.HasChanges && n.NewTurnCount > 0;
        // A corrected speaker name changes evidence without adding a new turn.
        if (n.Recap != null && n.HasChanges) _update.IsEnabled = n.CanUpdate;
        _update.Content = n.IsUpdating ? "Updating…" : !n.HasChanges && n.Recap != null ? "Up to date" : n.WaitSeconds > 0 ? $"Update in {n.WaitSeconds}s" : n.Recap == null ? "Create notes" : "Update notes";
        _access.Text = SubscriptionService.Shared.CanUseAIInsights ? "Manual updates use AI credits. Reviewing, copying and drafting are local." : "AI meeting notes require Pro or Premium.";
        _status.Text = (n.UpdatedAt is { } time ? $"Updated {time:t} · {n.NewTurnCount} new speech segments" : $"{n.NewTurnCount} speech segments ready")
            + (SubscriptionService.Shared.PendingAIRequests > 0 ? "\nAI usage pending · balance syncs after processing" : "")
            + (n.Error != null ? "\n" + n.Error : "");
    }
    private void Refresh() {
        RefreshStatus();
        if (LiveMeetingNotesService.Shared.Recap is { } recap) {
            if (_editor is null) { _body.Children.Clear(); _editor = new MeetingNotesEditor(recap, LiveMeetingNotesService.Shared.Edit); _body.Children.Add(_editor); }
            else _editor.UpdateRecap(recap);
        } else {
            _editor = null; _body.Children.Clear();
            _body.Children.Add(new TextBlock { Text = "Turn conversation into clear next steps\n\n1. Capture some conversation.\n2. Choose Create notes.\n3. Review actions and their transcript evidence.\n\nVoice labels are estimates. Soniox can separate voices; review names before sharing.", TextWrapping = TextWrapping.Wrap });
        }
    }
}
