using System.Runtime.InteropServices;
using MeetingFlow.WinUI.Services;
using Xunit;

namespace MeetingFlow.Tests;

public class CaptureIntegrationFactAttribute : FactAttribute
{
    public CaptureIntegrationFactAttribute()
    {
        if (Environment.GetEnvironmentVariable("MEETINGFLOW_CAPTURE_TESTS") != "1")
            Skip = "Requires an interactive Windows desktop; set MEETINGFLOW_CAPTURE_TESTS=1.";
    }
}

public class GraphicsWindowCaptureTests
{
    [Theory]
    [InlineData(0, 0, 0, 0, false)]
    [InlineData(0, 0, 0, 255, true)]
    [InlineData(255, 255, 255, 255, true)]
    public void TransparentUninitializedFramesAreRejectedButRealBlackFramesRemainValid(byte blue, byte green, byte red, byte alpha, bool valid) =>
        Assert.Equal(valid, GraphicsWindowCapture.HasUsefulPixels(new byte[] { blue, green, red, alpha }));

    [CaptureIntegrationFact]
    public async Task CapturesOnlyTheExplicitTestWindowAndReleasesResources()
    {
        await Task.Run(() =>
        {
            // A non-activating white STATIC control owned by this test. DWM
            // culls fully off-screen windows, so the probe needs visible bounds.
            var window = CreateWindowEx(0x08000080, "STATIC", "Meeting Flow capture test",
                0x90000006, 32, 32, 240, 120, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
            Assert.NotEqual(IntPtr.Zero, window);
            try
            {
                UpdateWindow(window);
                for (var iteration = 0; iteration < 2; iteration++)
                {
                    using var bitmap = GraphicsWindowCapture.CaptureAsync(window).GetAwaiter().GetResult();
                    Assert.NotNull(bitmap);
                    Assert.Equal(240, bitmap.Width);
                    Assert.Equal(120, bitmap.Height);
                    var pixel = bitmap.GetPixel(120, 60);
                    Assert.True(pixel.R > 200 && pixel.G > 200 && pixel.B > 200, $"Expected a white frame, got {pixel}.");
                }
            }
            finally { DestroyWindow(window); }
        });
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateWindowEx(uint extendedStyle, string className, string title, uint style,
        int x, int y, int width, int height, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr parameter);
    [DllImport("user32.dll")] private static extern bool UpdateWindow(IntPtr window);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(IntPtr window);
}
