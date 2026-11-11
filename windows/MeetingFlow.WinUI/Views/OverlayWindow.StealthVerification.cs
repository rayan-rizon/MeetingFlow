using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using MeetingFlow.WinUI.Services;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;

namespace MeetingFlow.WinUI.Views;

public sealed partial class OverlayWindow
{
    /// <summary>Opt-in native integration probe for the rebuilt app. The fallback
    /// timer is disabled so protection must come from the actual flyout lifecycle.</summary>
    private async Task VerifyStealthPopoversAsync()
    {
        var cases = new List<object>();
        var passed = true;
        string? error = null;
        var wasActive = StealthWindowSweeper.IsActive;
        try
        {
            if (wasActive) throw new InvalidOperationException("The probe requires an unprotected review process.");
            StealthWindowSweeper.SetActive(true, useFallbackTimer: false);
            var buttons = new[] { SettingsGearButton, ProfileChipButton, CaptureOptionsButton };
            foreach (var button in buttons)
            {
                var flyout = _toolbarFlyouts[button];
                ShowToolbarFlyout(button);
                passed &= await CheckStealthPopoverAsync(button.Name, flyout, cases);
            }
            QuickSettingsFlyout.ShowAt(ControlBarDragArea);
            passed &= await CheckStealthPopoverAsync("QuickSettingsFlyout", QuickSettingsFlyout, cases);
        }
        catch (Exception ex)
        {
            passed = false;
            error = ex.ToString();
        }
        finally
        {
            StealthWindowSweeper.SetActive(wasActive);
        }
        var output = Environment.GetEnvironmentVariable("MEETINGFLOW_STEALTH_PROBE_OUTPUT");
        if (!string.IsNullOrWhiteSpace(output))
            File.WriteAllText(output, JsonSerializer.Serialize(new { Passed = passed, Error = error, Cases = cases }, new JsonSerializerOptions { WriteIndented = true }));
        AppLogger.UI.Info($"Native popup stealth probe passed: {passed}");
        App.Current?.Exit();
    }

    private static async Task<bool> CheckStealthPopoverAsync(string name, FlyoutBase flyout, List<object> cases)
    {
        await Task.Delay(100);
        var windows = StealthWindowSweeper.CaptureState();
        var visible = windows.Where(window => window.Visible).ToArray();
        bool passed = flyout.IsOpen && visible.Length > 0 && visible.All(window => window.Affinity == 0x11);
        cases.Add(new { Name = name, Passed = passed, Open = flyout.IsOpen, Windows = windows });
        flyout.Hide();
        await Task.Delay(50);
        return passed;
    }
}
