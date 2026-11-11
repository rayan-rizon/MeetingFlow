using Microsoft.UI.Xaml.Controls.Primitives;

namespace MeetingFlow.WinUI.Services;

internal static partial class StealthWindowSweeper
{
    /// <summary>Bind once when creating a flyout. Opening covers reused hosts;
    /// Opened covers hosts that WinUI creates asynchronously.</summary>
    internal static void ProtectFlyout(FlyoutBase flyout)
    {
        flyout.Opening += (_, _) => Sweep();
        flyout.Opened += (_, _) => Sweep();
    }
}
