using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Settings section matching macOS ModernSettingsSection.swift: a bold title with an
/// SF-style icon sitting ABOVE a translucent glass card that holds the section's controls.
/// Replaces the previous "small uppercase label inside a solid card" layout so the WinUI
/// settings read like the macOS panels (header outside, frosted card, 12pt radius).
/// </summary>
public sealed class ModernSettingsSection : ContentControl
{
    public ModernSettingsSection()
    {
        DefaultStyleKey = typeof(ModernSettingsSection);
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        HorizontalAlignment = HorizontalAlignment.Stretch;
    }

    public static readonly DependencyProperty TitleProperty =
        DependencyProperty.Register(nameof(Title), typeof(string), typeof(ModernSettingsSection),
            new PropertyMetadata(string.Empty));

    /// <summary>Section title (title-case, e.g. "Target Job Details").</summary>
    public string Title
    {
        get => (string)GetValue(TitleProperty);
        set => SetValue(TitleProperty, value);
    }

    public static readonly DependencyProperty IconGlyphProperty =
        DependencyProperty.Register(nameof(IconGlyph), typeof(string), typeof(ModernSettingsSection),
            new PropertyMetadata(string.Empty));

    /// <summary>Segoe Fluent Icons glyph for the header (e.g. "").</summary>
    public string IconGlyph
    {
        get => (string)GetValue(IconGlyphProperty);
        set => SetValue(IconGlyphProperty, value);
    }
}
