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
}
