using System;
using System.Collections.Generic;
using System.Linq;
using MeetingFlow.WinUI.Models;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.System;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Meetings: a dated list on the left, the open meeting on the right (macOS SessionHistoryView).
///
/// The page used to be a fixed 520px card inside the scrolling settings page, with a 210px
/// rail and a detail pane squeezed inside it, data controls underneath, and notes reachable
/// only through a "Report" tab that was disabled whenever no report existed.
/// </summary>
public sealed class MeetingsPage : UserControl
{
    private enum Scope { All, Interviews, Meetings }
    private enum DetailTab { Notes, Transcript, Insights }

    private readonly Func<string, SolidColorBrush> _ink;
    private readonly Func<IntPtr> _windowHandle;
    private readonly List<SessionHistoryItem> _items = [];
    private readonly StackPanel _list = new() { Spacing = 2, Padding = new Thickness(8, 0, 8, 14) };
    private readonly ScrollViewer _listScroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, IsTabStop = true };
    private readonly TextBlock _countLine = new() { FontSize = 12, FontWeight = FontWeights.Medium };
    private readonly TextBox _search = new() { PlaceholderText = "Search meetings", FontSize = 13 };
    private readonly StackPanel _scopes = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    private readonly Grid _detail = new();
    private Scope _scope = Scope.All;
    private DetailTab _tab = DetailTab.Notes;
    private SessionHistoryItem? _selected;
    private int _renderVersion;

    public MeetingsPage(Func<string, SolidColorBrush> ink, Func<IntPtr> windowHandle)
    {
        _ink = ink; _windowHandle = windowHandle;
        var root = new Grid();
        root.ColumnDefinitions.Add(new() { Width = new GridLength(264) });
        root.ColumnDefinitions.Add(new() { Width = new GridLength(1) });
        root.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        root.Children.Add(BuildSidebar());
        var divider = new Border { Background = _ink("CardBorder") }; Grid.SetColumn(divider, 1); root.Children.Add(divider);
        Grid.SetColumn(_detail, 2); root.Children.Add(_detail);
        Content = root;
        _search.TextChanged += (_, _) => RebuildList();
        _listScroll.KeyDown += OnListKeyDown;
        Loaded += (_, _) => EventBus.Shared.OnMeetingInsightsChanged += OnInsightsChanged;
        Unloaded += (_, _) => EventBus.Shared.OnMeetingInsightsChanged -= OnInsightsChanged;
    }

    private FontFamily? Rounded => Application.Current.Resources.TryGetValue("RoundedFont", out var font) ? font as FontFamily : null;

    private TextBlock Label(string text, double size, string ink = "TextPrimary", bool bold = false, bool wrap = true)
    {
        var block = new TextBlock
        {
            Text = text, FontSize = size, Foreground = _ink(ink), TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
            TextTrimming = TextTrimming.CharacterEllipsis, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        };
        if (Rounded is { } font) block.FontFamily = font;
        return block;
    }

    // ── Data ──────────────────────────────────────────────────

    /// <summary>Reload from disk; keeps the open meeting when it still exists.</summary>
    public void Refresh()
    {
        var keep = _selected?.Id;
        _items.Clear();
        _items.AddRange(SessionStore.Shared.LoadAll().Select(session => new SessionHistoryItem(session)).OrderByDescending(item => item.Date));
        RebuildList();
        var visible = VisibleItems();
        Select(visible.FirstOrDefault(item => item.Id == keep) ?? visible.FirstOrDefault());
    }

    private List<SessionHistoryItem> VisibleItems()
    {
        var query = (_search.Text ?? string.Empty).Trim();
        return _items.Where(item => _scope switch
            {
                Scope.Interviews => item.IsInterview,
                Scope.Meetings => !item.IsInterview,
                _ => true,
            })
            .Where(item => query.Length == 0
                || item.DisplayTitle.Contains(query, StringComparison.OrdinalIgnoreCase)
                || (item.ProfileName ?? string.Empty).Contains(query, StringComparison.OrdinalIgnoreCase))
            .ToList();
    }

    private void OnInsightsChanged(MeetingInsightsUpdate update)
    {
        // New notes bring a title and the notes badge; keep the row in step.
        if (update.IsLoading || _items.All(item => item.Id != update.Report.SessionId)) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            int index = _items.FindIndex(item => item.Id == update.Report.SessionId);
            if (index < 0 || SessionStore.Shared.Load(update.Report.SessionId) is not { } saved) return;
            bool wasSelected = _selected?.Id == saved.Id;
            _items[index] = new SessionHistoryItem(saved);
            RebuildList();
            if (wasSelected) { _selected = _items[index]; RenderHeaderOnly(); }
        });
    }

    // ── Sidebar ───────────────────────────────────────────────

    private Grid BuildSidebar()
    {
        var sidebar = new Grid { Background = _ink("SidebarBg") };
        sidebar.RowDefinitions.Add(new() { Height = GridLength.Auto });
        sidebar.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });

        var top = new StackPanel { Spacing = 12, Padding = new Thickness(16, 18, 16, 12), BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(0, 0, 0, 0.5) };
        var heading = new StackPanel { Spacing = 3 };
        heading.Children.Add(Label("Meetings", 20, bold: true));
        _countLine.Foreground = _ink("TextSecondary");
        heading.Children.Add(_countLine);
        top.Children.Add(heading);
        _search.CornerRadius = new CornerRadius(9);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_search, "Search meetings");
        top.Children.Add(_search);
        top.Children.Add(_scopes);
        sidebar.Children.Add(top);

        _listScroll.Content = _list;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_listScroll, "Meetings list");
        Grid.SetRow(_listScroll, 1); sidebar.Children.Add(_listScroll);
        return sidebar;
    }

    private void RebuildList()
    {
        int notes = _items.Count(item => item.HasNotes);
        _countLine.Text = $"{_items.Count} meeting{(_items.Count == 1 ? "" : "s")}" + (notes > 0 ? $" · {notes} with notes" : "");

        // Scope chips only earn their space once both kinds of meeting exist.
        _scopes.Children.Clear();
        bool both = _items.Any(item => item.IsInterview) && _items.Any(item => !item.IsInterview);
        _scopes.Visibility = both ? Visibility.Visible : Visibility.Collapsed;
        if (!both) _scope = Scope.All;
        foreach (var scope in Enum.GetValues<Scope>())
            _scopes.Children.Add(ScopeChip(scope));

        _list.Children.Clear();
        var visible = VisibleItems();
        if (_items.Count == 0) { ShowDetailEmpty(); return; }
        if (visible.Count == 0)
        {
            var query = (_search.Text ?? string.Empty).Trim();
            _list.Children.Add(EmptyState("ph:magnifying-glass",
                query.Length == 0 ? $"Nothing in {_scope.ToString().ToLowerInvariant()}" : $"No match for “{query}”",
                "Search looks at meeting titles and profile names.", "Show all meetings", () => { _search.Text = string.Empty; _scope = Scope.All; RebuildList(); }));
            return;
        }
        foreach (var (title, items) in HistoryFormat.Group(visible, DateTime.Now))
        {
            var header = Label(title, 11, "TextSecondary", bold: true, wrap: false);
            header.Margin = new Thickness(10, 12, 10, 5);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetHeadingLevel(header, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level3);
            _list.Children.Add(header);
            foreach (var item in items) _list.Children.Add(Row(item));
        }
    }

    private Button ScopeChip(Scope scope)
    {
        bool selected = _scope == scope;
        var label = Label(scope.ToString(), 12, selected ? "AccentOrange" : "TextSecondary", bold: true, wrap: false);
        var chip = new Button
        {
            Content = label, Padding = new Thickness(11, 4, 11, 4), CornerRadius = new CornerRadius(14), MinHeight = 0,
            Background = new SolidColorBrush(selected ? Color.FromArgb(36, 255, 85, 0) : Color.FromArgb(14, 128, 128, 128)),
            BorderBrush = new SolidColorBrush(selected ? Color.FromArgb(90, 255, 85, 0) : Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0.7),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(chip, $"Show {scope.ToString().ToLowerInvariant()}");
        chip.Click += (_, _) => { _scope = scope; RebuildList(); var visible = VisibleItems(); if (_selected is null || !visible.Contains(_selected)) Select(visible.FirstOrDefault()); };
        return chip;
    }

    private Button Row(SessionHistoryItem item)
    {
        bool selected = _selected?.Id == item.Id;
        var kind = item.Kind;
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var glyph = new Border
        {
            Width = 30, Height = 30, CornerRadius = new CornerRadius(8), VerticalAlignment = VerticalAlignment.Top,
            Background = new SolidColorBrush(Color.FromArgb((byte)(selected ? 56 : 31), kind.Tint.R, kind.Tint.G, kind.Tint.B)),
            Child = new AppIcon { Glyph = kind.Glyph, FontSize = 13, Foreground = new SolidColorBrush(kind.Tint), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        };
        ToolTipService.SetToolTip(glyph, kind.Label);
        grid.Children.Add(glyph);

        var text = new StackPanel { Spacing = 4 };
        var title = Label(item.DisplayTitle, 13, bold: true); title.MaxLines = 2;
        text.Children.Add(title);
        text.Children.Add(Label(item.RowMetaText, 11, "TextSecondary", wrap: false));
        Grid.SetColumn(text, 1); grid.Children.Add(text);

        if (item.HasNotes)
        {
            var badge = new AppIcon { Glyph = "ph:file-text", FontSize = 12, Foreground = new SolidColorBrush(NotesUi.BrandSoft), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) };
            ToolTipService.SetToolTip(badge, "Notes ready");
            Grid.SetColumn(badge, 2); grid.Children.Add(badge);
        }

        var surface = new Grid();
        surface.Children.Add(grid);
        if (selected)
            surface.Children.Add(new Border { Width = 3, CornerRadius = new CornerRadius(2), Margin = new Thickness(-10, 2, 0, 2), HorizontalAlignment = HorizontalAlignment.Left, Background = _ink("AccentOrange") });

        var row = new Button
        {
            Content = surface, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(10, 9, 10, 9), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(selected ? Color.FromArgb(31, 255, 85, 0) : Microsoft.UI.Colors.Transparent),
        };
        var parts = new List<string> { item.DisplayTitle, item.Date.ToString("MMM d, h:mm tt") };
        if (item.DurationText is { } duration) parts.Add(duration);
        if (item.HasNotes) parts.Add("notes ready");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(row, string.Join(", ", parts));
        row.Click += (_, _) => { Select(item); _listScroll.Focus(FocusState.Programmatic); };
        var menu = new MenuFlyout();
        var delete = new MenuFlyoutItem { Text = "Delete Meeting…" };
        delete.Click += async (_, _) => await ConfirmDelete(item);
        menu.Items.Add(delete);
        row.ContextFlyout = menu;
        return row;
    }

    private void OnListKeyDown(object sender, KeyRoutedEventArgs e)
    {
        var visible = HistoryFormat.Group(VisibleItems(), DateTime.Now).SelectMany(group => group.Items).ToList();
        if (visible.Count == 0) return;
        int index = _selected is null ? -1 : visible.FindIndex(item => item.Id == _selected.Id);
        if (e.Key == VirtualKey.Down) { Select(visible[Math.Min(index + 1, visible.Count - 1)]); e.Handled = true; }
        else if (e.Key == VirtualKey.Up) { Select(visible[Math.Max(index - 1, 0)]); e.Handled = true; }
        else if (e.Key == VirtualKey.Delete && _selected is { } item) { _ = ConfirmDelete(item); e.Handled = true; }
    }

    // ── Selection & detail ────────────────────────────────────

    private void Select(SessionHistoryItem? item)
    {
        bool changed = _selected?.Id != item?.Id;
        _selected = item;
        if (changed && item is not null)
            _tab = item.HasNotes || item.Session.Turns.Count == 0 ? DetailTab.Notes : DetailTab.Transcript;
        RebuildList();
        RenderDetail();
    }

    private void ShowDetailEmpty()
    {
        _detail.Children.Clear();
        _detail.Children.Add(EmptyState("ph:sparkle", "Your meetings will live here",
            "Start a meeting from the control bar. When it ends you get notes you can share, the full transcript and how the conversation went."));
    }

    private UIElement? _header;

    private void RenderHeaderOnly()
    {
        if (_selected is null || _header is null || _detail.Children.Count == 0 || _detail.Children[0] is not Grid layout) return;
        layout.Children.Remove(_header);
        _header = Header(_selected);
        layout.Children.Add(_header);
    }

    private void RenderDetail()
    {
        _renderVersion++;
        _detail.Children.Clear();
        _header = null;
        if (_selected is not { } item)
        {
            if (_items.Count == 0) ShowDetailEmpty();
            else _detail.Children.Add(EmptyState("ph:file-text", "Choose a meeting", "Its notes, transcript and insights open here."));
            return;
        }
        if (_tab == DetailTab.Insights && item.Report is null) _tab = DetailTab.Notes;

        var layout = new Grid();
        layout.RowDefinitions.Add(new() { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new() { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });
        _header = Header(item);
        var tabs = TabBar(item); Grid.SetRow(tabs, 1); layout.Children.Add(tabs);
        var content = new Grid { BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(0, 0.5, 0, 0) };
        Grid.SetRow(content, 2); layout.Children.Add(content);
        layout.Children.Add(_header);
        _detail.Children.Add(layout);

        switch (_tab)
        {
            case DetailTab.Notes: content.Children.Add(NotesContent(item)); break;
            case DetailTab.Transcript: content.Children.Add(TranscriptContent(item)); break;
            case DetailTab.Insights:
                var panel = new MeetingReportPanel { IsEmbedded = true, ShowsNotes = false, WindowHandle = _windowHandle() };
                panel.SetReport(item.Report!, SubscriptionService.Shared.IsFreePlan);
                content.Children.Add(panel);
                break;
        }
    }

    /// <summary>Actions share the top line with the type and date, so the title and its facts get the full width.</summary>
    private StackPanel Header(SessionHistoryItem item)
    {
        var kind = item.Kind;
        var header = new StackPanel { Spacing = 8, Padding = new Thickness(24, 16, 24, 14) };
        var top = new Grid { ColumnSpacing = 8 };
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var pillRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        pillRow.Children.Add(new AppIcon { Glyph = kind.Glyph, FontSize = 11, Foreground = new SolidColorBrush(kind.Tint), VerticalAlignment = VerticalAlignment.Center });
        var pillText = Label(kind.Label, 11, bold: true, wrap: false); pillText.Foreground = new SolidColorBrush(kind.Tint); pillRow.Children.Add(pillText);
        top.Children.Add(new Border { Child = pillRow, Padding = new Thickness(8, 3, 8, 3), CornerRadius = new CornerRadius(11), VerticalAlignment = VerticalAlignment.Center, Background = new SolidColorBrush(Color.FromArgb(31, kind.Tint.R, kind.Tint.G, kind.Tint.B)) });
        var date = Label(item.Date.ToString("ddd, MMM d 'at' h:mm tt"), 12, "TextSecondary", wrap: false);
        date.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(date, 1); top.Children.Add(date);

        var copy = NotesUi.PillButton("Copy", "ph:copy");
        var copyMenu = new MenuFlyout();
        var copyNotes = new MenuFlyoutItem { Text = "Copy Notes", IsEnabled = item.HasNotes };
        copyNotes.Click += (_, _) => CopyText(item.Session.Report?.Recap?.PlainText);
        var copyTranscript = new MenuFlyoutItem { Text = "Copy Transcript", IsEnabled = item.Session.Turns.Count > 0 };
        copyTranscript.Click += (_, _) => CopyText(TranscriptText(item));
        copyMenu.Items.Add(copyNotes); copyMenu.Items.Add(copyTranscript);
        copy.Flyout = copyMenu;
        Grid.SetColumn(copy, 2); top.Children.Add(copy);

        var more = new Button
        {
            Content = new AppIcon { Glyph = "", FontSize = 13 }, Width = 32, Height = 32, Padding = new Thickness(0), CornerRadius = new CornerRadius(16),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(more, "More actions");
        ToolTipService.SetToolTip(more, "More");
        var moreMenu = new MenuFlyout();
        if (item.Report is { } report)
        {
            var export = new MenuFlyoutItem { Text = "Export Insights as PDF…" };
            export.Click += async (_, _) => await ExportPdf(report);
            moreMenu.Items.Add(export);
            moreMenu.Items.Add(new MenuFlyoutSeparator());
        }
        var delete = new MenuFlyoutItem { Text = "Delete Meeting…" };
        delete.Click += async (_, _) => await ConfirmDelete(item);
        moreMenu.Items.Add(delete);
        more.Flyout = moreMenu;
        Grid.SetColumn(more, 3); top.Children.Add(more);
        header.Children.Add(top);

        var title = Label(item.DisplayTitle, 21, bold: true); title.MaxLines = 2; title.IsTextSelectionEnabled = true;
        header.Children.Add(title);

        var meta = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
        void Fact(string glyph, string text)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
            row.Children.Add(new AppIcon { Glyph = glyph, FontSize = 12, Foreground = _ink("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
            row.Children.Add(Label(text, 12, "TextSecondary", wrap: false));
            meta.Children.Add(row);
        }
        if (item.DurationText is { } duration) Fact("ph:clock", duration);
        if (item.IsInterview && item.QuestionCount > 0) Fact("ph:chat-circle-dots", $"{item.QuestionCount} question{(item.QuestionCount == 1 ? "" : "s")}");
        if (item.ProfileLabel is { } profile) Fact("ph:identification-card", profile);
        header.Children.Add(meta);
        return header;
    }

    private StackPanel TabBar(SessionHistoryItem item)
    {
        var bar = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 22, Padding = new Thickness(24, 0, 24, 0) };
        var tabs = item.Report is null ? new[] { DetailTab.Notes, DetailTab.Transcript } : Enum.GetValues<DetailTab>();
        foreach (var tab in tabs)
        {
            bool selected = _tab == tab;
            var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            row.Children.Add(new AppIcon { Glyph = tab switch { DetailTab.Notes => "ph:file-text", DetailTab.Transcript => "ph:chat-text", _ => "ph:chart-bar" }, FontSize = 12, Foreground = _ink(selected ? "TextPrimary" : "TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
            row.Children.Add(Label(tab.ToString(), 13, selected ? "TextPrimary" : "TextSecondary", bold: true, wrap: false));
            if (tab == DetailTab.Notes && item.HasNotes)
                row.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 5, Height = 5, Fill = _ink("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
            var stack = new StackPanel { Spacing = 7 };
            stack.Children.Add(row);
            stack.Children.Add(new Border { Height = 2, CornerRadius = new CornerRadius(1), Background = selected ? _ink("AccentOrange") : new SolidColorBrush(Microsoft.UI.Colors.Transparent) });
            var button = new Button { Content = stack, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(0, 4, 0, 0) };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, tab.ToString());
            button.Click += (_, _) => { if (_tab == tab) return; _tab = tab; RenderDetail(); };
            bar.Children.Add(button);
        }
        return bar;
    }

    private UIElement NotesContent(SessionHistoryItem item)
    {
        if (item.Report is not { } report)
            return EmptyState("ph:file-text", "No notes for this meeting", "It was saved before notes existed. The full transcript is still here.",
                item.Session.Turns.Count == 0 ? null : "Open transcript", () => { _tab = DetailTab.Transcript; RenderDetail(); });
        var notes = new MeetingNotesView(report) { MaxWidth = 760, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(24, 20, 24, 24) };
        return new ScrollViewer { Content = notes, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    // ── Transcript ────────────────────────────────────────────

    private static string SpeakerLabel(ConversationTurn turn) =>
        turn.Speaker is "ai" or "assistant" ? "AI answer"
        : turn.SpeakerIdentityId != null || turn.SpeakerName != null ? turn.DisplaySpeaker
        : turn.Speaker == "interviewer" ? "Speaker"
        : turn.IsUnattributedMicrophone ? "Mic (unattributed)" : "You";

    private static Color SpeakerColor(ConversationTurn turn) =>
        turn.Speaker is "ai" or "assistant" ? NotesUi.BrandSoft
        : turn.Speaker == "interviewer" ? Color.FromArgb(255, 91, 155, 255)
        : turn.IsUnattributedMicrophone ? NotesUi.Warning : NotesUi.Success;

    private static List<ConversationTurn> TranscriptTurns(SessionHistoryItem item)
    {
        // Without back-to-back repeats: an answer recorded twice (a retry, a regenerated copy)
        // used to show as two identical bubbles.
        var turns = new List<ConversationTurn>();
        foreach (var turn in HistoryTranscript.Expand(item.Session.Turns))
        {
            if (turns.Count > 0 && turns[^1].Speaker == turn.Speaker && turns[^1].SpeakerIdentityId == turn.SpeakerIdentityId
                && turns[^1].SpeakerName == turn.SpeakerName && (turns[^1].Text ?? "").Trim() == (turn.Text ?? "").Trim()) continue;
            turns.Add(turn);
        }
        return turns;
    }

    private static string TranscriptText(SessionHistoryItem item)
    {
        var turns = TranscriptTurns(item);
        DateTime? start = turns.FirstOrDefault()?.Timestamp;
        return string.Join("\n", turns.Select(turn => $"[{HistoryFormat.Offset(turn.Timestamp, start)}] {SpeakerLabel(turn)}: {turn.Text}"));
    }

    private static bool _showAIAnswers = true;

    private UIElement TranscriptContent(SessionHistoryItem item)
    {
        if (item.Session.Turns.Count == 0)
            return EmptyState("ph:chat-text", "No transcript captured", "This meeting has no saved speech.");

        var layout = new Grid();
        layout.RowDefinitions.Add(new() { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });

        var toolbar = new Grid { ColumnSpacing = 12, Padding = new Thickness(24, 8, 24, 8), BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(0, 0, 0, 0.5) };
        toolbar.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        toolbar.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var find = new TextBox { PlaceholderText = "Find in transcript", FontSize = 12, MaxWidth = 260, HorizontalAlignment = HorizontalAlignment.Left, CornerRadius = new CornerRadius(8) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(find, "Find in transcript");
        toolbar.Children.Add(find);
        var aiToggle = new ToggleSwitch { Header = null, OnContent = "Show AI answers", OffContent = "Show AI answers", IsOn = _showAIAnswers, MinWidth = 0 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(aiToggle, "Show AI answers");
        Grid.SetColumn(aiToggle, 1); toolbar.Children.Add(aiToggle);
        layout.Children.Add(toolbar);

        var rows = new StackPanel { MaxWidth = 760, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(24, 16, 24, 24) };
        var scroll = new ScrollViewer { Content = rows, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1); layout.Children.Add(scroll);

        void Render()
        {
            int version = ++_renderVersion;
            rows.Children.Clear();
            var all = TranscriptTurns(item);
            DateTime? start = all.FirstOrDefault()?.Timestamp;
            var query = (find.Text ?? string.Empty).Trim();
            var turns = all.Where(turn => (_showAIAnswers || turn.Speaker is not ("ai" or "assistant"))
                && (query.Length == 0 || (turn.Text ?? "").Contains(query, StringComparison.OrdinalIgnoreCase))).ToList();
            if (turns.Count == 0) { rows.Children.Add(Label($"No line contains “{query}”.", 13, "TextSecondary")); return; }
            int next = 0;
            // A long meeting has hundreds of lines. Build the first screenful now and the rest in
            // small low-priority batches, so opening a meeting never waits on the whole transcript.
            void Batch()
            {
                if (version != _renderVersion) return;
                int stop = Math.Min(next + 20, turns.Count);
                for (; next < stop; next++)
                {
                    var turn = turns[next];
                    bool newSpeaker = next == 0 || SpeakerLabel(turns[next - 1]) != SpeakerLabel(turn);
                    rows.Children.Add(TranscriptRow(item, turn, start, newSpeaker, next == 0));
                }
                if (next < turns.Count) DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Batch);
            }
            Batch();
        }
        find.TextChanged += (_, _) => Render();
        aiToggle.Toggled += (_, _) => { _showAIAnswers = aiToggle.IsOn; Render(); };
        Render();
        return layout;
    }

    private Grid TranscriptRow(SessionHistoryItem item, ConversationTurn turn, DateTime? start, bool showsSpeaker, bool first)
    {
        bool isAi = turn.Speaker is "ai" or "assistant";
        var color = SpeakerColor(turn);
        var row = new Grid { ColumnSpacing = 14, Margin = new Thickness(0, showsSpeaker && !first ? 16 : 6, 0, 0) };
        row.ColumnDefinitions.Add(new() { Width = new GridLength(44) });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        var time = new TextBlock { Text = HistoryFormat.Offset(turn.Timestamp, start), FontSize = 11, FontFamily = new FontFamily("Cascadia Mono, Consolas"), Foreground = _ink("TextMuted"), HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, showsSpeaker ? 1 : 2, 0, 0) };
        row.Children.Add(time);

        var body = new StackPanel { Spacing = 4 };
        if (showsSpeaker)
        {
            var heading = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            var name = Label(SpeakerLabel(turn), 12, bold: true, wrap: false); name.Foreground = new SolidColorBrush(color);
            heading.Children.Add(name);
            if (!isAi)
            {
                var rename = new Button { Content = new AppIcon { Glyph = "", FontSize = 10, Foreground = _ink("TextMuted") }, Padding = new Thickness(3), MinHeight = 0, MinWidth = 0, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0) };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(rename, $"Name or correct {SpeakerLabel(turn)}");
                ToolTipService.SetToolTip(rename, "Name or correct this speaker");
                rename.Click += async (_, _) => await RenameSpeaker(item, turn);
                heading.Children.Add(rename);
            }
            if (turn.Speaker == "interviewer" && !string.Equals(turn.QuestionCategory, "unknown", StringComparison.OrdinalIgnoreCase))
                heading.Children.Add(new CategoryBadge { Category = turn.QuestionCategory });
            body.Children.Add(heading);
        }
        var text = new TextBlock
        {
            Text = isAi ? StripMarkdown(turn.Text) : turn.Text, FontSize = 13.5, LineHeight = 20, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true,
            Foreground = _ink(isAi ? "TextSecondary" : "TextPrimary"),
        };
        if (Rounded is { } font) text.FontFamily = font;
        if (isAi)
            body.Children.Add(new Border { Child = text, Padding = new Thickness(10, 0, 0, 0), BorderThickness = new Thickness(2, 0, 0, 0), BorderBrush = new SolidColorBrush(Color.FromArgb(115, 255, 85, 0)) });
        else
            body.Children.Add(text);
        Grid.SetColumn(body, 1); row.Children.Add(body);
        return row;
    }

    private static string StripMarkdown(string text)
    {
        text = System.Text.RegularExpressions.Regex.Replace(text, @"(?m)^#{1,6} +", "");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"\*\*(.+?)\*\*", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"__(.+?)__", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"\*(.+?)\*", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"(?<![\p{L}\p{N}])_(.+?)_(?![\p{L}\p{N}])", "$1");
        text = System.Text.RegularExpressions.Regex.Replace(text, @"`(.+?)`", "$1");
        return text.Trim();
    }

    private async System.Threading.Tasks.Task RenameSpeaker(SessionHistoryItem item, ConversationTurn turn)
    {
        string? account = SupabaseService.Shared.CurrentUser?.Id;
        var name = new TextBox { Header = "Name (blank resets label)", Text = turn.SpeakerName ?? "", MaxLength = 80 };
        var all = new CheckBox { Content = "Apply to this detected voice", IsChecked = turn.SpeakerIdentityId != null, IsEnabled = turn.SpeakerIdentityId != null };
        var form = new StackPanel { Spacing = 10 };
        form.Children.Add(name); form.Children.Add(all);
        form.Children.Add(new TextBlock { Text = "Voice labels can be wrong. This corrects labels only; original words and action owners stay unchanged.", TextWrapping = TextWrapping.Wrap, Opacity = 0.7 });
        var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = "Speaker label", Content = form, PrimaryButtonText = "Save label", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary || account != SupabaseService.Shared.CurrentUser?.Id) return;
        if (!SessionStore.Shared.NameSpeaker(item.Session.Id, turn.Id, name.Text, all.IsChecked == true)) return;
        foreach (var saved in item.Session.Turns.Where(t => t.Id == turn.Id || (all.IsChecked == true && turn.SpeakerIdentityId != null && t.SpeakerIdentityId == turn.SpeakerIdentityId)))
            saved.SpeakerName = name.Text.Trim();
        item.InvalidateReport();
        RenderDetail();
    }

    // ── Actions ───────────────────────────────────────────────

    private async System.Threading.Tasks.Task ConfirmDelete(SessionHistoryItem item)
    {
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, Title = "Delete this meeting?",
            Content = new TextBlock { Text = $"“{item.DisplayTitle}” and its transcript, notes and insights are removed from this PC. This cannot be undone.", TextWrapping = TextWrapping.Wrap },
            PrimaryButtonText = "Delete Meeting", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Close,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var visible = HistoryFormat.Group(VisibleItems(), DateTime.Now).SelectMany(group => group.Items).ToList();
        int index = visible.FindIndex(candidate => candidate.Id == item.Id);
        SessionStore.Shared.Delete(item.Session.Id);
        _items.RemoveAll(candidate => candidate.Id == item.Id);
        if (_selected?.Id != item.Id) { RebuildList(); return; }
        // Land on the neighbour, not back at the top of the list.
        var remaining = visible.Where(candidate => candidate.Id != item.Id).ToList();
        _selected = null;
        Select(remaining.Count == 0 ? null : remaining[Math.Min(Math.Max(index, 0), remaining.Count - 1)]);
    }

    private static void CopyText(string? text)
    {
        if (string.IsNullOrEmpty(text)) return;
        var data = new DataPackage(); data.SetText(text); Clipboard.SetContent(data);
    }

    private async System.Threading.Tasks.Task ExportPdf(MeetingReportModel report)
    {
        try
        {
            var picker = new FileSavePicker();
            WinRT.Interop.InitializeWithWindow.Initialize(picker, _windowHandle());
            picker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
            picker.FileTypeChoices.Add("PDF Document", [".pdf"]);
            picker.SuggestedFileName = $"MeetingFlow-Report-{report.ProfileName.Replace(" ", "-")}-{report.Date:yyyy-MM-dd}";
            StorageFile? file = await picker.PickSaveFileAsync();
            if (file is null) return;
            await FileIO.WriteBytesAsync(file, ReportPdfBuilder.Build(report));
        }
        catch (Exception ex)
        {
            AppLogger.App.Error("PDF export failed", ex);
            await new ContentDialog
            {
                XamlRoot = XamlRoot, Title = "PDF not exported",
                Content = new TextBlock { Text = "The PDF could not be saved. Choose another location and try again.", TextWrapping = TextWrapping.Wrap },
                CloseButtonText = "OK",
            }.ShowAsync();
        }
    }

    private StackPanel EmptyState(string glyph, string title, string message, string? actionTitle = null, Action? action = null)
    {
        var panel = new StackPanel { Spacing = 10, Padding = new Thickness(28), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        panel.Children.Add(new AppIcon { Glyph = glyph, FontSize = 28, Foreground = _ink("TextMuted"), HorizontalAlignment = HorizontalAlignment.Center });
        var heading = Label(title, 15, bold: true); heading.TextAlignment = TextAlignment.Center; heading.HorizontalAlignment = HorizontalAlignment.Center;
        panel.Children.Add(heading);
        var body = Label(message, 12, "TextSecondary"); body.TextAlignment = TextAlignment.Center; body.MaxWidth = 300; body.HorizontalAlignment = HorizontalAlignment.Center;
        panel.Children.Add(body);
        if (actionTitle is not null && action is not null)
        {
            var button = new Button { Content = actionTitle, CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 5, 12, 5), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 4, 0, 0) };
            button.Click += (_, _) => action();
            panel.Children.Add(button);
        }
        return panel;
    }
}
