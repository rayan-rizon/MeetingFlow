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

public sealed partial class OverlayWindow
{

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

    private void SelectArea_Click(object sender, RoutedEventArgs e) => AreaCaptureService.Shared.SelectArea();

    /// <summary>Attachment tray, error, placeholder and Send state (macOS AnswerComposer).</summary>
    private async void UpdateComposer()
    {
        var area = AreaCaptureService.Shared;
        bool hasAttachment = area.AttachmentJpeg is not null;
        var count = PrepareComposerAttachments(area, hasAttachment);
        // At rest in a meeting the composer is one quiet line (macOS AnswerComposer.isAtRest): the
        // screenshot and quick-settings buttons return on hover, focus, or once something is typed.
        bool atRest = ComposerIsAtRest(area, hasAttachment);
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
        AnswerNoteBox.PlaceholderText = ComposerPlaceholder(hasAttachment, count);
        AnswerNoteSend.IsEnabled = ViewModel.CanSendNote && (hasAttachment || !string.IsNullOrWhiteSpace(AnswerNoteBox.Text));
        await UpdateAttachmentStripAsync(area, hasAttachment, count);
        UpdateCaptureStackBadge(count, grew: count > _attachmentCount);
        // Make room for the screenshot row as it appears, and give it back when the last goes.
        if (ShouldResizeForAttachments(hasAttachment))
        {
            if (!hasAttachment) _automaticExpandedHeight = 0;
            AnimateWindowHeight(ResolveExpandedHeight(), TimeSpan.FromMilliseconds(280));
        }
        _hadAttachment = hasAttachment;
        _attachmentCount = count;
    }

    private void OnAreaCaptureChanged() => DispatcherQueue.TryEnqueue(UpdateComposer);
    private bool ComposerIsAtRest(AreaCaptureService area, bool hasAttachment) => ViewModel.IsListening && !_isComposerFocused && !_isComposerHovered
            && string.IsNullOrEmpty(AnswerNoteBox.Text) && !hasAttachment && !area.IsSelecting
            && QuickSettingsFlyout is not { IsOpen: true };

    private string ComposerPlaceholder(bool hasAttachment, int count) => hasAttachment
            ? (count > 1 ? "Ask about these screenshots, or just press Send" : "Ask about this screenshot, or just press Send")
            : ViewModel.IsListening ? $"Ask, or steer this answer ({ShortcutCatalog.Label("note")})"
            : ViewModel.AnswerNotePlaceholder;

    private bool ShouldResizeForAttachments(bool hasAttachment) => hasAttachment != _hadAttachment && ViewModel.IsExpanded && !ViewModel.ShowMeetingReport && !ViewModel.ShowCodePanel;

    private int PrepareComposerAttachments(AreaCaptureService area, bool hasAttachment)
    {
        AttachmentTray.Visibility = hasAttachment ? Visibility.Visible : Visibility.Collapsed;
        AreaErrorText.Text = area.ErrorMessage ?? string.Empty;
        AreaErrorText.Visibility = area.ErrorMessage is null ? Visibility.Collapsed : Visibility.Visible;
        SelectAreaButton.IsEnabled = !area.IsSelecting && area.CanAddAttachment;
        ReadStackButton.IsEnabled = string.IsNullOrWhiteSpace(AnswerNoteBox.Text);
        var count = area.Attachments.Count;
        AttachmentTitle.Text = count == 1 ? "1 screenshot" : $"{count} screenshots";
        return count;
    }

    private int _stripRenderVersion;

    private async System.Threading.Tasks.Task UpdateAttachmentStripAsync(AreaCaptureService area, bool hasAttachment, int count)
    {
        int version = ++_stripRenderVersion;
        if (!hasAttachment)
        {
            AttachmentStrip.Children.Clear();
            return;
        }
        if (count > _attachmentCount)
        {
            // A fresh capture means the user is about to ask about it.
            ViewModel.BeginComposingNote();
            AnswerNoteBox.Focus(FocusState.Keyboard);
        }

        AttachmentStrip.Children.Clear();
        bool showNumbers = count > 1;
        for (int i = 0; i < count; i++)
        {
            int index = i;
            var jpeg = area.Attachments[i];
            var tile = BuildAttachmentTile(index, showNumbers ? index + 1 : null, jpeg, version);
            AttachmentStrip.Children.Add(tile);
        }

        if (area.CanAddAttachment)
        {
            var dashStroke = new SolidColorBrush(Color.FromArgb(0x38, 0xFF, 0xFF, 0xFF));
            var addTile = new Grid { Width = 40, Height = 40 };
            addTile.Children.Add(new Microsoft.UI.Xaml.Shapes.Rectangle
            {
                RadiusX = 7, RadiusY = 7,
                Stroke = dashStroke, StrokeThickness = 1,
                StrokeDashArray = new DoubleCollection { 3, 3 },
            });
            addTile.Children.Add(new Controls.AppIcon
            {
                Glyph = "ph:plus", FontSize = 12,
                Foreground = new SolidColorBrush(Color.FromArgb(0xB3, 0xFF, 0xFF, 0xFF)),
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            });
            var addButton = new Button
            {
                Content = addTile,
                Width = 40, Height = 40, Padding = new Thickness(0), MinWidth = 0, MinHeight = 0,
                Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0),
                CornerRadius = new CornerRadius(7), IsEnabled = !area.IsSelecting,
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(addButton, "Add another screenshot");
            ToolTipService.SetToolTip(addButton, $"Add another screenshot ({ShortcutCatalog.Label("selectArea")})");
            addButton.Click += (_, _) => AreaCaptureService.Shared.SelectArea();
            AttachmentStrip.Children.Add(addButton);
        }

        await System.Threading.Tasks.Task.CompletedTask;
    }

    private FrameworkElement BuildAttachmentTile(int index, int? number, byte[] jpeg, int version)
    {
        var image = new Microsoft.UI.Xaml.Controls.Image { Stretch = Stretch.UniformToFill };
        _ = LoadThumbAsync(image, jpeg, version);

        var dimOverlay = new Border { Background = new SolidColorBrush(Color.FromArgb(0x47, 0, 0, 0)), Opacity = 0, IsHitTestVisible = false };
        var frame = new Border
        {
            Width = 58, Height = 40, CornerRadius = new CornerRadius(7),
            BorderThickness = new Thickness(1), BorderBrush = new SolidColorBrush(Color.FromArgb(0x2E, 0xFF, 0xFF, 0xFF)),
            Child = new Grid { Children = { image, dimOverlay } },
        };

        var root = new Grid { Width = 58, Height = 40 };
        root.Children.Add(frame);

        if (number is { } n)
        {
            var badge = new Border
            {
                Width = 15, Height = 15, CornerRadius = new CornerRadius(7.5),
                Background = new SolidColorBrush(Color.FromArgb(0xFF, 0xFF, 0x55, 0x00)),
                HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Bottom,
                Margin = new Thickness(3), IsHitTestVisible = false,
                Child = new TextBlock
                {
                    Text = n.ToString(), FontSize = 9, FontWeight = Microsoft.UI.Text.FontWeights.Bold,
                    Foreground = new SolidColorBrush(Colors.White),
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                },
            };
            root.Children.Add(badge);
        }

        var removeBtn = new Button
        {
            Width = 16, Height = 16, Padding = new Thickness(0), MinWidth = 0, MinHeight = 0,
            CornerRadius = new CornerRadius(8), BorderThickness = new Thickness(1),
            BorderBrush = new SolidColorBrush(Color.FromArgb(0x40, 0xFF, 0xFF, 0xFF)),
            Background = new SolidColorBrush(Color.FromArgb(0xC8, 0, 0, 0)),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(0, -4, -4, 0),
            Opacity = 0, IsHitTestVisible = false,
            Content = new Controls.AppIcon { Glyph = "ph:x", FontSize = 8, Foreground = new SolidColorBrush(Colors.White) },
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(removeBtn, $"Remove screenshot {number ?? 1}");
        ToolTipService.SetToolTip(removeBtn, "Remove this screenshot");
        removeBtn.Click += (_, _) => AreaCaptureService.Shared.RemoveAt(index);
        root.Children.Add(removeBtn);

        root.PointerEntered += (_, _) =>
        {
            dimOverlay.Opacity = 1;
            frame.BorderBrush = new SolidColorBrush(Color.FromArgb(0x58, 0xFF, 0xFF, 0xFF));
            removeBtn.Opacity = 1;
            removeBtn.IsHitTestVisible = true;
        };
        root.PointerExited += (_, _) =>
        {
            dimOverlay.Opacity = 0;
            frame.BorderBrush = new SolidColorBrush(Color.FromArgb(0x2E, 0xFF, 0xFF, 0xFF));
            removeBtn.Opacity = 0;
            removeBtn.IsHitTestVisible = false;
        };
        return root;
    }

    private async System.Threading.Tasks.Task LoadThumbAsync(Microsoft.UI.Xaml.Controls.Image target, byte[] jpeg, int version)
    {
        try
        {
            using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            await stream.WriteAsync(System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.AsBuffer(jpeg));
            stream.Seek(0);
            var bitmap = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage { DecodePixelWidth = 140 };
            await bitmap.SetSourceAsync(stream);
            if (version == _stripRenderVersion) target.Source = bitmap;
        }
        catch { /* tile stays empty if decode fails */ }
    }

}
