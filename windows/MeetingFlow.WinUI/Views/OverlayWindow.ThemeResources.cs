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
    /// Look up one of the overlay's themed brushes without throwing when the key is absent —
    /// the ResourceDictionary indexer does throw, and a missing brush must not take a whole
    /// popover down with it.
    /// </summary>
    private Microsoft.UI.Xaml.Media.Brush OverlayBrush(string key)
        => RootGrid.Resources.TryGetValue(key, out var value)
            && value is Microsoft.UI.Xaml.Media.Brush brush
                ? brush
                : new SolidColorBrush(Colors.White);

    private Microsoft.UI.Xaml.Media.FontFamily OverlayFont(string key = "RoundedFont")
        => RootGrid.Resources.TryGetValue(key, out var value)
            && value is Microsoft.UI.Xaml.Media.FontFamily font
                ? font
                : Application.Current.Resources.TryGetValue(key, out var appVal)
                    && appVal is Microsoft.UI.Xaml.Media.FontFamily appFont
                        ? appFont
                        : new Microsoft.UI.Xaml.Media.FontFamily("Segoe UI Variable Small");

    /// <summary>Whether the overlay paints dark: always with the "dark" appearance, the system theme with "system".</summary>
    private static bool OverlayIsDark => ThemeManager.OverlayIsDark;

    /// <summary>
    /// The Overlay appearance setting changed (or the system theme did): re-pin the window's theme and repaint every
    /// overlay brush. "dark" keeps bar and body dark whatever Windows is set to.
    /// </summary>
    private void ApplyOverlayAppearance()
    {
        ThemeManager.ApplyCurrentTheme();
        ApplyAdaptiveThemeResources();
        RenderTranscriptTicker();
    }

    private static Color Rgb((byte R, byte G, byte B) c, byte alpha = 255) => Color.FromArgb(alpha, c.R, c.G, c.B);

    private void ApplyAdaptiveThemeResources()
    {
        bool isDark = ThemeManager.OverlayIsDark;
        SetLocalBrush("CardBg", isDark ? Color.FromArgb(64, 0, 0, 0) : Color.FromArgb(210, 255, 255, 255));
        SetLocalBrush("CardBgElevated", isDark ? Color.FromArgb(89, 0, 0, 0) : Color.FromArgb(235, 255, 255, 255));
        SetLocalBrush("CardBorder", isDark ? Color.FromArgb(31, 255, 255, 255) : Color.FromArgb(24, 17, 24, 39));
        SetLocalBrush("CardBorderSubtle", isDark ? Color.FromArgb(20, 255, 255, 255) : Color.FromArgb(12, 17, 24, 39));
        // Explicit opaque colours, never the primary brush at low alpha: each is at least 4.5:1 (primary 7:1) on the
        // overlay's reading surface at the slider's lowest value (OverlayReadability.WorstCaseContrast).
        SetLocalBrush("TextPrimary", Rgb(isDark ? OverlayReadability.DarkPrimary : OverlayReadability.LightPrimary));
        SetLocalBrush("TextSecondary", Rgb(isDark ? OverlayReadability.DarkSecondary : OverlayReadability.LightSecondary));
        SetLocalBrush("TextDimmed", Rgb(isDark ? OverlayReadability.DarkTertiary : OverlayReadability.LightTertiary));
        SetLocalBrush("KeycapTextBrush", Rgb(isDark ? OverlayReadability.DarkKeycap : OverlayReadability.LightKeycap));
        // Chips sit one step LIGHTER than the bar — #2C2C2E on #1C1C1E in the reference. A white
        // overlay gets there without having to know the composited backdrop, and keeps the chip
        // reading as raised rather than as a hole punched in the bar.
        SetLocalGlassFill("GlassCapsuleFill", GlassFill.Alphas(isDark, hovered: false));
        SetLocalBrush("StatusPillFill", isDark ? Color.FromArgb(0, 255, 255, 255) : Color.FromArgb(140, 255, 255, 255));
        SetLocalBrush("StatusPillStroke", isDark ? Color.FromArgb(0, 255, 255, 255) : Color.FromArgb(31, 17, 24, 39));
        SetLocalGlassFill("GlassCapsuleFillHover", GlassFill.Alphas(isDark, hovered: true));
        SetLocalGlassFill("BarButtonFill", GlassFill.QuietAlphas(isDark, hovered: false));
        SetLocalBrush("ControlBarDivider", isDark ? Color.FromArgb(51, 255, 255, 255) : Color.FromArgb(40, 17, 24, 39));
        SetLocalBrush("ContentDividerBrush", isDark ? Color.FromArgb(30, 255, 255, 255) : Color.FromArgb(30, 17, 24, 39));
        SetLocalBrush("ControlBarKeycapFill", isDark ? Color.FromArgb(18, 255, 255, 255) : Color.FromArgb(18, 17, 24, 39));
        SetLocalBrush("ControlBarKeycapBorder", isDark ? Color.FromArgb(30, 255, 255, 255) : Color.FromArgb(32, 17, 24, 39));
        SetLocalBrush("ControlBarHover", isDark ? Color.FromArgb(36, 255, 255, 255) : Color.FromArgb(24, 17, 24, 39));
        SetLocalBrush("SettingsActionHoverFill", isDark ? Color.FromArgb(20, 255, 255, 255) : Color.FromArgb(11, 17, 24, 39));
        SetLocalBrush("SettingsActionHoverStroke", isDark ? Color.FromArgb(15, 255, 255, 255) : Color.FromArgb(15, 17, 24, 39));
        SetLocalBrush("SettingsActionFocus", isDark ? Color.FromArgb(255, 125, 211, 252) : Color.FromArgb(255, 3, 105, 161));
        // macOS popovers are white@0.4 / black@0.3 over .ultraThinMaterial — clearly glass.
        // A near-opaque plate (alpha 242/248) is what made these read as a big flat menu.
        // Flyout.SystemBackdrop supplies real desktop blur; the tint is the source's
        // black@0.3 / white@0.4 reflective layer rather than an opaque replacement.
        SetLocalBrush("GlassPopoverBg", isDark ? Color.FromArgb(77, 20, 21, 26) : Color.FromArgb(148, 250, 251, 253));
        SetLocalBrush("GlassPopoverDivider", isDark ? Color.FromArgb(31, 255, 255, 255) : Color.FromArgb(28, 17, 24, 39));
        SetLocalGradientEdge("GlassPopoverBorderBrush",
            isDark ? Color.FromArgb(46, 255, 255, 255) : Color.FromArgb(36, 17, 24, 39),
            isDark ? Color.FromArgb(10, 255, 255, 255) : Color.FromArgb(14, 17, 24, 39));
        SetLocalBrush("ConflictBannerFill", isDark ? Color.FromArgb(20, 255, 176, 32) : Color.FromArgb(24, 217, 119, 6));
        SetLocalBrush("ConflictBannerBorder", isDark ? Color.FromArgb(71, 255, 176, 32) : Color.FromArgb(64, 217, 119, 6));
        SetLocalBrush("ConflictIconBg", isDark ? Color.FromArgb(46, 255, 176, 32) : Color.FromArgb(36, 217, 119, 6));
        SetLocalBrush("ConflictAccentBrush", isDark ? Color.FromArgb(255, 255, 176, 32) : Color.FromArgb(255, 217, 119, 6));
        SetLocalBrush("ConflictRebindFill", isDark ? Color.FromArgb(46, 255, 176, 32) : Color.FromArgb(32, 217, 119, 6));
        SetLocalBrush("ConflictRebindBorder", isDark ? Color.FromArgb(102, 255, 176, 32) : Color.FromArgb(88, 217, 119, 6));
        SetLocalBrush("ConflictRebindText", isDark ? Color.FromArgb(255, 255, 224, 138) : Color.FromArgb(255, 146, 64, 14));
        SetLocalBrush("BrandIconRim", isDark ? Color.FromArgb(61, 255, 255, 255) : Color.FromArgb(128, 184, 92, 0));
        // macOS MeetingFlowCapsuleGlass: windowBackgroundColor@0.42 under a material, hairline
        // stroke at primary@0.14. A flat stroke, never a gradient.
        SetLocalBrush("GlassCapsuleStroke", isDark ? Color.FromArgb(36, 255, 255, 255) : Color.FromArgb(36, 17, 24, 39));
        // The chips' Liquid Glass rim (macOS controlBarEdge): subtle Fluent elevation rim (top catchlight fading to a gentle bottom edge)
        // so curved 1px strokes blend smoothly instead of reading as high-contrast pixel steps at 100% DPI.
        SetLocalGradientEdge("GlassCapsuleEdge",
            isDark ? Color.FromArgb(30, 255, 255, 255) : Color.FromArgb(26, 17, 24, 39),
            isDark ? Color.FromArgb(14, 255, 255, 255) : Color.FromArgb(14, 17, 24, 39));
        SetLocalBrush("AccentBlue", isDark ? Color.FromArgb(255, 0x7D, 0xD3, 0xFC) : Color.FromArgb(255, 0x03, 0x69, 0xA1));
        SetLocalBrush("OverlayChipFill", isDark ? Color.FromArgb(0x12, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x12, 0x11, 0x18, 0x27));
        SetLocalBrush("OverlayChipBorder", isDark ? Color.FromArgb(0x29, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x24, 0x11, 0x18, 0x27));
        SetLocalBrush("AnswerCardFill", isDark ? Color.FromArgb(0x12, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0xB8, 0xFF, 0xFF, 0xFF));
        SetLocalBrush("AnswerCardBorder", isDark ? Color.FromArgb(0x1F, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x1C, 0x11, 0x18, 0x27));
        SetLocalBrush("ScrollBarThumbFill", isDark ? Color.FromArgb(0xFF, 0x17, 0x17, 0x19) : Color.FromArgb(0x4D, 0x11, 0x18, 0x27));
        SetLocalBrush("ScrollBarThumbFillPointerOver", isDark ? Color.FromArgb(0xFF, 0x26, 0x26, 0x29) : Color.FromArgb(0x73, 0x11, 0x18, 0x27));
        SetLocalBrush("ScrollBarThumbFillPressed", isDark ? Color.FromArgb(0xFF, 0x30, 0x30, 0x34) : Color.FromArgb(0x8C, 0x11, 0x18, 0x27));
        SetLocalBrush("ScrollBarPanningThumbBackground", isDark ? Color.FromArgb(0xFF, 0x17, 0x17, 0x19) : Color.FromArgb(0x4D, 0x11, 0x18, 0x27));
        ApplyPanelGlassTheme(isDark);
        WindowHelper.UpdateShapedBackdropTheme(isDark);
        ApplyOverlayOpacity(AppPreferences.Shared.OverlayOpacity);
        ViewModel.RefreshThemePresentation();
        _liveStatusAppearanceState = null;
        ApplyLiveStatusAppearance();
        ApplyLiveAnswerButton();
        ApplyResponseSurfaceForLayout();
        SetComposerFocused(_isComposerFocused);
        UpdateTranscriptLayoutButton();
        RefreshCapsuleHoverFills();
        MeetingButtonKeycap?.RefreshTheme();
        LiveScreenKeycap?.RefreshTheme();
        IdleScreenKeycap?.RefreshTheme();
        TranscriptKeycap?.RefreshTheme();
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
}
