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
            AnimationHelper.ApplyGlassCapsuleHover(NewSessionCapsule, quiet: true);
        if (ShowHideCapsule is not null)
            AnimationHelper.ApplyGlassCapsuleHover(ShowHideCapsule, quiet: true);
        if (ProfileCapsule is not null)
            AnimationHelper.ApplyGlassCapsuleHover(ProfileCapsule, quiet: true);
        if (IdleScreenButton is not null)
            AnimationHelper.ApplyHoverScale(IdleScreenButton, hoverScale: 1.0f, pressScale: 0.95f);
        if (IdleScreenCapsule is not null)
            AnimationHelper.ApplyGlassCapsuleHover(IdleScreenCapsule, quiet: true);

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
}
