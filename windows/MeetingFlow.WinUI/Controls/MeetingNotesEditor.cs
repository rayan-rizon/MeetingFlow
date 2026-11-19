using System;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The notes themselves: summary, decisions, action items and open questions (macOS MeetingRecapView).
/// Every item keeps its transcript quote, shown as a quiet time chip (hover for the quote, click
/// to pin it) instead of an expander under every line. Actions are confirmed and ticked off in
/// place; only wording, owner and date need the editor. Drafting is local and free.
/// </summary>
public sealed class MeetingNotesEditor : StackPanel
{
    private MeetingRecap _recap;
    private readonly Action<MeetingRecap>? _save;
    private bool _copied;

    public MeetingNotesEditor(MeetingRecap recap, Action<MeetingRecap>? save)
    {
        _recap = recap; _save = save; Spacing = 22; Render();
    }

    /// <summary>When and how long the meeting was, for Share; unset while it is live.</summary>
    public DateTime? MeetingStartedAt { get; set; }
    public double MeetingDurationMinutes { get; set; }

    private bool IsEditable => _save is not null;
    public void UpdateRecap(MeetingRecap recap) { _recap = recap; _copied = false; Render(); }
    private void Save(MeetingRecap next) { _recap = next; _save?.Invoke(next); Render(); }

    private void Render()
    {
        Children.Clear();
        if (_recap.IsPartial == true)
            Children.Add(NotesUi.Notice("A long meeting: these notes draw on its opening, its close and an even sample of the middle. Check the transcript before relying on them.", NotesUi.Warning));

        bool hasContent = _recap.Sections.Any(section => section.Items.Count > 0);
        if (!hasContent)
            Children.Add(NotesUi.Text("Nothing in this conversation needed a note: no decisions, commitments or open questions were captured.", 13, secondary: true));

        if (_recap.Summary.Count > 0)
            Children.Add(Section("Summary", "ph:list-bullets", null, _recap.Summary.Select(item => Line(item, null, default))));
        if (_recap.Decisions.Count > 0)
            Children.Add(Section("Decisions", "ph:check-circle", null, _recap.Decisions.Select(item => Line(item, "ph:check-circle-fill", NotesUi.Success))));
        if (_recap.Actions.Count > 0)
            Children.Add(Section("Action items", "ph:check-circle", $"{_recap.CompletedActionCount} of {_recap.Actions.Count} done", _recap.Actions.Select(ActionRow)));
        if (_recap.OpenQuestions.Count > 0)
            Children.Add(Section("Open questions", "ph:question", null, _recap.OpenQuestions.Select(item => Line(item, "ph:question-fill", NotesUi.Warning))));

        if (hasContent) Children.Add(Footer());
    }

    private static StackPanel Section(string title, string glyph, string? trailing, IEnumerable<UIElement> rows)
    {
        var panel = new StackPanel { Spacing = 10 };
        var heading = new Grid { ColumnSpacing = 7 };
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        heading.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        heading.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        heading.Children.Add(new AppIcon { Glyph = glyph, FontSize = 13, Foreground = NotesUi.Brush(NotesUi.BrandSoft), VerticalAlignment = VerticalAlignment.Center });
        var label = NotesUi.Text(title, 14, bold: true); Grid.SetColumn(label, 1); heading.Children.Add(label);
        if (trailing is not null)
        {
            var count = NotesUi.Text(trailing, 11, secondary: true); count.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(count, 2); heading.Children.Add(count);
        }
        panel.Children.Add(heading);
        var list = new StackPanel { Spacing = 9 };
        foreach (var row in rows) list.Children.Add(row);
        panel.Children.Add(list);
        return panel;
    }

    private static Grid Line(MeetingRecapEntry item, string? glyph, Color tint)
    {
        var row = new Grid { ColumnSpacing = 10 };
        row.ColumnDefinitions.Add(new() { Width = new GridLength(14) });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        FrameworkElement marker = glyph is null
            ? new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 5, Height = 5, Fill = NotesUi.Brush(Color.FromArgb(115, 128, 128, 128)), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 8, 0, 0) }
            : new AppIcon { Glyph = glyph, FontSize = 12, Foreground = NotesUi.Brush(tint), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 3, 0, 0) };
        row.Children.Add(marker);
        var text = NotesUi.Text(item.ReviewedText, 14); Grid.SetColumn(text, 1); row.Children.Add(text);
        var chip = NotesUi.EvidenceChip(item); Grid.SetColumn(chip, 2); row.Children.Add(chip);
        return row;
    }

    private Border ActionRow(MeetingRecapEntry item)
    {
        bool done = item.Review?.Completed == true, confirmed = item.Review is not null;
        var row = new Grid { ColumnSpacing = 10 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        // A tick is a human decision: it confirms the action as written and marks it done in one step.
        var tick = new Button
        {
            Content = new AppIcon { Glyph = done ? "ph:check-circle-fill" : "ph:circle", FontSize = 17, Foreground = NotesUi.Brush(done ? NotesUi.Success : Color.FromArgb(160, 128, 128, 128)) },
            Background = NotesUi.Brush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(0),
            VerticalAlignment = VerticalAlignment.Top, IsEnabled = IsEditable,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(tick, done ? $"Mark {item.ReviewedText} as not done" : $"Mark {item.ReviewedText} as done");
        ToolTipService.SetToolTip(tick, done ? "Mark as not done" : "Mark as done");
        tick.Click += (_, _) => Save(_recap with { Actions = _recap.Actions.Select(x => x.Id != item.Id ? x
            : x with { Review = x.Review is { } r ? r with { Completed = !r.Completed } : new(x.Text, x.Owner ?? "", x.Due ?? "", true) }).ToList() });
        row.Children.Add(tick);

        var body = new StackPanel { Spacing = 6 };
        var text = NotesUi.Text(item.ReviewedText, 14, bold: !done, secondary: done);
        if (done) text.TextDecorations = Windows.UI.Text.TextDecorations.Strikethrough;
        body.Children.Add(text);
        var facts = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        facts.Children.Add(NotesUi.Fact("ph:user", item.ReviewedOwner == "Not assigned" ? "No owner" : item.ReviewedOwner, item.ReviewedOwner == "Not assigned"));
        facts.Children.Add(NotesUi.Fact("", item.ReviewedDue == "Not specified" ? "No date" : item.ReviewedDue, item.ReviewedDue == "Not specified"));
        if (IsEditable && !confirmed)
        {
            var confirm = NotesUi.LinkButton("Confirm", $"Confirm {item.ReviewedText}");
            ToolTipService.SetToolTip(confirm, "Confirm this action as written. Confirmed actions go into the follow-up.");
            confirm.Click += (_, _) => Save(_recap with { Actions = _recap.Actions.Select(x => x.Id == item.Id && x.Review is null
                ? x with { Review = new(x.Text, x.Owner ?? "", x.Due ?? "", false) } : x).ToList() });
            facts.Children.Add(confirm);
        }
        else if (confirmed && !done) facts.Children.Add(NotesUi.Text("✓ Confirmed", 11, secondary: true));
        body.Children.Add(facts);
        Grid.SetColumn(body, 1); row.Children.Add(body);

        if (IsEditable)
        {
            var edit = new Button
            {
                Content = new AppIcon { Glyph = "", FontSize = 11, Foreground = NotesUi.Brush(Color.FromArgb(170, 128, 128, 128)) },
                Background = NotesUi.Brush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(5), VerticalAlignment = VerticalAlignment.Top,
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(edit, $"Edit {item.ReviewedText}");
            ToolTipService.SetToolTip(edit, "Edit wording, owner or due date");
            edit.Click += async (_, _) => await EditAction(item);
            Grid.SetColumn(edit, 2); row.Children.Add(edit);
        }
        var chip = NotesUi.EvidenceChip(item); chip.VerticalAlignment = VerticalAlignment.Top; Grid.SetColumn(chip, 3); row.Children.Add(chip);

        return new Border { Child = row, Padding = new Thickness(10, 8, 10, 8), CornerRadius = new CornerRadius(10), Background = NotesUi.Brush(Color.FromArgb(10, 128, 128, 128)) };
    }

    private async System.Threading.Tasks.Task EditAction(MeetingRecapEntry item)
    {
        var text = new TextBox { Header = "Action", Text = item.ReviewedText, MaxLength = 600 };
        var owner = new TextBox { Header = "Owner", PlaceholderText = "Not assigned", Text = item.Review?.Owner ?? item.Owner ?? "", MaxLength = 80 };
        var due = new TextBox { Header = "Due", PlaceholderText = "Not specified", Text = item.Review?.Due ?? item.Due ?? "", MaxLength = 80 };
        var form = new StackPanel { Spacing = 12 };
        form.Children.Add(text); form.Children.Add(owner); form.Children.Add(due);
        form.Children.Add(NotesUi.Notice($"Said at {item.TimeLabel}: “{item.Quote}”", Color.FromArgb(255, 128, 128, 128)));
        form.Children.Add(NotesUi.Text("Saving confirms the action. The quote stays as it was said.", 12, secondary: true));
        var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = "Edit action", Content = form, PrimaryButtonText = "Save", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary };
        text.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = !string.IsNullOrWhiteSpace(text.Text);
        if (await dialog.ShowAsync() == ContentDialogResult.Primary && !string.IsNullOrWhiteSpace(text.Text))
            Save(_recap with { Actions = _recap.Actions.Select(x => x.Id == item.Id ? x with { Review = new(text.Text.Trim(), owner.Text.Trim(), due.Text.Trim(), x.Review?.Completed ?? false) } : x).ToList() });
    }

    private StackPanel Footer()
    {
        var footer = new StackPanel { Spacing = 8 };
        footer.Children.Add(new Border { Height = 1, Background = NotesUi.Brush(Color.FromArgb(30, 128, 128, 128)) });
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var copy = NotesUi.PillButton(_copied ? "Copied" : "Copy notes", _copied ? "" : "ph:copy");
        copy.Click += (_, _) =>
        {
            var data = new DataPackage(); data.SetText(_recap.PlainText); Clipboard.SetContent(data);
            _copied = true; Render();
        };
        buttons.Children.Add(copy);
        buttons.Children.Add(ShareButton());
        if (IsEditable)
        {
            var draft = NotesUi.PillButton(_recap.FollowUpDraft is null ? "Write follow-up" : "Open follow-up", "ph:envelope-simple");
            ToolTipService.SetToolTip(draft, "A local draft from these notes. No AI credits; nothing is sent.");
            draft.Click += async (_, _) => await EditDraft(false);
            buttons.Children.Add(draft);
            if (_recap.FollowUpDraft is not null)
            {
                var rebuild = NotesUi.LinkButton("Rebuild", "Rebuild the follow-up from the current notes");
                rebuild.VerticalAlignment = VerticalAlignment.Center;
                rebuild.Click += async (_, _) => await EditDraft(true);
                buttons.Children.Add(rebuild);
            }
        }
        footer.Children.Add(buttons);
        if (IsEditable && _recap.Actions.Count > 0)
            footer.Children.Add(NotesUi.Text(_recap.ReviewedActionCount == 0
                ? "Confirm an action to include it in the follow-up."
                : $"The follow-up includes the {_recap.ReviewedActionCount} confirmed action{(_recap.ReviewedActionCount == 1 ? "" : "s")}.", 11, secondary: true));
        return footer;
    }

    /// <summary>
    /// The follow-up email (macOS FollowUpDraftEditor): a subject line, the message with a
    /// word count, and Copy / Save / Email. Stored as before, "Subject: …" then the body.
    /// </summary>
    private async System.Threading.Tasks.Task EditDraft(bool rebuild)
    {
        var (initialSubject, initialBody) = FollowUpEmail.Compose(rebuild ? _recap.SuggestedFollowUp : _recap.FollowUpDraft ?? _recap.SuggestedFollowUp);
        var subject = new TextBox { Header = "Subject", Text = initialSubject, MaxLength = 300 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(subject, "Email subject");
        var message = new TextBox { Header = "Message", Text = initialBody, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxLength = 12000, MinHeight = 220, MaxHeight = 340 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(message, "Follow-up message");
        var words = NotesUi.Text(string.Empty, 11, secondary: true);
        void CountWords() => words.Text = $"{message.Text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length} words";
        CountWords();
        string Stored() => $"Subject: {subject.Text.Trim()}\n\n{message.Text}";

        var content = new StackPanel { Spacing = 12, MinWidth = 480 };
        content.Children.Add(NotesUi.Text("Written from your meeting notes. Check names, dates and decisions before you send it. Email opens a draft in your mail app; nothing is sent until you press Send there.", 12, secondary: true));
        content.Children.Add(subject);
        content.Children.Add(message);
        var footer = new Grid { ColumnSpacing = 8 };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        words.VerticalAlignment = VerticalAlignment.Center;
        footer.Children.Add(words);
        var copy = NotesUi.PillButton("Copy", "ph:copy");
        copy.Click += (_, _) => { var data = new DataPackage(); data.SetText(message.Text); Clipboard.SetContent(data); copy.Content = NotesUi.PillContent("Copied", ""); };
        Grid.SetColumn(copy, 1);
        footer.Children.Add(copy);
        var email = NotesUi.PillButton("Open email", "ph:envelope-simple");
        ToolTipService.SetToolTip(email, "Save, then open this as a new email in your mail app");
        Grid.SetColumn(email, 2);
        footer.Children.Add(email);
        content.Children.Add(footer);

        // "Draft in my style" (macOS FollowUpDraftEditor): metered, from the notes, in the user's voice.
        var styleRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var aiDraft = NotesUi.PillButton("Draft in my style", "ph:magic-wand");
        aiDraft.IsEnabled = FollowUpEmailService.Shared.Allowed();
        ToolTipService.SetToolTip(aiDraft, aiDraft.IsEnabled
            ? "Rewrite this email from the notes in your own voice. Uses AI credits."
            : "Available on plans with meeting notes.");
        var styleNote = NotesUi.Text(WritingStyleStore.Shared.Samples.Count == 0
            ? "Learns your style from drafts you rewrite and save."
            : $"Style: {WritingStyleStore.Shared.Samples.Count} sample{(WritingStyleStore.Shared.Samples.Count == 1 ? "" : "s")}", 11, secondary: true);
        styleNote.VerticalAlignment = VerticalAlignment.Center;
        styleRow.Children.Add(aiDraft);
        styleRow.Children.Add(styleNote);
        content.Children.Insert(1, styleRow);
        string startingText = Stored();
        aiDraft.Click += async (_, _) =>
        {
            aiDraft.IsEnabled = false;
            aiDraft.Content = NotesUi.PillContent("Drafting…", "");
            var language = ProfileManager.Shared.ActiveProfile.InterviewLanguage;
            var draft = await FollowUpEmailService.Shared.DraftAsync(_recap, _recap.Title ?? "", language);
            aiDraft.Content = NotesUi.PillContent("Draft in my style", "ph:magic-wand");
            aiDraft.IsEnabled = true;
            if (draft is null)
            {
                styleNote.Text = FollowUpEmailService.Shared.Error ?? "Couldn't draft the email.";
                return;
            }
            var (draftSubject, draftBody) = FollowUpEmail.Compose(draft);
            subject.Text = draftSubject;
            message.Text = draftBody;
            startingText = draft;
        };

        var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = "Follow-up email", Content = content, PrimaryButtonText = "Save draft", CloseButtonText = "Close", DefaultButton = ContentDialogButton.Primary };
        string original = Stored();
        bool discardConfirmed = false;
        void Edited() { copy.Content = NotesUi.PillContent("Copy", "ph:copy"); discardConfirmed = false; dialog.CloseButtonText = "Close"; CountWords(); }
        subject.TextChanged += (_, _) => Edited();
        message.TextChanged += (_, _) => Edited();
        email.Click += async (_, _) =>
        {
            FollowUpEmailService.LearnFromEdit(startingText, Stored());
            Save(_recap with { FollowUpDraft = Clamp(Stored()) });
            original = Stored();
            if (FollowUpEmail.MailtoUri(Stored()) is { } uri) await Windows.System.Launcher.LaunchUriAsync(uri);
        };
        dialog.Closing += (_, args) =>
        {
            if (args.Result == ContentDialogResult.None && Stored() != original && !discardConfirmed)
            {
                args.Cancel = true; discardConfirmed = true;
                dialog.CloseButtonText = "Discard changes";
                content.Children.Insert(0, NotesUi.Notice("Unsaved changes. Save the draft, or choose Discard changes to close.", NotesUi.Warning));
            }
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary)
        {
            FollowUpEmailService.LearnFromEdit(startingText, Stored());
            Save(_recap with { FollowUpDraft = Clamp(Stored()) });
        }
    }

    private static string Clamp(string text) => text.Length > 12000 ? text[..12000] : text;

    // ── Share (macOS MeetingNotesShareMenu) ──────────────────────────────

    private Button ShareButton()
    {
        var share = NotesUi.PillButton("Share", "ph:share-network");
        ToolTipService.SetToolTip(share, "Send these notes to Slack or Notion. Only the notes are sent, never the transcript.");
        share.Click += (_, _) =>
        {
            var exporter = MeetingNotesExporter.Shared;
            var menu = new MenuFlyout();
            foreach (var destination in new[] { MeetingNotesExporter.Destination.Slack, MeetingNotesExporter.Destination.Notion })
            {
                var connected = exporter.IsConnected(destination);
                var item = new MenuFlyoutItem { Text = connected ? $"Send to {destination}" : $"Connect {destination}…" };
                item.Click += async (_, _) =>
                {
                    if (!connected && !await ConnectAsync(destination)) return;
                    await SendAsync(destination);
                };
                menu.Items.Add(item);
            }
            menu.Items.Add(new MenuFlyoutSeparator());
            var markdown = new MenuFlyoutItem { Text = "Copy as Markdown" };
            markdown.Click += (_, _) =>
            {
                var data = new DataPackage();
                data.SetText(uniffi.meeting_flow_core.MeetingFlowCoreMethods.MeetingNotesMarkdown(CurrentExport()));
                Clipboard.SetContent(data);
            };
            menu.Items.Add(markdown);
            foreach (var destination in new[] { MeetingNotesExporter.Destination.Slack, MeetingNotesExporter.Destination.Notion })
            {
                if (!exporter.IsConnected(destination)) continue;
                var disconnect = new MenuFlyoutItem { Text = $"Disconnect {destination}" };
                disconnect.Click += (_, _) => exporter.Disconnect(destination);
                menu.Items.Add(disconnect);
            }
            menu.ShowAt(share);
        };
        return share;
    }

    private uniffi.meeting_flow_core.MeetingNotesExport CurrentExport() =>
        MeetingNotesExporter.Export(_recap, _recap.Title ?? "Meeting notes", MeetingStartedAt ?? DateTime.UtcNow, MeetingDurationMinutes);

    private async System.Threading.Tasks.Task<bool> ConnectAsync(MeetingNotesExporter.Destination destination)
    {
        var first = new PasswordBox { PlaceholderText = destination == MeetingNotesExporter.Destination.Slack ? "https://hooks.slack.com/services/…" : "Integration secret" };
        var second = new TextBox { PlaceholderText = "Page link or ID" };
        var error = NotesUi.Text(string.Empty, 12);
        error.Foreground = NotesUi.Brush(NotesUi.Warning);
        var form = new StackPanel { Spacing = 10, MinWidth = 400 };
        form.Children.Add(NotesUi.Text(destination == MeetingNotesExporter.Destination.Slack
            ? "In Slack, add an Incoming Webhook to the channel the notes should go to, then paste its URL. It's stored in Credential Manager."
            : "Create an internal integration at notion.so/my-integrations, share the target page with it, then paste its secret and the page link.", 12, secondary: true));
        form.Children.Add(first);
        if (destination == MeetingNotesExporter.Destination.Notion) form.Children.Add(second);
        form.Children.Add(error);
        var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = $"Connect {destination}", Content = form, PrimaryButtonText = "Connect and send", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary };
        dialog.PrimaryButtonClick += (_, args) =>
        {
            var problem = destination == MeetingNotesExporter.Destination.Slack
                ? MeetingNotesExporter.Shared.ConnectSlack(first.Password)
                : MeetingNotesExporter.Shared.ConnectNotion(first.Password, second.Text);
            if (problem is not null) { error.Text = problem; args.Cancel = true; }
        };
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }

    private async System.Threading.Tasks.Task SendAsync(MeetingNotesExporter.Destination destination)
    {
        var (error, pageUrl) = await MeetingNotesExporter.Shared.SendAsync(CurrentExport(), destination);
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            Title = error is null ? $"Sent to {destination}" : $"Couldn't send to {destination}",
            Content = NotesUi.Text(error ?? (pageUrl is null ? "The notes are in your channel." : "The notes are on a new Notion page."), 13),
            CloseButtonText = "OK",
            PrimaryButtonText = pageUrl is null ? "" : "Open page",
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary && pageUrl is not null && MeetingFlow.WinUI.Services.ExternalLinks.TryGetHttps(pageUrl, out var uri))
            await Windows.System.Launcher.LaunchUriAsync(uri);
    }
}

/// <summary>Small building blocks shared by the notes surfaces. Ink follows the theme; accents are fixed.</summary>
internal static class NotesUi
{
    public static readonly Color Brand = Color.FromArgb(255, 0xFF, 0x55, 0x00);
    public static readonly Color BrandSoft = Color.FromArgb(255, 0xFF, 0x7A, 0x33);
    public static readonly Color Success = Color.FromArgb(255, 0x10, 0xB9, 0x81);
    public static readonly Color Warning = Color.FromArgb(255, 0xF5, 0x9E, 0x0B);
    public static readonly Color Info = Color.FromArgb(255, 0x38, 0xBD, 0xF8);

    public static SolidColorBrush Brush(Color color) => new(color);

    public static TextBlock Text(string value, double size, bool bold = false, bool secondary = false) => new()
    {
        Text = value, FontSize = size, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, LineHeight = size * 1.4,
        FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal, Opacity = secondary ? 0.68 : 1,
    };

    public static Border Notice(string text, Color tint)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        row.Children.Add(new AppIcon { Glyph = "ph:info", FontSize = 12, Foreground = Brush(tint), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) });
        var label = Text(text, 12, secondary: true); label.MaxWidth = 640; row.Children.Add(label);
        return new Border { Child = row, Padding = new Thickness(12, 9, 12, 9), CornerRadius = new CornerRadius(10), Background = Brush(Color.FromArgb(23, tint.R, tint.G, tint.B)) };
    }

    public static Border Fact(string glyph, string value, bool missing)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        row.Children.Add(new AppIcon { Glyph = glyph, FontSize = 10, VerticalAlignment = VerticalAlignment.Center, Opacity = missing ? 0.45 : 0.7 });
        var text = Text(value, 11); text.Opacity = missing ? 0.45 : 0.7; text.IsTextSelectionEnabled = false; row.Children.Add(text);
        return new Border { Child = row, Padding = new Thickness(7, 2, 7, 2), CornerRadius = new CornerRadius(10), Background = Brush(Color.FromArgb((byte)(missing ? 8 : 16), 128, 128, 128)) };
    }

    /// <summary>Where an item came from: the moment in the meeting, with the exact quote on hover and on click.</summary>
    public static Button EvidenceChip(MeetingRecapEntry item)
    {
        var chip = new Button
        {
            Content = new TextBlock { Text = item.TimeLabel, FontSize = 10.5, FontFamily = new FontFamily("Cascadia Mono, Consolas"), Opacity = 0.7 },
            Padding = new Thickness(6, 1, 6, 1), MinHeight = 0, MinWidth = 0, CornerRadius = new CornerRadius(9), BorderThickness = new Thickness(0),
            Background = Brush(Color.FromArgb(14, 128, 128, 128)), VerticalAlignment = VerticalAlignment.Top,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(chip, $"Said at {item.TimeLabel}. Show the quote.");
        ToolTipService.SetToolTip(chip, $"“{item.Quote}”");
        var flyout = new StackPanel { Spacing = 6, MaxWidth = 300 };
        flyout.Children.Add(Text($"Said at {item.TimeLabel}", 11, bold: true, secondary: true));
        flyout.Children.Add(Text($"“{item.Quote}”", 13));
        chip.Flyout = new Flyout { Content = flyout };
        return chip;
    }

    public static StackPanel PillContent(string label, string glyph)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 7 };
        row.Children.Add(new AppIcon { Glyph = glyph, FontSize = 12, VerticalAlignment = VerticalAlignment.Center });
        row.Children.Add(new TextBlock { Text = label, FontSize = 13, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center });
        return row;
    }

    public static Button PillButton(string label, string glyph)
    {
        var button = new Button { Content = PillContent(label, glyph), CornerRadius = new CornerRadius(15), Padding = new Thickness(12, 5, 12, 5) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, label);
        return button;
    }

    public static Button ProminentButton(string label)
    {
        var button = new Button
        {
            Content = label, CornerRadius = new CornerRadius(15), Padding = new Thickness(14, 5, 14, 5), FontWeight = FontWeights.SemiBold,
            Background = Brush(Brand), Foreground = Brush(Microsoft.UI.Colors.White), BorderThickness = new Thickness(0),
        };
        return button;
    }

    public static HyperlinkButton LinkButton(string label, string name)
    {
        var link = new HyperlinkButton { Content = label, Padding = new Thickness(2, 0, 2, 0), FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = Brush(BrandSoft) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(link, name);
        return link;
    }

    public static Border Tag(string text, Color tint) => new()
    {
        Child = new TextBlock { Text = text, FontSize = 11, FontWeight = FontWeights.SemiBold, Foreground = Brush(tint) },
        Padding = new Thickness(7, 2, 7, 2), CornerRadius = new CornerRadius(10), Background = Brush(Color.FromArgb(33, tint.R, tint.G, tint.B)),
        VerticalAlignment = VerticalAlignment.Center,
    };

    /// <summary>"How notes work" in one place, behind an info button, instead of caption lines stacked above the notes.</summary>
    public static Button InfoButton(IEnumerable<string> lines)
    {
        var body = new StackPanel { Spacing = 8, MaxWidth = 320 };
        body.Children.Add(Text("About these notes", 13, bold: true));
        foreach (var line in lines) body.Children.Add(Text("•  " + line, 12, secondary: true));
        var button = new Button
        {
            Content = new AppIcon { Glyph = "ph:info", FontSize = 14, Opacity = 0.7 },
            Background = Brush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(4),
            Flyout = new Flyout { Content = body }, VerticalAlignment = VerticalAlignment.Center,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, "About these notes");
        ToolTipService.SetToolTip(button, "About these notes");
        return button;
    }

    public static readonly string[] Basics =
    [
        "Drafted by AI from the captured speech. Check names, numbers and dates before sharing.",
        "Every point links to the moment it was said. Hover a time to see the exact quote.",
        "Only what people said counts as evidence, never the AI's own answers.",
        "Voice labels are estimates. Correct speakers in the transcript and update the notes.",
    ];

    public static string Credits(bool canUseAi) => canUseAi
        ? "Creating or updating notes uses AI credits. Reading, editing, copying and the follow-up draft are free and stay on this PC."
        : "AI notes are part of Pro and Premium.";

    public static Border PlanPrompt()
    {
        var body = new StackPanel { Spacing = 6 };
        body.Children.Add(Text("Notes come with Pro", 14, bold: true));
        body.Children.Add(Text("A summary, decisions, action items and open questions from every meeting, each linked to the moment it was said.", 12, secondary: true));
        var plans = PillButton("See plans", "ph:sparkle");
        plans.Click += (_, _) => Services.EventBus.Shared.PublishSettingsOpenRequested("Subscription");
        body.Children.Add(plans);
        return new Border
        {
            Child = body, Padding = new Thickness(14), CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1),
            Background = Brush(Color.FromArgb(18, 255, 85, 0)), BorderBrush = Brush(Color.FromArgb(51, 255, 85, 0)),
        };
    }

    public static StackPanel Skeleton()
    {
        var panel = new StackPanel { Spacing = 12 };
        foreach (var width in new[] { 120.0, 420, 380, 300, 110, 360, 260 })
            panel.Children.Add(new Border { Width = width, Height = 10, CornerRadius = new CornerRadius(5), HorizontalAlignment = HorizontalAlignment.Left, Background = Brush(Color.FromArgb(26, 128, 128, 128)) });
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(panel, "Writing notes");
        return panel;
    }
}

/// <summary>Hands a follow-up draft to the mail app as a new, unsent message (macOS FollowUpEmail).</summary>
public static class FollowUpEmail
{
    public const string DefaultSubject = "Follow-up from our meeting";

    /// <summary>A draft that starts with "Subject: …" gives the email its subject; that line leaves the body.</summary>
    public static (string Subject, string Body) Compose(string draft)
    {
        var trimmed = (draft ?? string.Empty).Trim();
        var lines = trimmed.Split('\n');
        if (lines.Length > 0 && lines[0].TrimStart().StartsWith("subject:", StringComparison.OrdinalIgnoreCase))
        {
            var subject = lines[0].Trim()["subject:".Length..].Trim();
            var body = string.Join("\n", lines.Skip(1)).Trim();
            return (subject.Length == 0 ? DefaultSubject : subject, body);
        }
        return (DefaultSubject, trimmed);
    }

    public static Uri? MailtoUri(string draft)
    {
        var (subject, body) = Compose(draft);
        // CRLF line breaks, as RFC 6068 asks; mail apps keep the paragraphs.
        var encodedBody = Uri.EscapeDataString(body.Replace("\r\n", "\n").Replace("\n", "\r\n"));
        return Uri.TryCreate($"mailto:?subject={Uri.EscapeDataString(subject)}&body={encodedBody}", UriKind.Absolute, out var uri) ? uri : null;
    }
}
