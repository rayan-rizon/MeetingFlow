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

    private sealed record RowHandle(Guid Id, Button RowButton, Border HoverLayer, Border SelectedLayer, Border GlyphBorder, Border AccentBar, Color KindTint);

    private readonly Func<string, SolidColorBrush> _ink;
    private readonly Func<IntPtr> _windowHandle;
    private readonly List<SessionHistoryItem> _items = [];
    private readonly Dictionary<Guid, RowHandle> _rowHandles = [];
    private readonly HashSet<Guid> _hoveredRows = [];
    private readonly StackPanel _list = new() { Spacing = 2, Padding = new Thickness(8, 0, 8, 14) };
    private readonly ScrollViewer _listScroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, IsTabStop = true };
    private readonly TextBlock _countLine = new() { FontSize = 12, FontWeight = FontWeights.Medium };
    private readonly TextBox _search = new() { PlaceholderText = "Search meetings", FontSize = 13 };
    private readonly TextBlock _indexingLine = new() { Text = "Still reading your meetings…", FontSize = 11, Visibility = Visibility.Collapsed };
    private readonly StackPanel _scopes = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    private readonly Grid _detail = new();
    private readonly Border _storageBanner = new() { Visibility = Visibility.Collapsed };
    private readonly Grid _mainContent = new();
    private readonly StackPanel _signedOutGate = new() { Visibility = Visibility.Collapsed };
    private readonly DispatcherTimer _searchDebounce = new() { Interval = TimeSpan.FromMilliseconds(180) };
    private int _searchVersion;
    private bool _suppressStoreRefresh;
    private Button? _resumeButton;
    private Button? _againButton;
    private Scope _scope = Scope.All;
    private DetailTab _tab = DetailTab.Notes;
    private bool _animateNextTabSwitch;
    private SessionHistoryItem? _selected;
    private int _renderVersion;
    // Recently Deleted (macOS RecentlyDeletedView parity).
    private List<DeletedMeeting> _deleted = [];
    private bool _showsDeleted;
    private readonly Border _undoBar = new() { Visibility = Visibility.Collapsed, Margin = new Thickness(10, 0, 10, 8) };
    private readonly Grid _trashEntry = new() { Visibility = Visibility.Collapsed };
    private readonly DispatcherTimer _undoTimer = new() { Interval = TimeSpan.FromSeconds(6) };
    private Guid? _undoableId;

    public MeetingsPage(Func<string, SolidColorBrush> ink, Func<IntPtr> windowHandle)
    {
        _ink = ink; _windowHandle = windowHandle;
        // Today's meetings run across the top, above the list and the open meeting (macOS
        // HistoryDataView: TodayMeetingsStrip, then SessionHistoryView).
        var page = new Grid();
        page.RowDefinitions.Add(new() { Height = GridLength.Auto });
        page.RowDefinitions.Add(new() { Height = GridLength.Auto });
        page.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });
        page.Children.Add(new TodayMeetingsStrip(_ink));

        BuildStorageBanner();
        Grid.SetRow(_storageBanner, 1);
        page.Children.Add(_storageBanner);

        _mainContent.ColumnDefinitions.Add(new() { Width = new GridLength(264) });
        _mainContent.ColumnDefinitions.Add(new() { Width = new GridLength(1) });
        _mainContent.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        _mainContent.Children.Add(BuildSidebar());
        var divider = new Border { Background = _ink("CardBorder") }; Grid.SetColumn(divider, 1); _mainContent.Children.Add(divider);
        Grid.SetColumn(_detail, 2); _mainContent.Children.Add(_detail);
        Grid.SetRow(_mainContent, 2);
        page.Children.Add(_mainContent);

        BuildSignedOutGate();
        Grid.SetRow(_signedOutGate, 2);
        page.Children.Add(_signedOutGate);

        Content = page;
        _searchDebounce.Tick += (_, _) => { _searchDebounce.Stop(); StartAsyncSearch(); };
        _search.TextChanged += (_, _) =>
        {
            _searchDebounce.Stop();
            if (string.IsNullOrWhiteSpace(_search.Text))
            {
                _searchVersion++;
                _indexingLine.Visibility = Visibility.Collapsed;
                _searchHits = [];
                RebuildList();
                return;
            }
            _searchDebounce.Start();
        };
        _undoTimer.Tick += (_, _) => HideUndo();
        _listScroll.KeyDown += OnListKeyDown;
        Loaded += (_, _) =>
        {
            EventBus.Shared.OnMeetingInsightsChanged += OnInsightsChanged;
            SessionStore.Shared.Changed += OnSessionStoreChanged;
            SupabaseService.Shared.PropertyChanged += OnAuthPropertyChanged;
            CalendarService.Shared.Changed += OnCalendarChanged;
            UpdateAccessAndStorageBanners();
        };
        Unloaded += (_, _) =>
        {
            EventBus.Shared.OnMeetingInsightsChanged -= OnInsightsChanged;
            SessionStore.Shared.Changed -= OnSessionStoreChanged;
            SupabaseService.Shared.PropertyChanged -= OnAuthPropertyChanged;
            CalendarService.Shared.Changed -= OnCalendarChanged;
        };
        ActualThemeChanged += (_, _) =>
        {
            foreach (var handle in _rowHandles.Values)
            {
                ApplyLayerBrushes(handle.HoverLayer, hovered: true, selected: false);
                ApplyLayerBrushes(handle.SelectedLayer, hovered: false, selected: true);
                UpdateRowVisual(handle, _selected?.Id == handle.Id, _hoveredRows.Contains(handle.Id), animate: false);
            }
        };
    }

    private void BuildStorageBanner()
    {
        var row = new Grid { ColumnSpacing = 10, Padding = new Thickness(16, 8, 16, 8) };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.Children.Add(new AppIcon { Glyph = "ph:warning-circle", FontSize = 14, Foreground = new SolidColorBrush(NotesUi.Warning), VerticalAlignment = VerticalAlignment.Center });
        var message = Label("Some meeting changes couldn’t be saved to disk.", 12, bold: true);
        message.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(message, 1);
        row.Children.Add(message);
        var retry = NotesUi.PillButton("Retry saving", "ph:arrow-clockwise");
        retry.Padding = new Thickness(10, 4, 10, 4);
        retry.MinHeight = 0;
        retry.Click += (_, _) => { SessionStore.Shared.RetryFailedSaves(); UpdateAccessAndStorageBanners(); };
        Grid.SetColumn(retry, 2);
        row.Children.Add(retry);
        _storageBanner.Background = new SolidColorBrush(Color.FromArgb(26, 245, 158, 11));
        _storageBanner.BorderBrush = new SolidColorBrush(Color.FromArgb(72, 245, 158, 11));
        _storageBanner.BorderThickness = new Thickness(0, 0, 0, 1);
        _storageBanner.Child = row;
    }

    private void BuildSignedOutGate()
    {
        _signedOutGate.Spacing = 10;
        _signedOutGate.HorizontalAlignment = HorizontalAlignment.Center;
        _signedOutGate.VerticalAlignment = VerticalAlignment.Center;
        _signedOutGate.Padding = new Thickness(28);
        _signedOutGate.Children.Add(new AppIcon { Glyph = "ph:lock-simple", FontSize = 28, Foreground = _ink("TextMuted"), HorizontalAlignment = HorizontalAlignment.Center });
        var title = Label("Sign in to see your meetings.", 15, bold: true);
        title.HorizontalAlignment = HorizontalAlignment.Center;
        _signedOutGate.Children.Add(title);
        var sub = Label("Your meeting notes and transcripts stay scoped to your account on this PC.", 12, "TextSecondary");
        sub.TextAlignment = TextAlignment.Center;
        sub.MaxWidth = 320;
        sub.HorizontalAlignment = HorizontalAlignment.Center;
        _signedOutGate.Children.Add(sub);
    }

    private void UpdateAccessAndStorageBanners()
    {
        bool signedIn = SupabaseService.Shared.IsAuthenticated;
        _mainContent.Visibility = signedIn ? Visibility.Visible : Visibility.Collapsed;
        _signedOutGate.Visibility = signedIn ? Visibility.Collapsed : Visibility.Visible;
        _storageBanner.Visibility = signedIn && SessionStore.Shared.HasFailedSaves ? Visibility.Visible : Visibility.Collapsed;
    }

    private void OnAuthPropertyChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(SupabaseService.IsAuthenticated) or "" or null)
            DispatcherQueue?.TryEnqueue(() => { UpdateAccessAndStorageBanners(); Refresh(); });
    }

    private void OnSessionStoreChanged()
    {
        if (_suppressStoreRefresh) return;
        DispatcherQueue?.TryEnqueue(() => { UpdateAccessAndStorageBanners(); Refresh(); });
    }

    private void OnCalendarChanged()
    {
        DispatcherQueue?.TryEnqueue(() =>
        {
            bool running = CalendarService.Shared.IsMeetingActive;
            if (_resumeButton is not null)
            {
                _resumeButton.IsEnabled = !running;
                ToolTipService.SetToolTip(_resumeButton, running ? "A meeting is already running" : "Continue this meeting: its transcript comes back");
            }
            if (_againButton is not null && _selected is { } item)
            {
                _againButton.IsEnabled = !running;
                var title = MeetingResume.StartAgainTitle(item.Session.Company);
                ToolTipService.SetToolTip(_againButton, running ? "A meeting is already running" : $"{title}: a new meeting with these notes as context");
            }
        });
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
        Task.Run(() =>
        {
            var loaded = SessionStore.Shared.LoadAll().Select(session => new SessionHistoryItem(session)).OrderByDescending(item => item.Date).ToList();
            var deleted = SessionStore.Shared.LoadRecentlyDeleted();
            return (loaded, deleted);
        }).ContinueWith(t =>
        {
            if (t.IsFaulted || t.IsCanceled) return;
            var (loaded, deleted) = t.Result;
            DispatcherQueue?.TryEnqueue(() =>
            {
                _items.Clear();
                _items.AddRange(loaded);
                _deleted = deleted;
                if (_deleted.Count == 0) _showsDeleted = false;
                RebuildList();
                if (_showsDeleted) { RenderDeleted(); return; }
                var visible = VisibleItems();
                Select(visible.FirstOrDefault(item => item.Id == keep) ?? visible.FirstOrDefault());
            });
        });
    }

    /// <summary>Full-text hits for the current query (macOS SessionHistoryView.searchHits).</summary>
    private Dictionary<Guid, uniffi.meeting_flow_core.MeetingSearchHit> _searchHits = [];

    private void StartAsyncSearch()
    {
        var query = _search.Text ?? string.Empty;
        if (string.IsNullOrWhiteSpace(query)) { _searchHits = []; _indexingLine.Visibility = Visibility.Collapsed; RebuildList(); return; }
        int version = ++_searchVersion;
        var sessions = _items.Select(item => item.Session).ToList();
        _indexingLine.Foreground = _ink("TextSecondary");
        _indexingLine.Visibility = Visibility.Visible;
        RebuildList();
        System.Threading.Tasks.Task.Run(() =>
        {
            try
            {
                MeetingSearchService.Shared.Refresh(sessions);
                return MeetingSearchService.Shared.Search(query)
                    .Where(hit => Guid.TryParse(hit.meetingId, out _))
                    .GroupBy(hit => Guid.Parse(hit.meetingId))
                    .ToDictionary(group => group.Key, group => group.First());
            }
            catch (Exception ex)
            {
                AppLogger.Core.Warning($"Meeting search failed: {ex.Message}");
                return new Dictionary<Guid, uniffi.meeting_flow_core.MeetingSearchHit>();
            }
        }).ContinueWith(t =>
        {
            if (t.IsFaulted || t.IsCanceled) return;
            DispatcherQueue?.TryEnqueue(() =>
            {
                if (version != _searchVersion) return;
                _searchHits = t.Result;
                _indexingLine.Visibility = Visibility.Collapsed;
                RebuildList();
            });
        });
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
                || (item.ProfileName ?? string.Empty).Contains(query, StringComparison.OrdinalIgnoreCase)
                || _searchHits.ContainsKey(item.Id))
            .ToList();
    }

    private void OnInsightsChanged(MeetingInsightsUpdate update)
    {
        // New notes bring a title and the notes badge; keep the row and open detail in step.
        if (update.IsLoading || _items.All(item => item.Id != update.Report.SessionId)) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            int index = _items.FindIndex(item => item.Id == update.Report.SessionId);
            if (index < 0 || SessionStore.Shared.Load(update.Report.SessionId) is not { } saved) return;
            bool hadReport = _items[index].Report is not null;
            bool wasSelected = _selected?.Id == saved.Id;
            _items[index] = new SessionHistoryItem(saved);
            RebuildList();
            if (wasSelected)
            {
                _selected = _items[index];
                if (!hadReport || _tab == DetailTab.Notes) RenderDetail();
                else RenderHeaderOnly();
            }
        });
    }

    // ── Sidebar ───────────────────────────────────────────────

    private Grid BuildSidebar()
    {
        var sidebar = new Grid { Background = _ink("SidebarBg") };
        sidebar.RowDefinitions.Add(new() { Height = GridLength.Auto });
        sidebar.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });
        sidebar.RowDefinitions.Add(new() { Height = GridLength.Auto });
        sidebar.RowDefinitions.Add(new() { Height = GridLength.Auto });

        var top = new StackPanel { Spacing = 12, Padding = new Thickness(16, 18, 16, 12), BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(0, 0, 0, 1) };
        var heading = new StackPanel { Spacing = 3 };
        heading.Children.Add(Label("Meetings", 20, bold: true));
        _countLine.Foreground = _ink("TextSecondary");
        heading.Children.Add(_countLine);
        top.Children.Add(heading);
        // macOS: a 9pt rounded field with a magnifier at its leading edge.
        _search.CornerRadius = new CornerRadius(9);
        _search.MinHeight = 32;
        _search.Padding = new Thickness(34, 6, 12, 6);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_search, "Search meetings");
        var searchField = new Grid();
        searchField.Children.Add(_search);
        searchField.Children.Add(new AppIcon
        {
            Glyph = "ph:magnifying-glass", FontSize = 13, Width = 16,
            Foreground = _ink("TextSecondary"), IsHitTestVisible = false,
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(12, 0, 0, 0),
        });
        top.Children.Add(searchField);
        top.Children.Add(_indexingLine);
        top.Children.Add(_scopes);
        sidebar.Children.Add(top);

        _listScroll.Content = _list;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_listScroll, "Meetings list");
        Grid.SetRow(_listScroll, 1); sidebar.Children.Add(_listScroll);
        Grid.SetRow(_undoBar, 2); sidebar.Children.Add(_undoBar);
        Grid.SetRow(_trashEntry, 3); sidebar.Children.Add(_trashEntry);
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

        RebuildTrashEntry();
        _list.Children.Clear();
        _rowHandles.Clear();
        _hoveredRows.Clear();
        var visible = VisibleItems();
        if (_items.Count == 0) { if (!_showsDeleted) ShowDetailEmpty(); return; }
        if (visible.Count == 0)
        {
            var query = (_search.Text ?? string.Empty).Trim();
            _list.Children.Add(EmptyState("ph:magnifying-glass",
                query.Length == 0 ? $"Nothing in {_scope.ToString().ToLowerInvariant()}" : $"No match for “{query}”",
                "Search looks at titles, notes and everything that was said.", "Show all meetings", () => { _search.Text = string.Empty; _scope = Scope.All; RebuildList(); }));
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
        var ink = PrimaryInkColor();
        var label = Label(scope.ToString(), 12, selected ? "TextPrimary" : "TextSecondary", bold: true, wrap: false);
        var chip = new Button
        {
            Content = label, Padding = new Thickness(11, 4, 11, 4), CornerRadius = new CornerRadius(14), MinHeight = 0,
            Background = new SolidColorBrush(selected ? Color.FromArgb(36, ink.R, ink.G, ink.B) : Color.FromArgb(14, 128, 128, 128)),
            BorderBrush = new SolidColorBrush(selected ? Color.FromArgb(56, ink.R, ink.G, ink.B) : Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(1),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(chip, $"Show {scope.ToString().ToLowerInvariant()}{(selected ? ", selected" : "")}");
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
        if (_searchHits.TryGetValue(item.Id, out var hit) && hit.field != uniffi.meeting_flow_core.MeetingSearchField.Title)
        {
            var match = Label(MeetingSearchService.Snippet(hit), 11, "TextSecondary");
            match.MaxLines = 2;
            text.Children.Add(match);
        }
        Grid.SetColumn(text, 1); grid.Children.Add(text);

        if (item.HasNotes)
        {
            var badge = new AppIcon { Glyph = "ph:file-text", FontSize = 12, Foreground = _ink("TextSecondary"), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) };
            ToolTipService.SetToolTip(badge, "Notes ready");
            Grid.SetColumn(badge, 2); grid.Children.Add(badge);
        }

        var surface = new Grid();
        surface.Children.Add(grid);
        var accentBar = new Border
        {
            Width = 3,
            CornerRadius = new CornerRadius(1.5),
            Margin = new Thickness(-6, 5, 0, 5),
            HorizontalAlignment = HorizontalAlignment.Left,
            Background = _ink("AccentOrange"),
            Opacity = selected ? 1 : 0,
            IsHitTestVisible = false,
        };
        surface.Children.Add(accentBar);

        var hoverLayer = new Border
        {
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(1),
            Opacity = 0,
            IsHitTestVisible = false,
        };
        ApplyLayerBrushes(hoverLayer, hovered: true, selected: false);

        var selectedLayer = new Border
        {
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(1),
            Opacity = selected ? 1 : 0,
            IsHitTestVisible = false,
        };
        ApplyLayerBrushes(selectedLayer, hovered: false, selected: true);

        var rowContent = new Border
        {
            Padding = new Thickness(10, 9, 10, 9),
            Child = surface,
        };
        var rowRoot = new Grid
        {
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5),
            RenderTransform = new ScaleTransform(),
        };
        rowRoot.Children.Add(hoverLayer);
        rowRoot.Children.Add(selectedLayer);
        rowRoot.Children.Add(rowContent);

        var row = new Button
        {
            Content = rowRoot, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(0), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            UseSystemFocusVisuals = true,
            Template = PlainButtonTemplate(),
        };
        Capsule.SetIsOn(row, false);
        ButtonMotion.SetIsOn(row, false);
        var handle = new RowHandle(item.Id, row, hoverLayer, selectedLayer, glyph, accentBar, kind.Tint);
        _rowHandles[item.Id] = handle;

        void SetPressedScale(double scale)
        {
            if (rowRoot.RenderTransform is ScaleTransform st)
            {
                st.ScaleX = scale;
                st.ScaleY = scale;
            }
        }
        row.PointerEntered += (_, _) =>
        {
            _hoveredRows.Add(item.Id);
            UpdateRowVisual(handle, _selected?.Id == item.Id, hovered: true, animate: true);
        };
        row.PointerExited += (_, _) =>
        {
            _hoveredRows.Remove(item.Id);
            SetPressedScale(1.0);
            UpdateRowVisual(handle, _selected?.Id == item.Id, hovered: false, animate: true);
        };
        row.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler((_, _) => SetPressedScale(0.992)), true);
        row.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler((_, _) => SetPressedScale(1.0)), true);
        row.PointerCanceled += (_, _) => SetPressedScale(1.0);
        row.PointerCaptureLost += (_, _) => SetPressedScale(1.0);
        var parts = new List<string> { item.DisplayTitle, item.Date.ToString("MMM d, h:mm tt") };
        if (item.DurationText is { } duration) parts.Add(duration);
        if (item.HasNotes) parts.Add("notes ready");
        if (selected) parts.Add("selected");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(row, string.Join(", ", parts));
        row.Click += (_, _) => { Select(item); _listScroll.Focus(FocusState.Programmatic); };
        var menu = new MenuFlyout();
        var delete = new MenuFlyoutItem { Text = "Delete Meeting" };
        delete.Click += (_, _) => Delete(item);
        menu.Items.Add(delete);
        row.ContextFlyout = menu;
        return row;
    }

    private Color PrimaryInkColor() =>
        ActualTheme == ElementTheme.Light
            ? Color.FromArgb(255, 0, 0, 0)
            : Color.FromArgb(255, 255, 255, 255);

    private void ApplyLayerBrushes(Border layer, bool hovered, bool selected)
    {
        var ink = PrimaryInkColor();
        byte bgAlpha = selected ? (byte)24 : (hovered ? (byte)14 : (byte)0);
        byte borderAlpha = selected ? (byte)22 : (hovered ? (byte)14 : (byte)0);
        layer.Background = new SolidColorBrush(bgAlpha == 0 ? Microsoft.UI.Colors.Transparent : Color.FromArgb(bgAlpha, ink.R, ink.G, ink.B));
        layer.BorderBrush = new SolidColorBrush(borderAlpha == 0 ? Microsoft.UI.Colors.Transparent : Color.FromArgb(borderAlpha, ink.R, ink.G, ink.B));
    }

    private static void UpdateRowVisual(RowHandle handle, bool selected, bool hovered, bool animate)
    {
        float selectedOpacity = selected ? 1f : 0f;
        float hoverOpacity = !selected && hovered ? 1f : 0f;
        handle.GlyphBorder.Background = new SolidColorBrush(Color.FromArgb((byte)(selected ? 56 : 31), handle.KindTint.R, handle.KindTint.G, handle.KindTint.B));
        if (animate)
        {
            AnimationHelper.AnimateOpacity(handle.SelectedLayer, selectedOpacity, 140);
            AnimationHelper.AnimateOpacity(handle.HoverLayer, hoverOpacity, 120);
            AnimationHelper.AnimateOpacity(handle.AccentBar, selectedOpacity, 140);
        }
        else
        {
            handle.SelectedLayer.Opacity = selectedOpacity;
            handle.HoverLayer.Opacity = hoverOpacity;
            handle.AccentBar.Opacity = selectedOpacity;
        }
    }

    private void OnListKeyDown(object sender, KeyRoutedEventArgs e)
    {
        var visible = HistoryFormat.Group(VisibleItems(), DateTime.Now).SelectMany(group => group.Items).ToList();
        if (visible.Count == 0) return;
        int index = _selected is null ? -1 : visible.FindIndex(item => item.Id == _selected.Id);
        if (e.Key == VirtualKey.Down) { Select(visible[Math.Min(index + 1, visible.Count - 1)]); e.Handled = true; }
        else if (e.Key == VirtualKey.Up) { Select(visible[Math.Max(index - 1, 0)]); e.Handled = true; }
        else if (e.Key == VirtualKey.Delete && _selected is { } item) { Delete(item); e.Handled = true; }
    }

    // ── Selection & detail ────────────────────────────────────

    private void Select(SessionHistoryItem? item)
    {
        var previousId = _selected?.Id;
        var wasShowingDeleted = _showsDeleted;
        if (item is not null) _showsDeleted = false;
        bool changed = previousId != item?.Id;
        if (!changed && !wasShowingDeleted && _detail.Children.Count > 0) return;
        _selected = item;
        if (changed && item is not null)
            _tab = item.HasNotes || item.Session.Turns.Count == 0 ? DetailTab.Notes : DetailTab.Transcript;

        if (previousId is { } prev && _rowHandles.TryGetValue(prev, out var prevHandle))
            UpdateRowVisual(prevHandle, selected: false, hovered: _hoveredRows.Contains(prev), animate: true);
        if (item is not null && _rowHandles.TryGetValue(item.Id, out var nextHandle))
        {
            UpdateRowVisual(nextHandle, selected: true, hovered: _hoveredRows.Contains(item.Id), animate: true);
            nextHandle.RowButton.StartBringIntoView();
        }
        if (wasShowingDeleted) RebuildTrashEntry();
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
        var content = new Grid { BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(0, 1, 0, 0) };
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
        if (_animateNextTabSwitch)
        {
            _animateNextTabSwitch = false;
            if (!AnimationHelper.ReducedMotion)
                AnimationHelper.Reveal(content, TimeSpan.FromMilliseconds(110), rise: 2, startOpacity: 0.7f);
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
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var pillRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        pillRow.Children.Add(new AppIcon { Glyph = kind.Glyph, FontSize = 11, Foreground = new SolidColorBrush(kind.Tint), VerticalAlignment = VerticalAlignment.Center });
        var pillText = Label(kind.Label, 11, bold: true, wrap: false); pillText.Foreground = new SolidColorBrush(kind.Tint); pillRow.Children.Add(pillText);
        top.Children.Add(new Border { Child = pillRow, Padding = new Thickness(8, 3, 8, 3), CornerRadius = new CornerRadius(11), VerticalAlignment = VerticalAlignment.Center, Background = new SolidColorBrush(Color.FromArgb(31, kind.Tint.R, kind.Tint.G, kind.Tint.B)) });
        var date = Label(item.Date.ToString("ddd, MMM d 'at' h:mm tt"), 12, "TextSecondary", wrap: false);
        date.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(date, 1); top.Children.Add(date);

        // Two ways back into a meeting: Resume continues this one (its transcript comes back); Start
        // Again opens a new one with the same kind and company and these notes as context.
        var back = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var meetingRunning = CalendarService.Shared.IsMeetingActive;
        var resume = NotesUi.PillButton("Resume", "ph:play");
        resume.IsEnabled = !meetingRunning;
        ToolTipService.SetToolTip(resume, meetingRunning ? "A meeting is already running" : "Continue this meeting: its transcript comes back");
        resume.Click += (_, _) => MeetingResumeStarter.Start(item.Session);
        _resumeButton = resume;
        back.Children.Add(resume);
        var again = NotesUi.PillButton("Start Again", "ph:arrow-counter-clockwise");
        again.IsEnabled = !meetingRunning;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(again, MeetingResume.StartAgainTitle(item.Session.Company));
        ToolTipService.SetToolTip(again, meetingRunning ? "A meeting is already running" : $"{MeetingResume.StartAgainTitle(item.Session.Company)}: a new meeting with these notes as context");
        again.Click += (_, _) => MeetingResumeStarter.StartAgain(item.Session);
        _againButton = again;
        back.Children.Add(again);
        Grid.SetColumn(back, 2); top.Children.Add(back);
        header.Children.Add(top);

        var title = Label(item.DisplayTitle, 21, bold: true); title.MaxLines = 2; title.IsTextSelectionEnabled = true;
        header.Children.Add(title);

        var meta = new FlowLayoutPanel { HorizontalSpacing = 14, VerticalSpacing = 4, Alignment = FlowAlignment.Left };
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

        // The facts on the left, the quiet actions (copy, export, delete) as bare icons on the right:
        // they are used rarely and should not compete with Resume.
        Button IconButton(string glyph, string name, string tooltip)
        {
            var button = new Button
            {
                Content = new AppIcon { Glyph = glyph, FontSize = 13, Foreground = _ink("TextSecondary") },
                Width = 28, Height = 28, Padding = new Thickness(0), CornerRadius = new CornerRadius(14),
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0),
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
            ToolTipService.SetToolTip(button, tooltip);
            return button;
        }
        var icons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        var copy = IconButton("ph:copy", "Copy", "Copy notes or transcript");
        DispatcherTimer? copyReset = null;
        void ShowCopied(string what)
        {
            copy.Content = new AppIcon { Glyph = "ph:check", FontSize = 13, Foreground = new SolidColorBrush(NotesUi.Success) };
            ToolTipService.SetToolTip(copy, $"{what} copied");
            copyReset?.Stop();
            copyReset = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.8) };
            copyReset.Tick += (_, _) =>
            {
                copyReset.Stop();
                copy.Content = new AppIcon { Glyph = "ph:copy", FontSize = 13, Foreground = _ink("TextSecondary") };
                ToolTipService.SetToolTip(copy, "Copy notes or transcript");
            };
            copyReset.Start();
        }
        var copyMenu = new MenuFlyout();
        var copyNotes = new MenuFlyoutItem { Text = "Copy Notes", IsEnabled = item.HasNotes };
        copyNotes.Click += (_, _) => { CopyText(item.Session.Report?.Recap?.PlainText); ShowCopied("Notes"); };
        var copyTranscript = new MenuFlyoutItem { Text = "Copy Transcript", IsEnabled = item.Session.Turns.Count > 0 };
        copyTranscript.Click += (_, _) => { CopyText(TranscriptText(item)); ShowCopied("Transcript"); };
        copyMenu.Items.Add(copyNotes); copyMenu.Items.Add(copyTranscript);
        copy.Flyout = copyMenu;
        icons.Children.Add(copy);
        if (item.Report is { } report)
        {
            var export = IconButton("ph:export", "Export insights as PDF", "Export insights as PDF");
            export.Click += async (_, _) => await ExportPdf(report);
            icons.Children.Add(export);
        }
        var delete = IconButton("ph:trash", "Delete meeting", "Delete meeting (undo stays available for 30 days)");
        delete.Click += (_, _) => Delete(item);
        icons.Children.Add(delete);

        var facts = new Grid { ColumnSpacing = 12 };
        facts.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        facts.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        meta.VerticalAlignment = VerticalAlignment.Center;
        facts.Children.Add(meta);
        Grid.SetColumn(icons, 1); facts.Children.Add(icons);
        header.Children.Add(facts);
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
            row.Children.Add(new AppIcon
            {
                Glyph = tab switch { DetailTab.Notes => "ph:file-text", DetailTab.Transcript => "ph:chat-text", _ => "ph:chart-bar" },
                FontSize = 12,
                Foreground = _ink(selected ? "TextPrimary" : "TextSecondary"),
                VerticalAlignment = VerticalAlignment.Center,
            });
            row.Children.Add(Label(tab.ToString(), 13, selected ? "TextPrimary" : "TextSecondary", bold: true, wrap: false));
            if (tab == DetailTab.Notes && item.HasNotes)
                row.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 5, Height = 5, Fill = _ink("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
            var underline = new Border { Height = 2, CornerRadius = new CornerRadius(1), Background = _ink("AccentOrange"), Opacity = selected ? 1 : 0 };
            if (selected && _animateNextTabSwitch && !AnimationHelper.ReducedMotion)
                AnimationHelper.AnimateOpacity(underline, 1f, 160);
            var stack = new StackPanel { Spacing = 7 };
            stack.Children.Add(row);
            stack.Children.Add(underline);
            var button = new Button
            {
                Content = stack,
                Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
                BorderThickness = new Thickness(0),
                Padding = new Thickness(0, 4, 0, 0),
                UseSystemFocusVisuals = true,
                Template = PlainButtonTemplate(),
            };
            Capsule.SetIsOn(button, false);
            ButtonMotion.SetIsOn(button, false);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, selected ? $"{tab}, selected" : tab.ToString());
            button.Click += (_, _) => { if (_tab == tab) return; _tab = tab; _animateNextTabSwitch = true; RenderDetail(); };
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

    private UIElement TranscriptContent(SessionHistoryItem item)
    {
        if (item.Session.Turns.Count == 0)
            return EmptyState("ph:chat-text", "No transcript captured", "This meeting has no saved speech.");

        var layout = new Grid();
        layout.RowDefinitions.Add(new() { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });

        var toolbar = new Grid { ColumnSpacing = 12, Padding = new Thickness(24, 8, 24, 8), BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(0, 0, 0, 1) };
        toolbar.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        toolbar.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var find = new TextBox { PlaceholderText = "Find in transcript", FontSize = 12, MaxWidth = 260, HorizontalAlignment = HorizontalAlignment.Left, CornerRadius = new CornerRadius(8) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(find, "Find in transcript");
        toolbar.Children.Add(find);
        var aiToggle = new ToggleSwitch { Header = null, OnContent = "Show AI answers", OffContent = "Show AI answers", IsOn = AppPreferences.Shared.ShowAiAnswersInHistory, MinWidth = 0 };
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
            var showAi = AppPreferences.Shared.ShowAiAnswersInHistory;
            var turns = all.Where(turn => (showAi || turn.Speaker is not ("ai" or "assistant"))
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
        aiToggle.Toggled += (_, _) => { AppPreferences.Shared.ShowAiAnswersInHistory = aiToggle.IsOn; Render(); };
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
                var rename = new Button { Content = new AppIcon { Glyph = "pencil", FontSize = 10, Foreground = _ink("TextMuted") }, Padding = new Thickness(3), MinHeight = 0, MinWidth = 0, Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), BorderThickness = new Thickness(0) };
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
        var dialog = new ContentDialog { XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = "Speaker label", Content = form, PrimaryButtonText = "Save label", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary || account != SupabaseService.Shared.CurrentUser?.Id) return;
        _suppressStoreRefresh = true;
        bool savedOk;
        try { savedOk = SessionStore.Shared.NameSpeaker(item.Session.Id, turn.Id, name.Text, all.IsChecked == true); }
        finally { _suppressStoreRefresh = false; }
        if (!savedOk) return;
        var trimmed = name.Text.Trim();
        var updatedName = trimmed.Length == 0 ? null : trimmed;
        foreach (var saved in item.Session.Turns.Where(t => t.Id == turn.Id || (all.IsChecked == true && turn.SpeakerIdentityId != null && t.SpeakerIdentityId == turn.SpeakerIdentityId)))
            saved.SpeakerName = updatedName;
        item.InvalidateReport();
        RenderDetail();
    }

    // ── Actions ───────────────────────────────────────────────

    /// <summary>
    /// Deleting is instant and undoable: the meeting goes to Recently Deleted for 30
    /// days, so it no longer needs an "are you sure?" first (macOS parity).
    /// </summary>
    private void Delete(SessionHistoryItem item)
    {
        var visible = HistoryFormat.Group(VisibleItems(), DateTime.Now).SelectMany(group => group.Items).ToList();
        int index = visible.FindIndex(candidate => candidate.Id == item.Id);
        _suppressStoreRefresh = true;
        try { SessionStore.Shared.MoveToRecentlyDeleted(item.Session.Id); }
        finally { _suppressStoreRefresh = false; }
        _items.RemoveAll(candidate => candidate.Id == item.Id);
        _deleted = SessionStore.Shared.LoadRecentlyDeleted();
        ShowUndo(item);
        if (_selected?.Id != item.Id) { RebuildList(); return; }
        // Land on the neighbour, not back at the top of the list.
        var remaining = visible.Where(candidate => candidate.Id != item.Id).ToList();
        _selected = null;
        Select(remaining.Count == 0 ? null : remaining[Math.Min(Math.Max(index, 0), remaining.Count - 1)]);
    }

    // ── Recently Deleted ──────────────────────────────────────

    private void ShowUndo(SessionHistoryItem item)
    {
        _undoableId = item.Id;
        var grid = new Grid { ColumnSpacing = 8 };
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.Children.Add(new AppIcon { Glyph = "ph:trash", FontSize = 12, Foreground = _ink("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
        var text = new StackPanel { Spacing = 1 };
        text.Children.Add(Label("Meeting deleted", 12, bold: true, wrap: false));
        text.Children.Add(Label(item.DisplayTitle, 11, "TextSecondary", wrap: false));
        Grid.SetColumn(text, 1); grid.Children.Add(text);
        var undo = new Button { Content = "Undo", CornerRadius = new CornerRadius(14), Padding = new Thickness(12, 4, 12, 4), MinHeight = 0, VerticalAlignment = VerticalAlignment.Center };
        undo.KeyboardAccelerators.Add(new KeyboardAccelerator { Key = VirtualKey.Z, Modifiers = VirtualKeyModifiers.Control });
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(undo, "Undo delete");
        undo.Click += (_, _) => Restore(item.Id);
        Grid.SetColumn(undo, 2); grid.Children.Add(undo);
        _undoBar.Child = grid;
        _undoBar.Padding = new Thickness(12, 9, 12, 9);
        _undoBar.CornerRadius = new CornerRadius(11);
        _undoBar.Background = _ink("CardBg");
        _undoBar.BorderBrush = _ink("CardBorder");
        _undoBar.BorderThickness = new Thickness(1);
        _undoBar.Visibility = Visibility.Visible;
        if (!AnimationHelper.ReducedMotion)
            AnimationHelper.Reveal(_undoBar, TimeSpan.FromMilliseconds(180), rise: 6, startOpacity: 0.2f);
        _undoTimer.Stop();
        _undoTimer.Start();
    }

    private void HideUndo()
    {
        _undoTimer.Stop();
        _undoableId = null;
        _undoBar.Visibility = Visibility.Collapsed;
    }

    private void Restore(Guid id)
    {
        if (_undoableId == id) HideUndo();
        _suppressStoreRefresh = true;
        bool restored;
        try { restored = SessionStore.Shared.RestoreDeleted(id); }
        finally { _suppressStoreRefresh = false; }
        if (!restored) return;
        _showsDeleted = false;
        _scope = Scope.All;
        _items.Clear();
        _items.AddRange(SessionStore.Shared.LoadAll().Select(session => new SessionHistoryItem(session)).OrderByDescending(item => item.Date));
        _deleted = SessionStore.Shared.LoadRecentlyDeleted();
        Select(_items.FirstOrDefault(item => item.Id == id));
    }

    /// <summary>"Recently Deleted · 3" at the foot of the list, like the folder of the same name in Notes and Photos.</summary>
    private void RebuildTrashEntry()
    {
        _trashEntry.Children.Clear();
        _trashEntry.Visibility = _deleted.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (_deleted.Count == 0) return;
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(30) });
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.Children.Add(new AppIcon { Glyph = "ph:trash", FontSize = 13, Foreground = _ink(_showsDeleted ? "AccentOrange" : "TextSecondary"), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        var title = Label("Recently Deleted", 13, bold: true, wrap: false); Grid.SetColumn(title, 1); grid.Children.Add(title);
        var count = Label(_deleted.Count.ToString(), 11, "TextSecondary", bold: true, wrap: false); Grid.SetColumn(count, 2); grid.Children.Add(count);
        var entry = new Button
        {
            Content = grid, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(10, 8, 10, 8), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(0),
            Margin = new Thickness(8), Background = new SolidColorBrush(_showsDeleted ? Color.FromArgb(31, 255, 85, 0) : Microsoft.UI.Colors.Transparent),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(entry, $"Recently Deleted, {_deleted.Count} meeting{(_deleted.Count == 1 ? "" : "s")}");
        entry.Click += (_, _) => { _showsDeleted = true; _selected = null; RebuildList(); RenderDeleted(); };
        _trashEntry.Children.Add(new Border { Height = 0.5, VerticalAlignment = VerticalAlignment.Top, Background = _ink("CardBorder") });
        _trashEntry.Children.Add(entry);
    }

    private void RenderDeleted()
    {
        _renderVersion++;
        _detail.Children.Clear();
        _header = null;
        var layout = new Grid();
        layout.RowDefinitions.Add(new() { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });

        var header = new Grid { ColumnSpacing = 12, Padding = new Thickness(28, 24, 28, 16), BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(0, 0, 0, 1) };
        header.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var heading = new StackPanel { Spacing = 4 };
        var title = Label("Recently Deleted", 21, bold: true);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetHeadingLevel(title, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level1);
        heading.Children.Add(title);
        heading.Children.Add(Label($"Meetings stay here for {SessionStore.RecentlyDeletedDays} days, then they’re erased from this PC.", 12, "TextSecondary"));
        header.Children.Add(heading);
        var eraseAll = NotesUi.PillButton("Erase All…", "ph:trash");
        eraseAll.Padding = new Thickness(12, 5, 12, 5);
        eraseAll.VerticalAlignment = VerticalAlignment.Top;
        ToolTipService.SetToolTip(eraseAll, "Permanently erase all deleted meetings");
        eraseAll.Click += async (_, _) =>
        {
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = "Erase all deleted meetings?",
                Content = new TextBlock { Text = "Their transcripts, notes and insights are removed from this PC. This can’t be undone.", TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = $"Erase {_deleted.Count} Meeting{(_deleted.Count == 1 ? "" : "s")}", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Close,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            _suppressStoreRefresh = true;
            try { SessionStore.Shared.EmptyRecentlyDeleted(); }
            finally { _suppressStoreRefresh = false; }
            Refresh();
        };
        Grid.SetColumn(eraseAll, 1); header.Children.Add(eraseAll);
        layout.Children.Add(header);

        var rows = new StackPanel { Spacing = 2, Padding = new Thickness(18, 12, 18, 12) };
        foreach (var entry in _deleted) rows.Children.Add(DeletedRow(entry));
        var scroll = new ScrollViewer { Content = rows, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetRow(scroll, 1); layout.Children.Add(scroll);
        _detail.Children.Add(layout);
    }

    private Grid DeletedRow(DeletedMeeting entry)
    {
        var item = new SessionHistoryItem(entry.Session);
        var kind = item.Kind;
        var row = new Grid { ColumnSpacing = 12, Padding = new Thickness(10, 9, 10, 9) };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.Children.Add(new Border
        {
            Width = 30, Height = 30, CornerRadius = new CornerRadius(8),
            Background = new SolidColorBrush(Color.FromArgb(26, kind.Tint.R, kind.Tint.G, kind.Tint.B)),
            Child = new AppIcon { Glyph = kind.Glyph, FontSize = 13, Foreground = new SolidColorBrush(Color.FromArgb(180, kind.Tint.R, kind.Tint.G, kind.Tint.B)), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        });
        var days = entry.DaysLeft(DateTime.UtcNow);
        var text = new StackPanel { Spacing = 3 };
        text.Children.Add(Label(item.DisplayTitle, 13, bold: true, wrap: false));
        var meta = Label($"{item.Date:MMM d, h:mm tt} · {(days == 0 ? "erased today" : $"{days} day{(days == 1 ? "" : "s")} left")}", 11, "TextSecondary", wrap: false);
        if (days <= 3) meta.Foreground = new SolidColorBrush(NotesUi.Warning);
        text.Children.Add(meta);
        Grid.SetColumn(text, 1); row.Children.Add(text);
        var restore = NotesUi.PillButton("Restore", "ph:arrow-counter-clockwise");
        restore.Padding = new Thickness(11, 4, 11, 4);
        restore.MinHeight = 0;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(restore, $"Restore {item.DisplayTitle}");
        ToolTipService.SetToolTip(restore, "Restore meeting");
        restore.Click += (_, _) => Restore(item.Id);

        var more = new Button
        {
            Content = new AppIcon { Glyph = "dots-three", FontSize = 13, Foreground = _ink("TextSecondary") },
            Width = 28, Height = 28, Padding = new Thickness(0), MinHeight = 0, MinWidth = 0,
            CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(more, $"More options for {item.DisplayTitle}");
        var moreMenu = new MenuFlyout();
        var erase = new MenuFlyoutItem { Text = "Erase Now…" };
        erase.Click += async (_, _) =>
        {
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = "Erase this meeting now?",
                Content = new TextBlock { Text = $"“{item.DisplayTitle}” is removed from this PC. This can’t be undone.", TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = "Erase Meeting", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Close,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            _suppressStoreRefresh = true;
            try { SessionStore.Shared.EraseDeleted(item.Id); }
            finally { _suppressStoreRefresh = false; }
            Refresh();
        };
        moreMenu.Items.Add(erase);
        more.Flyout = moreMenu;

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        actions.Children.Add(restore);
        actions.Children.Add(more);
        Grid.SetColumn(actions, 2); row.Children.Add(actions);
        return row;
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
            picker.SuggestedFileName = ReportPdfBuilder.SuggestedFileName(report);
            StorageFile? file = await picker.PickSaveFileAsync();
            if (file is null) return;
            await FileIO.WriteBytesAsync(file, ReportPdfBuilder.Build(report));
        }
        catch (Exception ex)
        {
            AppLogger.App.Error("PDF export failed", ex);
            await new ContentDialog
            {
                XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = "PDF not exported",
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

    private static ControlTemplate PlainButtonTemplate() =>
        (ControlTemplate)Microsoft.UI.Xaml.Markup.XamlReader.Load(
            "<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' TargetType='Button'>" +
            "<ContentPresenter Content='{TemplateBinding Content}' ContentTemplate='{TemplateBinding ContentTemplate}' " +
            "Padding='{TemplateBinding Padding}' HorizontalContentAlignment='{TemplateBinding HorizontalContentAlignment}' " +
            "VerticalContentAlignment='{TemplateBinding VerticalContentAlignment}'/>" +
            "</ControlTemplate>");
}
