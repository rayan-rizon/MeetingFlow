using System;
using System.IO;
using Xunit;

namespace MeetingFlow.PolicyTests;

public sealed class OverlayChromeAndLightModePolicyTests
{
    private static readonly string WinUIRoot = Path.GetFullPath(
        Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "MeetingFlow.WinUI"));

    private static string ReadSource(string relativePath)
    {
        var path = Path.Combine(WinUIRoot, relativePath);
        Assert.True(File.Exists(path), $"Source file not found: {path}");
        return File.ReadAllText(path);
    }

    [Fact]
    public void BorderlessOverlayRemovesTopNonClientStripAndDisablesDwmTransitions()
    {
        var init = ReadSource("Views/OverlayWindow.Initialization.cs");
        Assert.DoesNotContain("ExtendsContentIntoTitleBar = true", init);
        Assert.Contains("WindowHelper.SetTransitionsDisabled(this, true)", init);

        var helper = ReadSource("Services/Platform/WindowHelper.cs");
        Assert.Contains("WM_NCCALCSIZE", helper);
        Assert.Contains("WM_NCPAINT", helper);
    }

    [Fact]
    public void CrispBorderAndAcrylicBackdropUseSupersampledGpuSurfaces()
    {
        var crisp = ReadSource("Controls/CrispBorder.cs");
        Assert.Contains("CreateVisualSurface", crisp);
        Assert.Contains("CompositionBitmapInterpolationMode.Linear", crisp);
        Assert.DoesNotContain("_shapeVisual.Scale", crisp);

        var backdrop = ReadSource("Services/UI/RoundedAcrylicBackdrop.cs");
        Assert.Contains("Matrix3x2.CreateScale(0.5f)", backdrop);
        Assert.DoesNotContain("_shape.Scale", backdrop);

        var generic = ReadSource("Themes/Generic.xaml");
        Assert.DoesNotContain("<Border x:Name=\"Sheen\" CornerRadius=\"15\"", generic);
    }

    [Fact]
    public void LightModeSettingsAndFlyoutsAvoidHardcodedWhiteTextAndDarkCards()
    {
        var settingsVm = ReadSource("ViewModels/SettingsViewModel.cs");
        Assert.Contains("ThemeManager.IsDark", settingsVm);
        Assert.Contains("RefreshThemePresentation", settingsVm);

        var settingsXaml = ReadSource("Views/SettingsWindow.xaml");
        Assert.Contains("PreviewCardBg", settingsXaml);
        Assert.Contains("PlanActionForegroundBrush", settingsXaml);
        Assert.DoesNotContain("Background=\"#38000000\"", settingsXaml);

        var settingsBilling = ReadSource("Views/SettingsWindow.Billing.cs");
        Assert.Contains("SetIsTranslationEnabled(BillingSelection, true)", settingsBilling);
        var settingsSelections = ReadSource("Views/SettingsWindow.Selections.cs");
        Assert.Contains("AnimateBillingSelection(animate: false)", settingsSelections);

        var formatted = ReadSource("Controls/FormattedResponseText.cs");
        Assert.Contains("ActualTheme == ElementTheme.Light", formatted);

        var keycap = ReadSource("Controls/KeycapPair.cs");
        Assert.Contains("!ThemeManager.OverlayIsDark", keycap);
        Assert.Contains("RefreshTheme()", keycap);

        var anim = ReadSource("Services/UI/AnimationHelper.cs");
        Assert.Contains("RefreshGlassCapsuleHover", anim);
    }

    [Fact]
    public void HeightAnimationAllocatesViewportOnceWithoutPerFrameWindowResize()
    {
        var transitions = ReadSource("Views/OverlayWindow.Transitions.cs");
        Assert.Contains("_heightAnimFirstTickPending", transitions);
        Assert.Contains("ExpandedBar.Width = Math.Max(startWidth, endWidth);", transitions);
        Assert.DoesNotContain("ExpandedBar.ClearValue(FrameworkElement.HorizontalAlignmentProperty);", transitions);
        Assert.DoesNotContain("SetLogicalWindowSize(width, _heightAnimViewport)", transitions);

        var backdrop = ReadSource("Services/UI/RoundedAcrylicBackdrop.cs");
        Assert.Contains("visibleWidth", backdrop);
    }
}
