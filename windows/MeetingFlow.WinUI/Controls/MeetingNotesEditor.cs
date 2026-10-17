using System;
using System.Linq;
using MeetingFlow.WinUI.Models;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace MeetingFlow.WinUI.Controls;

/// <summary>Shared review UI for live notes and saved reports. Drafting is local and free.</summary>
public sealed class MeetingNotesEditor : StackPanel
{
    private MeetingRecap _recap;
    private readonly Action<MeetingRecap> _save;
    private bool _actionsOnly;
    public void UpdateRecap(MeetingRecap recap) { _recap = recap; Render(); }
    public MeetingNotesEditor(MeetingRecap recap, Action<MeetingRecap> save) { _recap = recap; _save = save; Spacing = 10; Render(); }
    private TextBlock Label(string text, double size = 12) => new() { Text = text, FontSize = size, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
    private void Save(MeetingRecap next) { _recap = next; _save(next); Render(); }
    private void Render() {
        Children.Clear();
        var toolbar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var copyNotes = new Button { Content = "Copy notes" };
        copyNotes.Click += (_, _) => { var data = new DataPackage(); data.SetText(_recap.PlainText); Clipboard.SetContent(data); copyNotes.Content = "Copied"; };
        toolbar.Children.Add(copyNotes);
        var filter = new ToggleButton { Content = $"Actions ({_recap.Actions.Count})", IsChecked = _actionsOnly };
        filter.Click += (_, _) => { _actionsOnly = filter.IsChecked == true; Render(); }; toolbar.Children.Add(filter);
        Children.Add(toolbar);
        Children.Add(Label($"{_recap.ReviewedActionCount} of {_recap.Actions.Count} actions reviewed · {_recap.CompletedActionCount} completed"));
        AddDraftControls();
        Children.Add(Label("Draft from captured speech. Review facts and speaker labels before sharing."));
        if (_recap.IsPartial == true) Children.Add(Label("Based on excerpts. Other commitments may be missing."));
        if (_recap.OmittedItemCount > 0) Children.Add(Label("Items without matching transcript evidence were left out."));
        foreach (var (title, items) in _recap.Sections) {
            if (_actionsOnly && title != "Action items") continue;
            Children.Add(Label($"{title} ({items.Count})", 14));
            if (items.Count == 0) Children.Add(Label("None captured."));
            foreach (var item in items) {
                var row = new StackPanel { Spacing = 6, Margin = new Thickness(0, 4, 0, 8) };
                row.Children.Add(Label(item.ReviewedText + (item.Review?.Completed == true ? " [Completed]" : "")));
                if (title == "Action items") {
                    row.Children.Add(Label($"Owner: {item.ReviewedOwner} · Due: {item.ReviewedDue}"));
                    var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                    var edit = new Button { Content = item.Review == null ? "Review action" : "Edit action" };
                    edit.Click += async (_, _) => {
                        var text = new TextBox { Header = "Action", Text = item.ReviewedText, MaxLength = 600 };
                        var owner = new TextBox { Header = "Owner (optional)", Text = item.Review?.Owner ?? item.Owner ?? "", MaxLength = 80 };
                        var due = new TextBox { Header = "Due date (optional)", Text = item.Review?.Due ?? item.Due ?? "", MaxLength = 80 };
                        var form = new StackPanel { Spacing = 10 }; form.Children.Add(text); form.Children.Add(owner); form.Children.Add(due); form.Children.Add(Label("Your edits are separate from the original evidence.\n“" + item.Quote + "”"));
                        var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = "Review action item", Content = form, PrimaryButtonText = "Save reviewed action", CloseButtonText = "Cancel" };
                        text.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = !string.IsNullOrWhiteSpace(text.Text);
                        if (await dialog.ShowAsync() == ContentDialogResult.Primary && !string.IsNullOrWhiteSpace(text.Text))
                            Save(_recap with { Actions = _recap.Actions.Select(x => x.Id == item.Id ? x with { Review = new(text.Text.Trim(), owner.Text.Trim(), due.Text.Trim(), x.Review?.Completed ?? false) } : x).ToList() });
                    };
                    buttons.Children.Add(edit);
                    if (item.Review is { } review) {
                        var done = new Button { Content = review.Completed ? "Reopen" : "Mark complete" };
                        done.Click += (_, _) => Save(_recap with { Actions = _recap.Actions.Select(x => x.Id == item.Id ? x with { Review = review with { Completed = !review.Completed } } : x).ToList() });
                        buttons.Children.Add(done);
                    }
                    row.Children.Add(buttons);
                }
                row.Children.Add(new Expander { Header = $"{item.TimeLabel} · Transcript evidence", HorizontalAlignment = HorizontalAlignment.Stretch, Content = Label("“" + item.Quote + "”") });
                Children.Add(row);
            }
        }
    }
    private void AddDraftControls() {
        Children.Add(Label("Follow-up draft", 14));
        Children.Add(Label("No extra AI credits. Only reviewed actions are included. Nothing is sent automatically."));
        var draft = new Button { Content = _recap.FollowUpDraft == null ? "Create follow-up draft" : "Open saved draft" };
        draft.Click += async (_, _) => await EditDraft(false); Children.Add(draft);
        if (_recap.FollowUpDraft != null) { var rebuild = new Button { Content = "Rebuild from current notes" }; rebuild.Click += async (_, _) => await EditDraft(true); Children.Add(rebuild); }
    }
    private async System.Threading.Tasks.Task EditDraft(bool rebuild) {
        var text = new TextBox { Text = rebuild ? _recap.SuggestedFollowUp : _recap.FollowUpDraft ?? _recap.SuggestedFollowUp, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxLength = 12000, MinHeight = 220, MaxHeight = 350 };
        var content = new StackPanel { Spacing = 10 }; content.Children.Add(Label("Check names, dates and decisions before sharing.")); content.Children.Add(text);
        var copy = new Button { Content = "Copy draft" }; copy.Click += (_, _) => { var data = new DataPackage(); data.SetText(text.Text); Clipboard.SetContent(data); copy.Content = "Copied"; }; content.Children.Add(copy);
        var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = "Review follow-up draft", Content = content, PrimaryButtonText = "Save draft", CloseButtonText = "Close" };
        string original = text.Text;
        bool discardConfirmed = false;
        text.TextChanged += (_, _) => { copy.Content = "Copy draft"; discardConfirmed = false; dialog.CloseButtonText = "Close"; };
        dialog.Closing += (_, args) => {
            if (args.Result == ContentDialogResult.None && text.Text != original && !discardConfirmed) {
                args.Cancel = true; discardConfirmed = true;
                dialog.CloseButtonText = "Discard changes";
                content.Children.Insert(0, Label("Unsaved changes. Save the draft, or choose Discard changes to close."));
            }
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary) Save(_recap with { FollowUpDraft = text.Text });
    }
}
