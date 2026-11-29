using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using MeetingFlow.WinUI.Services;
using Color = Windows.UI.Color;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Today's remaining meetings, across the top of Meetings, above the list and the open meeting.
/// Each card starts a meeting with its type, company and agenda already set. macOS parity:
/// <c>TodayMeetingsStrip</c>, <c>MeetingCard</c>, <c>CalendarSourcesSheet</c>.
/// </summary>
/// <remarks>
/// The strip is rebuilt only when what it shows changes. A refresh that finds the same meetings
/// touches nothing but the "Updated" caption and the refresh arrow, so pressing refresh never
/// blinks the cards. A half-minute tick re-reads the clock, so "In 4 min" stays true.
/// </remarks>
public sealed class TodayMeetingsStrip : UserControl
{
    private const double CardWidth = 244;
    private const double CardHeight = 156;

    private readonly Func<string, SolidColorBrush> _ink;
    private readonly CalendarService _calendar = CalendarService.Shared;
    private readonly CloudCalendarService _cloud = CloudCalendarService.Shared;
    private readonly StackPanel _banners = new();
    private readonly Border _padding = new() { Padding = new Thickness(16, 14, 16, 14) };
    private readonly StackPanel _root = new() { Spacing = 12 };
    private readonly TextBlock _caption = new() { FontSize = 11, FontWeight = FontWeights.Medium, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _date = new() { FontSize = 12, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 1, 0, 0) };
    private readonly StackPanel _body = new() { Spacing = 12 };
    private readonly Border _bodyHost = new();
    private readonly Button _refresh = new();
    private readonly CompositeTransform _spin = new();
    private readonly Grid _header = new();
    private readonly AppIcon _arrow = new() { Glyph = "ph:arrow-clockwise", FontSize = 13 };
    private readonly Grid _sweepTrack = new() { Height = 2, VerticalAlignment = VerticalAlignment.Top, IsHitTestVisible = false, Opacity = 0 };
    private readonly TranslateTransform _beamShift = new();
    private readonly Storyboard _sweepBoard = new();
    private readonly TextBlock _count = new() { FontSize = 11, FontWeight = FontWeights.SemiBold };
    private readonly Border _countChip = new();
    private readonly Border _surface = new() { BorderThickness = new Thickness(0, 0, 0, 1) };
    private readonly Storyboard _skeletonPulse = new();
    private DispatcherQueue? _dispatcher;
    private DispatcherQueueTimer? _tick;
    private string _renderedSignature = string.Empty;
    private bool _isTurning;
    private bool _hasRendered;

    public TodayMeetingsStrip(Func<string, SolidColorBrush> ink)
    {
        _ink = ink;
        BuildHeader();
        _caption.Foreground = _ink("TextSecondary");
        _date.Foreground = _ink("TextSecondary");
        _bodyHost.Child = _body;
        _bodyHost.RenderTransform = new TranslateTransform();
        _root.Children.Add(_header);
        _root.Children.Add(_bodyHost);
        _padding.Child = _root;

        var column = new StackPanel();
        column.Children.Add(_banners);
        column.Children.Add(_padding);
        BuildSweep();
        var shell = new Grid();
        shell.Children.Add(column);
        shell.Children.Add(_sweepTrack);
        // The strip sits a step above the page, with a hairline under it (macOS settingsSurface@0.5 + Divider).
        _surface.Background = _ink("CardBg");
        _surface.BorderBrush = _ink("CardBorder");
        _surface.Child = shell;
        Content = _surface;
        Loaded += OnLoaded;
        Unloaded += (_, _) =>
        {
            _calendar.Changed -= OnChanged; _cloud.Changed -= OnChanged; CalendarMeetingTypeResolver.Shared.Changed -= OnChanged;
            _tick?.Stop(); _skeletonPulse.Stop();
        };
        // Brushes derived from the ink (borders, chips) are copies; redraw so they follow a theme change.
        ActualThemeChanged += (_, _) => { _renderedSignature = string.Empty; Render(); };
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

    /// <summary>The ink with a different strength, for hairlines and chips that must stay quiet.</summary>
    private SolidColorBrush Faded(string ink, double opacity)
    {
        var color = _ink(ink).Color;
        return new SolidColorBrush(Color.FromArgb((byte)Math.Round(255 * opacity), color.R, color.G, color.B));
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        _dispatcher = DispatcherQueue;
        _calendar.Changed += OnChanged;
        _cloud.Changed += OnChanged;
        CalendarMeetingTypeResolver.Shared.Changed += OnChanged;
        _calendar.Start();
        // Coming back to Meetings reads again if the list is stale (macOS refreshes when the app becomes active).
        if (_calendar.LastUpdated is { } updated && DateTimeOffset.Now - updated > TimeSpan.FromSeconds(60))
            _ = _calendar.RefreshNowAsync();
        _tick ??= DispatcherQueue.CreateTimer();
        _tick.Interval = TimeSpan.FromSeconds(30);
        _tick.IsRepeating = true;
        _tick.Tick -= OnTick;
        _tick.Tick += OnTick;
        _tick.Start();
        Render();
    }

    private void OnTick(DispatcherQueueTimer sender, object args) => Render();

    private void OnChanged() => _dispatcher?.TryEnqueue(Render);

    // ── Header ────────────────────────────────────────────────

    private void BuildHeader()
    {
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });                       // Today
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });                       // date
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });                       // N left
        _header.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });                       // caption
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });                       // refresh
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });                       // options

        var title = Label("Today", 15, bold: true, wrap: false);
        title.FontWeight = FontWeights.Bold;
        AutomationProperties.SetHeadingLevel(title, AutomationHeadingLevel.Level2);
        title.VerticalAlignment = VerticalAlignment.Center;
        _header.Children.Add(title);

        Grid.SetColumn(_date, 1);
        _header.Children.Add(_date);

        _count.Foreground = _ink("TextSecondary");
        _countChip.Child = _count;
        _countChip.CornerRadius = new CornerRadius(10);
        _countChip.Padding = new Thickness(7, 2, 7, 2);
        _countChip.Margin = new Thickness(8, 1, 0, 0);
        _countChip.VerticalAlignment = VerticalAlignment.Center;
        _countChip.Visibility = Visibility.Collapsed;
        Grid.SetColumn(_countChip, 2);
        _header.Children.Add(_countChip);

        Grid.SetColumn(_caption, 4);
        _caption.Margin = new Thickness(0, 0, 8, 0);
        _header.Children.Add(_caption);

        // The arrow stays put and turns; it is never swapped for a spinner, which blinked.
        _arrow.Foreground = _ink("TextSecondary");
        _arrow.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        _arrow.RenderTransform = _spin;
        _refresh.Content = _arrow;
        StyleRoundButton(_refresh);
        ToolTipService.SetToolTip(_refresh, "Refresh meetings");
        AutomationProperties.SetName(_refresh, "Refresh meetings");
        _refresh.Click += (_, _) => RefreshPressed();
        Grid.SetColumn(_refresh, 5);
        _header.Children.Add(_refresh);

        var more = new Button { Content = new AppIcon { Glyph = "", FontSize = 12, Foreground = _ink("TextSecondary") } };
        StyleRoundButton(more);
        more.Margin = new Thickness(6, 0, 0, 0);
        ToolTipService.SetToolTip(more, "Calendar options");
        AutomationProperties.SetName(more, "Calendar options");
        more.Click += (_, _) => ShowMenu(more);
        Grid.SetColumn(more, 6);
        _header.Children.Add(more);
    }

    private void StyleRoundButton(Button button)
    {
        button.Width = 26;
        button.Height = 26;
        button.MinWidth = 0;
        button.MinHeight = 0;
        button.Padding = new Thickness(0);
        button.CornerRadius = new CornerRadius(13);
        button.Background = _ink("CardBg");
        button.BorderThickness = new Thickness(0);
        button.VerticalAlignment = VerticalAlignment.Center;
    }

    private void ShowMenu(FrameworkElement anchor)
    {
        var menu = new MenuFlyout();
        var refresh = new MenuFlyoutItem { Text = "Refresh now" };
        refresh.Click += (_, _) => RefreshPressed();
        menu.Items.Add(refresh);

        var manage = new MenuFlyoutItem { Text = "Manage calendars…" };
        manage.Click += async (_, _) => await ShowManageCalendarsAsync();
        menu.Items.Add(manage);

        var remind = new ToggleMenuFlyoutItem { Text = "Remind me 5 min before", IsChecked = AppPreferences.Shared.CalendarRemindersEnabled };
        remind.Click += (_, _) =>
        {
            AppPreferences.Shared.CalendarRemindersEnabled = remind.IsChecked;
            CalendarReminderCenter.Shared.Update();
        };
        menu.Items.Add(remind);

        if (CalendarSmartPrep.IsUnlocked())
        {
            var ai = new ToggleMenuFlyoutItem { Text = "Use AI for unclear meetings", IsChecked = AppPreferences.Shared.CalendarAIMeetingType };
            // Turning it on says first what is sent; turning it off is immediate.
            ai.Click += async (_, _) => await SetAIMeetingTypeAsync(ai.IsChecked);
            menu.Items.Add(ai);
        }

        menu.Items.Add(new MenuFlyoutSeparator());
        var hide = new MenuFlyoutItem { Text = "Stop showing today's meetings" };
        hide.Click += (_, _) => _calendar.SetEnabled(false);
        menu.Items.Add(hide);
        menu.ShowAt(anchor);
    }

    private async System.Threading.Tasks.Task SetAIMeetingTypeAsync(bool wantsOn)
    {
        if (!wantsOn)
        {
            AppPreferences.Shared.CalendarAIMeetingType = false;
            CalendarMeetingTypeResolver.Shared.Reset();
            return;
        }
        var dialog = new ContentDialog
        {
            Title = "Use AI for unclear meetings?",
            Content = new TextBlock
            {
                TextWrapping = TextWrapping.Wrap,
                Text = "Most meetings are recognised on this PC from their title and who is invited. For one that isn't clear, such as \"Chat with Sam\" or a title in another language, Meeting Flow can ask its AI service what kind of meeting it is.\n\n" +
                       "Sent: the title, the length, and the company domains of the other people invited.\n" +
                       "Never sent: names, email addresses, notes, locations or meeting links.\n" +
                       "Each request uses a small amount of credits. Paid plans only.",
            },
            PrimaryButtonText = "Turn on",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        AppPreferences.Shared.CalendarAIMeetingType = true;
        await CalendarMeetingTypeResolver.Shared.ResolveAsync(_calendar.Today.Concat(_calendar.Tomorrow).ToList());
    }

    private void RefreshPressed()
    {
        if (_calendar.IsRefreshing) return;
        // Turn at once: a refresh that returns in 100 ms still gets one whole turn.
        StartTurning();
        _ = _calendar.RefreshNowAsync(reloadConnections: true);
    }

    // ── Manage calendars (macOS CalendarSourcesSheet) ─────────

    /// <summary>Which accounts feed Today: connect, reconnect or disconnect Google and Outlook.</summary>
    private async System.Threading.Tasks.Task ShowManageCalendarsAsync()
    {
        var content = new StackPanel { Spacing = 16, MinWidth = 420, MaxWidth = 460 };
        content.Children.Add(Label("Meeting Flow only reads your events. It never changes, shares or stores them, and you can disconnect any time.", 12, "TextSecondary"));

        var header = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        header.Children.Add(new AppIcon { Glyph = "ph:user-circle", FontSize = 14, Foreground = _ink("TextSecondary") });
        var accountsTitle = Label("Accounts", 15, wrap: false);
        accountsTitle.FontWeight = FontWeights.Bold;
        header.Children.Add(accountsTitle);
        content.Children.Add(header);

        var accounts = new StackPanel { Spacing = 12 };
        var card = new Border
        {
            Background = _ink("CardBg"), BorderBrush = _ink("CardBorder"), BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12), Padding = new Thickness(16), Child = accounts,
        };
        content.Children.Add(card);
        var errorLine = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Visibility = Visibility.Collapsed };
        var errorText = Label(string.Empty, 12, "AccentRed");
        errorLine.Children.Add(new AppIcon { Glyph = "ph:warning", FontSize = 12, Foreground = _ink("AccentRed"), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 1, 0, 0) });
        errorLine.Children.Add(errorText);
        content.Children.Add(errorLine);

        void Rebuild()
        {
            accounts.Children.Clear();
            if (_cloud.Connections.Count == 0)
                accounts.Children.Add(Label("No accounts connected.", 12, "TextSecondary"));
            foreach (var connection in _cloud.Connections) accounts.Children.Add(ConnectionRow(connection));

            var addable = new[] { CalendarSource.Google, CalendarSource.Microsoft }.Where(_cloud.Offers).ToList();
            if (addable.Count > 0)
            {
                accounts.Children.Add(new Border { Height = 1, Background = _ink("Divider"), Margin = new Thickness(0, 2, 0, 2) });
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                foreach (var source in addable)
                {
                    var label = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
                    label.Children.Add(CalendarVisuals.SourceLogo(source, 14));
                    label.Children.Add(Label($"Add {CalendarSourceText.Label(source)}", 12, wrap: false));
                    var add = new Button { Content = label, Padding = new Thickness(12, 5, 12, 5), CornerRadius = new CornerRadius(14), IsEnabled = !_cloud.IsBusy };
                    AutomationProperties.SetName(add, $"Add {CalendarSourceText.Label(source)}");
                    var captured = source;
                    add.Click += async (_, _) => await _cloud.ConnectAsync(captured);
                    row.Children.Add(add);
                }
                accounts.Children.Add(row);
            }
            var message = _cloud.LastError;
            errorText.Text = message ?? string.Empty;
            errorLine.Visibility = message is null ? Visibility.Collapsed : Visibility.Visible;
        }

        void OnCloudChanged() => DispatcherQueue.TryEnqueue(Rebuild);
        Rebuild();
        _cloud.Changed += OnCloudChanged;
        _ = _cloud.RefreshConnectionsAsync();

        var dialog = new ContentDialog
        {
            Content = content,
            PrimaryButtonText = "Done",
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
        };
        // A dialog has no window chrome, so the title row carries the close control (Esc closes too).
        var close = new Button
        {
            Content = new AppIcon { FontFamily = new FontFamily("Segoe Fluent Icons"), Glyph = "\uE711", FontSize = 11, Foreground = _ink("TextSecondary") },
            Width = 28, Height = 28, Padding = new Thickness(0), CornerRadius = new CornerRadius(14),
            Background = Faded("TextPrimary", 0.06), BorderThickness = new Thickness(0), VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetName(close, "Close");
        ToolTipService.SetToolTip(close, "Close");
        close.Click += (_, _) => dialog.Hide();
        var titleRow = new Grid();
        titleRow.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        titleRow.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var title = Label("Calendars", 20, bold: true);
        titleRow.Children.Add(title);
        Grid.SetColumn(close, 1);
        titleRow.Children.Add(close);
        dialog.Title = titleRow;
        try { await dialog.ShowAsync(); }
        finally
        {
            _cloud.Changed -= OnCloudChanged;
            _cloud.ClearError();
        }
    }

    private FrameworkElement ConnectionRow(CloudCalendarConnection connection)
    {
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var logo = CalendarVisuals.SourceLogo(connection.Source, 20);
        logo.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(logo);

        var text = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Label(connection.AccountEmail, 13, bold: true, wrap: false));
        text.Children.Add(Label(connection.NeedsReconnect ? "Needs to be reconnected" : CalendarSourceText.Label(connection.Source), 11,
            connection.NeedsReconnect ? "AccentOrange" : "TextSecondary", wrap: false));
        Grid.SetColumn(text, 1);
        row.Children.Add(text);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };
        if (connection.NeedsReconnect)
        {
            var reconnect = new Button { Content = Label("Reconnect", 12, wrap: false), Padding = new Thickness(12, 5, 12, 5), CornerRadius = new CornerRadius(14), IsEnabled = !_cloud.IsBusy };
            reconnect.Click += async (_, _) => await _cloud.ConnectAsync(connection.Source);
            buttons.Children.Add(reconnect);
        }
        var disconnect = new Button { Content = Label("Disconnect", 12, "AccentRed", wrap: false), Padding = new Thickness(12, 5, 12, 5), CornerRadius = new CornerRadius(14), IsEnabled = !_cloud.IsBusy };
        AutomationProperties.SetName(disconnect, $"Disconnect {connection.AccountEmail}");
        disconnect.Click += async (_, _) => await _cloud.DisconnectAsync(connection);
        buttons.Children.Add(disconnect);
        Grid.SetColumn(buttons, 2);
        row.Children.Add(buttons);
        return row;
    }

    // ── Rotation ──────────────────────────────────────────────

    private static bool AnimationsEnabled() => new Windows.UI.ViewManagement.UISettings().AnimationsEnabled;

    /// <summary>One eased full circle per beat while refreshing, always finishing the turn it is in.</summary>
    private void StartTurning()
    {
        if (_isTurning) return;
        _isTurning = true;
        StartSweep();
        if (!AnimationsEnabled())
        {
            _refresh.Opacity = 0.5;
            return;
        }
        RunTurn();
    }

    private void RunTurn()
    {
        var animation = new DoubleAnimation
        {
            From = 0, To = 360, Duration = new Duration(TimeSpan.FromMilliseconds(700)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut },
        };
        Storyboard.SetTarget(animation, _spin);
        Storyboard.SetTargetProperty(animation, "Rotation");
        var board = new Storyboard();
        board.Children.Add(animation);
        board.Completed += (_, _) =>
        {
            _spin.Rotation = 0;
            if (_calendar.IsRefreshing) { RunTurn(); return; }
            _isTurning = false;
            FinishRefreshVisuals();
        };
        board.Begin();
    }

    private void StopTurningWithoutAnimation()
    {
        if (_isTurning && !AnimationsEnabled() && !_calendar.IsRefreshing)
        {
            _refresh.Opacity = 1;
            _isTurning = false;
            FinishRefreshVisuals();
        }
    }

    /// <summary>The arrow answers "done" with a check for a moment; the sweep line fades away.</summary>
    private void FinishRefreshVisuals()
    {
        StopSweep();
        if (_calendar.LastRefreshFailed) return;
        SwapGlyph("ph:check", "AccentGreen");
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(900);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => SwapGlyph("ph:arrow-clockwise", "TextSecondary");
        timer.Start();
    }

    /// <summary>A quick crossfade, so the glyph never pops.</summary>
    private void SwapGlyph(string glyph, string ink)
    {
        if (!AnimationsEnabled()) { _arrow.Glyph = glyph; _arrow.Foreground = _ink(ink); return; }
        var fadeOut = new DoubleAnimation { To = 0, Duration = new Duration(TimeSpan.FromMilliseconds(90)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
        Storyboard.SetTarget(fadeOut, _arrow);
        Storyboard.SetTargetProperty(fadeOut, "Opacity");
        var outBoard = new Storyboard();
        outBoard.Children.Add(fadeOut);
        outBoard.Completed += (_, _) =>
        {
            _arrow.Glyph = glyph;
            _arrow.Foreground = _ink(ink);
            var fadeIn = new DoubleAnimation { To = 1, Duration = new Duration(TimeSpan.FromMilliseconds(150)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
            Storyboard.SetTarget(fadeIn, _arrow);
            Storyboard.SetTargetProperty(fadeIn, "Opacity");
            var inBoard = new Storyboard();
            inBoard.Children.Add(fadeIn);
            inBoard.Begin();
        };
        outBoard.Begin();
    }

    // ── Sweep line ────────────────────────────────────────────

    /// <summary>A hairline that sweeps across the top edge while a refresh runs, like a page loading bar. The cards stay still.</summary>
    private void BuildSweep()
    {
        var gradient = new LinearGradientBrush { StartPoint = new Windows.Foundation.Point(0, 0.5), EndPoint = new Windows.Foundation.Point(1, 0.5) };
        gradient.GradientStops.Add(new GradientStop { Color = Color.FromArgb(0, 255, 255, 255), Offset = 0 });
        gradient.GradientStops.Add(new GradientStop { Color = Color.FromArgb(140, 255, 255, 255), Offset = 0.5 });
        gradient.GradientStops.Add(new GradientStop { Color = Color.FromArgb(0, 255, 255, 255), Offset = 1 });
        var beam = new Border { Width = 96, Height = 2, CornerRadius = new CornerRadius(1), HorizontalAlignment = HorizontalAlignment.Left, Background = gradient, RenderTransform = _beamShift };
        _sweepTrack.Children.Add(beam);
        // The beam starts left of the strip; without a clip it streaks across whatever is beside it.
        _sweepTrack.SizeChanged += (_, e) =>
            _sweepTrack.Clip = new RectangleGeometry { Rect = new Windows.Foundation.Rect(0, 0, e.NewSize.Width, e.NewSize.Height) };
    }

    private void StartSweep()
    {
        if (!AnimationsEnabled()) return;
        _sweepBoard.Stop();
        _sweepBoard.Children.Clear();
        var slide = new DoubleAnimation
        {
            From = -96, To = Math.Max(200, ActualWidth), Duration = new Duration(TimeSpan.FromMilliseconds(1100)),
            RepeatBehavior = RepeatBehavior.Forever, EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut },
        };
        Storyboard.SetTarget(slide, _beamShift);
        Storyboard.SetTargetProperty(slide, "X");
        _sweepBoard.Children.Add(slide);
        _sweepBoard.Begin();
        FadeSweep(1, 150);
    }

    private void StopSweep()
    {
        FadeSweep(0, 200);
    }

    private void FadeSweep(double to, int milliseconds)
    {
        var fade = new DoubleAnimation { To = to, Duration = new Duration(TimeSpan.FromMilliseconds(milliseconds)), EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut } };
        Storyboard.SetTarget(fade, _sweepTrack);
        Storyboard.SetTargetProperty(fade, "Opacity");
        var board = new Storyboard();
        board.Children.Add(fade);
        if (to == 0) board.Completed += (_, _) => { if (!_isTurning) _sweepBoard.Stop(); };
        board.Begin();
    }

    // ── Render ────────────────────────────────────────────────

    private void Render()
    {
        // Always present, like macOS: collapsing when signed out or when the server offered no
        // provider left no sign that calendar syncing existed at all. Those states now say so.
        Visibility = Visibility.Visible;
        _refresh.IsHitTestVisible = !_calendar.IsRefreshing;
        if (_calendar.IsRefreshing) StartTurning(); else StopTurningWithoutAnimation();
        RenderCaption();

        var signature = Signature();
        if (signature == _renderedSignature) return;
        _renderedSignature = signature;
        RebuildBody();
    }

    private void RenderCaption()
    {
        var connected = _cloud.HasConnections && _calendar.IsEnabled;
        if (_calendar.LastRefreshFailed && _calendar.HasLoaded)
        {
            _caption.Text = "Couldn't refresh";
            _caption.Foreground = _ink("AccentOrange");
            ToolTipService.SetToolTip(_caption, "Showing the last meetings that loaded. Press refresh to try again.");
        }
        else if (_calendar.LastUpdated is { } updated)
        {
            _caption.Text = $"Updated {updated.ToLocalTime():t}";
            _caption.Foreground = _ink("TextSecondary");
            ToolTipService.SetToolTip(_caption, null);
        }
        else
        {
            _caption.Text = string.Empty;
        }
        _caption.Visibility = !connected || _caption.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    /// <summary>Everything the body draws. Equal signatures mean nothing visible would change.</summary>
    private string Signature()
    {
        // The "In 12 min" text is part of what is drawn, so a minute passing is a change; a refresh that finds the same text is not.
        var now = DateTimeOffset.Now;
        var today = _calendar.Today.Select(m => $"{m.Id}|{m.Title}|{m.Start.ToUnixTimeSeconds()}|{StatusText(m, now)}|{(m.Start <= now ? (int)((now - m.Start).TotalMinutes) : -1)}");
        var connections = _cloud.Connections.Select(c => $"{c.Id}|{c.Status}");
        var offers = string.Join(',', _cloud.Available.OrderBy(a => a));
        var tomorrow = string.Join(';', _calendar.Tomorrow.Take(3).Select(m => $"{m.Title}|{m.Start.ToUnixTimeSeconds()}"));
        return string.Join('\n', new[]
        {
            _calendar.Content.ToString(), _calendar.Today.Count.ToString(), string.Join(';', today),
            string.Join(';', connections), offers, _cloud.IsBusy.ToString(), _cloud.LastError ?? string.Empty,
            _calendar.IsEnabled.ToString(), SupabaseService.Shared.IsAuthenticated.ToString(), _calendar.IsMeetingActive.ToString(),
            CalendarSmartPrep.IsUnlocked().ToString(), CalendarMeetingTypeResolver.Shared.AnswerCount.ToString(),
            Math.Round(CalendarCreditCheck.CreditsRemaining(SubscriptionService.Shared) ?? -1).ToString(), tomorrow,
            now.ToString("yyyyMMdd"),
        });
    }

    private void RebuildBody()
    {
        _skeletonPulse.Stop();
        _skeletonPulse.Children.Clear();
        _body.Children.Clear();
        _banners.Children.Clear();

        var enabled = _calendar.IsEnabled;
        var connected = _cloud.HasConnections && enabled;
        _date.Text = DateTime.Now.ToString("dddd d MMM");
        _countChip.Background = _ink("Bg");
        _countChip.Visibility = connected && _calendar.Today.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        _count.Text = $"{_calendar.Today.Count} left";
        _header.Visibility = connected ? Visibility.Visible : Visibility.Collapsed;
        _caption.Visibility = connected && _caption.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        _padding.Padding = enabled ? new Thickness(16, 14, 16, 14) : new Thickness(16, 8, 16, 8);
        _root.Spacing = 12;

        if (!enabled)
        {
            BuildHidden();
        }
        else if (!connected)
        {
            BuildConnectCard();
        }
        else
        {
            foreach (var account in _cloud.NeedingReconnect) _banners.Children.Add(ReconnectRow(account));
            switch (_calendar.Content)
            {
                case TodayState.Loading: BuildSkeleton(); break;
                case TodayState.Meetings: BuildCards(); break;
                case TodayState.Clear: BuildClear(); break;
                case TodayState.Unavailable: BuildUnavailable(); break;
            }
        }
        if (_cloud.LastError is { } error) _body.Children.Add(ErrorLine(error));

        // The very first draw appears in place; later changes ease in.
        if (_hasRendered) EaseIn(); else _hasRendered = true;
    }

    private void EaseIn()
    {
        if (!AnimationsEnabled()) return;
        var translate = (TranslateTransform)_bodyHost.RenderTransform;
        var ease = new CubicEase { EasingMode = EasingMode.EaseOut };
        var fade = new DoubleAnimation { From = 0, To = 1, Duration = new Duration(TimeSpan.FromMilliseconds(200)), EasingFunction = ease };
        Storyboard.SetTarget(fade, _bodyHost);
        Storyboard.SetTargetProperty(fade, "Opacity");
        var slide = new DoubleAnimation { From = 4, To = 0, Duration = new Duration(TimeSpan.FromMilliseconds(200)), EasingFunction = ease };
        Storyboard.SetTarget(slide, translate);
        Storyboard.SetTargetProperty(slide, "Y");
        var board = new Storyboard();
        board.Children.Add(fade);
        board.Children.Add(slide);
        board.Begin();
    }

    // ── Buttons ───────────────────────────────────────────────

    private static readonly Color Orange = Color.FromArgb(255, 0xFF, 0x55, 0x00);

    /// <summary>The one primary action: <see cref="PrimaryPillButton"/>, the Mac's pillProminent.</summary>
    private static Button ProminentPill(string text, string automationName, Action onClick, bool enabled = true)
    {
        var button = new PrimaryPillButton { Content = text, IsEnabled = enabled };
        AutomationProperties.SetName(button, automationName);
        button.Click += (_, _) => onClick();
        return button;
    }
    private Button NeutralPill(string text, string automationName, Action onClick, bool enabled = true)
    {
        var button = new Button
        {
            Content = Label(text, 12, bold: true, wrap: false),
            Padding = new Thickness(14, 5, 14, 5), MinHeight = 0, CornerRadius = new CornerRadius(14), IsEnabled = enabled,
        };
        AutomationProperties.SetName(button, automationName);
        button.Click += (_, _) => onClick();
        return button;
    }

    private FrameworkElement Disc(UIElement glyph, string ink, double size = 36)
    {
        var tint = _ink(ink).Color;
        return new Border
        {
            Width = size, Height = size, CornerRadius = new CornerRadius(size / 2), VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Color.FromArgb(0x24, tint.R, tint.G, tint.B)), Child = glyph,
        };
    }

    private FrameworkElement ErrorLine(string message)
    {
        var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        line.Children.Add(new AppIcon { Glyph = "ph:warning", FontSize = 12, Foreground = _ink("AccentRed"), VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 2, 0, 0) });
        line.Children.Add(Label(message, 12, "AccentRed"));
        return line;
    }

    // ── States ────────────────────────────────────────────────

    private void BuildConnectCard()
    {
        var signedIn = SupabaseService.Shared.IsAuthenticated;
        var top = new Grid { ColumnSpacing = 12 };
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        var tile = new Border
        {
            Width = 38, Height = 38, CornerRadius = new CornerRadius(11), VerticalAlignment = VerticalAlignment.Top,
            Background = new LinearGradientBrush
            {
                StartPoint = new Windows.Foundation.Point(0.5, 0), EndPoint = new Windows.Foundation.Point(0.5, 1),
                GradientStops = { new GradientStop { Color = Orange, Offset = 0 }, new GradientStop { Color = Color.FromArgb(200, 0xFF, 0x55, 0x00), Offset = 1 } },
            },
            Child = new AppIcon { Glyph = "calendar", FontSize = 18, Foreground = new SolidColorBrush(Colors.White) },
        };
        top.Children.Add(tile);
        var heading = new StackPanel { Spacing = 2 };
        var title = Label("Start every meeting ready", 15, bold: true);
        title.FontWeight = FontWeights.Bold;
        AutomationProperties.SetHeadingLevel(title, AutomationHeadingLevel.Level2);
        heading.Children.Add(title);
        heading.Children.Add(Label("See today's meetings here and start each one with its type, company and agenda already set. Read-only, and you can disconnect any time.", 12, "TextSecondary"));
        Grid.SetColumn(heading, 1);
        top.Children.Add(heading);

        var tiles = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        if (!signedIn)
        {
            // Calendars attach to the account, so there is nothing to connect until signed in.
            tiles.Children.Add(SourceTile(
                new AppIcon { Glyph = "ph:user-circle", FontSize = 20, Foreground = _ink("TextPrimary") },
                "Sign in", "Calendars connect to your Meeting Flow account", false, () => EventBus.Shared.PublishOpenAuthRequested()));
        }
        else if (_cloud.Available.Count == 0)
        {
            tiles.Children.Add(SourceTile(
                new AppIcon { Glyph = "ph:arrow-clockwise", FontSize = 18, Foreground = _ink("TextPrimary") },
                "Try again", "Calendars aren't available right now", _calendar.IsRefreshing, RefreshPressed));
        }
        else
        {
            foreach (var source in new[] { CalendarSource.Google, CalendarSource.Microsoft }.Where(_cloud.Offers))
            {
                var captured = source;
                tiles.Children.Add(SourceTile(
                    CalendarVisuals.SourceLogo(source, 20),
                    CalendarSourceText.Label(source), source == CalendarSource.Google ? "Sign in with Google" : "Sign in with Microsoft",
                    _cloud.IsBusy, async () => await _cloud.ConnectAsync(captured)));
            }
        }

        var footer = new Grid();
        footer.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        footer.Children.Add(Label("Meeting Flow never changes or shares your events.", 11, "TextSecondary"));
        var notNow = new Button
        {
            Content = Label("Not now", 11.5, "TextSecondary", bold: true, wrap: false),
            Background = _ink("CardBg"),
            BorderBrush = _ink("CardBorder"),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(13),
            Height = 26,
            MinWidth = 0,
            MinHeight = 0,
            Padding = new Thickness(12, 0, 12, 0),
            HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetName(notNow, "Not now");
        notNow.Click += (_, _) => _calendar.SetEnabled(false);
        Grid.SetColumn(notNow, 1);
        footer.Children.Add(notNow);

        _root.Spacing = 14;
        _body.Children.Add(top);
        _body.Children.Add(tiles);
        _body.Children.Add(footer);
    }

    /// <summary>A source to connect: logo in a disc, name, one line of what happens. One height, however long the caption runs.</summary>
    private FrameworkElement SourceTile(FrameworkElement icon, string title, string caption, bool busy, Action onClick)
    {
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        icon.HorizontalAlignment = HorizontalAlignment.Center;
        icon.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(new Border
        {
            Width = 34, Height = 34, CornerRadius = new CornerRadius(17), VerticalAlignment = VerticalAlignment.Center,
            Background = Faded("TextPrimary", 0.07), Child = icon,
        });
        var text = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Label(busy ? "Connecting…" : title, 13, bold: true, wrap: false));
        var captionText = Label(caption, 11, "TextSecondary");
        captionText.MaxLines = 2;
        text.Children.Add(captionText);
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);

        var restBorder = Faded("TextPrimary", 0.10);
        var hoverOutline = new Border
        {
            CornerRadius = new CornerRadius(12),
            BorderBrush = new SolidColorBrush(Color.FromArgb(153, 255, 85, 0)),
            BorderThickness = new Thickness(1),
            Opacity = 0,
            IsHitTestVisible = false,
        };
        CrispBorder.SetIsOn(hoverOutline, true);
        var card = new Border
        {
            Width = 260, Height = 66, Padding = new Thickness(10), CornerRadius = new CornerRadius(12),
            Background = _ink("Bg"), BorderBrush = restBorder, BorderThickness = new Thickness(1), Child = grid,
        };
        CrispBorder.SetIsOn(card, true);
        var tileHost = new Grid
        {
            RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5),
            RenderTransform = new ScaleTransform(),
        };
        tileHost.Children.Add(card);
        tileHost.Children.Add(hoverOutline);
        var button = new Button
        {
            Content = tileHost, Padding = new Thickness(0), BorderThickness = new Thickness(0), Background = new SolidColorBrush(Colors.Transparent),
            HorizontalContentAlignment = HorizontalAlignment.Stretch, IsEnabled = !busy, CornerRadius = new CornerRadius(12),
            Template = (ControlTemplate)Microsoft.UI.Xaml.Markup.XamlReader.Load(
                "<ControlTemplate xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' TargetType='Button'>" +
                "<ContentPresenter Content='{TemplateBinding Content}' ContentTemplate='{TemplateBinding ContentTemplate}' " +
                "Padding='{TemplateBinding Padding}' HorizontalContentAlignment='{TemplateBinding HorizontalContentAlignment}' " +
                "VerticalContentAlignment='{TemplateBinding VerticalContentAlignment}'/>" +
                "</ControlTemplate>"),
        };
        Capsule.SetIsOn(button, false);
        ButtonMotion.SetIsOn(button, false);
        void SetPressedScale(double scale)
        {
            if (tileHost.RenderTransform is ScaleTransform st)
            {
                st.ScaleX = scale;
                st.ScaleY = scale;
            }
        }
        button.PointerEntered += (_, _) => AnimationHelper.AnimateOpacity(hoverOutline, 1f, 150);
        button.PointerExited += (_, _) => { SetPressedScale(1.0); AnimationHelper.AnimateOpacity(hoverOutline, 0f, 150); };
        button.AddHandler(UIElement.PointerPressedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => SetPressedScale(0.985)), true);
        button.AddHandler(UIElement.PointerReleasedEvent, new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => SetPressedScale(1.0)), true);
        button.PointerCanceled += (_, _) => SetPressedScale(1.0);
        button.PointerCaptureLost += (_, _) => SetPressedScale(1.0);
        AutomationProperties.SetName(button, title);
        AutomationProperties.SetHelpText(button, caption);
        button.Click += (_, _) => onClick();
        return button;
    }

    private void BuildHidden()
    {
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var text = Label("Today's meetings are hidden.", 12, "TextSecondary", wrap: false);
        text.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(text);
        var show = NeutralPill("Show", "Show today's meetings", () => _calendar.SetEnabled(true));
        Grid.SetColumn(show, 1);
        row.Children.Add(show);
        _body.Children.Add(row);
    }

    private void BuildSkeleton()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Padding = new Thickness(0, 4, 0, 4) };
        for (var i = 0; i < 3; i++)
        {
            var inner = new Grid { RowSpacing = 10 };
            inner.RowDefinitions.Add(new() { Height = GridLength.Auto });
            inner.RowDefinitions.Add(new() { Height = GridLength.Auto });
            inner.RowDefinitions.Add(new() { Height = GridLength.Auto });
            inner.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });
            inner.RowDefinitions.Add(new() { Height = GridLength.Auto });
            var b1 = Bar(96, 16); var b2 = Bar(170, 12); var b3 = Bar(120, 10);
            Grid.SetRow(b2, 1); Grid.SetRow(b3, 2);
            var foot = new Grid();
            foot.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
            foot.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
            foot.Children.Add(Bar(70, 10));
            var pill = Bar(56, 26, 13); Grid.SetColumn(pill, 1); foot.Children.Add(pill);
            Grid.SetRow(foot, 4);
            inner.Children.Add(b1); inner.Children.Add(b2); inner.Children.Add(b3); inner.Children.Add(foot);
            var card = new Border
            {
                Width = CardWidth, Height = CardHeight, Padding = new Thickness(12), CornerRadius = new CornerRadius(14),
                Background = _ink("Bg"), BorderBrush = Faded("TextPrimary", 0.07), BorderThickness = new Thickness(1), Child = inner,
            };
            row.Children.Add(card);
        }
        AutomationProperties.SetName(row, "Loading your meetings");
        _body.Children.Add(row);
        var pulse = new DoubleAnimation
        {
            From = 1, To = 0.55, Duration = new Duration(TimeSpan.FromMilliseconds(900)),
            AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever,
        };
        Storyboard.SetTarget(pulse, row);
        Storyboard.SetTargetProperty(pulse, "Opacity");
        _skeletonPulse.Children.Add(pulse);
        if (AnimationsEnabled()) _skeletonPulse.Begin();
    }

    private Border Bar(double width, double height, double? radius = null) => new()
    {
        Width = width, Height = height, CornerRadius = new CornerRadius(radius ?? 5),
        HorizontalAlignment = HorizontalAlignment.Left, Background = Faded("TextPrimary", 0.09),
    };

    private void BuildCards()
    {
        var now = DateTimeOffset.Now;
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Padding = new Thickness(1, 4, 1, 4) };
        var meetings = _calendar.Today.ToList();
        for (var i = 0; i < meetings.Count; i++) row.Children.Add(MeetingCard(meetings[i], now, isNext: i == 0));
        // No scrollbar, as on macOS: the wheel scrolls sideways and Tab brings a card into view.
        var scroller = new ScrollViewer
        {
            HorizontalScrollMode = ScrollMode.Enabled, HorizontalScrollBarVisibility = ScrollBarVisibility.Hidden,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = row,
        };
        scroller.PointerWheelChanged += (_, e) =>
        {
            var delta = e.GetCurrentPoint(scroller).Properties.MouseWheelDelta;
            if (scroller.ScrollableWidth <= 0) return;
            scroller.ChangeView(Math.Clamp(scroller.HorizontalOffset - delta, 0, scroller.ScrollableWidth), null, null, disableAnimation: true);
            e.Handled = true;
        };
        AutomationProperties.SetName(scroller, "Today's meetings");
        _body.Children.Add(scroller);
    }

    private FrameworkElement MeetingCard(CalendarMeeting meeting, DateTimeOffset now, bool isNext)
    {
        var isNow = meeting.Start <= now;
        var isSoon = !isNow && (meeting.Start - now).TotalMinutes <= 15;
        var highlight = isNow || isSoon || isNext;

        var grid = new Grid { RowSpacing = 8 };
        grid.RowDefinitions.Add(new() { Height = new GridLength(24) });
        grid.RowDefinitions.Add(new() { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new() { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new() { Height = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new() { Height = GridLength.Auto });

        // Time, length and what is happening now.
        var top = new Grid { ColumnSpacing = 6 };
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var time = Label(meeting.Start.ToLocalTime().ToString("t"), 17, wrap: false);
        time.FontWeight = FontWeights.Bold;
        time.VerticalAlignment = VerticalAlignment.Center;
        top.Children.Add(time);
        var length = Label(DurationText(meeting), 11, "TextSecondary", wrap: false);
        length.VerticalAlignment = VerticalAlignment.Bottom;
        length.Margin = new Thickness(0, 0, 0, 3);
        Grid.SetColumn(length, 1);
        top.Children.Add(length);
        if (isNow) { var chip = StatusChip("Now", dot: true); Grid.SetColumn(chip, 3); top.Children.Add(chip); }
        else if (isSoon) { var chip = StatusChip(StatusText(meeting, now), dot: false); Grid.SetColumn(chip, 3); top.Children.Add(chip); }
        grid.Children.Add(top);

        var title = Label(meeting.Title.Trim().Length == 0 ? "Untitled meeting" : meeting.Title, 13, bold: true);
        title.MaxLines = 2;
        Grid.SetRow(title, 1);
        grid.Children.Add(title);

        var people = PeopleRow(meeting);
        Grid.SetRow(people, 2);
        grid.Children.Add(people);

        var footer = new Grid { ColumnSpacing = 8 };
        footer.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        footer.Children.Add(FooterChip(meeting));
        var canStart = !_calendar.IsMeetingActive;
        var start = ProminentPill("Start", $"Start {meeting.Title}", () => _calendar.StartMeeting(meeting), canStart);
        ToolTipService.SetToolTip(start, canStart ? "Start a meeting set up for this event" : "A meeting is already running");
        Grid.SetColumn(start, 1);
        footer.Children.Add(start);
        Grid.SetRow(footer, 4);
        grid.Children.Add(footer);

        var shell = new Grid();
        shell.Children.Add(grid);
        if (isNow)
        {
            var total = Math.Max(1, (meeting.End - meeting.Start).TotalSeconds);
            var fraction = Math.Clamp((now - meeting.Start).TotalSeconds / total, 0, 1);
            // Inset from the rounded corners, which a square bar would poke out of.
            const double barWidth = CardWidth - 2 - 24 + 16;
            var bar = new Grid { Height = 3, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(-8, 0, -8, -9), Background = Faded("TextPrimary", 0.08), CornerRadius = new CornerRadius(1.5) };
            bar.Children.Add(new Border { Width = barWidth * fraction, HorizontalAlignment = HorizontalAlignment.Left, Background = Faded("TextPrimary", 0.45), CornerRadius = new CornerRadius(1.5) });
            AutomationProperties.SetAccessibilityView(bar, AccessibilityView.Raw);
            shell.Children.Add(bar);
        }

        var rest = Faded("TextPrimary", highlight ? 0.18 : 0.10);
        var card = new Border
        {
            Width = CardWidth, Height = CardHeight, Padding = new Thickness(12), CornerRadius = new CornerRadius(14),
            Background = _ink("Bg"), BorderBrush = rest, BorderThickness = new Thickness(1), Child = shell,
            RenderTransform = new TranslateTransform(),
        };
        // A card lifts a little under the pointer and its edge firms up.
        card.PointerEntered += (_, _) => { card.BorderBrush = Faded("TextPrimary", 0.28); ((TranslateTransform)card.RenderTransform).Y = -2; };
        card.PointerExited += (_, _) => { card.BorderBrush = rest; ((TranslateTransform)card.RenderTransform).Y = 0; };
        AutomationProperties.SetName(card, $"{meeting.Start.ToLocalTime():t}, {(meeting.Title.Length == 0 ? "Untitled meeting" : meeting.Title)}");
        return card;
    }

    /// <summary>Neutral on purpose: the Start button is the card's one colour.</summary>
    private FrameworkElement StatusChip(string text, bool dot)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        if (dot) content.Children.Add(new Border { Width = 6, Height = 6, CornerRadius = new CornerRadius(3), Background = _ink("AccentGreen"), VerticalAlignment = VerticalAlignment.Center });
        var label = Label(text, 10.5, bold: true, wrap: false);
        label.FontWeight = FontWeights.Bold;
        content.Children.Add(label);
        return new Border
        {
            Padding = new Thickness(7, 3, 7, 3), CornerRadius = new CornerRadius(12), VerticalAlignment = VerticalAlignment.Center,
            Background = Faded("TextPrimary", 0.09), Child = content,
        };
    }

    private FrameworkElement PeopleRow(CalendarMeeting meeting)
    {
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var others = meeting.Others.ToList();
        if (others.Count > 0)
            row.Children.Add(CalendarVisuals.AvatarStack(others, 20, _ink("Bg"), _ink("TextSecondary"), Faded("TextPrimary", 0.10)));
        var text = Label(PeopleText(meeting, others), 11, "TextSecondary", wrap: false);
        text.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(text, 1);
        row.Children.Add(text);
        if (meeting.Conferencing is { } conferencing)
        {
            var icon = new AppIcon { Glyph = "video", FontSize = 12, Foreground = _ink("TextSecondary"), VerticalAlignment = VerticalAlignment.Center };
            ToolTipService.SetToolTip(icon, conferencing);
            AutomationProperties.SetName(icon, conferencing);
            Grid.SetColumn(icon, 2);
            row.Children.Add(icon);
        }
        return row;
    }

    /// <summary>
    /// A credit shortfall outranks the meeting's kind: it is the one thing on the card the user can still
    /// act on before the call. Both belong to smart prep, for paid plans; the free list names the calendar.
    /// </summary>
    private FrameworkElement FooterChip(CalendarMeeting meeting)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5, VerticalAlignment = VerticalAlignment.Center };
        if (!CalendarSmartPrep.IsUnlocked())
        {
            row.Children.Add(FooterLabel(CalendarSourceText.Label(meeting.Source), "TextSecondary"));
            return row;
        }
        if (CalendarCreditCheck.Check(meeting, CalendarCreditCheck.CreditsRemaining(SubscriptionService.Shared)) is { } shortfall)
        {
            row.Children.Add(new AppIcon { Glyph = "ph:lightning", FontSize = 11, Foreground = _ink("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
            row.Children.Add(FooterLabel($"Covers ~{shortfall.CoversMinutes} of {shortfall.NeedsMinutes} min", "AccentOrange"));
            ToolTipService.SetToolTip(row, $"Your credits cover about {shortfall.CoversMinutes} of this meeting's {shortfall.NeedsMinutes} minutes. Add credits in Plan & Billing.");
            return row;
        }
        var (label, icon) = CalendarVisuals.Kind(CalendarMeetingTypeResolver.Shared.TypeFor(meeting));
        row.Children.Add(new AppIcon { Glyph = icon, FontSize = 11, Foreground = _ink("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
        row.Children.Add(FooterLabel(label, "TextSecondary"));
        return row;
    }

    private TextBlock FooterLabel(string text, string ink)
    {
        var label = Label(text, 10.5, ink, bold: true, wrap: false);
        label.VerticalAlignment = VerticalAlignment.Center;
        return label;
    }

    /// <summary>
    /// Nothing left today: a calm card that says so, offers the one useful thing to do with an empty
    /// calendar (start a meeting anyway), and shows what tomorrow holds (macOS ClearTodayView).
    /// </summary>
    private void BuildClear()
    {
        var row = new Grid { ColumnSpacing = 14 };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.Children.Add(Disc(new AppIcon { FontFamily = new FontFamily("Segoe Fluent Icons"), Glyph = "\uE787", FontSize = 16, Foreground = _ink("AccentGreen") }, "AccentGreen", 40));

        var text = new StackPanel { Spacing = 3, VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Label("You're clear for the rest of today", 14, bold: true));
        var next = _calendar.Tomorrow.FirstOrDefault();
        text.Children.Add(Label(
            next is null ? "Nothing booked tomorrow either. New events appear here on their own." : $"Next up tomorrow at {next.Start.ToLocalTime():t}.",
            12, "TextSecondary"));
        Grid.SetColumn(text, 1);
        row.Children.Add(text);

        if (_calendar.Tomorrow.Count > 0)
        {
            var peek = TomorrowPeek(_calendar.Tomorrow);
            Grid.SetColumn(peek, 2);
            row.Children.Add(peek);
        }

        // The calendar has nothing, but a call can still happen: one button, the same start every
        // other path uses.
        var canStart = !_calendar.IsMeetingActive;
        var start = ProminentPill("Start a meeting", "Start a meeting without a calendar event",
            () => EventBus.Shared.PublishCalendarMeetingStartRequested(), canStart);
        ToolTipService.SetToolTip(start, canStart ? "Start a meeting without a calendar event" : "A meeting is already running");
        start.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(start, 3);
        row.Children.Add(start);

        // The same quiet card the loading skeleton uses, so loading and empty do not jump.
        _body.Children.Add(new Border
        {
            Padding = new Thickness(14), CornerRadius = new CornerRadius(14), Child = row,
            Background = Faded("Bg", 0.6), BorderBrush = Faded("TextPrimary", 0.07), BorderThickness = new Thickness(1),
        });
    }

    /// <summary>The first couple of meetings tomorrow, as compact rows.</summary>
    private FrameworkElement TomorrowPeek(IReadOnlyList<CalendarMeeting> meetings)
    {
        var stack = new StackPanel { Spacing = 6 };
        var heading = Label("TOMORROW", 10, "TextSecondary", wrap: false);
        heading.FontWeight = FontWeights.Bold;
        heading.CharacterSpacing = 60;
        stack.Children.Add(heading);
        foreach (var meeting in meetings.Take(2))
        {
            var kind = CalendarVisuals.Kind(CalendarMeetingHeuristics.MeetingType(meeting));
            var line = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            line.Children.Add(new AppIcon { Glyph = kind.Icon, FontSize = 10, Width = 14, Foreground = _ink("TextSecondary"), VerticalAlignment = VerticalAlignment.Center });
            var clock = Label(meeting.Start.ToLocalTime().ToString("t"), 12, wrap: false);
            clock.FontWeight = FontWeights.Bold;
            line.Children.Add(clock);
            var name = Label(meeting.Title.Length == 0 ? "Untitled meeting" : meeting.Title, 12, "TextSecondary", wrap: false);
            name.MaxWidth = 180;
            line.Children.Add(name);
            stack.Children.Add(line);
        }
        if (meetings.Count > 2) stack.Children.Add(Label($"+{meetings.Count - 2} more", 11, "TextSecondary", wrap: false));
        return new Border
        {
            Padding = new Thickness(12, 10, 12, 10), MaxWidth = 300, CornerRadius = new CornerRadius(12), VerticalAlignment = VerticalAlignment.Center,
            Background = _ink("Bg"), BorderBrush = Faded("TextPrimary", 0.10), BorderThickness = new Thickness(1), Child = stack,
        };
    }

    private void BuildUnavailable()
    {
        var row = new Grid { ColumnSpacing = 12, Padding = new Thickness(0, 4, 0, 4) };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.Children.Add(Disc(new AppIcon { Glyph = "ph:wifi-high", FontSize = 17, Foreground = _ink("AccentOrange") }, "AccentOrange"));
        var text = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Label("Couldn't load your meetings", 13, bold: true));
        text.Children.Add(Label("Check your connection, then try again.", 12, "TextSecondary"));
        Grid.SetColumn(text, 1);
        row.Children.Add(text);
        var retry = NeutralPill("Try again", "Try loading meetings again", RefreshPressed, !_calendar.IsRefreshing);
        Grid.SetColumn(retry, 2);
        row.Children.Add(retry);
        _body.Children.Add(row);
    }

    /// <summary>A full-width warning above the strip for an account that stopped working.</summary>
    private FrameworkElement ReconnectRow(CloudCalendarConnection account)
    {
        var tint = _ink("AccentOrange").Color;
        var row = new Grid { ColumnSpacing = 10, Padding = new Thickness(16, 8, 16, 8), Background = new SolidColorBrush(Color.FromArgb(0x1A, tint.R, tint.G, tint.B)) };
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.Children.Add(new AppIcon { Glyph = "ph:warning", FontSize = 13, Foreground = _ink("AccentOrange"), VerticalAlignment = VerticalAlignment.Center });
        var message = Label($"{CalendarSourceText.Label(account.Source)} ({account.AccountEmail}) needs to be reconnected.", 12, wrap: false);
        message.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(message, 1);
        row.Children.Add(message);
        var button = NeutralPill("Reconnect", $"Reconnect {account.AccountEmail}", async () => await _cloud.ConnectAsync(account.Source), !_cloud.IsBusy);
        Grid.SetColumn(button, 2);
        row.Children.Add(button);
        return row;
    }

    // ── Text ──────────────────────────────────────────────────

    /// <summary>"Now", "In 12 min" within the quarter hour, else empty: the card shows the clock time itself.</summary>
    internal static string StatusText(CalendarMeeting meeting, DateTimeOffset now)
    {
        if (meeting.Start <= now) return "Now";
        var minutes = Math.Max(1, (int)(meeting.Start - now).TotalMinutes);
        return (meeting.Start - now).TotalMinutes <= 15 ? $"In {minutes} min" : string.Empty;
    }

    private static string DurationText(CalendarMeeting meeting)
    {
        var minutes = (int)((meeting.End - meeting.Start).TotalMinutes);
        if (minutes < 60) return $"{minutes} min";
        var hours = minutes / 60;
        var rest = minutes % 60;
        return rest == 0 ? $"{hours} h" : $"{hours} h {rest} min";
    }

    private static string PeopleText(CalendarMeeting meeting, IReadOnlyList<CalendarAttendee> others)
    {
        if (others.Count == 0) return CalendarSourceText.Label(meeting.Source);
        var first = others[0];
        var name = first.Name.Length == 0 ? first.Email : first.Name;
        return others.Count > 1 ? $"{name} and {others.Count - 1} more" : name;
    }
}
