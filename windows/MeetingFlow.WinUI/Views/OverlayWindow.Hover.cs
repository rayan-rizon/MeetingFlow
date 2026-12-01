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
        WireMeetingButtonHover();
        WireLiveButtonHovers();
        WireControlBarHoverScales();
        WireCapsuleHoverFills();
        WireCollapseAndGearHovers();
        WireStopButtonOpacity(LiveStopButton, LiveStopBorder, restingOpacity: 0.90);
        WireStopButtonOpacity(MinimizedStopButton, MinimizedStopBorder, restingOpacity: 0.92);
        ApplyScaleIfPresent(FocusBtn, hoverScale: 1.0f, pressScale: 0.92f);
    }

    private void WireLiveButtonHovers()
    {
        if (LivePauseButton is not null)
        {
            LivePauseButton.PointerEntered += (_, _) => { _isLivePauseHovered = true; ApplyLiveStatusAppearance(); };
            LivePauseButton.PointerExited += (_, _) => { _isLivePauseHovered = false; ApplyLiveStatusAppearance(); };
        }
        if (LiveAnswerButton is not null)
        {
            LiveAnswerButton.PointerEntered += (_, _) => { _isLiveAnswerHovered = true; ApplyLiveAnswerButton(); };
            LiveAnswerButton.PointerExited += (_, _) => { _isLiveAnswerHovered = false; ApplyLiveAnswerButton(); };
        }
    }

    private void WireMeetingButtonHover()
    {
        if (MeetingButton is null) return;
        AnimationHelper.ApplyHoverScale(MeetingButton, hoverScale: 1.02f, pressScale: 0.95f);
        MeetingButton.PointerEntered += (_, _) => SetMeetingButtonHovered(true);
        MeetingButton.PointerExited += (_, _) => SetMeetingButtonHovered(false);
    }

    private void SetMeetingButtonHovered(bool hovered)
    {
        _isMeetingButtonHovered = hovered;
        UpdateMeetingButtonColor();
    }

    private void WireControlBarHoverScales()
    {
        ApplyScaleIfPresent(SignInButton, hoverScale: 1.03f, pressScale: 0.95f);
        ApplyScaleIfPresent(NewSessionButton, hoverScale: 1.0f, pressScale: 0.95f);
        ApplyScaleIfPresent(ShowHideButton, hoverScale: 1.0f, pressScale: 0.95f);
        ApplyScaleIfPresent(ProfileChipButton, hoverScale: 1.0f, pressScale: 0.95f);
        ApplyScaleIfPresent(IdleScreenButton, hoverScale: 1.0f, pressScale: 0.95f);
        ApplyScaleIfPresent(LiveScreenButton, hoverScale: 1.0f, pressScale: 0.95f);
        ApplyScaleIfPresent(LiveAnswerButton, hoverScale: 1.0f, pressScale: 0.96f);
        ApplyScaleIfPresent(LivePauseButton, hoverScale: 1.0f, pressScale: 0.95f);
        ApplyScaleIfPresent(TranscriptLayoutButton, hoverScale: 1.0f, pressScale: 0.96f);
        ApplyScaleIfPresent(RefinedCopyButton, hoverScale: 1.0f, pressScale: 0.96f);
        ApplyScaleIfPresent(MinimizeBarButton, hoverScale: 1.04f, pressScale: 0.95f);
        ApplyScaleIfPresent(MinimizedPauseButton, hoverScale: 1.0f, pressScale: 0.95f);
    }

    private void WireCapsuleHoverFills()
    {
        foreach (var capsule in new[] { NewSessionCapsule, ShowHideCapsule, ProfileCapsule, IdleScreenCapsule, LiveScreenCapsule })
        {
            if (capsule is not null)
                AnimationHelper.ApplyGlassCapsuleHover(capsule, quiet: true);
        }
    }

    private void RefreshCapsuleHoverFills()
    {
        foreach (var capsule in new[] { NewSessionCapsule, ShowHideCapsule, ProfileCapsule, IdleScreenCapsule, LiveScreenCapsule })
        {
            AnimationHelper.RefreshGlassCapsuleHover(capsule);
        }
    }

    private void WireCollapseAndGearHovers()
    {
        if (SettingsGearButton is not null)
            AnimationHelper.ApplyGearHoverAnimation(SettingsGearButton);

        if (CollapseBarButton is null) return;
        AnimationHelper.ApplyHoverScale(CollapseBarButton, hoverScale: 1.04f, pressScale: 0.95f);
        CollapseBarButton.PointerEntered += (_, _) => SetCollapseIconBrush("TextPrimary");
        CollapseBarButton.PointerExited += (_, _) => SetCollapseIconBrush("TextSecondary");
    }

    private void SetCollapseIconBrush(string resourceKey)
    {
        if (CollapseBarIcon is null) return;
        if (RootGrid.Resources.TryGetValue(resourceKey, out var brush) && brush is Brush resolved)
            CollapseBarIcon.Foreground = resolved;
    }

    private void WireStopButtonOpacity(Button? button, Border? border, double restingOpacity)
    {
        if (button is null) return;
        AnimationHelper.ApplyHoverScale(button, hoverScale: 1.0f, pressScale: 0.95f);
        button.PointerEntered += (_, _) => UpdateStopBorderOpacity(border, 1.0);
        button.PointerExited += (_, _) => UpdateStopBorderOpacity(border, restingOpacity);
    }

    private void UpdateStopBorderOpacity(Border? border, double opacity)
    {
        if (border is not null)
            AnimateElementOpacity(border, opacity, 120);
    }

    private static void ApplyScaleIfPresent(UIElement? element, float hoverScale, float pressScale)
    {
        if (element is not null)
            AnimationHelper.ApplyHoverScale(element, hoverScale: hoverScale, pressScale: pressScale);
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
