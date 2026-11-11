using System;
using System.Collections.Generic;
using System.ComponentModel;
using MeetingFlow.WinUI.Services;
using MeetingFlow.WinUI.ViewModels;
using Microsoft.UI;
using Microsoft.UI.Composition;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;

namespace MeetingFlow.WinUI.Views;

/// <summary>
/// Code-behind for the WinUI 3 OverlayWindow.
/// Manages window lifecycle, always-on-top, stealth mode, orb animations,
/// resize handle, and composition effects. Full macOS UnifiedView parity.
/// </summary>
public sealed partial class OverlayWindow : Window
{
    /// <summary>Opens a small editor on the transcript line (macOS TranscriptRow fix field).</summary>
    private void FixTranscriptLine_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: TranscriptItem item } button) return;
        var reanswers = ViewModel.FixReanswers(item);
        var box = new TextBox { Text = item.Text, TextWrapping = TextWrapping.Wrap, AcceptsReturn = false, Width = 300, MaxHeight = 120 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "Corrected words");
        var save = new Button { Content = reanswers ? "Re-answer" : "Save", IsEnabled = false };
        var flyout = new Flyout();
        void Submit()
        {
            ViewModel.CorrectTranscriptLine(item, box.Text);
            flyout.Hide();
        }
        box.TextChanged += (_, _) => save.IsEnabled = box.Text.Trim().Length > 0 && box.Text.Trim() != item.Text.Trim();
        box.KeyDown += (_, args) => { if (args.Key == Windows.System.VirtualKey.Enter && save.IsEnabled) { args.Handled = true; Submit(); } };
        save.Click += (_, _) => Submit();
        var panel = new StackPanel { Spacing = 8 };
        panel.Children.Add(box);
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(new TextBlock { Text = reanswers ? "Fix the misheard words, then re-answer." : "Fix the misheard words.", FontSize = 11, Opacity = 0.7, VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap });
        Grid.SetColumn(save, 1);
        row.Children.Add(save);
        panel.Children.Add(row);
        flyout.Content = panel;
        flyout.Opened += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectAll(); };
        flyout.ShowAt(button);
    }

    private void AskAI_Click(object sender, RoutedEventArgs e) => EventBus.Shared.PublishExplicitReplyRequested(sender is Button { Tag: TranscriptItem item } ? item.TurnId : null);
    private void OnReplyRoutingNotice(string? message)
    {
        ReplyRoutingNotice.Text = message ?? string.Empty;
        ReplyRoutingNotice.Visibility = message is null ? Visibility.Collapsed : Visibility.Visible;
        _hasReplyNotice = message is not null;
        ApplyReplyMode();
    }

    private bool _hasReplyNotice;

    private void OnReplyModePreferenceChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(AppPreferences.ReplyMode)) DispatcherQueue.TryEnqueue(ApplyReplyMode);
    }

    private void AnswerNow_Click(object sender, RoutedEventArgs e) => EventBus.Shared.PublishExplicitReplyRequested(null);

    private void ApplyReplyMode() => ApplyLiveAnswerButton();

    private enum LiveAnswerPhase { Writing, Waiting, Ready, Idle }

    /// <summary>
    /// The bar's Answer button says whether there is something to answer (macOS LiveAnswerButton):
    /// writing (blue, spinner), waiting (brand orange: speech went unanswered, or answers come only
    /// on request), ready (something new was said) and idle (nothing new since the last answer).
    /// The label stays "Answer" so the bar never changes width.
    /// </summary>
    private void ApplyLiveAnswerButton()
    {
        if (LiveAnswerFill is null) return;
        var onRequest = ReplyModePolicy.Parse(AppPreferences.Shared.ReplyMode) == ReplyMode.OnRequest;
        var phase = ViewModel.ShowMomentWriting ? LiveAnswerPhase.Writing
            : !ViewModel.HasNewSpeechSinceAnswer ? LiveAnswerPhase.Idle
            : onRequest || _hasReplyNotice ? LiveAnswerPhase.Waiting
            : LiveAnswerPhase.Ready;
        var (fill, ink, edge) = phase switch
        {
            LiveAnswerPhase.Waiting => (Color.FromArgb(0xFF, 0xFF, 0x55, 0x00), Colors.White, Color.FromArgb(0x59, 0xFF, 0xFF, 0xFF)),
            LiveAnswerPhase.Writing => (Color.FromArgb(0x38, 0x7D, 0xD3, 0xFC), Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC), Color.FromArgb(0x24, 0xFF, 0xFF, 0xFF)),
            LiveAnswerPhase.Ready => (Color.FromArgb(0x17, 0xFF, 0xFF, 0xFF), Color.FromArgb(0xE0, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x24, 0xFF, 0xFF, 0xFF)),
            _ => (Color.FromArgb(0x0D, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x80, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x1A, 0xFF, 0xFF, 0xFF)),
        };
        LiveAnswerFill.Background = new SolidColorBrush(fill);
        LiveAnswerFill.BorderBrush = new SolidColorBrush(edge);
        LiveAnswerIcon.Foreground = new SolidColorBrush(ink);
        LiveAnswerLabel.Foreground = new SolidColorBrush(ink);
        LiveAnswerSpinner.Foreground = new SolidColorBrush(ink);
        var writing = phase == LiveAnswerPhase.Writing;
        LiveAnswerSpinner.IsActive = writing;
        LiveAnswerSpinner.Visibility = writing ? Visibility.Visible : Visibility.Collapsed;
        LiveAnswerIcon.Visibility = writing ? Visibility.Collapsed : Visibility.Visible;
        LiveAnswerButton.IsEnabled = !writing;
        ToolTipService.SetToolTip(LiveAnswerButton, phase switch
        {
            LiveAnswerPhase.Writing => "Writing the answer. Esc stops it.",
            LiveAnswerPhase.Waiting => $"They said something that was not answered. Answer it now ({ViewModel.AnswerNowKeyLabel})",
            LiveAnswerPhase.Ready => $"Answer what was just said ({ViewModel.AnswerNowKeyLabel})",
            _ => $"Nothing new to answer yet ({ViewModel.AnswerNowKeyLabel} answers the latest speech)",
        });
    }

    /// <summary>
    /// A button's hover, press and disabled looks. WinUI draws those from the template's theme resources, and a
    /// <c>Background</c> set on the button does not change them, so a custom-filled button otherwise flips to the
    /// default grey on hover. Disabled keeps the button's own look at 45%, as the macOS composer does.
    /// </summary>
    private static void SetButtonPalette(Button button, Color rest, Color ink, Color hover, Color pressed, Color? edge = null, Color? disabledFill = null, Color? disabledInk = null)
    {
        static Color Dim(Color c) => Color.FromArgb((byte)(c.A * 0.45), c.R, c.G, c.B);
        static SolidColorBrush Solid(Color c) => new(c);
        var line = edge ?? Color.FromArgb(0, 0, 0, 0);
        var resources = button.Resources;
        resources["ButtonBackgroundPointerOver"] = Solid(hover);
        resources["ButtonBackgroundPressed"] = Solid(pressed);
        resources["ButtonBackgroundDisabled"] = Solid(disabledFill ?? Dim(rest));
        resources["ButtonForeground"] = Solid(ink);
        resources["ButtonForegroundPointerOver"] = Solid(ink);
        resources["ButtonForegroundPressed"] = Solid(ink);
        resources["ButtonForegroundDisabled"] = Solid(disabledInk ?? Dim(ink));
        resources["ButtonBorderBrushPointerOver"] = Solid(line);
        resources["ButtonBorderBrushPressed"] = Solid(line);
        resources["ButtonBorderBrushDisabled"] = Solid(line);
    }

    /// <summary>The composer's buttons (macOS ComposerPill / ComposerRoundButton): quiet until hovered, solid blue when Send is ready.</summary>
    private void StyleComposerButtons()
    {
        var text = Color.FromArgb(0xFF, 0xF2, 0xF2, 0xF2);
        var quiet = Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF);
        SetButtonPalette(SelectAreaButton, Color.FromArgb(0, 0, 0, 0), text,
            hover: Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF), pressed: Color.FromArgb(0x0D, 0xFF, 0xFF, 0xFF));
        SetButtonPalette(QuickSettingsButton, Color.FromArgb(0, 0, 0, 0), text,
            hover: Color.FromArgb(0x14, 0xFF, 0xFF, 0xFF), pressed: Color.FromArgb(0x0D, 0xFF, 0xFF, 0xFF));
        // Send is a quiet disc until there is something to send, then the accent.
        SetButtonPalette(AnswerNoteSend, Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC), Color.FromArgb(0xFF, 0x0B, 0x12, 0x1A),
            hover: Color.FromArgb(0xFF, 0x95, 0xDC, 0xFD), pressed: Color.FromArgb(0xFF, 0x6B, 0xBC, 0xE6),
            disabledFill: quiet, disabledInk: Color.FromArgb(0x80, 0xFF, 0xFF, 0xFF));
    }
    private async void NameSpeaker_Click(object sender, RoutedEventArgs e) {
        if (sender is not Button { Tag: TranscriptItem item }) return;
        var name = new TextBox { Header = "Speaker name (blank resets label)", Text = item.SpeakerName ?? "", MaxLength = 80 };
        var all = new CheckBox { Content = "Apply to this detected voice", IsChecked = item.SpeakerIdentityId != null, IsEnabled = item.SpeakerIdentityId != null };
        var form = new StackPanel { Spacing = 12 }; form.Children.Add(name); form.Children.Add(all); form.Children.Add(new TextBlock { Text = "Voice detection can be wrong. Correct individual turns when needed.", TextWrapping = TextWrapping.Wrap });
        var dialog = new ContentDialog { XamlRoot = MainContainer.XamlRoot, Title = "Speaker label", Content = form, PrimaryButtonText = "Save label", CloseButtonText = "Cancel" };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary) EventBus.Shared.PublishSpeakerLabel(item.TurnId, name.Text.Trim(), all.IsChecked == true);
    }

    private void MeetingAction_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string key }) ViewModel.RequestIntentResponseCommand.Execute(key);
    }

    // ── Answer controls (macOS AnswerControls.swift parity) ──────

    private string _questionBeforeCorrection = string.Empty;

    /// <summary>Edit the question in place when the transcription misheard a word.</summary>
    private void FixQuestion_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.CanCorrectQuestion) return;
        _questionBeforeCorrection = ViewModel.ActiveQuestionLine;
        QuestionCorrectionBox.Text = _questionBeforeCorrection;
        QuestionLine.Visibility = Visibility.Collapsed;
        QuestionCorrectionPanel.Visibility = Visibility.Visible;
        ReanswerButton.IsEnabled = false;
        QuestionCorrectionBox.Focus(FocusState.Programmatic);
        QuestionCorrectionBox.SelectAll();
    }

    private void CloseQuestionCorrection()
    {
        QuestionCorrectionPanel.Visibility = Visibility.Collapsed;
        QuestionLine.Visibility = Visibility.Collapsed;
    }

    private void QuestionCorrectionBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        var clean = QuestionCorrectionBox.Text.Trim();
        ReanswerButton.IsEnabled = clean.Length > 0 && clean != _questionBeforeCorrection;
    }

    private void QuestionCorrectionBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter && ReanswerButton.IsEnabled) { e.Handled = true; Reanswer_Click(sender, e); }
        else if (e.Key == Windows.System.VirtualKey.Escape) { e.Handled = true; CloseQuestionCorrection(); }
    }

    private void CancelQuestionCorrection_Click(object sender, RoutedEventArgs e) => CloseQuestionCorrection();

    private void Reanswer_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.CorrectQuestion(QuestionCorrectionBox.Text);
        CloseQuestionCorrection();
    }

    private void ShortcutCheatSheet_Tapped(object sender, Microsoft.UI.Xaml.Input.TappedRoutedEventArgs e) =>
        ViewModel.IsCheatSheetOpen = false;

    /// <summary>
    /// Ctrl+Alt+J / K: page a long answer without the mouse, keeping a few lines of the last view on
    /// screen so the eye does not lose its place (macOS scrollsFromKeyboard).
    /// </summary>
    /// <summary>Alt+Left / Right: the earlier or newer answer, the same as the pager arrows.</summary>
    public void BrowseAnswer(int step)
    {
        ViewModel.IsExpanded = true;
        var command = step < 0 ? ViewModel.PrevResponseCommand : ViewModel.NextResponseCommand;
        if (command.CanExecute(null)) command.Execute(null);
    }

    public void ScrollAnswer(int step)
    {
        ViewModel.IsExpanded = true;
        if (ResponseScrollViewer is not { } scroll || scroll.ScrollableHeight <= 0) return;
        var target = Math.Clamp(scroll.VerticalOffset + step * scroll.ViewportHeight * 0.8, 0, scroll.ScrollableHeight);
        scroll.ChangeView(null, target, null, AnimationHelper.ReducedMotion);
    }

    /// <summary>Ctrl+Alt+N: open the overlay and put the cursor in the note field.</summary>
    public void FocusAnswerNote()
    {
        ViewModel.IsExpanded = true;
        ViewModel.BeginComposingNote();
        Activate();
        DispatcherQueue.TryEnqueue(() => AnswerNoteBox.Focus(FocusState.Keyboard));
    }

    private void SendAnswerNote()
    {
        var text = AnswerNoteBox.Text;
        var area = AreaCaptureService.Shared;
        if (!ViewModel.CanSendNote) return;
        if (area.AttachmentBase64 is { } image)
        {
            // Same gate as any capture read (credits, cooldown, hourly cap). The
            // screenshots stay in the tray when it refuses.
            if (CaptureBilling.TryBegin(CaptureBilling.Kind.Vision) is { } reason)
            {
                area.Report(reason);
                return;
            }
            ViewModel.AskAboutImage(text, image);
            area.Clear();
        }
        else
        {
            if (string.IsNullOrWhiteSpace(text)) return;
            ViewModel.SendNote(text);
        }
        AnswerNoteBox.Text = string.Empty;
    }

    private void SelectArea_Click(object sender, RoutedEventArgs e) => AreaCaptureService.Shared.SelectArea();

    private void RemoveAttachment_Click(object sender, RoutedEventArgs e) => AreaCaptureService.Shared.Clear();

    private bool _hadAttachment;

    /// <summary>Attachment tray, error, placeholder and Send state (macOS AnswerComposer).</summary>
    private async void UpdateComposer()
    {
        var area = AreaCaptureService.Shared;
        bool hasAttachment = area.AttachmentJpeg is not null;
        AttachmentTray.Visibility = hasAttachment ? Visibility.Visible : Visibility.Collapsed;
        AreaErrorText.Text = area.ErrorMessage ?? string.Empty;
        AreaErrorText.Visibility = area.ErrorMessage is null ? Visibility.Collapsed : Visibility.Visible;
        SelectAreaButton.IsEnabled = !area.IsSelecting && area.CanAddAttachment;
        ReadStackButton.IsEnabled = string.IsNullOrWhiteSpace(AnswerNoteBox.Text);
        var count = area.Attachments.Count;
        AttachmentTitle.Text = count == 1 ? "1 screenshot" : $"{count} screenshots";
        AttachmentDetail.Text = area.CanAddAttachment
            ? "Ask about it, or press Send. Add screenshot adds another (up to 4)."
            : "Ask about them, or press Send. That's the most for one question.";
        // At rest in a meeting the composer is one quiet line (macOS AnswerComposer.isAtRest): the
        // screenshot and quick-settings buttons return on hover, focus, or once something is typed.
        bool atRest = ViewModel.IsListening && !_isComposerFocused && !_isComposerHovered
            && string.IsNullOrEmpty(AnswerNoteBox.Text) && !hasAttachment && !area.IsSelecting
            && QuickSettingsFlyout is not { IsOpen: true };
        // Always laid out, only painted when wanted (macOS ControlReveal): collapsing them resized
        // the field and moved the row on every hover. Opacity eases through OpacityTransition.
        // The box breathes out under the pointer (macOS AnswerComposer): scale from the bottom edge,
        // never padding, so the chips above never move. Eased by the border's ScaleTransition.
        AnswerNoteBorder.CenterPoint = new System.Numerics.Vector3((float)AnswerNoteBorder.ActualWidth / 2, (float)AnswerNoteBorder.ActualHeight, 0);
        var breathe = atRest ? 0.985f : 1f;
        AnswerNoteBorder.Scale = new System.Numerics.Vector3(breathe, breathe, 1);
        foreach (var button in new UIElement[] { SelectAreaButton, QuickSettingsButton })
        {
            button.Opacity = atRest ? 0 : 1;
            button.IsHitTestVisible = !atRest;
        }
        // One placeholder in a meeting, whatever the pointer does: swapping it on hover changed
        // the words under the cursor.
        AnswerNoteBox.PlaceholderText = hasAttachment
            ? (count > 1 ? "Ask about these screenshots, or just press Send" : "Ask about this screenshot, or just press Send")
            : ViewModel.IsListening ? $"Ask, or steer this answer ({ShortcutCatalog.Label("note")})"
            : ViewModel.AnswerNotePlaceholder;
        AnswerNoteSend.IsEnabled = ViewModel.CanSendNote && (hasAttachment || !string.IsNullOrWhiteSpace(AnswerNoteBox.Text));
        if (hasAttachment && count != _attachmentCount && area.AttachmentJpeg is { } jpeg)
        {
            // A fresh capture means the user is about to ask about it.
            ViewModel.BeginComposingNote();
            AnswerNoteBox.Focus(FocusState.Keyboard);
            try
            {
                using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
                await stream.WriteAsync(System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsBuffer(jpeg));
                stream.Seek(0);
                var bitmap = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
                await bitmap.SetSourceAsync(stream);
                AttachmentThumb.Source = bitmap;
            }
            catch { /* the tray still says an area is attached */ }
        }
        if (!hasAttachment) AttachmentThumb.Source = null;
        UpdateCaptureStackBadge(count, grew: count > _attachmentCount);
        // Make room for the screenshot row as it appears, and give it back when the last goes.
        if (hasAttachment != _hadAttachment && ViewModel.IsExpanded && !ViewModel.ShowMeetingReport && !ViewModel.ShowCodePanel)
        {
            if (!hasAttachment) _automaticExpandedHeight = 0;
            AnimateWindowHeight(ResolveExpandedHeight(), TimeSpan.FromMilliseconds(280));
        }
        _hadAttachment = hasAttachment;
        _attachmentCount = count;
    }

    private void ReadStack_Click(object sender, RoutedEventArgs e) => _ = _screenCapture.AnalyzeStackAsync();

    // ── Capture toolbar (macOS CaptureOptionsButton parity) ──

    private void CaptureWindow_Click(object sender, RoutedEventArgs e) => _ = _screenCapture.BeginCaptureAsync(stackOnly: false);

    private void CaptureOptionsFlyout_Opening(object sender, object e)
    {
        int count = AreaCaptureService.Shared.Attachments.Count;
        CaptureOptionRecapture.IsEnabled = _screenCapture.CanRecapture;
        CaptureOptionLastReading.Visibility = _screenCapture.CanReopen ? Visibility.Visible : Visibility.Collapsed;
        CaptureOptionStackRows.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        CaptureOptionReadStackLabel.Text = count > 1 ? $"Read {count} as one" : "Read as one";
    }

    /// <summary>Close the flyout first so it is not in the frozen picker shot.</summary>
    private void RunCaptureOption(Action action)
    {
        CaptureOptionsFlyout.Hide();
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => action());
    }

    private void CaptureOptionRead_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.BeginCaptureAsync(stackOnly: false));
    private void CaptureOptionStack_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.BeginCaptureAsync(stackOnly: true));
    private void CaptureOptionLastReading_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _screenCapture.ReopenLast());
    private void CaptureOptionRecapture_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.RecaptureLastAsync());
    private void CaptureOptionReadStack_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => _ = _screenCapture.AnalyzeStackAsync());
    private void CaptureOptionClearStack_Click(object sender, RoutedEventArgs e) =>
        RunCaptureOption(() => AreaCaptureService.Shared.Clear());

    /// <summary>
    /// The stack count on the options button. A new shot pops the badge and sends a
    /// ring out of the button — the micro-animation that replaced the status text.
    /// </summary>
    private Microsoft.UI.Xaml.Media.Brush? _restingCaptureGlyphBrush;

    private void UpdateCaptureStackBadge(int count, bool grew)
    {
        CaptureStackBadge.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        CaptureStackBadgeText.Text = count.ToString(System.Globalization.CultureInfo.InvariantCulture);
        // Foreground first: AppIcon rebuilds its glyph on a Glyph change, picking it up.
        _restingCaptureGlyphBrush ??= CaptureOptionsGlyph.Foreground;
        CaptureOptionsGlyph.Foreground = count > 0 ? CaptureStackBadge.Background : _restingCaptureGlyphBrush;
        // Always the stack, never "···": it read as a second settings menu (macOS CaptureOptionsButton).
        CaptureOptionsGlyph.Glyph = "ph:browsers";
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(CaptureOptionsButton, count > 0 ? $"Capture options, {count} in stack" : "Capture options");
        if (!grew || count == 0 || AnimationHelper.ReducedMotion) return;

        var storyboard = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        void Animate(DependencyObject target, string property, double from, double to, int milliseconds, Microsoft.UI.Xaml.Media.Animation.EasingFunctionBase easing)
        {
            var animation = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = from, To = to, Duration = TimeSpan.FromMilliseconds(milliseconds), EasingFunction = easing,
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(animation, target);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(animation, property);
            storyboard.Children.Add(animation);
        }
        var pop = new Microsoft.UI.Xaml.Media.Animation.ElasticEase { Oscillations = 1, Springiness = 5, EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut };
        var fade = new Microsoft.UI.Xaml.Media.Animation.CubicEase { EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut };
        Animate(CaptureStackBadgeScale, "ScaleX", 1.45, 1.0, 420, pop);
        Animate(CaptureStackBadgeScale, "ScaleY", 1.45, 1.0, 420, pop);
        Animate(CaptureStackRippleScale, "ScaleX", 1.0, 1.8, 550, fade);
        Animate(CaptureStackRippleScale, "ScaleY", 1.0, 1.8, 550, fade);
        Animate(CaptureStackRipple, "Opacity", 0.9, 0.0, 550, fade);
        storyboard.Begin();
    }

    private int _attachmentCount;

    private void OnAreaCaptureChanged() => DispatcherQueue.TryEnqueue(UpdateComposer);

    /// <summary>
    /// Settings you change mid-meeting, one click from the composer (macOS QuickSettingsPanel).
    /// The overlay sits right behind the flyout, so opacity and text size preview live.
    /// </summary>
    /// <summary>
    /// The few settings worth changing mid-meeting (macOS QuickSettingsPanel): when to
    /// answer, which AI model answers, opacity and text size. Screen-sharing visibility is a
    /// Settings choice, not a mid-meeting one.
    /// </summary>
    private void QuickSettingsFlyout_Opening(object sender, object e)
    {
        // Mirrors macOS QuickSettingsPanel row for row: same sections, dividers, icons,
        // sizes and colours, so the two apps' popovers read as one design.
        var prefs = AppPreferences.Shared;
        var orange = Color.FromArgb(0xFF, 0xFF, 0x55, 0x00);
        var info = Color.FromArgb(0xFF, 0x7D, 0xD3, 0xFC);
        var panel = new StackPanel { Spacing = 10, Width = 280 };
        TextBlock Caption(string text) => new() { Text = text.ToUpperInvariant(), FontSize = 10, FontWeight = Microsoft.UI.Text.FontWeights.Bold, CharacterSpacing = 80, Opacity = 0.6 };
        TextBlock Label(string text) => new() { Text = text, FontSize = 13, VerticalAlignment = VerticalAlignment.Center };
        FontIcon RowIcon(string glyph) => new() { Glyph = glyph, FontSize = 12, Width = 18, Opacity = 0.6, VerticalAlignment = VerticalAlignment.Center };
        StackPanel Section(string title, params UIElement[] content)
        {
            var section = new StackPanel { Spacing = 6 };
            section.Children.Add(Caption(title));
            foreach (var item in content) section.Children.Add(item);
            return section;
        }
        Border Divider() => new() { Height = 1, Background = new SolidColorBrush(Color.FromArgb(0x26, 0x80, 0x80, 0x80)) };

        // When to answer: check-circle rows with a soft orange fill on the selected one.
        var modeRows = new StackPanel { Spacing = 0 };
        var rowParts = new System.Collections.Generic.List<(string Option, Border Fill, FontIcon Check, TextBlock Title)>();
        void ShowMode()
        {
            var current = ReplyModePolicy.Key(ReplyModePolicy.Parse(prefs.ReplyMode));
            foreach (var row in rowParts)
            {
                var on = row.Option == current;
                row.Fill.Background = new SolidColorBrush(on ? Color.FromArgb(0x17, 0xFF, 0x55, 0x00) : Colors.Transparent);
                row.Check.Glyph = on ? "" : "";
                if (on) row.Check.Foreground = new SolidColorBrush(orange);
                else row.Check.ClearValue(IconElement.ForegroundProperty);
                row.Check.Opacity = on ? 1 : 0.6;
                row.Title.FontWeight = on ? Microsoft.UI.Text.FontWeights.Medium : Microsoft.UI.Text.FontWeights.Normal;
            }
        }
        foreach (var option in ReplyModePolicy.Modes)
        {
            var key = ReplyModePolicy.Key(option);
            var check = new FontIcon { FontSize = 13, VerticalAlignment = VerticalAlignment.Center };
            var title = Label(ReplyModePolicy.Title(option));
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 9 };
            content.Children.Add(check);
            content.Children.Add(title);
            var fill = new Border { CornerRadius = new CornerRadius(7), Padding = new Thickness(8, 4, 8, 4), Child = content };
            var button = new Button
            {
                Content = fill, Padding = new Thickness(0), BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Colors.Transparent),
                HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            };
            ToolTipService.SetToolTip(button, ReplyModePolicy.Detail(option));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, ReplyModePolicy.Title(option));
            button.Click += (_, _) => { prefs.ReplyMode = key; ShowMode(); };
            rowParts.Add((key, fill, check, title));
            modeRows.Children.Add(button);
        }
        ShowMode();
        panel.Children.Add(Section("When to answer", modeRows));
        panel.Children.Add(Divider());

        // The same list, labels and plan locks as Settings › AI Intelligence.
        var sub = SubscriptionService.Shared;
        bool Selectable(string raw) => sub.CurrentPlan is null || sub.IsModelAllowed(raw);
        var modelBox = new MeetingFlow.WinUI.Controls.RoundedComboBox { HorizontalAlignment = HorizontalAlignment.Stretch, FontSize = 13 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(modelBox, "Answer model");
        var currentModel = sub.EffectiveModel(prefs.SelectedModel);
        foreach (var raw in AppConfig.SelectableAnswerModels)
        {
            var suffix = Selectable(raw) ? "" : AppConfig.IsPremiumAnswerModel(raw) ? " (Premium)" : " (Locked)";
            var item = new ComboBoxItem { Content = AppConfig.AnswerModelDisplayName(raw) + suffix, Tag = raw, IsEnabled = Selectable(raw) };
            modelBox.Items.Add(item);
            if (raw == currentModel) modelBox.SelectedItem = item;
        }
        modelBox.SelectionChanged += (_, _) =>
        {
            if (modelBox.SelectedItem is ComboBoxItem { Tag: string raw }) prefs.SelectedModel = sub.EffectiveModel(raw);
        };
        panel.Children.Add(Section("AI model", modelBox));
        panel.Children.Add(Divider());

        // Opacity: one row of icon, label, slider, value. The slider's ends speak for themselves.
        var opacityValue = new TextBlock { FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center, MinWidth = 34, TextAlignment = TextAlignment.Right };
        var opacityRow = new Grid { ColumnSpacing = 10 };
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        opacityRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        opacityRow.Children.Add(RowIcon(""));
        var opacityLabel = Label("Opacity"); Grid.SetColumn(opacityLabel, 1); opacityRow.Children.Add(opacityLabel);
        var opacity = new Slider { Minimum = 0.2, Maximum = 1.0, StepFrequency = 0.05, Value = Math.Clamp(prefs.OverlayOpacity, 0.2, 1.0), VerticalAlignment = VerticalAlignment.Center };
        ToolTipService.SetToolTip(opacity, "Lower is more see-through");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(opacity, "Overlay opacity");
        Grid.SetColumn(opacity, 2); opacityRow.Children.Add(opacity);
        Grid.SetColumn(opacityValue, 3); opacityRow.Children.Add(opacityValue);
        opacityValue.Text = $"{(int)Math.Round(opacity.Value * 100)}%";
        opacity.ValueChanged += (_, args) => { prefs.OverlayOpacity = args.NewValue; opacityValue.Text = $"{(int)Math.Round(args.NewValue * 100)}%"; };

        // Text size: icon, label, then round − / + steppers around the value.
        var size = new TextBlock { FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center, MinWidth = 38, TextAlignment = TextAlignment.Center };
        Button? minus = null, plus = null;
        void ShowSize()
        {
            size.Text = $"{(int)prefs.TranscriptFontSize} pt";
            if (minus is not null) { minus.IsEnabled = prefs.TranscriptFontSize > 10; minus.Opacity = minus.IsEnabled ? 1 : 0.4; }
            if (plus is not null) { plus.IsEnabled = prefs.TranscriptFontSize < 24; plus.Opacity = plus.IsEnabled ? 1 : 0.4; }
        }
        Button Step(string glyph, string name, double delta)
        {
            var button = new Button
            {
                Content = new FontIcon { Glyph = glyph, FontSize = 10 },
                Width = 22, Height = 22, MinWidth = 0, MinHeight = 0, Padding = new Thickness(0),
                CornerRadius = new CornerRadius(11), BorderThickness = new Thickness(0),
                Background = new SolidColorBrush(Color.FromArgb(0x14, 0x80, 0x80, 0x80)),
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, name);
            button.Click += (_, _) => { prefs.TranscriptFontSize = Math.Clamp(prefs.TranscriptFontSize + delta, 10, 24); ShowSize(); };
            return button;
        }
        var sizeRow = new Grid { ColumnSpacing = 10 };
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        sizeRow.Children.Add(RowIcon(""));
        var sizeLabel = Label("Text size"); Grid.SetColumn(sizeLabel, 1); sizeRow.Children.Add(sizeLabel);
        minus = Step("", "Smaller text", -1); Grid.SetColumn(minus, 2); sizeRow.Children.Add(minus);
        Grid.SetColumn(size, 3); sizeRow.Children.Add(size);
        plus = Step("", "Larger text", 1); Grid.SetColumn(plus, 4); sizeRow.Children.Add(plus);
        ShowSize();
        panel.Children.Add(Section("Overlay", opacityRow, sizeRow));

        // Gear + link in the info blue, no divider above it (macOS parity).
        var linkContent = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
        linkContent.Children.Add(new FontIcon { Glyph = "", FontSize = 12, Foreground = new SolidColorBrush(info) });
        linkContent.Children.Add(new TextBlock { Text = "All settings and shortcuts", FontSize = 12, FontWeight = Microsoft.UI.Text.FontWeights.Medium, Foreground = new SolidColorBrush(info) });
        var all = new HyperlinkButton { Content = linkContent, Padding = new Thickness(0) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(all, "All settings and shortcuts");
        all.Click += (_, _) => _ = Windows.System.Launcher.LaunchUriAsync(new Uri("meetingflow://settings/appearance"));
        panel.Children.Add(all);

        var dark = ThemeManager.IsDark;
        var stroke = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(1, 1) };
        stroke.GradientStops.Add(new GradientStop { Color = dark ? Color.FromArgb(0x30, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0xD9, 0xFF, 0xFF, 0xFF), Offset = 0.0 });
        stroke.GradientStops.Add(new GradientStop { Color = dark ? Color.FromArgb(0x08, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x1A, 0x11, 0x18, 0x27), Offset = 1.0 });
        var popoverBg = RootGrid.Resources.TryGetValue("GlassPopoverBg", out var bgObj) && bgObj is Brush b
            ? b
            : new SolidColorBrush(dark ? Color.FromArgb(0xFB, 0x11, 0x13, 0x18) : Color.FromArgb(0xFA, 0xFC, 0xFC, 0xFE));
        var card = new Border
        {
            CornerRadius = new CornerRadius(16),
            Padding = new Thickness(14, 12, 14, 12),
            BorderThickness = new Thickness(1),
            Background = popoverBg,
            BorderBrush = stroke,
            Child = new ScrollViewer { Content = panel, MaxHeight = 640, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }
        };
        QuickSettingsFlyout.Content = card;
    }

    private void AnswerNoteBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter) { e.Handled = true; SendAnswerNote(); }
        else if (e.Key == Windows.System.VirtualKey.Escape)
        {
            e.Handled = true;
            AnswerNoteBox.Text = string.Empty;
            ViewModel.EndComposingNote();
        }
    }

    private void AnswerNoteBox_TextChanged(object sender, TextChangedEventArgs e) => UpdateComposer();

    /// <summary>The composer lifts and takes the accent line while it is being typed in (macOS AnswerComposer).</summary>
    private bool _isComposerFocused;

    private void SetComposerFocused(bool focused)
    {
        _isComposerFocused = focused;
        if (AnswerNoteBorder is null) return;
        var dark = ThemeManager.IsDark;
        Color Primary(double alpha) => dark
            ? Color.FromArgb((byte)Math.Round(alpha * 255), 0xFF, 0xFF, 0xFF)
            : Color.FromArgb((byte)Math.Round(alpha * 255), 0x11, 0x18, 0x27);
        if (AnswerNoteFocusHalo is not null)
        {
            AnswerNoteFocusHalo.BorderBrush = new SolidColorBrush(Primary(0.07));
            AnswerNoteFocusHalo.Opacity = focused ? 1 : 0;
        }
        if (focused)
        {
            var focusStroke = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(1, 1) };
            focusStroke.GradientStops.Add(new GradientStop { Color = Primary(0.42), Offset = 0.0 });
            focusStroke.GradientStops.Add(new GradientStop { Color = Primary(0.10), Offset = 0.45 });
            focusStroke.GradientStops.Add(new GradientStop { Color = Primary(0.22), Offset = 1.0 });
            AnswerNoteBorder.BorderBrush = focusStroke;
        }
        else
        {
            var restStroke = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0, 1) };
            restStroke.GradientStops.Add(new GradientStop { Color = Primary(0.17), Offset = 0.0 });
            restStroke.GradientStops.Add(new GradientStop { Color = Primary(0.06), Offset = 1.0 });
            AnswerNoteBorder.BorderBrush = restStroke;
        }
        AnswerNoteBorder.Background = new SolidColorBrush(Primary(focused ? 0.075 : 0.055));
    }

    private bool _isComposerHovered;

    private void AnswerNoteBorder_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _isComposerHovered = true;
        UpdateComposer();
    }

    private void AnswerNoteBorder_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        _isComposerHovered = false;
        UpdateComposer();
    }

    private void AnswerNoteBox_GotFocus(object sender, RoutedEventArgs e)
    {
        SetComposerFocused(true);
        UpdateComposer();
    }

    private void AnswerNoteBox_LostFocus(object sender, RoutedEventArgs e)
    {
        SetComposerFocused(false);
        UpdateComposer();
        if (string.IsNullOrWhiteSpace(AnswerNoteBox.Text) && AreaCaptureService.Shared.AttachmentJpeg is null) ViewModel.EndComposingNote();
    }

    private void AnswerNoteSend_Click(object sender, RoutedEventArgs e) => SendAnswerNote();

    private double? _horizontalCenterPhysical;
    /// <summary>The bar keeps the selected layout's width, as on macOS, so collapsing never shifts it.</summary>
    private int CompactBarWidth => Math.Max(ExpandedTargetWidth, OverlayLayoutPolicy.SingleColumnWidth);

    /// <summary>The transcript folded to a ticker above a full-width answer (macOS overlayTranscriptMode).</summary>
    // Layout previews always use the macOS default, whatever the saved preference is, so captures compare.
    private static bool UsesSingleColumn => RuntimeLaunchOptions.LayoutPreview || AppPreferences.Shared.OverlayTranscriptMode != "column";

    /// <summary>One column: fixed at the macOS width. Two columns: the user's saved width.</summary>
    private int ExpandedTargetWidth => UsesSingleColumn
        ? OverlayLayoutPolicy.SingleColumnWidth
        : (int)OverlayLayoutPolicy.PreferredWidth(AppPreferences.Shared.OverlayWidth);

    private int MeasureBarOnlyWidth()
    {
        var preferred = (int)OverlayLayoutPolicy.PreferredWidth(AppPreferences.Shared.OverlayWidth);
        if (ExpandedBar?.Child is not Grid grid) return preferred;
        // Infinite width: the flexible gap collapses to its minimum, so this is the content
        // alone and does not depend on the window's current width (no resize feedback loop).
        grid.Measure(new Size(double.PositiveInfinity, OverlayLayoutPolicy.BarHeight));
        var width = (int)Math.Ceiling(grid.DesiredSize.Width + ExpandedBar.Padding.Left + ExpandedBar.Padding.Right) + 6;
        return Math.Clamp(width, OverlayLayoutPolicy.MinimizedLiveWidth, preferred);
    }
    private const int MinExpandedWidth = OverlayLayoutPolicy.MinWidth;
    private const int MinimizedBarWidthIdle = OverlayLayoutPolicy.MinimizedWidth;
    private const int MinimizedBarWidthListening = OverlayLayoutPolicy.MinimizedLiveWidth;

    private int MinimizedBarWidth =>
        ViewModel.IsListening ? MinimizedBarWidthListening : MinimizedBarWidthIdle;
    private const int CompactBarHeight = 44;
    private const int MinimizedBarHeight = OverlayLayoutPolicy.MinimizedBarHeight;
    /// <summary>macOS OverlayWindowLayout.minHeight — the floor a user may drag down to.</summary>
    private const int MinExpandedHeight = 260;

    /// <summary>
    /// macOS OverlayWindowLayout.defaultHeight — what the overlay opens at when nothing has
    /// been saved. The old code reused the 240pt idle floor as the default, so the panel always
    /// opened at its smallest possible size and every session started with clipped content.
    /// </summary>
    private const int DefaultExpandedHeight = OverlayLayoutPolicy.DefaultHeight;
    private const int MinReportHeight = (int)ReportWindowLayout.PreferredHeight;

    // ── Canonical corner radii (single source of truth) ──
    // These MUST stay ≤ half the corresponding bar height, otherwise the GDI
    // window region (CreateRoundRectRgn) degenerates and clips the top/bottom
    // edge, exposing the bare black HWND surface as a "black border". The XAML
    // CornerRadius and the GDI region radius are always driven from these values
    // so the visible pill shape and the physical clip stay pixel-aligned.
    //   Compact bar  = 44px tall → 22 max
    //   Minimized    = 32px tall → 16 max
    //   Expanded     = tall card → 22 (matches macOS large container)
    private const int CompactBarRadius = 22;
    private const int MinimizedBarRadius = MinimizedBarHeight / 2;
    private const int ExpandedRadius = OverlayLayoutPolicy.ExpandedRadius;

    /// <summary>
    /// The height the expanded overlay should use: the user's saved size when they have
    /// actually chosen one, otherwise macOS's default rather than the bare minimum.
    /// </summary>
    /// <remarks>
    /// This used to be <c>Math.Max(MinExpandedHeight, saved)</c> at three call sites, which
    /// meant an unset or floor-valued preference resolved to the smallest legal window. The
    /// overlay therefore opened at its minimum every time and the content looked cut off.
    /// </remarks>
    private int ResolveExpandedHeight()
    {
        var content = Math.Max(_screenCapture.IsBusy ? 0 : _automaticExpandedHeight, OverlayLayoutPolicy.ContentHeight(
            RuntimeLaunchOptions.LayoutPreview ? double.NaN : AppPreferences.Shared.OverlayHeight, // previews ignore this PC's saved height
            ViewModel.HasTranscriptContent, ViewModel.HasResponse,
            ViewModel.ShowCodePanel, !_screenCapture.IsBusy && (_screenCapture.HasScreenContext || _screenCapture.HasCodeResult),
            CodePanel?.WantedHeight ?? 0));
        // Screenshots waiting in the composer add a row on top of the chips and the field; without
        // room for it the pinned composer overflowed the bottom of a short window after a resume.
        if (!ViewModel.ShowCodePanel && AreaCaptureService.Shared.Attachments.Count > 0)
            content = Math.Max(content, OverlayLayoutPolicy.AttachmentComposerHeight);
        return content
            + (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0);
    }

    /// <summary>
    /// Sizes the window for the capture panel: tall enough to show everything the panel's body
    /// wants (a long solution is no longer left half hidden behind a scroll bar), up to the
    /// screen's limit, eased like the window growing for a long answer. Tells the panel how much
    /// room it was given, so it never draws taller than the window.
    /// </summary>
    private void FitWindowToCodePanel()
    {
        if (_closed || CodePanel is null || !ViewModel.IsExpanded || !ViewModel.ShowCodePanel || _isResizing) return;
        var area = GetLogicalWorkArea(AppWindow);
        var width = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
        var fitted = OverlayLayoutPolicy.Fit(width, Math.Min(OverlayLayoutPolicy.MaxHeight, ResolveExpandedHeight()), area.Width, area.Height);
        var chrome = ViewModel.HasTranscriptContent ? OverlayLayoutPolicy.CodeWithTranscriptChrome : OverlayLayoutPolicy.CodeOnlyChrome;
        CodePanel.MaximumContentHeight = Math.Max(130, fitted.Height - (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0) - chrome);
        AnimateWindowHeight(fitted.Height, TimeSpan.FromMilliseconds(280));
    }

    private int _automaticExpandedHeight;
    private bool _contentSizingQueued;
    private bool _closed;
    private double _responseExtentAtResize;
    private double _transcriptExtentAtResize;

    private void ScheduleContentSizing()
    {
        if (_closed || _contentSizingQueued || !ViewModel.IsExpanded || ViewModel.ShowMeetingReport || _isResizing) return;
        _contentSizingQueued = true;
        DispatcherQueue.TryEnqueue(() =>
        {
            _contentSizingQueued = false;
            GrowForContent();
        });
    }

    private void GrowForContent()
    {
        if (_closed || !ViewModel.IsExpanded || ViewModel.ShowMeetingReport || ViewModel.ShowCodePanel || _isResizing || _isAnimatingHeight) return;
        var area = GetLogicalWorkArea(AppWindow);
        var height = AppWindow.Size.Height / RasterizationScale;
        var responseGrowth = ViewModel.HasResponse && ActiveResponseContent.ActualHeight > _responseExtentAtResize
            ? Math.Max(0, ActiveResponseContent.ActualHeight - ResponseScrollViewer.ViewportHeight) : 0;
        var transcriptGrowth = ViewModel.HasTranscriptContent && TranscriptScrollViewer.ExtentHeight > _transcriptExtentAtResize
            ? Math.Max(0, TranscriptScrollViewer.ExtentHeight - TranscriptScrollViewer.ViewportHeight) : 0;
        var compactCap = Math.Min(OverlayLayoutPolicy.TranscriptOnlyMaximumHeight, area.Height * 0.5);
        var transcriptNeed = Math.Min(compactCap, height + transcriptGrowth);
        var responseNeed = responseGrowth > 1 ? height + responseGrowth : 0;
        var proposed = Math.Max(ResolveExpandedHeight(), Math.Max(transcriptNeed, responseNeed));
        var fitted = OverlayLayoutPolicy.Fit((int)Math.Round(AppWindow.Size.Width / RasterizationScale),
            (int)Math.Ceiling(Math.Min(OverlayLayoutPolicy.MaxHeight, proposed)), area.Width, area.Height);
        if (fitted.Height <= height + 1) return;
        _automaticExpandedHeight = fitted.Height - (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0);
        AnimateWindowHeight(fitted.Height, TimeSpan.FromMilliseconds(280));
    }

    /// <summary>The corner radius that matches the current bar state.</summary>
    private int CurrentCornerRadius =>
        _appearanceDemoActive || ViewModel.IsExpanded ? ExpandedRadius
        : ViewModel.IsBarMinimized ? MinimizedBarRadius
        : CompactBarRadius;

    public OverlayViewModel ViewModel { get; }

    // Screen-capture pipeline VM (capture → analyze → solve) mirrored into the code panel.
    private readonly ScreenCaptureViewModel _screenCapture;

    // Resize state
    private bool _isResizing;
    private Point _resizeStartPointer;
    private Windows.Graphics.SizeInt32 _resizeStartSize;

    // Manual drag state. Native caption dragging is disabled so the window can be borderless.
    private bool _isDraggingWindow;
    private UIElement? _dragSource;
    private PointInt32 _lastDragCursor;

    // Composition for orb animations
    private Compositor? _compositor;

    // True when the window got real acrylic behind it; drives how heavy the XAML scrim needs
    // to be for the panel to stay legible.
    private bool _hasShapedBackdrop;

    // True when the window surface itself is per-pixel transparent, so XAML owns the shape.
    // False means the surface is opaque and the shape must be cut with a GDI region.
    private bool _isSurfaceTransparent;

    // ── Height animation (macOS spring(0.4, 0.8) parity) ──
    // We animate the WINDOW height ourselves because SetWindowPos is instant.
    // Without this, expanding the overlay snaps the window to its target height
    // in a single frame while the content slides in over 280ms — that mismatch
    // is what reads as "the overlay is growing" to the user.
    private DispatcherTimer? _heightAnimTimer;
    private DispatcherTimer? _teleprompterTimer;
    private double _heightAnimStart;
    private double _heightAnimTarget;
    private int _heightAnimWidth;
    private System.Diagnostics.Stopwatch? _heightAnimClock;
    private TimeSpan _heightAnimDuration;
    private Action? _heightAnimCompleted;
    private bool _isAnimatingHeight;
    private bool _isMeetingButtonHovered;
    private WindowGeometry? _frameBeforeReport;
    private WindowGeometry? _reportTargetFrame;
    private bool _wasExpandedBeforeReport;

    // Orb colors per state
    private static readonly Color OrbIdle = Color.FromArgb(255, 160, 160, 160);
    private static readonly Color OrbListening = Color.FromArgb(255, 16, 185, 129);  // macOS #10B981
    private static readonly Color OrbProcessing = Color.FromArgb(255, 246, 165, 13);  // macOS orange processing
    private static readonly Color OrbOffline = Color.FromArgb(255, 166, 158, 148);
    private static readonly Color OrbError = Color.FromArgb(255, 255, 95, 86);

    public OverlayWindow()
    {
        ViewModel = new OverlayViewModel();
        _screenCapture = ScreenCaptureViewModel.Shared;
        this.InitializeComponent();
        InitializeOverlayControls();

        Title = "Meeting Flow";

        ObserveWindowActivation();

        var hwnd = ConfigureNativeWindow();

        RestoreInitialWindowState();

        // ── Theme ──
        ThemeManager.Initialize(this);
        ApplyAdaptiveThemeResources();

        // ── Persist size changes; enforce minimum window size ──
        this.SizeChanged += OnSizeChanged;
        OverlayContentBorder.LayoutUpdated += (_, _) => ScheduleContentSizing();

        // ── ViewModel bindings ──
        ViewModel.ExpansionChanged += OnExpansionChanged;
        ViewModel.PropertyChanged += OnViewModelPropertyChanged;

        WireCapturePanel();

        // ── Get compositor for animations ──
        _compositor = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(MainContainer).Compositor;

        WireResizeHandles();

        WireWindowDragging();

        // ── Wire bar minimize handler ──
        ViewModel.BarMinimizedChanged += OnBarMinimizedChanged;

        // ── Apply initial overlay opacity from preferences and listen for changes ──
        ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
        AppPreferences.Shared.PropertyChanged += OnPreferencesChanged;
        UpdateTeleprompterTimer();

        // ── Wire hover animations (macOS scaleEffect + spring parity) ──
        WireHoverAnimations();

        // ── Wire report panel dismiss (macOS MeetingReportView parity) ──
        if (ReportPanel is not null)
        {
            ReportPanel.Dismissed += (_, _) => ViewModel.DismissReport();
            ReportPanel.WindowHandle = hwnd;
        }

        UpdateOrbVisuals();

        ConfigureLayoutPreview();

        // ── Set initial pill shape, no border ──
        // Radius is derived from CurrentCornerRadius so the XAML CornerRadius and
        // code-behind region stay in sync from frame one.
        MainContainer.Loaded += (_, _) => UpdateContainerShape(
            cornerRadius: CurrentCornerRadius,
            showBorder: ViewModel.IsExpanded);
    }

    private void PositionWindowAtTopCenter()
    {
        try
        {
            var appWindow = GetAppWindow();
            if (appWindow is null) return;

            var displayArea = Microsoft.UI.Windowing.DisplayArea.Primary;
            var workArea = displayArea.WorkArea;
            var size = appWindow.Size;
            var topMarginPhysical = (int)Math.Round(20 * RasterizationScale);

            int x = workArea.X + (workArea.Width - size.Width) / 2;
            int y = workArea.Y + topMarginPhysical;
            appWindow.Move(new PointInt32(x, y));
            _horizontalCenterPhysical = x + size.Width / 2.0;
        }
        catch { /* Non-critical positioning */ }
    }

    // ── Drag Region (caption area for the control bar) ───────

    private AppWindow? GetAppWindow()
    {
        try
        {
            var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
            var id = Microsoft.UI.Win32Interop.GetWindowIdFromWindow(hwnd);
            return AppWindow.GetFromWindowId(id);
        }
        catch { return null; }
    }

    /// <summary>
    /// Register the control bar area as the non-client caption drag region.
    /// macOS: isMovableByWindowBackground = true on the NSPanel.
    /// WinUI 3 equivalent: InputNonClientPointerSource.SetRegionRects (WinAppSDK 1.3+).
    /// The bar height is 48px (expanded) or 36px (minimized). Interactive controls
    /// within the region still receive their own pointer events normally.
    /// </summary>
    private void RefreshDragRegion()
    {
        try
        {
            var appWindow = GetAppWindow();
            if (appWindow is null) return;

            var source = InputNonClientPointerSource.GetForWindowId(appWindow.Id);
            source.SetRegionRects(NonClientRegionKind.Caption, Array.Empty<RectInt32>());
        }
        catch { /* Non-critical; fall back to no drag */ }
    }

    private void ControlBarDragArea_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (e.Handled || IsInteractiveElement(e.OriginalSource as DependencyObject))
            return;

        var dragSource = (UIElement)sender;
        var point = e.GetCurrentPoint(dragSource);
        if (!point.Properties.IsLeftButtonPressed)
            return;

        _isDraggingWindow = true;
        _dragSource = dragSource;
        _lastDragCursor = WindowHelper.GetCursorPosition();
        dragSource.CapturePointer(e.Pointer);
        e.Handled = true;
    }

    private void ControlBarDragArea_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_isDraggingWindow)
            return;

        var point = e.GetCurrentPoint(_dragSource ?? ControlBarDragArea);
        if (!point.Properties.IsLeftButtonPressed)
        {
            EndWindowDrag(e.Pointer);
            return;
        }

        var cursor = WindowHelper.GetCursorPosition();
        var dx = cursor.X - _lastDragCursor.X;
        var dy = cursor.Y - _lastDragCursor.Y;
        if (dx != 0 || dy != 0)
        {
            WindowHelper.MoveWindowBy(this, dx, dy);
            _horizontalCenterPhysical = AppWindow.Position.X + AppWindow.Size.Width / 2.0;
            _lastDragCursor = cursor;
        }

        e.Handled = true;
    }

    private void ControlBarDragArea_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        EndWindowDrag(e.Pointer);
        e.Handled = true;
    }

    private void ControlBarDragArea_PointerCanceled(object sender, PointerRoutedEventArgs e) =>
        EndWindowDrag(e.Pointer);

    private void ControlBarDragArea_PointerCaptureLost(object sender, PointerRoutedEventArgs e)
    {
        _isDraggingWindow = false;
        _dragSource = null;
    }

    private void EndWindowDrag(Pointer pointer)
    {
        if (!_isDraggingWindow)
            return;

        _isDraggingWindow = false;
        (_dragSource ?? ControlBarDragArea).ReleasePointerCapture(pointer);
        _dragSource = null;
        _horizontalCenterPhysical = AppWindow.Position.X + AppWindow.Size.Width / 2.0;
    }

    private static bool IsInteractiveElement(DependencyObject? source)
    {
        while (source is not null)
        {
            if (source is ButtonBase or ToggleSwitch or TextBox or ComboBox or ListBoxItem or Slider or FlyoutPresenter)
                return true;

            source = VisualTreeHelper.GetParent(source);
        }

        return false;
    }

    // ── Size Persistence ──────────────────────────────────────

    /// <summary>x:Bind helper — returns Collapsed when value is true, Visible when false.</summary>
    public Visibility InverseVisibility(bool value) =>
        value ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>
    /// The bar during a meeting (macOS liveBarContent): status capsule, Answer, Screen, Hide,
    /// "···" (settings) and a small red stop. The profile, New Session and the big Stop wait
    /// until the meeting ends.
    /// </summary>
    private (bool Live, bool Amber, bool SignedIn, bool Paused)? _liveBarState;
    /// Whether Screen's keycap fits in the live bar alone; refit on meeting start and resize,
    /// never per property change (UpdateControlBarDensity runs on every one).
    private bool _liveScreenKeycapFits = true;

    private void ApplyLiveBarLayout()
    {
        if (LiveStatusCapsule is null) return;
        bool live = ViewModel.IsListening && ViewModel.ShowMeetingButton;
        var amberNow = ViewModel.IsUserPaused || ViewModel.HasUnseenAnswer;
        var state = (live, amberNow, ViewModel.ShowMeetingButton, ViewModel.IsUserPaused);
        if (_liveBarState == state) return;
        _liveBarState = state;
        ExpandedBar.Padding = new Thickness(live ? 8 : 12, 0, live ? 8 : 12, 0);
        LiveStatusCapsule.Visibility = live ? Visibility.Visible : Visibility.Collapsed;
        LiveActionButtons.Visibility = live ? Visibility.Visible : Visibility.Collapsed;
        LiveStopButton.Visibility = live ? Visibility.Visible : Visibility.Collapsed;
        // In a meeting (macOS liveBarContent): status, Answer, Screen, Hide, "···", Stop, Minimize.
        BarLogoMark.Visibility = live ? Visibility.Collapsed : Visibility.Visible;
        // The overlay's tools live on the signed-in bar in and out of a meeting (macOS
        // barHoldsOverlayTools); outside one, Screen joins them.
        LiveReadingToggles.Visibility = ViewModel.ShowMeetingButton && ViewModel.IsAuthenticated ? Visibility.Visible : Visibility.Collapsed;
        IdleScreenButton.Visibility = !live && ViewModel.IsAuthenticated ? Visibility.Visible : Visibility.Collapsed;
        ReadingToggleButtons.Visibility = live ? Visibility.Visible : Visibility.Collapsed;
        MeetingButton.Visibility = !live && ViewModel.ShowMeetingButton ? Visibility.Visible : Visibility.Collapsed;
        if (live) MeetingButtonHalo.Visibility = Visibility.Collapsed;
        LiveScreenButton.Visibility = Visibility.Visible;
        ProfileChipButton.Visibility = live ? Visibility.Collapsed : Visibility.Visible;
        TranscriptButtonTail.Visibility = live ? Visibility.Collapsed : Visibility.Visible;
        SettingsGearIcon.Glyph = live ? "\uE712" : "\uF8B0";
        ToolTipService.SetToolTip(SettingsGearButton, live ? "Settings: stealth mode, transcribe my voice, all settings" : "Settings");

        var amber = ViewModel.IsUserPaused || ViewModel.HasUnseenAnswer;
        var tint = amber ? Color.FromArgb(0xFF, 0xFF, 0x55, 0x00) : Color.FromArgb(0xFF, 0xF8, 0x71, 0x71);
        LiveBarDot.Fill = new SolidColorBrush(tint);
        LiveStatusCapsule.Background = new SolidColorBrush(Color.FromArgb(0x24, tint.R, tint.G, tint.B));
        LiveStatusCapsule.BorderBrush = new SolidColorBrush(Color.FromArgb(0x4D, tint.R, tint.G, tint.B));

        ApplyLivePauseAppearance();
        UpdateComposer();
    }

    private void ApplyLivePauseAppearance()
    {
        // Pause: a solid neutral chip while live; brand orange with a white glyph while
        // paused, so "press here to resume" is the loudest thing in the capsule.
        var paused = ViewModel.IsUserPaused;
        LivePauseChip.Background = new SolidColorBrush(paused ? Color.FromArgb(0xFF, 0xFF, 0x55, 0x00) : Color.FromArgb(0x2B, 0xFF, 0xFF, 0xFF));
        LivePauseChip.BorderBrush = new SolidColorBrush(paused ? Colors.Transparent : Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF));
        if (paused)
        {
            LivePauseGlyph.Foreground = new SolidColorBrush(Colors.White);
            LivePauseKeycap.Background = new SolidColorBrush(Color.FromArgb(0x2E, 0xFF, 0xFF, 0xFF));
            LivePauseKeyText.Foreground = new SolidColorBrush(Color.FromArgb(0xEB, 0xFF, 0xFF, 0xFF));
        }
        else
        {
            LivePauseGlyph.Foreground = (Brush)Application.Current.Resources["TextPrimary"];
            LivePauseKeycap.ClearValue(Border.BackgroundProperty);
            LivePauseKeyText.ClearValue(TextBlock.ForegroundProperty);
        }
    }

    private void UpdateControlBarDensity()
    {
        if (NewSessionLabel is null) return;
        ApplyLiveBarLayout();
        // With only the bar showing, the window is sized to the bar's full content, so the
        // labels and keycaps are decided as if the bar had the standard width.
        // One column lays the bar out the same either way, so Show Transcript never shifts it.
        var width = (ViewModel.IsExpanded && !UsesSingleColumn) || ViewModel.IsBarMinimized
            ? AppWindow.Size.Width / RasterizationScale
            : Math.Max(AppWindow.Size.Width / RasterizationScale, OverlayLayoutPolicy.DefaultWidth);
        // macOS ControlBarDensity: what fits depends on the meeting state. A live bar adds
        // Stop, the timer and Pause, so at the standard width it shows the profile as an
        // icon instead of overflowing.
        bool live = ViewModel.IsListening;
        var labels = width >= (live ? 760 : 680) ? Visibility.Visible : Visibility.Collapsed;
        NewSessionLabel.Visibility = labels;
        TranscriptButtonLabel.Visibility = labels;
        PauseButtonLabel.Visibility = labels;
        MeetingButtonLabel.Visibility = labels;
        MeetingButtonArmedLabel.Visibility = labels;
        // Keycaps (macOS ControlBarDensity.showsKeycaps): Start before a meeting, Pause in one.
        // In a meeting they take the profile name's room, the least needed thing mid-call.
        bool keycaps = labels == Visibility.Visible && width >= (live ? 840 : 860);
        ViewModel.SetBarKeycapsFit(keycaps);
        PauseButtonKeycap.Visibility = keycaps ? Visibility.Visible : Visibility.Collapsed;
        // Windows key names are about twice as long as the Mac's glyphs ("Ctrl+Shift+Space"), so the
        // Transcript cap takes the profile name's room before a meeting, and in one it needs a wider bar.
        // Judged on the window's real width: the density width above is the standard 880 even in the 760 single
        // column, where "Ctrl+Shift+Space" pushed Settings and the collapse button off the right edge.
        var realWidth = AppWindow.Size.Width / RasterizationScale;
        bool transcriptCap = keycaps && (live ? realWidth >= 920 : realWidth >= 860);
        TranscriptKeycap.Visibility = transcriptCap ? Visibility.Visible : Visibility.Collapsed;
        // Same rule whether the answer panel is open or not: a name that appeared only with
        // the panel open moved every bar button sideways on Show Transcript (macOS densityWidth).
        // Before a meeting Screen takes the profile name's room (macOS barHoldsOverlayTools).
        ProfileNameLabel.Visibility = width >= (live ? 860 : 780) && !keycaps && !(ViewModel.IsAuthenticated && !live) ? Visibility.Visible : Visibility.Collapsed;
        // The live status capsule carries the time during a meeting.
        ExpandedElapsedLabel.Visibility = width >= 680 && ViewModel.ShowMeetingElapsed && !ViewModel.IsListening
            ? Visibility.Visible : Visibility.Collapsed;
        // The live bar keeps one keycap, on Answer (macOS parity); Screen's key is in its tooltip.
        LiveScreenKeycap.Visibility = Visibility.Collapsed;
    }

    /// Long custom keys can overflow the live bar: Screen's keycap gives way first.
    private void RefitLiveBarKeycaps()
    {
        if (LiveScreenKeycap is null || !ViewModel.IsListening) return;
        // Screen no longer carries a keycap in a meeting, so there is nothing to refit.
        _liveScreenKeycapFits = false;
        LiveScreenKeycap.Visibility = Visibility.Collapsed;
    }

    private void OnSizeChanged(object sender, WindowSizeChangedEventArgs args)
    {
        UpdateControlBarDensity();
        // Enforce minimum window size (macOS min 540×250 for overlay, 160×36 for minimized pill).
        // While the expand/collapse height animation is running we deliberately drive the
        // window between the bar height (56) and the expanded height — the floor must
        // follow the same logic or we'd clamp the animation back up to MinExpandedHeight.
        // The bar alone is narrower than the overlay (CompactBarWidth); only the expanded
        // overlay has the standard minimum.
        int minW = ViewModel.IsBarMinimized
            ? MinimizedBarWidth
            : ViewModel.IsExpanded ? (UsesSingleColumn ? ExpandedTargetWidth : MinExpandedWidth)
            : Math.Min(MinExpandedWidth, CompactBarWidth);
        int minH;
        if (ViewModel.IsBarMinimized)
            minH = MinimizedBarHeight;
        else if (_isAnimatingHeight)
            minH = CompactBarHeight; // allow animation to descend to the bar height
        else
            minH = ViewModel.IsExpanded ? MinExpandedHeight : CompactBarHeight;

        var effectiveWidth = AppWindow.Size.Width / RasterizationScale;
        var effectiveHeight = AppWindow.Size.Height / RasterizationScale;
        var area = GetLogicalWorkArea(AppWindow);
        (minW, minH) = OverlayLayoutPolicy.Fit(minW, minH, area.Width, area.Height);
        bool tooSmall = effectiveWidth < minW || effectiveHeight < minH;
        if (tooSmall)
        {
            SetLogicalWindowSize(
                Math.Max(minW, (int)Math.Round(effectiveWidth)),
                Math.Max(minH, (int)Math.Round(effectiveHeight)));
            return; // Exit early; SizeChanged will fire again with correct size
        }

        ApplyWindowRegion();
    }

    private void OnBarMinimizedChanged(bool minimized)
    {
        // macOS: minimized pill ~200px wide × 36px tall, expanded uses saved width
        if (ViewModel.IsExpanded)
        {
            UpdateContainerShape(cornerRadius: ExpandedRadius, showBorder: true);
            RefreshDragRegion();
            return;
        }

        // Cancel any in-flight height animation — minimize/restore takes priority
        // over a still-running expand/collapse tween. Without this, the ticker
        // would keep driving the height back to CompactBarHeight (56) and even
        // re-stamp the saved width over our 200×36 pill.
        StopHeightAnimation();

        if (minimized)
        {
            UpdateContainerShape(cornerRadius: MinimizedBarRadius, showBorder: false);
            SetLogicalWindowSize(MinimizedBarWidth, MinimizedBarHeight);
        }
        else
        {
            // Compact bar always restores to CompactBarWidth; only expanded overlay uses saved OverlayWidth
            var w = ViewModel.IsExpanded ? ExpandedTargetWidth : CompactBarWidth;
            var barH = ViewModel.IsExpanded
                ? ResolveExpandedHeight()
                : OverlayLayoutPolicy.CollapsedHeight(false, ViewModel.ShowBanner);
            UpdateContainerShape(
                cornerRadius: ViewModel.IsExpanded ? ExpandedRadius : CompactBarRadius,
                showBorder: ViewModel.IsExpanded);
            SetLogicalWindowSize(w, barH);
        }

        // Quick fade-in for newly visible bar state; refresh caption drag region
        RefreshDragRegion();
        try
        {
            if (_compositor is null) return;
            var target = minimized ? (Microsoft.UI.Xaml.UIElement)MinimizedBar : ExpandedBar;
            if (target is null) return;
            AnimationHelper.FadeIn(target, TimeSpan.FromMilliseconds(150));
        }
        catch { }
    }

    private void OnExpansionChanged(bool expanded)
    {
        // macOS UnifiedView shows/hides OverlayView with .transition(.move(edge: .top)
        // .combined(with: .opacity)) inside an animated VStack. The window grows because
        // the SwiftUI content does — bar height (56) → bar + overlay.
        //
        // WinUI 3 has no equivalent layout-driven window resize, so we explicitly:
        //   1. Drive the OverlayContentBorder's visibility (no x:Bind — we own it).
        //   2. Animate the window height with a cubic-ease-out timer (~280 ms).
        //   3. Run a Composition slide+fade on the content in parallel.
        // The two animations share the same easing so the bar never appears to
        // "jump" away from the overlay.
        UpdateContainerShape(cornerRadius: expanded ? ExpandedRadius : CompactBarRadius, showBorder: expanded);

        if (expanded)
        {
            // Transcript visibility changes height only. Report presentation
            // explicitly owns its width; normal expansion preserves the bar.
            var expandW = ViewModel.ShowMeetingReport && _reportTargetFrame is { } reportFrame
                ? (int)Math.Round(reportFrame.Width)
                : UsesSingleColumn ? ExpandedTargetWidth
                : AppWindow.Size.Width / RasterizationScale >= MinExpandedWidth
                    ? (int)Math.Round(AppWindow.Size.Width / RasterizationScale)
                    : OverlayLayoutPolicy.PreferredWidth(AppPreferences.Shared.OverlayWidth);
            var currentW = (int)Math.Round(AppWindow.Size.Width / RasterizationScale);
            if (currentW != expandW)
            {
                var currentH = (int)Math.Round(AppWindow.Size.Height / RasterizationScale);
                SetLogicalWindowSize(expandW, currentH);
            }
            UpdateContentMode(animate: true);
            var savedHeight = ResolveExpandedHeight();
            var targetH = ViewModel.ShowMeetingReport
                ? CurrentReportTargetHeight(savedHeight)
                : savedHeight;
            if (!ViewModel.ShowMeetingReport)
                AnimateContentTransition(true);
            AnimateWindowHeight(targetH, TimeSpan.FromMilliseconds(280));
        }
        else
        {
            // Keep the existing width: hiding content must not move the bar's
            // ends or cross density thresholds and replace its visible labels.
            AnimateContentTransition(false);
            AnimateWindowHeight(OverlayLayoutPolicy.CollapsedHeight(ViewModel.IsBarMinimized, ViewModel.ShowBanner), TimeSpan.FromMilliseconds(280),
                onCompleted: () => OverlayContentBorder.Visibility = Visibility.Collapsed);
        }
    }

    /// <summary>
    /// Updates container corner radius and border to match macOS UnifiedView dynamic styling.
    /// Pill bar (collapsed): 28pt. Expanded overlay: 22pt. Minimized mini-pill: 18pt.
    /// DWM is set to DWMWCP_DONOTROUND so these XAML radii are never clipped by the OS.
    /// Border: only visible when transcript is open (dark specular gradient).
    /// </summary>
    private bool? _lastStealthRimState;

    /// <summary>
    /// macOS StealthRim parity: a soft outer silver glow (rim.opacity(0.14), lineWidth: 3.5) +
    /// 1pt inner silver edge (rim.opacity(0.42)) + 0.9s white sweep on activation while hidden
    /// from screen capture; specular glass edge while visible.
    /// </summary>
    private void ApplyStealthRim()
    {
        bool stealth = AppPreferences.Shared.StealthMode || RuntimeLaunchOptions.StealthPreview;
        bool playSweep = stealth && _lastStealthRimState == false;
        _lastStealthRimState = stealth;

        if (stealth)
        {
            if (StealthEdgeLayer is not null) StealthEdgeLayer.Visibility = Visibility.Visible;
            if (StealthGlowLayer is not null) StealthGlowLayer.Visibility = Visibility.Visible;
            if (PanelStrokeLayer is not null) PanelStrokeLayer.BorderThickness = new Thickness(0);
            if (playSweep) AnimationHelper.PlayStealthRimSweep(StealthSweepLayer);
        }
        else
        {
            if (StealthEdgeLayer is not null) StealthEdgeLayer.Visibility = Visibility.Collapsed;
            if (StealthGlowLayer is not null) StealthGlowLayer.Visibility = Visibility.Collapsed;
            if (StealthSweepLayer is not null) StealthSweepLayer.Visibility = Visibility.Collapsed;
            if (PanelStrokeLayer is not null) PanelStrokeLayer.BorderThickness = new Thickness(ThemeManager.IsDark ? 1.0 : 1.2);
        }
    }

    private void UpdateContainerShape(int cornerRadius, bool showBorder)
    {
        try
        {
            ApplyPanelCornerRadius(cornerRadius);
            ApplyStealthRim();
            ApplyWindowRegion(cornerRadius);
        }
        catch { }
    }

    /// <summary>
    /// Hand the window's silhouette to XAML in every bar state.
    /// </summary>
    /// <remarks>
    /// This used to branch: DWM rounding when expanded, a GDI <c>SetWindowRgn</c> capsule
    /// otherwise. Both were wrong for different reasons. A GDI region is a one-bit stencil, so
    /// its arc is a visible staircase — the pixelated corners on the compact bar. DWM's own
    /// rounding is anti-aliased but its radius is the shell's, not the 22px this app draws, so
    /// the expanded card's corners were the wrong size. With the window surface transparent,
    /// the rounded Border inside <c>MainContainer</c> is the shape, at whatever radius the
    /// state calls for, anti-aliased by the compositor.
    /// </remarks>
    private void ApplyWindowRegion(int? cornerRadius = null)
    {
        try
        {
            var radius = cornerRadius ?? CurrentCornerRadius;
            ApplyPanelCornerRadius(radius);

            if (_hasShapedBackdrop)
            {
                return;
            }
            if (_isSurfaceTransparent)
            {
                // XAML owns the silhouette; no region, and DWM must not round on top of it.
                WindowHelper.ClearWindowShapeToXaml(this);
                return;
            }

            // Opaque surface: the acrylic fills the HWND rect, so the OS has to shape it.
            // DWM's rounding is anti-aliased; a GDI region is not. See ShapeOpaqueWindow.
            ShapeOpaqueWindow();
        }
        catch { }
    }

    /// <summary>
    /// Shape an opaque-surfaced overlay window with DWM's own anti-aliased rounding.
    /// </summary>
    /// <remarks>
    /// <para>
    /// When the window surface cannot be made per-pixel transparent, the acrylic backdrop
    /// paints the whole HWND rectangle and something outside XAML has to cut the shape. There
    /// are exactly two mechanisms, and they trade different things:
    /// </para>
    /// <list type="bullet">
    /// <item><description>
    /// <c>SetWindowRgn</c> can cut any radius, including macOS's full 22px pill, but a GDI
    /// region is a one-bit stencil — every pixel is wholly kept or wholly cut, so the arc
    /// renders as a visible staircase. This is what produced the reported jagged corners.
    /// </description></item>
    /// <item><description>
    /// <c>DWMWCP_ROUND</c> is composited and properly anti-aliased, but its radius is the
    /// shell's (about 8px) and cannot be set, so the compact bar reads as a rounded rectangle
    /// rather than a pill.
    /// </description></item>
    /// </list>
    /// <para>
    /// Smooth-but-smaller beats sharp-but-jagged: aliasing looks like a rendering defect,
    /// a smaller radius looks like a design choice. The XAML Border keeps drawing at the macOS
    /// radius so its own edge treatment still reads correctly inside the DWM shape.
    /// </para>
    /// </remarks>
    private void ShapeOpaqueWindow() => WindowHelper.UseAntialiasedDwmCorners(this);

    private double RasterizationScale =>
        Content?.XamlRoot?.RasterizationScale ?? WindowHelper.GetRasterizationScale(this);

    private int ToPhysicalPixels(double effectivePixels) =>
        Math.Max(1, (int)Math.Round(effectivePixels * RasterizationScale));

    /// <summary>
    /// Settings › Panel Width (macOS overlayWidthSettingChanged): resize to the saved
    /// width, 880 standard up to 1040, keeping the current height.
    /// </summary>
    public void ApplyPreferredWidth()
    {
        if (ViewModel.IsBarMinimized || AppWindow is null) return;
        var width = ViewModel.IsExpanded ? ExpandedTargetWidth : CompactBarWidth;
        var height = (int)Math.Round(AppWindow.Size.Height / RasterizationScale);
        SetLogicalWindowSize(width, height);
    }

    private void SetLogicalWindowSize(int width, int height)
    {
        var area = GetLogicalWorkArea(AppWindow);
        var previousFrame = GetLogicalFrame(AppWindow);
        (width, height) = OverlayLayoutPolicy.Fit(width, height, area.Width, area.Height);
        var pw = ToPhysicalPixels(width);
        var ph = ToPhysicalPixels(height);
        _horizontalCenterPhysical ??= (previousFrame.X + previousFrame.Width / 2) * RasterizationScale;
        // Report state must not disable centering when its surface is hidden/minimized.
        // Only an explicit resize gesture keeps the left edge anchored.
        var proposedX = !_isResizing || _resizeAnchorCenter
            ? (_horizontalCenterPhysical.Value - pw / 2.0) / RasterizationScale
            : previousFrame.X;
        var margin = OverlayLayoutPolicy.ScreenMargin;
        var x = Math.Clamp(proposedX, area.X + margin, Math.Max(area.X + margin, area.X + area.Width - width - margin));
        var y = Math.Clamp(previousFrame.Y, area.Y + margin, Math.Max(area.Y + margin, area.Y + area.Height - height - margin));
        var px = ToPhysicalPosition(x);
        var py = ToPhysicalPosition(y);
        if (AppWindow.Size.Width != pw || AppWindow.Size.Height != ph ||
            AppWindow.Position.X != px || AppWindow.Position.Y != py)
        {
            // Commit bounds together so WM_SIZE never paints a frame at the
            // old position before a separate Move re-centers the surface.
            AppWindow.MoveAndResize(new RectInt32(px, py, pw, ph));
        }

        // Re-shape against the size we just set, NOT AppWindow.Size — the latter is stale
        // until WM_SIZE pumps, which is what used to leave a region clipping the old bounds.
        ApplyPanelCornerRadius(CurrentCornerRadius);
        if (!_hasShapedBackdrop && _isSurfaceTransparent)
            WindowHelper.ClearWindowShapeToXaml(this);
        else if (!_hasShapedBackdrop)
            ShapeOpaqueWindow();
    }

    // ── Minimize / expand chevron hover (macOS ControlBarView.minimizeButton parity) ──
    // On hover the chevron flips direction (chevron.right → chevron.left) and brightens;
    // the circular hover fill comes from CircleHoverButtonStyle. Resting state is restored
    // on exit. Works for both the expand pill chevron and the collapse-bar chevron since
    // each button's content is a single FontIcon.
    private void Chevron_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (sender is Button { Content: MeetingFlow.WinUI.Controls.AppIcon icon })
        {
            icon.Glyph = ((char)0xE76B).ToString(); // ChevronLeft
            icon.Foreground = (Brush)RootGrid.Resources["TextPrimary"];
        }
    }

    private void Chevron_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (sender is Button { Content: MeetingFlow.WinUI.Controls.AppIcon icon })
        {
            icon.Glyph = ((char)0xE76C).ToString(); // ChevronRight
            icon.Foreground = (Brush)RootGrid.Resources["TextDimmed"];
        }
    }

    // ── ViewModel Property Changes ────────────────────────────

    /// <summary>
    /// Present the pre-interview check as a popover anchored under the meeting button, and
    /// resolve true when the user starts the interview.
    /// </summary>
    /// <remarks>
    /// Anchored to <c>MeetingButton</c> with <c>ShouldConstrainToRootBounds = false</c>, exactly
    /// like the profile and settings popovers on this bar. That is what lets it draw outside the
    /// 44px control bar; hosted as a dialog inside the window it was clipped to a single line.
    /// Mirrors macOS InterviewPreflightView: 340pt wide, header with a tinted state badge, one
    /// row per check, and a trailing brand-orange "Start interview".
    /// </remarks>
    private Action? _startFromPreflight;

    /// <summary>
    /// Ctrl+Alt+G with the start check open: the second press starts the meeting. False when no
    /// check is open, so the caller opens one instead.
    /// </summary>
    public bool TryStartFromOpenPreflight()
    {
        var start = _startFromPreflight;
        if (start is null) return false;
        _startFromPreflight = null;
        start();
        return true;
    }

    public Task<bool> ShowInterviewPreflightAsync(InterviewPreflightSnapshot snapshot)
    {
        var completion = new TaskCompletionSource<bool>(
            TaskCreationOptions.RunContinuationsAsynchronously);

        try
        {
            var (badgeColor, badgeGlyph) = snapshot.OverallState switch
            {
                InterviewPreflightState.Ready or InterviewPreflightState.Checking => (Color.FromArgb(255, 0x34, 0xD3, 0x99), "\uE73E"),
                InterviewPreflightState.Limited => (Color.FromArgb(255, 0xFB, 0xBF, 0x24), "\uE7BA"),
                _ => (Color.FromArgb(255, 0xF8, 0x71, 0x71), "\uE783"),
            };

            var body = new StackPanel { Spacing = 8 };

            body.Children.Add(BuildPreflightHeader(snapshot, badgeColor, badgeGlyph));

            // ── One row per check ──
            var checks = new StackPanel { Spacing = 5 };
            Flyout? preflightFlyout = null;
            void RenderChecks(InterviewPreflightSnapshot current)
            {
                checks.Children.Clear();
            foreach (var check in current.Checks)
            {
                checks.Children.Add(BuildPreflightCheckRow(check, () => preflightFlyout?.Hide(), () => RenderChecks(InterviewPreflightService.Current())));
            }
            }
            RenderChecks(snapshot);
            body.Children.Add(checks);

            var (actions, start, cancel) = BuildPreflightActions(() => RenderChecks(InterviewPreflightService.Current()));
            body.Children.Add(actions);

            var card = new Border
            {
                Width = 380,
                CornerRadius = new CornerRadius(16),
                Padding = new Thickness(16),
                BorderThickness = new Thickness(1),
                Background = OverlayBrush("GlassPopoverBg"),
                BorderBrush = OverlayBrush("CardBorder"),
                Child = body,
            };

            var flyout = new Flyout
            {
                Placement = FlyoutPlacementMode.Bottom,
                ShouldConstrainToRootBounds = false,
                Content = card,
                SystemBackdrop = new DesktopAcrylicBackdrop(),
            };
            // The presenter style lives in RootGrid's own resources, not the app's. A plain
            // indexer lookup on a ResourceDictionary THROWS when the key is absent, so reaching
            // for it on Application.Current aborted the whole popover — the caught failure is
            // why clicking Start Meeting silently skipped the preflight entirely.
            if (RootGrid.Resources.TryGetValue("GlassFlyoutPresenterStyle", out var presenterStyle)
                && presenterStyle is Style style)
            {
                flyout.FlyoutPresenterStyle = style;
            }

            preflightFlyout = flyout;
            bool started = false;
            void StartNow() { started = true; flyout.Hide(); }
            start.Click += (_, _) => StartNow();
            // Ctrl+Alt+G while this is open starts the meeting (macOS ControlBarView: second press).
            _startFromPreflight = StartNow;
            Microsoft.UI.Xaml.Controls.ToolTipService.SetToolTip(start, ShortcutCatalog.StartStopHelp(false));
            cancel.Click += (_, _) => flyout.Hide();
            flyout.Closed += (_, _) =>
            {
                _startFromPreflight = null;
                AppLogger.UI.Info($"Interview preflight closed: started={started}");
                completion.TrySetResult(started);
            };

            var anchor = MeetingButton.TransformToVisual(ControlBarDragArea).TransformPoint(new Point(0, 0));
            flyout.ShowAt(ControlBarDragArea, new FlyoutShowOptions
            {
                Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft,
                Position = new Point(anchor.X, ControlBarDragArea.ActualHeight + 12),
                ExclusionRect = new Rect(0, -12, ControlBarDragArea.ActualWidth, ControlBarDragArea.ActualHeight + 24)
            });
            AppLogger.UI.Info($"Interview preflight shown ({snapshot.Checks.Count} checks)");
        }
        catch (Exception ex)
        {
            // A broken preflight must never block starting a meeting.
            AppLogger.UI.Error("Interview preflight popover failed", ex);
            _startFromPreflight = null;
            completion.TrySetResult(true);
        }

        return completion.Task;
    }

    /// <summary>
    /// The inline fix for a preflight check that is not ready, or null when there is none.
    /// </summary>
    private Button? PreflightFix(InterviewPreflightCheck check, Action closePreflight, Action refresh)
    {
        if (check.State is InterviewPreflightState.Ready or InterviewPreflightState.Checking) return null;
        (string Title, Action Run)? action = check.Title switch
        {
            "Microphone" when check.State == InterviewPreflightState.NeedsAttention =>
                ("Open Settings", () => _ = Windows.System.Launcher.LaunchUriAsync(new Uri(
                    check.Detail.Contains("Privacy") ? "ms-settings:privacy-microphone" : "ms-settings:sound"))),
            // No playback device to capture: Windows Sound settings is where it is fixed.
            "Speaker audio" when check.State == InterviewPreflightState.NeedsAttention =>
                ("Open Settings", () => _ = Windows.System.Launcher.LaunchUriAsync(new Uri("ms-settings:sound"))),
            "AI access" when !SupabaseService.Shared.IsAuthenticated =>
                ("Sign In", () => { closePreflight(); EventBus.Shared.PublishOpenAuthRequested(); }),
            "AI access" =>
                ("Add Credits", () => { closePreflight(); EventBus.Shared.PublishSettingsOpenRequested("subscription"); }),
            _ => null,
        };
        if (action is null) return null;
        var button = new Button
        {
            Content = action.Value.Title,
            CornerRadius = new CornerRadius(12),
            Padding = new Thickness(10, 4, 10, 4),
            MinHeight = 24,
            FontSize = 11,
            FontWeight = Microsoft.UI.Text.FontWeights.Medium,
            Margin = new Thickness(0, 4, 0, 0),
            VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x28, 0xFF, 0xFF, 0xFF)),
            BorderThickness = new Thickness(1),
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, $"{action.Value.Title}: {check.Title}");
        var run = action.Value.Run;
        button.Click += (_, _) => run();
        return button;
    }

    /// <summary>
    /// Look up one of the overlay's themed brushes without throwing when the key is absent —
    /// the ResourceDictionary indexer does throw, and a missing brush must not take a whole
    /// popover down with it.
    /// </summary>
    private Microsoft.UI.Xaml.Media.Brush OverlayBrush(string key)
        => RootGrid.Resources.TryGetValue(key, out var value)
            && value is Microsoft.UI.Xaml.Media.Brush brush
                ? brush
                : new SolidColorBrush(Colors.White);

    /// <summary>
    /// macOS tints the collapsed pill's live capsule brand-orange while paused or while an
    /// answer is waiting, and red while recording, so the pill can carry both cues without
    /// being expanded.
    /// </summary>
    private void UpdateMinimizedDot()
    {
        if (MinLiveIndicator is null || MinLiveCapsule is null) return;
        var amber = ViewModel.IsUserPaused || ViewModel.HasUnseenAnswer;
        var tint = amber
            ? Color.FromArgb(0xFF, 0xFF, 0x55, 0x00)   // Color.brandOrange
            : Color.FromArgb(0xFF, 0xF8, 0x71, 0x71);  // Color.statusDanger
        MinLiveIndicator.Fill = new SolidColorBrush(tint);
        MinLiveCapsule.Background = new SolidColorBrush(Color.FromArgb(0x29, tint.R, tint.G, tint.B));
        MinLiveCapsule.BorderBrush = new SolidColorBrush(Color.FromArgb(0x52, tint.R, tint.G, tint.B));
    }

    private void UpdateContentMode(bool animate)
    {
        if (OverlayContentBorder is null || ReportPanel is null)
            return;

        var showReport = ViewModel.ShowMeetingReport && ViewModel.IsExpanded;
        OverlayContentBorder.Visibility = !showReport && ViewModel.IsExpanded
            ? Visibility.Visible
            : Visibility.Collapsed;
        ReportPanel.Visibility = showReport ? Visibility.Visible : Visibility.Collapsed;

        var liveVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(OverlayContentBorder);
        var reportVisual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(ReportPanel);
        liveVisual.StopAnimation("Offset");
        reportVisual.StopAnimation("Offset");

        if (animate && showReport)
            AnimationHelper.FadeIn(ReportPanel, TimeSpan.FromMilliseconds(220));
    }

    private int CurrentReportTargetHeight(int fallbackHeight) =>
        _reportTargetFrame is { } target
            ? (int)Math.Round(target.Height)
            : Math.Max(MinReportHeight, fallbackHeight);

    private void SetReportPresented(bool isPresented)
    {
        var appWindow = GetAppWindow();
        if (appWindow is null)
        {
            return;
        }

        if (isPresented)
        {
            if (_frameBeforeReport is not null)
            {
                return;
            }

            _wasExpandedBeforeReport = ViewModel.IsExpanded;
            _frameBeforeReport = GetLogicalFrame(appWindow);
            var workArea = GetLogicalWorkArea(appWindow);
            _reportTargetFrame = ReportWindowLayout.ExpandedFrame(
                _frameBeforeReport.Value,
                workArea);

            MoveLogicalWindow(appWindow, _reportTargetFrame.Value);
            SetLogicalWindowSize(
                (int)Math.Round(_reportTargetFrame.Value.Width),
                (int)Math.Round(appWindow.Size.Height / RasterizationScale));
            if (!ViewModel.IsExpanded)
            {
                ViewModel.IsExpanded = true;
            }
            else
            {
                AnimateWindowHeight(
                    (int)Math.Round(_reportTargetFrame.Value.Height),
                    TimeSpan.FromMilliseconds(280));
            }
            return;
        }

        if (_frameBeforeReport is not { } savedFrame)
        {
            return;
        }

        var restored = ReportWindowLayout.Constrain(savedFrame, GetLogicalWorkArea(appWindow));
        _frameBeforeReport = null;
        _reportTargetFrame = null;
        MoveLogicalWindow(appWindow, restored);

        if (!_wasExpandedBeforeReport)
        {
            ViewModel.IsExpanded = false;
            return;
        }

        SetLogicalWindowSize(
            (int)Math.Round(restored.Width),
            (int)Math.Round(AppWindow.Size.Height / RasterizationScale));
        AnimateWindowHeight(
            (int)Math.Round(restored.Height),
            TimeSpan.FromMilliseconds(280));
    }

    private WindowGeometry GetLogicalFrame(AppWindow appWindow)
    {
        double scale = RasterizationScale;
        return new WindowGeometry(
            appWindow.Position.X / scale,
            appWindow.Position.Y / scale,
            appWindow.Size.Width / scale,
            appWindow.Size.Height / scale);
    }

    private WindowGeometry GetLogicalWorkArea(AppWindow appWindow)
    {
        double scale = RasterizationScale;
        var displayArea = DisplayArea.GetFromWindowId(
            appWindow.Id,
            DisplayAreaFallback.Nearest);
        var workArea = displayArea.WorkArea;
        return new WindowGeometry(
            workArea.X / scale,
            workArea.Y / scale,
            workArea.Width / scale,
            workArea.Height / scale);
    }

    private void MoveLogicalWindow(AppWindow appWindow, WindowGeometry frame)
    {
        var position = new PointInt32(ToPhysicalPosition(frame.X), ToPhysicalPosition(frame.Y));
        if (appWindow.Position.X != position.X || appWindow.Position.Y != position.Y)
            appWindow.Move(position);
    }

    private int ToPhysicalPosition(double logicalPosition) =>
        (int)Math.Round(logicalPosition * RasterizationScale);

    // ── Screen-capture results → CodePanelView (macOS parity) ──

    // What the panel currently shows, so a streamed token or a note does not
    // reset the panel (SetAnalysis clears it and returns to the Screen tab).
    private CodeAnalysisResult? _shownAnalysis;
    private CodeSolution? _shownSolution;

    private void OnScreenCapturePropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(ScreenCaptureViewModel.IsCapturing):
            case nameof(ScreenCaptureViewModel.IsAnalyzing):
            case nameof(ScreenCaptureViewModel.IsSolvingCode):
            case nameof(ScreenCaptureViewModel.IsRunningFollowUp):
            case nameof(ScreenCaptureViewModel.StatusText):
            case nameof(ScreenCaptureViewModel.IsBusyOnCurrent):
                UpdateCapturePhasePresentation(e.PropertyName);
                break;

            case nameof(ScreenCaptureViewModel.CaptureThumbnailBase64):
                CodePanel?.SetCaptureThumbnail(_screenCapture.CaptureThumbnailBase64);
                break;
            case nameof(ScreenCaptureViewModel.ErrorMessage):
                CodePanel?.SetError(_screenCapture.ErrorMessage);
                break;
            case nameof(ScreenCaptureViewModel.AnalysisResult):
                ShowCaptureRecord();
                break;
            case nameof(ScreenCaptureViewModel.CodeSolution):
                ShowCaptureSolution();
                break;
            case nameof(ScreenCaptureViewModel.Note):
                CodePanel?.SetNote(_screenCapture.Note);
                break;
            case nameof(ScreenCaptureViewModel.IsRunningExamples):
            case nameof(ScreenCaptureViewModel.ExamplesNote):
                CodePanel?.SetExamplesState(_screenCapture.IsRunningExamples, _screenCapture.ExamplesNote);
                break;
            case nameof(ScreenCaptureViewModel.FollowUpLabels):
                CodePanel?.SetFollowUps(_screenCapture.FollowUpLabels);
                break;
            case nameof(ScreenCaptureViewModel.HistoryLabel):
                CodePanel?.SetHistory(_screenCapture.HistoryLabel, _screenCapture.HasPreviousCapture, _screenCapture.HasNextCapture);
                break;
            case nameof(ScreenCaptureViewModel.TypingLineText):
                CodePanel?.SetTypingLine(_screenCapture.TypingPosition, _screenCapture.TypingLineText);
                break;
            case nameof(ScreenCaptureViewModel.SolutionLanguage):
                CodePanel?.SetLanguage(_screenCapture.LanguagePreference, _screenCapture.SolutionLanguage, _screenCapture.IsDebugging);
                break;
            case nameof(ScreenCaptureViewModel.IsCodePanelVisible):
                ViewModel.ShowCodePanel = _screenCapture.IsCodePanelVisible;
                if (!_screenCapture.IsCodePanelVisible)
                {
                    CodePanel?.Clear();
                    _shownAnalysis = null;
                    _shownSolution = null;
                }
                else
                {
                    ViewModel.IsExpanded = true;
                    // Closing cleared what was drawn; reopening draws the kept reading again.
                    ShowCaptureRecord();
                    ShowCaptureSolution();
                    CodePanel?.SetExamplesState(_screenCapture.IsRunningExamples, _screenCapture.ExamplesNote);
                }
                break;
        }
    }

    /// <summary>A new reading (a fresh capture or paging through history).</summary>
    private void ShowCaptureRecord()
    {
        if (CodePanel is null) return;
        var analysis = _screenCapture.AnalysisResult;
        if (ReferenceEquals(analysis, _shownAnalysis)) return;
        _shownAnalysis = analysis;
        _shownSolution = null;
        if (analysis is null)
        {
            CodePanel.Clear();
            return;
        }
        CodePanel.SetAnalysis(analysis);
        CodePanel.SetSource(_screenCapture.SourceName);
        CodePanel.SetNote(_screenCapture.Note);
        CodePanel.SetFollowUps(_screenCapture.FollowUpLabels);
        CodePanel.SetHistory(_screenCapture.HistoryLabel, _screenCapture.HasPreviousCapture, _screenCapture.HasNextCapture);
        CodePanel.SetLanguage(_screenCapture.LanguagePreference, _screenCapture.SolutionLanguage, _screenCapture.IsDebugging);
        ShowCaptureSolution();
        ViewModel.ShowCodePanel = true;
        ViewModel.IsExpanded = true;
        if (ViewModel.IsExpanded) FitWindowToCodePanel();
    }

    private void ShowCaptureSolution()
    {
        if (CodePanel is null || _screenCapture.CodeSolution is not { } solution || ReferenceEquals(solution, _shownSolution)) return;
        // Move to the Solution tab only when the first part of a solution arrives,
        // not on every streamed token.
        bool first = _shownSolution is null;
        _shownSolution = solution;
        CodePanel.SetSolution(solution, _screenCapture.ChangedSolutionLines, selectTab: first,
            isStreaming: _screenCapture.IsSolvingCode || _screenCapture.IsRunningFollowUp);
        CodePanel.SetLanguage(_screenCapture.LanguagePreference, _screenCapture.SolutionLanguage, _screenCapture.IsDebugging);
    }

    private void UpdateCapturePhasePresentation(string? propertyName)
    {
        if (CodePanel is null) return;
        // The full loading card only while there is no reading yet; afterwards the
        // panel keeps its content and shows progress in the status line.
        CodePanel.IsAnalyzing = _screenCapture.IsCapturing || (_screenCapture.IsAnalyzing && _screenCapture.AnalysisResult is null);
        CodePanel.AnalysisStatusText = _screenCapture.StatusText;
        CodePanel.SetBusy(_screenCapture.IsBusyOnCurrent);
        CodePanel.SetFollowUps(_screenCapture.FollowUpLabels);
        if (propertyName == nameof(ScreenCaptureViewModel.StatusText)) return;
        if (!ViewModel.IsExpanded || !ViewModel.ShowCodePanel) return;
        FitWindowToCodePanel();
    }

    /// <summary>Ctrl+Alt+T: give the capture panel the keyboard.</summary>
    private void FocusCapturePanel()
    {
        if (!ViewModel.ShowCodePanel || CodePanel is null) return;
        Activate();
        CodePanel.ArmKeyboard();
    }

    private void CycleCapturePanelTab() => CodePanel?.CycleTab();

    private void ScrollCapturePanel(int step) => CodePanel?.ScrollBy(step);

    private readonly System.Collections.Generic.Dictionary<Button, FlyoutBase> _toolbarFlyouts = new();
    private readonly System.Collections.Generic.HashSet<TranscriptItem> _revealedTranscriptRows = new();
    private bool _responseWasVisible;
    private bool _speakerBubbleWasVisible;
    private bool _candidateBubbleWasVisible;

    private void TranscriptItem_Prepared(ItemsRepeater sender, ItemsRepeaterElementPreparedEventArgs args)
    {
        if (args.Element is not FrameworkElement element) return;
        if (element.FindName("TranscriptBody") is TextBlock body)
            body.SetBinding(TextBlock.FontSizeProperty, new Microsoft.UI.Xaml.Data.Binding
            {
                Source = ViewModel,
                Path = new PropertyPath(nameof(OverlayViewModel.AdjustedTranscriptFontSize))
            });
        StyleTranscriptLane(element);
        element.ActualThemeChanged -= TranscriptLane_ThemeChanged;
        element.ActualThemeChanged += TranscriptLane_ThemeChanged;
        if (_revealedTranscriptRows.Count > 512) _revealedTranscriptRows.Clear();
        if (element.DataContext is TranscriptItem item && _revealedTranscriptRows.Add(item))
            RevealOverlayElement(element, arrivingRow: true);
    }

    private void TranscriptLane_ThemeChanged(FrameworkElement sender, object args) => StyleTranscriptLane(sender);

    /// Speaker blue, candidate green, unattributed-microphone orange: shared by the
    /// transcript rows and the one-line ticker.
    private static Color TranscriptSpeakerColor(bool isSpeaker, bool isMicrophoneOnly, bool light) =>
        isMicrophoneOnly
            ? (light ? Color.FromArgb(255, 194, 94, 0) : Color.FromArgb(255, 255, 159, 64))
            : isSpeaker
            ? (light ? Color.FromArgb(255, 13, 89, 217) : Color.FromArgb(255, 115, 173, 255))
            : (light ? Color.FromArgb(255, 0, 122, 61) : Color.FromArgb(255, 92, 217, 140));

    private static void StyleTranscriptLane(FrameworkElement element)
    {
        if (element.DataContext is not TranscriptItem item) return;
        var light = element.ActualTheme == ElementTheme.Light;
        var color = TranscriptSpeakerColor(item.IsSpeaker && !item.IsUnattributedMicrophone, item.IsUnattributedMicrophone, light);
        if (element.FindName("TranscriptLane") is StackPanel lane)
            lane.Margin = item.IsSpeaker ? new Thickness(10, 0, 44, 0) : new Thickness(44, 0, 10, 0);
        if (element.FindName("SpeakerRule") is Border rule)
        {
            Grid.SetColumn(rule, item.IsSpeaker ? 0 : 2);
            rule.Background = new SolidColorBrush(Color.FromArgb(166, color.R, color.G, color.B));
        }
        if (element.FindName("SpeakerCaption") is TextBlock caption)
            caption.Foreground = new SolidColorBrush(color);
        if (element.FindName("TranscriptIdentity") is StackPanel identity)
        {
            Grid.SetColumn(identity, item.IsSpeaker ? 0 : 1);
            identity.HorizontalAlignment = item.IsSpeaker ? HorizontalAlignment.Left : HorizontalAlignment.Right;
            identity.FlowDirection = item.IsSpeaker ? FlowDirection.LeftToRight : FlowDirection.RightToLeft;
        }
        if (element.FindName("TranscriptSpeakerIcon") is Controls.AppIcon icon)
            icon.Foreground = new SolidColorBrush(color);
        if (element.FindName("TranscriptBubble") is Border bubble)
        {
            bubble.Background = new SolidColorBrush(Color.FromArgb(light ? (byte)28 : (byte)41, color.R, color.G, color.B));
            bubble.Margin = item.IsSpeaker ? new Thickness(0, 0, 40, 0) : new Thickness(40, 0, 0, 0);
        }
        if (element.FindName("TranscriptBody") is TextBlock body)
            body.TextAlignment = item.IsSpeaker ? TextAlignment.Left : TextAlignment.Right;
    }

    // ── Transcript ticker (macOS TranscriptTicker) ─────────────────────────

    /// <summary>Opening the transcript column widens the overlay; folding it back narrows it.</summary>
    private void TranscriptLayout_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.ToggleTranscriptLayout();
        ApplyPreferredWidth();
    }

    private void TranscriptTicker_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.UsesTranscriptTicker) return;
        ViewModel.ToggleTranscriptLayout();
        ApplyPreferredWidth();
    }

    private bool _isTranscriptLayoutHovered;

    private void TranscriptLayout_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _isTranscriptLayoutHovered = true;
        UpdateTranscriptLayoutButton();
    }

    private void TranscriptLayout_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        _isTranscriptLayoutHovered = false;
        UpdateTranscriptLayoutButton();
    }

    private void UpdateTranscriptLayoutButton()
    {
        var isColumn = !ViewModel.UsesTranscriptTicker;
        TranscriptLayoutChevron.Glyph = isColumn ? "\uE76B" : "\uE76C";
        var tip = isColumn ? "Fold the transcript to one line" : "Show the full transcript";
        ToolTipService.SetToolTip(TranscriptLayoutButton, tip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(TranscriptLayoutButton, isColumn ? "Fold transcript" : "Show full transcript");
        if (TranscriptLayoutButton is null) return;
        var dark = ThemeManager.IsDark;
        Color Primary(double alpha) => dark
            ? Color.FromArgb((byte)Math.Round(alpha * 255), 0xFF, 0xFF, 0xFF)
            : Color.FromArgb((byte)Math.Round(alpha * 255), 0x11, 0x18, 0x27);
        var hoverAlpha = _isTranscriptLayoutHovered ? (Fill: 0.07, Stroke: 0.24) : (Fill: 0.0, Stroke: 0.12);
        var fillAlpha = (isColumn ? 0.12 : 0.07) + hoverAlpha.Fill;
        var strokeAlpha = hoverAlpha.Stroke;
        ApplyTranscriptLayoutPalette(Primary(fillAlpha), Primary(strokeAlpha));
    }

    private void ApplyTranscriptLayoutPalette(Color fill, Color stroke)
    {
        TranscriptLayoutButton.Background = new SolidColorBrush(fill);
        TranscriptLayoutButton.BorderBrush = new SolidColorBrush(stroke);
        TranscriptLayoutButton.Opacity = 1;
    }

    /// Earlier lines quiet, the words being spoken now brighter, joined by a faint
    /// separator. WinUI has no head truncation, so whole leading words are dropped
    /// until the line fits: the newest words, at the end, always show.
    private void RenderTranscriptTicker()
    {
        if (TranscriptTickerText is null) return;
        var segments = ViewModel.UsesTranscriptTicker ? ViewModel.TranscriptTicker : Array.Empty<OverlayViewModel.TickerSegment>();
        var light = TranscriptTickerText.ActualTheme == ElementTheme.Light;
        var primary = light ? Color.FromArgb(255, 0, 0, 0) : Color.FromArgb(255, 255, 255, 255);

        if (segments.Count == 0)
        {
            TranscriptTickerText.Inlines.Clear();
            TranscriptTickerText.Text = ViewModel.IsListening ? "Listening\u2026" : "No transcript yet";
            TranscriptTickerText.Foreground = new SolidColorBrush(Color.FromArgb(191, primary.R, primary.G, primary.B));
            TranscriptTickerDot.Fill = new SolidColorBrush(Color.FromArgb(64, primary.R, primary.G, primary.B));
            return;
        }

        var last = segments[^1];
        var dot = TranscriptSpeakerColor(last.IsSpeaker, last.IsMicrophoneOnly, light);
        TranscriptTickerDot.Fill = new SolidColorBrush(last.IsLive ? dot : Color.FromArgb(153, dot.R, dot.G, dot.B));

        // Words, each tagged with its segment, so trimming can start at any word.
        var words = new List<(string Word, int Segment)>();
        for (var i = 0; i < segments.Count; i++)
            foreach (var word in segments[i].Text.Split(' ', StringSplitOptions.RemoveEmptyEntries))
                words.Add((word, i));

        var available = Math.Max(40, TranscriptTickerButton.ActualWidth - 2);
        var low = 0;
        var high = Math.Max(0, words.Count - 1);
        // Smallest start index whose line fits; a binary search keeps this to a few
        // measures per partial update.
        while (low < high)
        {
            var mid = (low + high) / 2;
            FillTranscriptTicker(segments, words, mid, primary);
            TranscriptTickerText.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            if (TranscriptTickerText.DesiredSize.Width <= available) high = mid; else low = mid + 1;
        }
        FillTranscriptTicker(segments, words, low, primary);
    }

    private void FillTranscriptTicker(IReadOnlyList<OverlayViewModel.TickerSegment> segments,
        List<(string Word, int Segment)> words, int start, Color primary)
    {
        var inlines = TranscriptTickerText.Inlines;
        inlines.Clear();
        if (start > 0)
            inlines.Add(new Microsoft.UI.Xaml.Documents.Run
            {
                Text = "\u2026",
                Foreground = new SolidColorBrush(Color.FromArgb(153, primary.R, primary.G, primary.B))
            });
        var segment = -1;
        var builder = new System.Text.StringBuilder();
        void Flush()
        {
            if (segment < 0 || builder.Length == 0) return;
            var alpha = segments[segment].IsLive ? (byte)242 : (byte)204;
            inlines.Add(new Microsoft.UI.Xaml.Documents.Run
            {
                Text = builder.ToString(),
                Foreground = new SolidColorBrush(Color.FromArgb(alpha, primary.R, primary.G, primary.B))
            });
            builder.Clear();
        }
        for (var i = start; i < words.Count; i++)
        {
            var (word, index) = words[i];
            if (index != segment)
            {
                Flush();
                if (segment >= 0)
                    inlines.Add(new Microsoft.UI.Xaml.Documents.Run
                    {
                        Text = "  \u00B7  ",
                        Foreground = new SolidColorBrush(Color.FromArgb(56, primary.R, primary.G, primary.B))
                    });
                segment = index;
            }
            else builder.Append(' ');
            builder.Append(word);
        }
        Flush();
    }

    private void SeparateToolbarFlyout(Button button)
    {
        if (button.Flyout is not { } flyout) return;
        _toolbarFlyouts[button] = flyout;
        button.Flyout = null;
        button.Click += (_, _) => ShowToolbarFlyout(button);
    }

    private void ShowToolbarFlyout(Button button)
    {
        if (!_toolbarFlyouts.TryGetValue(button, out var flyout)) return;
        if (flyout is Flyout { Content: FrameworkElement content }) content.DataContext = ViewModel;
        var chip = button.TransformToVisual(ControlBarDragArea).TransformPoint(new Point(0, 0));
        flyout.ShowAt(ControlBarDragArea, new FlyoutShowOptions
        {
            Placement = ReferenceEquals(button, ProfileChipButton) ? FlyoutPlacementMode.Bottom : FlyoutPlacementMode.BottomEdgeAlignedRight,
            Position = new Point(chip.X + button.ActualWidth * (ReferenceEquals(button, ProfileChipButton) ? 0.5 : 1), ControlBarDragArea.ActualHeight + 12),
            ExclusionRect = new Rect(0, -12, ControlBarDragArea.ActualWidth, ControlBarDragArea.ActualHeight + 24)
        });
    }

    // ── Orb Visual State ──────────────────────────────────────

    private void UpdateOrbVisuals()
    {
        if (StatusOrb is null) return;

        var state = ViewModel.OrbState;
        Color orbColor;
        bool shouldPulse;

        switch (state)
        {
            case "Listening":
                orbColor = OrbListening;
                shouldPulse = true;
                break;
            case "Processing":
                orbColor = OrbProcessing;
                shouldPulse = true;
                break;
            case "Offline":
                orbColor = OrbOffline;
                shouldPulse = false;
                break;
            case "Error":
                orbColor = OrbError;
                shouldPulse = false;
                break;
            default:
                orbColor = OrbIdle;
                shouldPulse = false;
                break;
        }

        StatusOrb.Fill = new SolidColorBrush(orbColor);

        // Outer/middle ring colors at lower opacity
        if (OrbOuterRing is not null)
            OrbOuterRing.Fill = new SolidColorBrush(Color.FromArgb(50, orbColor.R, orbColor.G, orbColor.B));
        if (OrbMiddleRing is not null)
            OrbMiddleRing.Fill = new SolidColorBrush(Color.FromArgb(90, orbColor.R, orbColor.G, orbColor.B));

        // Update MeetingButton color: orange=Start, red=Stop (macOS capsule colors)
        if (OverlayEmptyMic is not null)
        {
            OverlayEmptyMic.Foreground = (Brush)RootGrid.Resources[ViewModel.IsListening ? "AccentOrange" : "TextSecondary"];
            OverlayEmptyMicBackground.Background = new SolidColorBrush(ViewModel.IsListening
                ? Color.FromArgb(31, 255, 85, 0)
                : ThemeManager.IsDark ? Color.FromArgb(8, 255, 255, 255) : Color.FromArgb(8, 0, 0, 0));
            if (ViewModel.IsListening) AnimationHelper.StartPulse(OverlayEmptyMic, 1.15f, 4);
            else AnimationHelper.StopPulse(OverlayEmptyMic);
        }
        UpdateMeetingButtonColor();
        if (MeetingButtonIcon is not null)
        {
            // E71A "Stop" is the filled square SF's stop.circle.fill knocks out; E769 is Pause,
            // which said the wrong thing about what the button does.
            MeetingButtonIcon.Glyph = ViewModel.MeetingButtonIsListening
                ? "\uE71A"   // stop
                : "\uE768";  // play
        }

        if (shouldPulse)
            AnimationHelper.StartPulse(StatusOrb);
        else
            AnimationHelper.StopPulse(StatusOrb);
    }

    private void UpdateConfidenceCoachColor()
    {
        if (ConfidenceText is null) return;
        var score = ViewModel.ConfidenceScore;
        Color textColor = score >= 0.75
            ? Color.FromArgb(255, 16, 185, 129)   // green
            : score >= 0.5
                ? Color.FromArgb(255, 246, 165, 13) // amber
                : Color.FromArgb(255, 239, 68, 68);  // red
        ConfidenceText.Foreground = new SolidColorBrush(textColor);
    }

    // ── Resize Handle ─────────────────────────────────────────

    // The panel resizes three ways, as on macOS: the corner grip (width and height, expanded only)
    // and the left and right edges (width only, collapsed bar included). Deltas come from the
    // screen cursor, not the pointer position: the window moves while it resizes, so a position
    // relative to it drifts under the cursor.
    private enum ResizeGrip { Corner, LeftEdge, RightEdge }

    private ResizeGrip _resizeGrip;
    private Windows.Graphics.PointInt32 _resizeStartCursor;
    private bool _resizeAnchorCenter;

    /// <summary>The edges resize the bar in every state but the minimized pill; the corner only exists expanded.</summary>
    private void UpdateResizeEdges()
    {
        var visible = ViewModel.IsBarMinimized ? Visibility.Collapsed : Visibility.Visible;
        ResizeEdgeLeft.Visibility = visible;
        ResizeEdgeRight.Visibility = visible;
    }

    private void BeginResize(ResizeGrip grip, UIElement handle, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(handle).Properties.IsLeftButtonPressed) return;
        _isResizing = true;
        _resizeGrip = grip;
        _resizeAnchorCenter = grip != ResizeGrip.Corner;
        handle.CapturePointer(e.Pointer);
        _resizeStartCursor = WindowHelper.GetCursorPosition();
        if (AppWindow is { } appWindow)
        {
            _resizeStartSize = new Windows.Graphics.SizeInt32(
                (int)Math.Round(appWindow.Size.Width / RasterizationScale),
                (int)Math.Round(appWindow.Size.Height / RasterizationScale));
            // Grow around where the bar is now, not where it was first placed.
            _horizontalCenterPhysical = appWindow.Position.X + appWindow.Size.Width / 2.0;
        }
        e.Handled = true;
    }

    private void ContinueResize(PointerRoutedEventArgs e)
    {
        if (!_isResizing) return;
        ApplyResizeToCursor();
        e.Handled = true;
    }

    private void ApplyResizeToCursor()
    {
        var cursor = WindowHelper.GetCursorPosition();
        var deltaX = (cursor.X - _resizeStartCursor.X) / RasterizationScale;
        var deltaY = (cursor.Y - _resizeStartCursor.Y) / RasterizationScale;

        int width, height = _resizeStartSize.Height;
        if (_resizeGrip == ResizeGrip.Corner)
        {
            width = (int)Math.Round(_resizeStartSize.Width + deltaX);
            height = (int)Math.Round(Math.Clamp(_resizeStartSize.Height + deltaY, MinExpandedHeight, OverlayLayoutPolicy.MaxHeight));
        }
        else
        {
            // The window grows about its centre, so the dragged edge travels with the cursor
            // only if the width changes by twice the distance moved.
            var edge = _resizeGrip == ResizeGrip.RightEdge ? deltaX : -deltaX;
            width = (int)Math.Round(_resizeStartSize.Width + 2 * edge);
        }
        width = Math.Clamp(width, OverlayLayoutPolicy.MinWidth, OverlayLayoutPolicy.MaxWidth);

        SetLogicalWindowSize(width, height);
    }

    private void EndResize(UIElement handle, PointerRoutedEventArgs e)
    {
        if (!_isResizing) return;
        // The last move event can trail the cursor; settle on where it was released.
        ApplyResizeToCursor();
        _isResizing = false;
        handle.ReleasePointerCapture(e.Pointer);

        if (AppWindow is { } appWindow)
        {
            // The single column has a fixed width; only the two-column width is the user's.
            if (!UsesSingleColumn) AppPreferences.Shared.OverlayWidth = Math.Clamp(
                Math.Round(appWindow.Size.Width / RasterizationScale), OverlayLayoutPolicy.MinWidth, OverlayLayoutPolicy.MaxWidth);
            _horizontalCenterPhysical = appWindow.Position.X + appWindow.Size.Width / 2.0;
            if (_resizeGrip == ResizeGrip.Corner || ViewModel.IsExpanded)
            {
                // Edge drags change only the width, but the height is re-stamped so a resize
                // baseline always exists for the automatic sizing that follows.
                AppPreferences.Shared.OverlayHeight = appWindow.Size.Height / RasterizationScale
                    - (ViewModel.ShowBanner ? OverlayLayoutPolicy.BannerHeight : 0);
                _automaticExpandedHeight = (int)Math.Round(AppPreferences.Shared.OverlayHeight);
                _responseExtentAtResize = ActiveResponseContent.ActualHeight;
                _transcriptExtentAtResize = TranscriptScrollViewer.ExtentHeight;
            }
        }
        e.Handled = true;
    }

    private void ResizeHandle_PointerPressed(object sender, PointerRoutedEventArgs e) => BeginResize(ResizeGrip.Corner, ResizeHandle, e);
    private void ResizeHandle_PointerMoved(object sender, PointerRoutedEventArgs e) => ContinueResize(e);
    private void ResizeHandle_PointerReleased(object sender, PointerRoutedEventArgs e) => EndResize(ResizeHandle, e);
    private void ResizeEdgeLeft_PointerPressed(object sender, PointerRoutedEventArgs e) => BeginResize(ResizeGrip.LeftEdge, ResizeEdgeLeft, e);
    private void ResizeEdgeLeft_PointerMoved(object sender, PointerRoutedEventArgs e) => ContinueResize(e);
    private void ResizeEdgeLeft_PointerReleased(object sender, PointerRoutedEventArgs e) => EndResize(ResizeEdgeLeft, e);
    private void ResizeEdgeRight_PointerPressed(object sender, PointerRoutedEventArgs e) => BeginResize(ResizeGrip.RightEdge, ResizeEdgeRight, e);
    private void ResizeEdgeRight_PointerMoved(object sender, PointerRoutedEventArgs e) => ContinueResize(e);
    private void ResizeEdgeRight_PointerReleased(object sender, PointerRoutedEventArgs e) => EndResize(ResizeEdgeRight, e);

    // ── Hover Animations ─────────────────────────────────────

    private void WireHoverAnimations()
    {
        // ControlBar buttons — matching macOS scaleEffect(1.02-1.04) spring interactions
        if (MeetingButton is not null)
        {
            AnimationHelper.ApplyHoverScale(MeetingButton, hoverScale: 1.02f, pressScale: 0.95f);
            MeetingButton.PointerEntered += (_, _) =>
            {
                _isMeetingButtonHovered = true;
                UpdateMeetingButtonColor();
            };
            MeetingButton.PointerExited += (_, _) =>
            {
                _isMeetingButtonHovered = false;
                UpdateMeetingButtonColor();
            };
        }
        if (SignInButton is not null)
            AnimationHelper.ApplyHoverScale(SignInButton, hoverScale: 1.03f, pressScale: 0.95f);
        if (NewSessionButton is not null)
            AnimationHelper.ApplyHoverScale(NewSessionButton, hoverScale: 1.0f, pressScale: 0.95f);
        if (ShowHideButton is not null)
            AnimationHelper.ApplyHoverScale(ShowHideButton, hoverScale: 1.0f, pressScale: 0.95f);
        if (ProfileChipButton is not null)
            AnimationHelper.ApplyHoverScale(ProfileChipButton, hoverScale: 1.0f, pressScale: 0.95f);

        // Glass capsules brighten on hover (macOS GlassCapsuleFill: white@0.15 → white@0.22 dark, white@0.85 → white@0.95 light).
        if (NewSessionCapsule is not null)
            AnimationHelper.ApplyGlassCapsuleHover(NewSessionCapsule);
        if (ShowHideCapsule is not null)
            AnimationHelper.ApplyGlassCapsuleHover(ShowHideCapsule);
        if (ProfileCapsule is not null)
            AnimationHelper.ApplyGlassCapsuleHover(ProfileCapsule);
        if (IdleScreenButton is not null)
            AnimationHelper.ApplyHoverScale(IdleScreenButton, hoverScale: 1.0f, pressScale: 0.95f);
        if (IdleScreenCapsule is not null)
            AnimationHelper.ApplyGlassCapsuleHover(IdleScreenCapsule);

        // Settings gear — 1.05 scale, 120 ms, no decorative rotation.
        if (SettingsGearButton is not null)
            AnimationHelper.ApplyGearHoverAnimation(SettingsGearButton);

        // Minimize/collapse bar buttons
        if (MinimizeBarButton is not null)
            AnimationHelper.ApplyHoverScale(MinimizeBarButton, hoverScale: 1.05f, pressScale: 0.95f);
        if (CollapseBarButton is not null)
            AnimationHelper.ApplyHoverScale(CollapseBarButton, hoverScale: 1.05f, pressScale: 0.95f);

        // Live and Minimized Stop buttons (macOS PillPressStyle: pressScale 0.95, hover opacity 0.90/0.92 -> 1.0)
        if (LiveStopButton is not null)
        {
            AnimationHelper.ApplyHoverScale(LiveStopButton, hoverScale: 1.0f, pressScale: 0.95f);
            LiveStopButton.PointerEntered += (_, _) =>
            {
                if (LiveStopBorder is not null)
                    AnimateElementOpacity(LiveStopBorder, 1.0, 120);
            };
            LiveStopButton.PointerExited += (_, _) =>
            {
                if (LiveStopBorder is not null)
                    AnimateElementOpacity(LiveStopBorder, 0.90, 120);
            };
        }
        if (MinimizedStopButton is not null)
        {
            AnimationHelper.ApplyHoverScale(MinimizedStopButton, hoverScale: 1.0f, pressScale: 0.95f);
            MinimizedStopButton.PointerEntered += (_, _) =>
            {
                if (MinimizedStopBorder is not null)
                    AnimateElementOpacity(MinimizedStopBorder, 1.0, 120);
            };
            MinimizedStopButton.PointerExited += (_, _) =>
            {
                if (MinimizedStopBorder is not null)
                    AnimateElementOpacity(MinimizedStopBorder, 0.92, 120);
            };
        }

        // Overlay action buttons
        if (FocusBtn is not null)
            AnimationHelper.ApplyHoverScale(FocusBtn, hoverScale: 1.0f, pressScale: 0.92f);
    }

    private static void AnimateElementOpacity(UIElement element, double targetOpacity, int durationMs = 120)
    {
        if (element is null) return;
        var storyboard = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        var anim = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
        {
            To = targetOpacity,
            Duration = TimeSpan.FromMilliseconds(durationMs),
            EnableDependentAnimation = true,
        };
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(anim, element);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(anim, "Opacity");
        storyboard.Children.Add(anim);
        storyboard.Begin();
    }

    private void BarSettingsFlyout_Opening(object sender, object e)
    {
        ViewModel.NotifyPopoverRowsChanged();
    }

    /// <summary>
    /// Paint the meeting capsule for its current state, and keep the knocked-out transport
    /// glyph in the same colour as the capsule behind it.
    /// </summary>
    /// <remarks>
    /// These were amber (#F6A50D) for start and salmon (#FF5F56) for stop — neither is in the
    /// palette. macOS uses <c>Color.brandOrange</c> (#FF5500) and <c>Color.destructiveAction</c>
    /// (#EE2B2B), which is why the Windows button never matched the screenshots even when its
    /// shape did. Hover lifts the value slightly rather than changing hue; macOS expresses hover
    /// through shadow and scale, so a hue shift here would read as a different button.
    /// </remarks>
    private void UpdateMeetingButtonColor()
    {
        if (MeetingButtonBg is null)
            return;

        var color = ViewModel.MeetingButtonIsListening
            ? (_isMeetingButtonHovered
                ? Color.FromArgb(255, 0xF5, 0x3E, 0x3E)
                : Color.FromArgb(255, 0xEE, 0x2B, 0x2B))   // Color.destructiveAction
            : (_isMeetingButtonHovered
                ? Color.FromArgb(255, 0xFF, 0x6A, 0x1F)
                : Color.FromArgb(255, 0xFF, 0x55, 0x00));  // Color.brandOrange

        MeetingButtonBg.Color = color;
        if (MeetingButtonIconFill is not null)
            MeetingButtonIconFill.Color = color;

        // macOS: subtle continuous specular edge on hover without harsh horizontal lines.
        if (MeetingButtonHighlightTop is not null)
            MeetingButtonHighlightTop.Color = Color.FromArgb(0, 255, 255, 255);
        if (MeetingButtonEdgeTop is not null)
            MeetingButtonEdgeTop.Color = Color.FromArgb(_isMeetingButtonHovered ? (byte)0x3D : (byte)0x2A, 255, 255, 255);

        UpdateMeetingButtonHalo();
    }

    private Microsoft.UI.Xaml.Media.Animation.Storyboard? _meetingHaloStoryboard;

    /// <summary>
    /// The idle invitation (macOS <c>StartMeetingHalo</c>): only before a meeting starts,
    /// never while hovered, and never under reduced motion.
    /// </summary>
    private Microsoft.UI.Xaml.Media.Animation.Storyboard? _stopCountdownStoryboard;
    private DispatcherTimer? _stopRingTimer;
    private System.Diagnostics.Stopwatch? _stopRingStopwatch;

    /// <summary>Drains the armed Stop button over the confirm window. Linear: it is a clock, not a movement.</summary>
    private void UpdateStopCountdown()
    {
        _stopCountdownStoryboard?.Stop();
        _stopCountdownStoryboard = null;
        if (MeetingButtonCountdownScale is not null)
            MeetingButtonCountdownScale.ScaleX = 1;

        _stopRingTimer?.Stop();
        _stopRingTimer = null;
        _stopRingStopwatch = null;

        if (!ViewModel.IsStopArmed)
        {
            if (MeetingButtonCountdown is not null)
                MeetingButtonCountdown.Opacity = 0;
            SetStopRingArmed(false);
            return;
        }

        if (MeetingButtonCountdown is not null && MeetingButtonCountdownScale is not null)
        {
            MeetingButtonCountdown.Opacity = 1;
            var storyboard = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
            var drain = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = 1,
                To = 0,
                Duration = new Duration(OverlayViewModel.StopConfirmWindow),
                EnableDependentAnimation = true,
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(drain, MeetingButtonCountdownScale);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(drain, "ScaleX");
            storyboard.Children.Add(drain);
            _stopCountdownStoryboard = storyboard;
            storyboard.Begin();
        }

        SetStopRingArmed(true);
    }

    private void SetStopRingArmed(bool armed)
    {
        if (!armed)
        {
            if (LiveStopCountdownCanvas is not null)
                LiveStopCountdownCanvas.Opacity = 0;
            if (MinimizedStopCountdownCanvas is not null)
                MinimizedStopCountdownCanvas.Opacity = 0;
            if (LiveStopCountdownPath is not null)
                LiveStopCountdownPath.Data = null;
            if (MinimizedStopCountdownPath is not null)
                MinimizedStopCountdownPath.Data = null;
            return;
        }

        if (LiveStopCountdownCanvas is not null)
            LiveStopCountdownCanvas.Opacity = 1;
        if (MinimizedStopCountdownCanvas is not null)
            MinimizedStopCountdownCanvas.Opacity = 1;

        _stopRingStopwatch = System.Diagnostics.Stopwatch.StartNew();
        UpdateStopRingProgress(1.0);

        _stopRingTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _stopRingTimer.Tick += (_, _) =>
        {
            if (_stopRingStopwatch is null || !ViewModel.IsStopArmed)
            {
                _stopRingTimer?.Stop();
                SetStopRingArmed(false);
                return;
            }

            double totalSec = OverlayViewModel.StopConfirmWindow.TotalSeconds;
            double elapsed = _stopRingStopwatch.Elapsed.TotalSeconds;
            double progress = Math.Clamp(1.0 - (elapsed / totalSec), 0.0, 1.0);
            UpdateStopRingProgress(progress);

            if (progress <= 0.0)
            {
                _stopRingTimer?.Stop();
                SetStopRingArmed(false);
            }
        };
        _stopRingTimer.Start();
    }

    private void UpdateStopRingProgress(double progress)
    {
        if (LiveStopCountdownPath is not null)
        {
            // 32x32 button: center (16, 16), radius 14.5, stroke width 2
            LiveStopCountdownPath.Data = CreateRingArcGeometry(16, 16, 14.5, progress);
        }
        if (MinimizedStopCountdownPath is not null)
        {
            // 22x22 button: center (11, 11), radius 9.5, stroke width 1.5
            MinimizedStopCountdownPath.Data = CreateRingArcGeometry(11, 11, 9.5, progress);
        }
    }

    private static Geometry? CreateRingArcGeometry(double cx, double cy, double r, double progress)
    {
        if (progress <= 0.001) return null;

        double p = Math.Min(0.9999, progress);
        Point start = new(cx, cy - r);
        double angle = p * 2.0 * Math.PI;
        Point end = new(cx + r * Math.Sin(angle), cy - r * Math.Cos(angle));

        var figure = new PathFigure
        {
            StartPoint = start,
            IsClosed = false,
            IsFilled = false
        };
        figure.Segments.Add(new ArcSegment
        {
            Point = end,
            Size = new Size(r, r),
            IsLargeArc = p > 0.5,
            SweepDirection = SweepDirection.Clockwise
        });

        var geometry = new PathGeometry();
        geometry.Figures.Add(figure);
        return geometry;
    }

    private void UpdateMeetingButtonHalo()
    {
        if (MeetingButtonHalo is null || MeetingButton is null) return;

        _meetingHaloStoryboard?.Stop();
        _meetingHaloStoryboard = null;
        MeetingButtonHalo.Opacity = 0;
        MeetingButtonHalo.Visibility = Visibility.Collapsed;
    }

    private static void AddHaloTween(
        Microsoft.UI.Xaml.Media.Animation.Storyboard storyboard, DependencyObject target, string property, double from, double to)
    {
        var tween = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
        {
            From = from,
            To = to,
            Duration = new Duration(TimeSpan.FromSeconds(2.2)),
            EnableDependentAnimation = true,
            EasingFunction = new Microsoft.UI.Xaml.Media.Animation.CubicEase
            {
                EasingMode = Microsoft.UI.Xaml.Media.Animation.EasingMode.EaseOut,
            },
        };
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(tween, target);
        Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(tween, property);
        storyboard.Children.Add(tween);
    }

    // ── Cleanup ──────────────────────────────────────────────

    private void Window_Closed(object sender, WindowEventArgs args)
    {
        _closed = true;
        EventBus.Shared.OnReplyRoutingNotice -= OnReplyRoutingNotice;
        AppPreferences.Shared.PropertyChanged -= OnReplyModePreferenceChanged;
        AreaCaptureService.Shared.Changed -= OnAreaCaptureChanged;
        StopHeightAnimation();
        _teleprompterTimer?.Stop();
        _teleprompterTimer = null;

        ViewModel.Dispose();
        ViewModel.PropertyChanged -= OnViewModelPropertyChanged;
        ViewModel.ExpansionChanged -= OnExpansionChanged;
        _screenCapture.PropertyChanged -= OnScreenCapturePropertyChanged;
        _screenCapture.FocusRequested -= FocusCapturePanel;
        _screenCapture.TabCycleRequested -= CycleCapturePanelTab;
        _screenCapture.ScrollRequested -= ScrollCapturePanel;
        ViewModel.BarMinimizedChanged -= OnBarMinimizedChanged;
        AppPreferences.Shared.PropertyChanged -= OnPreferencesChanged;
    }

    // ── Overlay opacity (from Settings → Appearance → Overlay Opacity slider) ──
    //
    // OverlayOpacity changes the dark glass tint only. Content remains fully opaque,
    // matching macOS material behavior and preserving text/button contrast.
    private void OnPreferencesChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(AppPreferences.OverlayOpacity):
                ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
                break;
            case nameof(AppPreferences.Theme):
                ApplyAdaptiveThemeResources();
                break;
            case nameof(AppPreferences.StealthMode):
                // Apply stealth (hide from screen capture) live as the user toggles in Settings.
                WindowStealthManager.Apply(this, AppPreferences.Shared.StealthMode && !RuntimeLaunchOptions.ReviewUI);
                ApplyStealthRim();
                break;
            case nameof(AppPreferences.TeleprompterMode):
                UpdateTeleprompterTimer();
                break;
        }
    }

    private void UpdateTeleprompterTimer()
    {
        if (!AppPreferences.Shared.TeleprompterMode)
        {
            _teleprompterTimer?.Stop();
            _teleprompterTimer = null;
            return;
        }

        if (_teleprompterTimer is not null) return;
        _teleprompterTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _teleprompterTimer.Tick += TeleprompterTimer_Tick;
        _teleprompterTimer.Start();
    }

    private void TeleprompterTimer_Tick(object? sender, object e)
    {
        if (!ViewModel.TeleprompterEnabled ||
            ResponsePanel.Visibility != Visibility.Visible ||
            !ViewModel.HasResponse)
            return;

        var nextOffset = ResponseScrollViewer.VerticalOffset + (AppConfig.TeleprompterScrollSpeed / 60.0);
        if (nextOffset < ResponseScrollViewer.ScrollableHeight)
            ResponseScrollViewer.ChangeView(null, nextOffset, null);
    }

    /// <summary>
    /// Repaint the panel's scrim for the current theme and the user's overlay-opacity
    /// preference, following macOS <c>UnifiedView.panelBackground</c>.
    /// </summary>
    /// <remarks>
    /// The old implementation painted a near-opaque tint onto <c>RootGrid</c> as well as the
    /// container. That covered the whole window rectangle, so the panel could never be
    /// translucent and the corners it drew were painted over anyway. The root is transparent
    /// now; only the rounded scrim layer inside <c>MainContainer</c> is tinted.
    ///
    /// macOS uses black@0.34 (dark) / white@0.24 (light) over its material. The user's
    /// opacity slider scales that: 0.5 → the macOS value, 1.0 → opaque enough to stay legible
    /// over a bright desktop. When no real blur is available the floor is raised, because a
    /// 34%-black scrim over bare desktop is unreadable.
    /// </remarks>
    private void ApplyOverlayOpacity(double opacity)
    {
        try
        {
            // 0.2–1.0 (macOS OverlaySurface.opacityRange). The floor used to be 0.5 with a
            // narrow alpha band, so the slider barely changed anything you could see.
            var clamped = Math.Clamp(opacity, 0.2, 1.0);
            var normalized = (clamped - 0.2) / 0.8;   // 0 at the slider's floor, 1 at the top
            bool isDark = ThemeManager.IsDark;
            bool hasBlur = _hasShapedBackdrop;

            // macOS applies overlayOpacity as a multiplier over the whole panel background,
            // material included, so a light scrim is all it ever needs: `.thinMaterial` is blur
            // plus a heavy tint, and it stays light in light appearance no matter what is
            // behind it.
            double minAlpha, maxAlpha;

            if (hasBlur)
            {
                // macOS OverlaySurface.surfaceAlpha: a flat charcoal (paper in light) from 8% at the slider's floor to 74% at the top.
                minAlpha = 0.08;
                maxAlpha = 0.74;
            }
            else
            {
                // No blur: the scrim is the ONLY thing standing between the panel's text and the
                // desktop, and unlike a material it inherits whatever is behind it rather than
                // frosting it.
                //
                // The reference screenshots settle the range. The Mac control bar is a dark
                // charcoal slab that reads as a solid object with a little depth behind it, not
                // a window onto the wallpaper — its chips, dividers and hairline border are only
                // legible because the surface behind them is stable. Chasing maximum see-through
                // is what made the Windows bar look like a tinted pane of nothing.
                //
                // The two appearances are also not symmetric. Light text on a dark scrim degrades
                // gracefully; dark text on a light scrim disappears the moment the scrim thins
                // over a dark wallpaper. Light mode's floor is therefore a legibility constraint.
                minAlpha = isDark ? 0.58 : 0.70;
                maxAlpha = isDark ? 0.94 : 0.96;
            }

            double alpha = minAlpha + ((maxAlpha - minAlpha) * normalized);

            byte tintAlpha = (byte)Math.Round(Math.Clamp(alpha, 0, 1) * 255.0);
            // Charcoal, not pure black — the Mac bar is #1C1C1E-ish, which is what lets a
            // slightly lighter chip read as raised rather than as a grey box on a black one.
            // With real blur the colours are the Mac's exactly: charcoal (0.09, 0.095, 0.11) in dark, paper
            // (0.97, 0.97, 0.98) in light. Without it the slightly lighter #1C1C1E keeps chips raised.
            OverlayTintBrush.Color = (isDark, hasBlur) switch
            {
                (true, true) => Color.FromArgb(tintAlpha, 23, 24, 28),
                (true, false) => Color.FromArgb(tintAlpha, 0x1C, 0x1C, 0x1E),
                (false, true) => Color.FromArgb(tintAlpha, 247, 247, 250),
                _ => Color.FromArgb(tintAlpha, 0xF7, 0xF7, 0xF9),
            };

            // The blur follows the slider as the Mac's material does: none up to 60%, then crossfading in to half
            // strength at 100% (OverlaySurface.materialOpacity). Below that the panel is clear tinted glass.
            if (hasBlur) WindowHelper.SetShapedBackdropStrength(this, OverlaySurface.MaterialOpacity(clamped));

            // The transcript and answer cards follow the slider too (macOS OverlayReadingSurface).
            // They were fixed theme brushes, so at 20% the cards stayed as opaque as at 100%.
            var readingAlpha = (byte)Math.Round(OverlaySurface.ReadingSurfaceAlpha(clamped, isDark) * 255.0);
            var readingColor = isDark ? Color.FromArgb(readingAlpha, 0, 0, 0) : Color.FromArgb(readingAlpha, 255, 255, 255);
            TranscriptPanel.Background = new SolidColorBrush(readingColor);
            ResponsePanel.Background = new SolidColorBrush(readingColor);

            MainContainer.Opacity = 1.0;
        }
        catch { /* non-critical */ }
    }

    /// <summary>
    /// Point every panel-glass layer at the macOS colours for the active appearance —
    /// <c>liquidSweepGradient</c>, <c>liquidEdgeGradient</c> and <c>specularEdgeGradient</c>
    /// from <c>UnifiedView.swift</c>, transcribed stop for stop.
    /// </summary>
    private void ApplyPanelGlassTheme(bool isDark)
    {
        try
        {
            // liquidSweepGradient — white, white, brandOrange, primary.
            SweepStop0.Color = isDark ? White(0.12) : White(0.46);
            SweepStop1.Color = isDark ? White(0.05) : White(0.18);
            SweepStop2.Color = Color.FromArgb((byte)Math.Round((isDark ? 0.025 : 0.045) * 255), 0xFF, 0x55, 0x00);
            SweepStop3.Color = isDark ? White(0.045) : Black(0.025);

            // liquidEdgeGradient — white, clear, white.
            //
            // macOS runs this top-to-bottom across a panel that is usually tall. Collapsed, the
            // Windows bar is only 44px, so the gradient's bright first stop lands entirely on
            // the top edge and reads as a drawn white rule rather than a sheen. Softened for
            // that geometry; the intent (light gathering along the top) is preserved.
            EdgeStop0.Color = isDark ? White(0.10) : White(0.26);
            EdgeStop1.Color = Color.FromArgb(0, 0xFF, 0xFF, 0xFF);
            EdgeStop2.Color = isDark ? White(0.03) : White(0.06);

            // The sweep and edge layers above are collapsed: the current macOS panel is one flat surface
            // ("the old glossy sweep, bevel and Liquid Glass read as liquid"). Its only edge is a hairline,
            // primary@0.10 in dark and @0.12 in light, 0.75pt (MeetingFlowOverlayGlass).
            var rim = isDark ? White(0.10) : Black(0.12);
            StrokeStop0.Color = rim;
            StrokeStop1.Color = rim;
            StrokeStop2.Color = rim;
            PanelStrokeLayer.BorderThickness = AppPreferences.Shared.StealthMode
                ? new Thickness(0)
                : new Thickness(isDark ? 1.0 : 1.2);
        }
        catch { /* non-critical */ }

        static Color White(double a) => Color.FromArgb((byte)Math.Round(a * 255), 0xFF, 0xFF, 0xFF);
        static Color Black(double a) => Color.FromArgb((byte)Math.Round(a * 255), 0x00, 0x00, 0x00);
    }

    /// <summary>
    /// Keep every rounded glass layer on the same radius as the window's current shape.
    /// The blur pane is a composition visual, so it needs its radius set explicitly rather
    /// than inheriting a XAML CornerRadius.
    /// </summary>
    /// <summary>
    /// The radius DWM rounds an opaque window to. Not configurable by any API, so it is
    /// mirrored here as a constant; the XAML scrim must agree with it or the acrylic shows
    /// through as untinted wedges in the corners.
    /// </summary>
    private const int DwmShellCornerRadius = 8;

    private void ApplyPanelCornerRadius(int radius)
    {
        // Match the acrylic's clamped radius, including the compact capsule.
        var width = MainContainer.ActualWidth > 0 ? MainContainer.ActualWidth : AppWindow.Size.Width / RasterizationScale;
        var height = _animatedSurfaceHeight ?? (MainContainer.ActualHeight > 0 ? MainContainer.ActualHeight : AppWindow.Size.Height / RasterizationScale);
        radius = (int)Math.Min(radius, Math.Min(width, height) / 2);
        // On an opaque surface the window's real shape is DWM's, not ours. Drawing the scrim
        // at the macOS radius inside that shape would leave four bright wedges where the bare
        // acrylic is visible past the scrim's rounded edge.
        if (!_isSurfaceTransparent && !_hasShapedBackdrop)
            radius = Math.Min(radius, DwmShellCornerRadius);

        var cr = new CornerRadius(radius);
        ApplyPanelLayerCorners(cr);
        PanelStrokeLayer.BorderThickness = AppPreferences.Shared.StealthMode
            ? new Thickness(0)
            : new Thickness(ThemeManager.IsDark ? 1.0 : 1.2);
        // Border.CornerRadius does not clip the animated canvas or child chrome.
        // Clip the entire XAML surface to the same silhouette as the backdrop.
        var visual = Microsoft.UI.Xaml.Hosting.ElementCompositionPreview.GetElementVisual(MainContainer);
        if (_panelClipGeometry is null)
        {
            _panelClipGeometry = visual.Compositor.CreateRoundedRectangleGeometry();
            visual.Clip = visual.Compositor.CreateGeometricClip(_panelClipGeometry);
        }
        _panelClipGeometry.Size = new System.Numerics.Vector2((float)Math.Max(1, width), (float)Math.Max(1, height));
        _panelClipGeometry.CornerRadius = new System.Numerics.Vector2(radius);
        if (_animatedSurfaceHeight is not null)
        {
            _revealClipGeometry ??= new RectangleGeometry();
            _revealClipGeometry.Rect = new Rect(0, 0, Math.Max(1, width), Math.Max(1, height));
            RootGrid.Clip = _revealClipGeometry;
        }
        else RootGrid.Clip = null;

        // The acrylic lives behind the XAML tree, so its mask has to be told the new shape.
        WindowHelper.UpdateShapedBackdrop(this, radius, _animatedSurfaceHeight);
    }

    private void ApplyPanelLayerCorners(CornerRadius radius)
    {
        MainContainer.CornerRadius = radius;
        InnerContainer.CornerRadius = radius;
        PanelTintLayer.CornerRadius = radius;
        PanelSweepLayer.CornerRadius = radius;
        PanelEdgeLayer.CornerRadius = radius;
        PanelStrokeLayer.CornerRadius = radius;
        if (StealthGlowLayer is not null) StealthGlowLayer.CornerRadius = radius;
        if (StealthEdgeLayer is not null) StealthEdgeLayer.CornerRadius = radius;
        if (StealthSweepLayer is not null) StealthSweepLayer.CornerRadius = radius;
        // Compact acrylic already supplies its outer edge; a second rim draws
        // a parallel curve at the end of the capsule.
        if (PanelTopBevel is not null) PanelTopBevel.CornerRadius = radius;
        if (PanelBottomBevel is not null) PanelBottomBevel.CornerRadius = radius;
    }

    private CompositionRoundedRectangleGeometry? _panelClipGeometry;
    private RectangleGeometry? _revealClipGeometry;

    // macOS closes the profile popover as soon as a row (or Manage Profiles) is chosen.
    private void ProfileChoice_Click(object sender, RoutedEventArgs e) => ProfileChipButton.Flyout?.Hide();

    private void RetrySpeakerCapture_Click(object sender, RoutedEventArgs e) =>
        ViewModel.RetrySpeakerCapture();

    private void SettingsActionRow_Loaded(object sender, RoutedEventArgs e)
    {
        if (sender is not Button button) return;
        button.ApplyTemplate();
        if (Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(button, 0) is not FrameworkElement templateRoot)
            return;

        var duration = new Duration(AnimationHelper.ReducedMotion
            ? TimeSpan.Zero
            : TimeSpan.FromMilliseconds(100));
        foreach (var group in VisualStateManager.GetVisualStateGroups(templateRoot))
        {
            foreach (var transition in group.Transitions)
                transition.GeneratedDuration = duration;
        }
    }

    private void ApplyAdaptiveThemeResources()
    {
        bool isDark = ThemeManager.IsDark;
        SetLocalBrush("CardBg", isDark ? Color.FromArgb(64, 0, 0, 0) : Color.FromArgb(210, 255, 255, 255));
        SetLocalBrush("CardBgElevated", isDark ? Color.FromArgb(89, 0, 0, 0) : Color.FromArgb(235, 255, 255, 255));
        SetLocalBrush("CardBorder", isDark ? Color.FromArgb(31, 255, 255, 255) : Color.FromArgb(24, 17, 24, 39));
        SetLocalBrush("CardBorderSubtle", isDark ? Color.FromArgb(20, 255, 255, 255) : Color.FromArgb(12, 17, 24, 39));
        SetLocalBrush("TextPrimary", isDark ? Color.FromArgb(240, 240, 240, 240) : Color.FromArgb(255, 17, 24, 39));
        SetLocalBrush("TextSecondary", isDark ? Color.FromArgb(179, 255, 255, 255) : Color.FromArgb(255, 75, 85, 99));
        SetLocalBrush("TextDimmed", isDark ? Color.FromArgb(128, 255, 255, 255) : Color.FromArgb(255, 107, 114, 128));
        // Chips sit one step LIGHTER than the bar — #2C2C2E on #1C1C1E in the reference. A white
        // overlay gets there without having to know the composited backdrop, and keeps the chip
        // reading as raised rather than as a hole punched in the bar.
        SetLocalGlassFill("GlassCapsuleFill", GlassFill.Alphas(isDark, hovered: false));
        SetLocalBrush("StatusPillFill", isDark ? Color.FromArgb(0, 255, 255, 255) : Color.FromArgb(140, 255, 255, 255));
        SetLocalBrush("StatusPillStroke", isDark ? Color.FromArgb(0, 255, 255, 255) : Color.FromArgb(31, 17, 24, 39));
        SetLocalGlassFill("GlassCapsuleFillHover", GlassFill.Alphas(isDark, hovered: true));
        SetLocalBrush("ControlBarDivider", isDark ? Color.FromArgb(51, 255, 255, 255) : Color.FromArgb(40, 17, 24, 39));
        SetLocalBrush("ControlBarKeycapFill", isDark ? Color.FromArgb(13, 255, 255, 255) : Color.FromArgb(18, 17, 24, 39));
        SetLocalBrush("ControlBarKeycapBorder", isDark ? Color.FromArgb(51, 255, 255, 255) : Color.FromArgb(45, 17, 24, 39));
        SetLocalBrush("ControlBarHover", isDark ? Color.FromArgb(20, 255, 255, 255) : Color.FromArgb(18, 17, 24, 39));
        SetLocalBrush("SettingsActionHoverFill", isDark ? Color.FromArgb(20, 255, 255, 255) : Color.FromArgb(11, 17, 24, 39));
        SetLocalBrush("SettingsActionHoverStroke", isDark ? Color.FromArgb(15, 255, 255, 255) : Color.FromArgb(15, 17, 24, 39));
        SetLocalBrush("SettingsActionFocus", isDark ? Color.FromArgb(255, 125, 211, 252) : Color.FromArgb(255, 3, 105, 161));
        // macOS popovers are white@0.4 / black@0.3 over .ultraThinMaterial — clearly glass.
        // A near-opaque plate (alpha 242/248) is what made these read as a big flat menu.
        // Flyout.SystemBackdrop supplies real desktop blur; the tint is the source's
        // black@0.3 / white@0.4 reflective layer rather than an opaque replacement.
        SetLocalBrush("GlassPopoverBg", isDark ? Color.FromArgb(77, 20, 21, 26) : Color.FromArgb(102, 250, 251, 253));
        SetLocalBrush("GlassPopoverDivider", isDark ? Color.FromArgb(31, 255, 255, 255) : Color.FromArgb(28, 17, 24, 39));
        SetLocalBrush("BrandIconRim", isDark ? Color.FromArgb(61, 255, 255, 255) : Color.FromArgb(128, 184, 92, 0));
        // macOS MeetingFlowCapsuleGlass: windowBackgroundColor@0.42 under a material, hairline
        // stroke at primary@0.14. A flat stroke, never a gradient.
        SetLocalBrush("GlassCapsuleStroke", isDark ? Color.FromArgb(36, 255, 255, 255) : Color.FromArgb(36, 17, 24, 39));
        // The chips' Liquid Glass rim (macOS controlBarEdge): subtle continuous specular rim all around the capsule.
        SetLocalGradientEdge("GlassCapsuleEdge",
            isDark ? Color.FromArgb(36, 255, 255, 255) : Color.FromArgb(32, 17, 24, 39),
            isDark ? Color.FromArgb(32, 255, 255, 255) : Color.FromArgb(24, 17, 24, 39));
        ApplyPanelGlassTheme(isDark);
        WindowHelper.UpdateShapedBackdropTheme(isDark);
        ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
        ViewModel.RefreshThemePresentation();
        SetComposerFocused(_isComposerFocused);
        UpdateTranscriptLayoutButton();
        WindowHelper.UpdateBackdropTheme(isDark);
        ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
    }

    private void SetLocalGradientEdge(string key, Color top, Color bottom)
    {
        if (RootGrid.Resources[key] is LinearGradientBrush { GradientStops.Count: >= 2 } brush)
        {
            brush.GradientStops[0].Color = top;
            brush.GradientStops[1].Color = bottom;
        }
    }

    /// <summary>The capsule fills are three-stop gradients (top highlight, middle, bottom); alphas are white at each stop.</summary>
    private void SetLocalGlassFill(string key, byte[] alphas)
    {
        if (RootGrid.Resources[key] is not LinearGradientBrush brush || brush.GradientStops.Count != alphas.Length) return;
        for (var i = 0; i < alphas.Length; i++) brush.GradientStops[i].Color = Color.FromArgb(alphas[i], 255, 255, 255);
    }

    private void SetLocalBrush(string key, Color color)
    {
        if (RootGrid.Resources[key] is SolidColorBrush brush)
        {
            brush.Color = color;
        }
    }
    private static bool IsLayoutPreview => RuntimeLaunchOptions.LayoutPreview || RuntimeLaunchOptions.ReportPreview || RuntimeLaunchOptions.CapturePreview;
}
