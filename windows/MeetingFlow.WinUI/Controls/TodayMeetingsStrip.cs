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

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Today's remaining meetings at the top of the Meetings sidebar. Each row starts a meeting with
/// its type, company and agenda already set. macOS parity: <c>TodayMeetingsStrip</c>.
/// </summary>
/// <remarks>
/// The list is rebuilt only when what it shows changes. A refresh that finds the same meetings
/// touches nothing but the "Updated" caption and the refresh arrow, so pressing refresh never
/// blinks the rows.
/// </remarks>
public sealed class TodayMeetingsStrip : UserControl
{
    private const int MaxRows = 4;

    private readonly Func<string, SolidColorBrush> _ink;
    private readonly CalendarService _calendar = CalendarService.Shared;
    private readonly CloudCalendarService _cloud = CloudCalendarService.Shared;
    private readonly StackPanel _root = new() { Spacing = 8 };
    private readonly TextBlock _caption = new() { FontSize = 11, FontWeight = FontWeights.Medium, TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly StackPanel _body = new() { Spacing = 6 };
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
    private readonly Storyboard _skeletonPulse = new();
    private DispatcherQueue? _dispatcher;
    private string _renderedSignature = string.Empty;
    private bool _isTurning;
    private bool _hasRendered;

    public TodayMeetingsStrip(Func<string, SolidColorBrush> ink)
    {
        _ink = ink;
        BuildHeader();
        _caption.Foreground = _ink("TextSecondary");
        _bodyHost.Child = _body;
        _bodyHost.RenderTransform = new TranslateTransform();
        _root.Children.Add(_header);
        _root.Children.Add(_caption);
        _root.Children.Add(_bodyHost);
        BuildSweep();
        var shell = new Grid();
        shell.Children.Add(_root);
        shell.Children.Add(_sweepTrack);
        Content = shell;
        Loaded += OnLoaded;
        Unloaded += (_, _) => { _calendar.Changed -= OnChanged; _cloud.Changed -= OnChanged; CalendarMeetingTypeResolver.Shared.Changed -= OnChanged; _skeletonPulse.Stop(); };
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

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        _dispatcher = DispatcherQueue;
        _calendar.Changed += OnChanged;
        _cloud.Changed += OnChanged;
        CalendarMeetingTypeResolver.Shared.Changed += OnChanged;
        _calendar.Start();
        Render();
    }

    private void OnChanged() => _dispatcher?.TryEnqueue(Render);

    // ── Header ────────────────────────────────────────────────

    private void BuildHeader()
    {
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        _header.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        _header.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var title = Label("Today", 14, bold: true, wrap: false);
        AutomationProperties.SetHeadingLevel(title, AutomationHeadingLevel.Level2);
        title.VerticalAlignment = VerticalAlignment.Center;
        _header.Children.Add(title);

        _count.Foreground = _ink("TextSecondary");
        _countChip.Child = _count;
        _countChip.CornerRadius = new CornerRadius(9);
        _countChip.Padding = new Thickness(7, 2, 7, 2);
        _countChip.Margin = new Thickness(8, 0, 0, 0);
        _countChip.Background = _ink("CardBg");
        _countChip.VerticalAlignment = VerticalAlignment.Center;
        _countChip.Visibility = Visibility.Collapsed;
        Grid.SetColumn(_countChip, 1);
        _header.Children.Add(_countChip);

        // The arrow stays put and turns; it is never swapped for a spinner, which blinked.
        _arrow.Foreground = _ink("TextSecondary");
        _arrow.RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5);
        _arrow.RenderTransform = _spin;
        _refresh.Content = _arrow;
        StyleRoundButton(_refresh);
        ToolTipService.SetToolTip(_refresh, "Refresh meetings");
        AutomationProperties.SetName(_refresh, "Refresh meetings");
        _refresh.Click += (_, _) => RefreshPressed();
        Grid.SetColumn(_refresh, 3);
        _header.Children.Add(_refresh);

        var more = new Button { Content = Label("•••", 10, "TextSecondary", bold: true, wrap: false) };
        StyleRoundButton(more);
        more.Margin = new Thickness(4, 0, 0, 0);
        AutomationProperties.SetName(more, "Calendar options");
        more.Click += (_, _) => ShowMenu(more);
        Grid.SetColumn(more, 4);
        _header.Children.Add(more);
    }

    private void StyleRoundButton(Button button)
    {
        button.Width = 26;
        button.Height = 26;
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

        foreach (var source in new[] { CalendarSource.Google, CalendarSource.Microsoft }.Where(_cloud.Offers))
        {
            var add = new MenuFlyoutItem { Text = $"Add {CalendarSourceText.Label(source)}" };
            add.Click += async (_, _) => await _cloud.ConnectAsync(source);
            menu.Items.Add(add);
        }
        if (_cloud.HasConnections) menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var connection in _cloud.Connections)
        {
            var remove = new MenuFlyoutItem { Text = $"Disconnect {connection.AccountEmail}" };
            remove.Click += async (_, _) => await _cloud.DisconnectAsync(connection);
            menu.Items.Add(remove);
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
        gradient.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb(0, 255, 255, 255), Offset = 0 });
        gradient.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb(140, 255, 255, 255), Offset = 0.5 });
        gradient.GradientStops.Add(new GradientStop { Color = Windows.UI.Color.FromArgb(0, 255, 255, 255), Offset = 1 });
        var beam = new Border { Width = 96, Height = 2, CornerRadius = new CornerRadius(1), HorizontalAlignment = HorizontalAlignment.Left, Background = gradient, RenderTransform = _beamShift };
        _sweepTrack.Children.Add(beam);
        _sweepTrack.Clip = null;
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
        // Nothing to offer and nothing connected (server not set up, or signed out): take no room.
        Visibility = _cloud.HasConnections || _cloud.Available.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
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
        if (_calendar.LastRefreshFailed && _calendar.HasLoaded)
        {
            _caption.Text = "Couldn't refresh. Showing the last meetings that loaded.";
            _caption.Foreground = _ink("AccentOrange");
        }
        else if (_calendar.LastUpdated is { } updated)
        {
            _caption.Text = $"Updated {updated.ToLocalTime():t}";
            _caption.Foreground = _ink("TextSecondary");
        }
        else
        {
            _caption.Text = string.Empty;
        }
        _caption.Visibility = _caption.Text.Length == 0 || !_cloud.HasConnections ? Visibility.Collapsed : Visibility.Visible;
    }

    /// <summary>Everything the body draws. Equal signatures mean nothing visible would change.</summary>
    private string Signature()
    {
        // The "In 12 min" text is part of what is drawn, so a minute passing is a change; a refresh that finds the same text is not.
        var now = DateTimeOffset.Now;
        var today = _calendar.Today.Take(MaxRows + 1).Select(m => $"{m.Id}|{m.Title}|{m.Start.ToUnixTimeSeconds()}|{WhenText(m, now)}");
        var connections = _cloud.Connections.Select(c => $"{c.Id}|{c.Status}");
        var offers = string.Join(',', _cloud.Available.OrderBy(a => a));
        var tomorrow = _calendar.Tomorrow.FirstOrDefault();
        return string.Join('\n', new[]
        {
            _calendar.Content.ToString(), _calendar.Today.Count.ToString(), string.Join(';', today),
            string.Join(';', connections), offers, _cloud.IsBusy.ToString(), _cloud.LastError ?? string.Empty,
            _calendar.IsEnabled.ToString(), _calendar.IsMeetingActive.ToString(), CalendarSmartPrep.IsUnlocked().ToString(), CalendarMeetingTypeResolver.Shared.AnswerCount.ToString(), Math.Round(CalendarCreditCheck.CreditsRemaining(SubscriptionService.Shared) ?? -1).ToString(), tomorrow is null ? string.Empty : $"{tomorrow.Title}|{tomorrow.Start.ToUnixTimeSeconds()}",
        });
    }

    private void RebuildBody()
    {
        _skeletonPulse.Stop();
        _skeletonPulse.Children.Clear();
        _body.Children.Clear();

        var enabled = _calendar.IsEnabled;
        var connected = _cloud.HasConnections && enabled;
        _countChip.Visibility = connected && _calendar.Today.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        _count.Text = $"{_calendar.Today.Count} left";
        _header.Visibility = connected ? Visibility.Visible : Visibility.Collapsed;
        _caption.Visibility = connected && _caption.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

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
            foreach (var account in _cloud.NeedingReconnect) _body.Children.Add(ReconnectRow(account));
            switch (_calendar.Content)
            {
                case TodayState.Loading: BuildSkeleton(); break;
                case TodayState.Meetings: BuildRows(); break;
                case TodayState.Clear: BuildClear(); break;
                case TodayState.Unavailable: BuildUnavailable(); break;
            }
        }
        if (_cloud.LastError is { } error) _body.Children.Add(Label(error, 11.5, "AccentOrange"));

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

    // ── States ────────────────────────────────────────────────

    private void BuildConnectCard()
    {
        var card = Card();
        var stack = new StackPanel { Spacing = 8 };
        stack.Children.Add(Label("Start every meeting ready", 13, bold: true));
        stack.Children.Add(Label("See today's meetings here and start each one with its type, company and agenda already set. Read-only, and you can disconnect any time.", 11.5, "TextSecondary"));
        foreach (var source in new[] { CalendarSource.Google, CalendarSource.Microsoft }.Where(_cloud.Offers))
        {
            var button = new Button
            {
                Content = Label($"Connect {CalendarSourceText.Label(source)}", 12, bold: true, wrap: false),
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Left,
                Padding = new Thickness(12, 8, 12, 8),
                CornerRadius = new CornerRadius(10),
                IsEnabled = !_cloud.IsBusy,
            };
            AutomationProperties.SetName(button, $"Connect {CalendarSourceText.Label(source)}");
            var captured = source;
            button.Click += async (_, _) => await _cloud.ConnectAsync(captured);
            stack.Children.Add(button);
        }
        if (_cloud.Available.Count == 0)
            stack.Children.Add(Label("Calendars aren't available right now.", 11.5, "TextMuted"));

        var footer = new Grid();
        footer.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        footer.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        var promise = Label("Meeting Flow never changes or shares your events.", 11, "TextSecondary");
        footer.Children.Add(promise);
        var notNow = new Button
        {
            Content = Label("Not now", 11, "TextSecondary", bold: true, wrap: false),
            Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0), Padding = new Thickness(6, 2, 0, 2),
        };
        notNow.Click += (_, _) => _calendar.SetEnabled(false);
        Grid.SetColumn(notNow, 1);
        footer.Children.Add(notNow);
        stack.Children.Add(footer);
        card.Child = stack;
        _body.Children.Add(card);
    }

    private void BuildHidden()
    {
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = GridLength.Auto });
        row.Children.Add(Label("Today's meetings are hidden.", 11.5, "TextSecondary"));
        var show = new Button
        {
            Content = Label("Show", 12, bold: true, wrap: false),
            Padding = new Thickness(12, 4, 12, 4), CornerRadius = new CornerRadius(14),
        };
        AutomationProperties.SetName(show, "Show today's meetings");
        show.Click += (_, _) => _calendar.SetEnabled(true);
        Grid.SetColumn(show, 1);
        row.Children.Add(show);
        _body.Children.Add(row);
    }

    private void BuildSkeleton()
    {
        for (var i = 0; i < 2; i++)
        {
            var row = Card();
            row.Height = 56;
            row.Child = new StackPanel
            {
                Spacing = 6, VerticalAlignment = VerticalAlignment.Center,
                Children = { Bar(110, 10), Bar(70, 8) },
            };
            _body.Children.Add(row);
            var pulse = new DoubleAnimation
            {
                From = 1, To = 0.45, Duration = new Duration(TimeSpan.FromMilliseconds(900)),
                AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever,
            };
            Storyboard.SetTarget(pulse, row);
            Storyboard.SetTargetProperty(pulse, "Opacity");
            _skeletonPulse.Children.Add(pulse);
        }
        if (AnimationsEnabled()) _skeletonPulse.Begin();
    }

    private Border Bar(double width, double height) => new()
    {
        Width = width, Height = height, CornerRadius = new CornerRadius(height / 2),
        HorizontalAlignment = HorizontalAlignment.Left, Background = _ink("TextMuted"), Opacity = 0.35,
    };

    private void BuildRows()
    {
        var now = DateTimeOffset.Now;
        var rows = _calendar.Today.Take(MaxRows).ToList();
        for (var i = 0; i < rows.Count; i++) _body.Children.Add(MeetingRow(rows[i], now, isNext: i == 0));
        var more = _calendar.Today.Count - rows.Count;
        if (more > 0) _body.Children.Add(Label($"+{more} more today", 11.5, "TextSecondary"));
    }

    private UIElement MeetingRow(CalendarMeeting meeting, DateTimeOffset now, bool isNext)
    {
        var card = Card();
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new() { Width = GridLength.Auto });

        var text = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        // Neutral on purpose: the Start button is the row's one colour.
        var when = Label(WhenText(meeting, now), 11, meeting.Start <= now || (meeting.Start - now).TotalMinutes <= 15 ? "TextPrimary" : "TextSecondary", bold: true, wrap: false);
        text.Children.Add(when);
        text.Children.Add(Label(meeting.Title.Length == 0 ? "Untitled meeting" : meeting.Title, 12.5, bold: true, wrap: false));
        text.Children.Add(Label(SubtitleText(meeting), 11, "TextMuted", wrap: false));
        grid.Children.Add(text);

        var start = new Button
        {
            Content = Label("Start", 12, bold: true, wrap: false),
            Padding = new Thickness(12, 5, 12, 5),
            CornerRadius = new CornerRadius(14),
            VerticalAlignment = VerticalAlignment.Center,
            IsEnabled = !_calendar.IsMeetingActive,
        };
        // Orange on every row: Start is the one action the strip offers.
        if (!_calendar.IsMeetingActive)
        {
            start.Background = _ink("AccentOrange");
            ((TextBlock)start.Content).Foreground = new SolidColorBrush(Colors.White);
        }
        AutomationProperties.SetName(start, $"Start {meeting.Title}");
        ToolTipService.SetToolTip(start, _calendar.IsMeetingActive ? "Stop the current meeting first" : "Start with this meeting's details");
        start.Click += (_, _) => _calendar.StartMeeting(meeting);
        Grid.SetColumn(start, 1);
        grid.Children.Add(start);

        card.Child = grid;
        return card;
    }

    internal static string WhenText(CalendarMeeting meeting, DateTimeOffset now)
    {
        if (meeting.Start <= now) return "Now";
        var minutes = (int)Math.Ceiling((meeting.Start - now).TotalMinutes);
        if (minutes < 60) return $"In {minutes} min";
        return meeting.Start.ToLocalTime().ToString("t");
    }

    private static string SubtitleText(CalendarMeeting meeting)
    {
        // Smart prep (the kind of meeting) is for paid plans; the free list names the calendar.
        string? kind = null;
        if (CalendarSmartPrep.IsUnlocked())
        {
            // A credit shortfall outranks the kind: it is the one thing the user can still act on before the call.
            kind = CalendarCreditCheck.Check(meeting, CalendarCreditCheck.CreditsRemaining(SubscriptionService.Shared)) is { } short_
                ? $"Covers ~{short_.CoversMinutes} of {short_.NeedsMinutes} min"
                : CalendarMeetingHeuristics.KindLabel(CalendarMeetingTypeResolver.Shared.TypeFor(meeting));
        }
        var minutes = (int)Math.Round((meeting.End - meeting.Start).TotalMinutes);
        var length = minutes >= 60 && minutes % 60 == 0 ? $"{minutes / 60} h" : $"{minutes} min";
        var where = kind ?? meeting.Conferencing ?? CalendarSourceText.Label(meeting.Source);
        return $"{meeting.Start.ToLocalTime():t} · {length} · {where}";
    }

    private void BuildClear()
    {
        var card = Card();
        var stack = new StackPanel { Spacing = 3 };
        stack.Children.Add(Label("You're clear for today", 13, bold: true));
        var next = _calendar.Tomorrow.FirstOrDefault();
        stack.Children.Add(Label(
            next is null
                ? "Nothing on tomorrow either."
                : $"Tomorrow: {next.Title} at {next.Start.ToLocalTime():t}",
            11.5, "TextSecondary"));
        card.Child = stack;
        _body.Children.Add(card);
    }

    private void BuildUnavailable()
    {
        var card = Card();
        var stack = new StackPanel { Spacing = 8 };
        stack.Children.Add(Label("Couldn't load your meetings", 13, bold: true));
        stack.Children.Add(Label("Check your connection, then try again.", 11.5, "TextSecondary"));
        var retry = new Button
        {
            Content = Label("Try again", 12, bold: true, wrap: false),
            Padding = new Thickness(12, 5, 12, 5), CornerRadius = new CornerRadius(14),
        };
        retry.Click += (_, _) => RefreshPressed();
        stack.Children.Add(retry);
        card.Child = stack;
        _body.Children.Add(card);
    }

    private UIElement ReconnectRow(CloudCalendarConnection account)
    {
        var card = Card();
        var stack = new StackPanel { Spacing = 6 };
        stack.Children.Add(Label($"{CalendarSourceText.Label(account.Source)} ({account.AccountEmail}) needs to be reconnected.", 11.5, "AccentOrange"));
        var button = new Button
        {
            Content = Label("Reconnect", 12, bold: true, wrap: false),
            Padding = new Thickness(12, 5, 12, 5), CornerRadius = new CornerRadius(14), IsEnabled = !_cloud.IsBusy,
        };
        button.Click += async (_, _) => await _cloud.ConnectAsync(account.Source);
        stack.Children.Add(button);
        card.Child = stack;
        return card;
    }

    private Border Card() => new()
    {
        Background = _ink("CardBg"),
        BorderBrush = _ink("CardBorder"),
        BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(10),
        Padding = new Thickness(10, 8, 10, 8),
    };
}
