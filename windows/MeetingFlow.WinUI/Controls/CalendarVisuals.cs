using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using MeetingFlow.WinUI.Services;
using Color = Windows.UI.Color;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// How a calendar source and the people on an invite are drawn, in one place so the strip and the
/// manage dialog cannot disagree. macOS parity: <c>CalendarSourceStyle</c>, <c>AttendeeAvatar</c>,
/// <c>AttendeeStack</c>, <c>GoogleLogoView</c> and <c>MicrosoftLogoView</c>.
/// </summary>
internal static class CalendarVisuals
{
    public static FrameworkElement SourceLogo(CalendarSource source, double size) =>
        source == CalendarSource.Google ? new GoogleLogoView { LogoSize = size } : MicrosoftLogo(size);

    /// <summary>Four tiles with a small gap, in Microsoft's four colours.</summary>
    public static FrameworkElement MicrosoftLogo(double size)
    {
        var gap = size * 0.08;
        var tile = (size - gap) / 2;
        var canvas = new Canvas { Width = size, Height = size };
        void Add(double x, double y, byte r, byte g, byte b)
        {
            var square = new Rectangle { Width = tile, Height = tile, Fill = new SolidColorBrush(Color.FromArgb(255, r, g, b)) };
            Canvas.SetLeft(square, x);
            Canvas.SetTop(square, y);
            canvas.Children.Add(square);
        }
        Add(0, 0, 0xF2, 0x50, 0x22);
        Add(tile + gap, 0, 0x7F, 0xBA, 0x00);
        Add(0, tile + gap, 0x00, 0xA4, 0xEF);
        Add(tile + gap, tile + gap, 0xFF, 0xB9, 0x00);
        AutomationProperties.SetAccessibilityView(canvas, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        return canvas;
    }

    /// <summary>Two-letter initials in a tinted disc. The colour is stable per person: one address, one colour.</summary>
    public static FrameworkElement Avatar(CalendarAttendee attendee, double size, Brush ring)
    {
        var tint = AvatarTint(attendee);

        var initials = new TextBlock
        {
            Text = Initials(attendee), FontSize = size * 0.38, FontWeight = FontWeights.Bold, Foreground = new SolidColorBrush(Colors.White),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
        };
        if (Application.Current.Resources.TryGetValue("RoundedFont", out var font) && font is FontFamily family) initials.FontFamily = family;
        var disc = new Border
        {
            Width = size, Height = size, CornerRadius = new CornerRadius(size / 2),
            Background = new SolidColorBrush(tint), BorderBrush = ring, BorderThickness = new Thickness(1.5), Child = initials,
        };
        AutomationProperties.SetAccessibilityView(disc, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        return disc;
    }

    /// <summary>Up to two letters, from the name or else the address ("Priya Nair" is PN, "tom@acme.com" is TA).</summary>
    internal static string Initials(CalendarAttendee attendee)
    {
        var source = attendee.Name.Length == 0 ? attendee.Email : attendee.Name;
        var words = source.Split(new[] { ' ', '.', '@', '-' }, StringSplitOptions.RemoveEmptyEntries);
        var letters = string.Concat(words.Take(2).Select(word => char.ToUpperInvariant(word[0])));
        return letters.Length == 0 ? "?" : letters;
    }

    /// <summary>The same hash and tint as macOS, so a person is the same colour on both apps.</summary>
    internal static Color AvatarTint(CalendarAttendee attendee)
    {
        var key = attendee.Email.Length == 0 ? attendee.Name : attendee.Email;
        var hash = 0;
        foreach (var rune in key.EnumerateRunes()) hash = (hash * 31 + rune.Value) & 0xFFFF;
        return FromHsb((hash % 360) / 360.0, 0.26, 0.62);
    }

    /// <summary>Up to three avatars overlapping, then a "+N" disc.</summary>
    public static FrameworkElement AvatarStack(IReadOnlyList<CalendarAttendee> attendees, double size, Brush ring, SolidColorBrush mutedText, SolidColorBrush chipFill)
    {
        var stack = new StackPanel { Orientation = Orientation.Horizontal };
        var shown = attendees.Take(3).ToList();
        for (var i = 0; i < shown.Count; i++)
        {
            var avatar = Avatar(shown[i], size, ring);
            if (i > 0) avatar.Margin = new Thickness(-size * 0.16, 0, 0, 0);
            stack.Children.Add(avatar);
        }
        var extra = attendees.Count - shown.Count;
        if (extra > 0)
        {
            var more = new Border
            {
                Width = size, Height = size, CornerRadius = new CornerRadius(size / 2), Background = chipFill,
                BorderBrush = ring, BorderThickness = new Thickness(1.5), Margin = new Thickness(-size * 0.16, 0, 0, 0),
                Child = new TextBlock
                {
                    Text = $"+{extra}", FontSize = size * 0.4, FontWeight = FontWeights.Bold, Foreground = mutedText,
                    HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
                },
            };
            stack.Children.Add(more);
        }
        AutomationProperties.SetAccessibilityView(stack, Microsoft.UI.Xaml.Automation.Peers.AccessibilityView.Raw);
        return stack;
    }

    /// <summary>The icon and short name of a meeting kind. One neutral tint for every kind: the icon and label say which it is.</summary>
    public static (string Label, string Icon) Kind(string? type) => type switch
    {
        CalendarMeetingHeuristics.Interview => ("Interview", "ph:briefcase"),
        CalendarMeetingHeuristics.Meeting => ("Team meeting", "users"),
        CalendarMeetingHeuristics.ClientCall => ("Client call", "ph:chat-text"),
        CalendarMeetingHeuristics.Presentation => ("Presentation", "presentation"),
        "Casual Conversation" => ("Conversation", "ph:chats-circle"),
        CalendarMeetingHeuristics.Brainstorming => ("Brainstorm", "ph:lightbulb"),
        _ => ("Meeting", "ph:waveform"),
    };

    /// <summary>HSB (SwiftUI's <c>Color(hue:saturation:brightness:)</c>) to an opaque colour.</summary>
    internal static Color FromHsb(double hue, double saturation, double brightness)
    {
        var h = hue * 6;
        var sector = (int)Math.Floor(h) % 6;
        var f = h - Math.Floor(h);
        var p = brightness * (1 - saturation);
        var q = brightness * (1 - f * saturation);
        var t = brightness * (1 - (1 - f) * saturation);
        var (r, g, b) = sector switch
        {
            0 => (brightness, t, p),
            1 => (q, brightness, p),
            2 => (p, brightness, t),
            3 => (p, q, brightness),
            4 => (t, p, brightness),
            _ => (brightness, p, q),
        };
        return Color.FromArgb(255, (byte)Math.Round(r * 255), (byte)Math.Round(g * 255), (byte)Math.Round(b * 255));
    }
}
